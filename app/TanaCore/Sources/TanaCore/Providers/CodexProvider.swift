import Foundation

/// Rules observed for Codex 0.160.x (docs/FEASIBILITY.md §1–§3).
public struct CodexProvider: AgentProvider {
    public let id = AgentID.codex

    /// codex-rs treats a missing file as a cache miss and fetches again: the plugin catalog
    /// (core-plugins/src/remote/catalog_cache.rs, 3 hour TTL), the connector tool lists
    /// (connectors/src/connector_runtime/persistence.rs) and the model list
    /// (models-manager/src/manager.rs, 5 minute TTL).
    private static let cache = ArtifactClassification(
        category: .cache, safety: .safe, ruleID: "codex.cache.v2",
        reason: String(localized: "Catalogs and tool lists fetched from the server. Codex fetches them again when they are missing or a few hours old.", bundle: .module))

    static let currentReleaseKey = "codex.currentRelease"
    static let oldReleasesKey = "codex.oldReleases"

    /// Releases that can go: a lower version than `current`, except the one right before it, which
    /// a daemon may still be running just after an update (design §48 D6). Names that do not start
    /// with a numeric version are never included.
    static func oldReleases(current: String, all: [String]) -> [String] {
        func version(_ name: String) -> [Int]? {
            let parts = name.prefix { $0 != "-" }.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return parts.count == 3 && parts.allSatisfy { $0 != nil } ? parts.map { $0! } : nil
        }
        guard let currentVersion = version(current) else { return [] }
        return all.compactMap { name in version(name).map { (name, $0) } }
            .filter { $0.1.lexicographicallyPrecedes(currentVersion) }
            .sorted { $1.1.lexicographicallyPrecedes($0.1) }
            .dropFirst().map(\.0)
    }

    public init() {}

    public func defaultRootCandidates(homeDirectory: URL) -> [URL] {
        [homeDirectory.appending(path: ".codex", directoryHint: .isDirectory)]
    }

    public func detect(rootURL: URL) -> Bool {
        let fm = FileManager.default
        return ["sessions", "config.toml", "thread-writer-locks"].contains {
            fm.fileExists(atPath: rootURL.appending(path: $0).path)
        }
    }

    public func prepare(root: AuthorizedRoot) -> ProviderContext {
        let link = root.url.appending(path: "packages/app-server-daemon/current").path
        var values: [String: String] = [:]
        if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link) {
            let current = URL(fileURLWithPath: destination).lastPathComponent
            values[Self.currentReleaseKey] = current
            let releases = root.url.appending(path: "packages/app-server-daemon/releases").path
            if let all = try? FileManager.default.contentsOfDirectory(atPath: releases) {
                values[Self.oldReleasesKey] = Self.oldReleases(current: current, all: all).joined(separator: "\n")
            }
        }
        return ProviderContext(root: root, values: values, conversationIDs: Self.conversationIDs(in: root.url))
    }

    /// Thread IDs of every rollout under `sessions` and `archived_sessions`. Nil if the listing is
    /// incomplete or implausibly large.
    private static func conversationIDs(in root: URL) -> Set<String>? {
        var ids: Set<String> = []
        for folder in ["sessions", "archived_sessions"] {
            let url = root.appending(path: folder)
            guard ArtifactFingerprint.read(path: url.path) != nil else { continue }
            var failed = false
            guard
                let enumerator = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: nil, options: [],
                    errorHandler: { _, _ in
                        failed = true
                        return false
                    })
            else { return nil }
            var visited = 0
            while let file = autoreleasepool(invoking: { enumerator.nextObject() as? URL }) {
                visited += 1
                guard visited <= ResourceLimits.standard.maxScannedItems else { return nil }
                let name = file.lastPathComponent
                guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { continue }
                let id = String(name.dropLast(6).suffix(36))
                if PathRules.isUUID(id) { ids.insert(id) }
            }
            if failed { return nil }
        }
        return ids
    }

    public func classify(components c: [String], isSymbolicLink: Bool, context: ProviderContext)
        -> ArtifactClassification
    {
        if isSymbolicLink { return PathRules.symlink }
        guard let first = c.first else { return .unknown("codex.unknown.v1") }

        switch first {
        case "sessions", "archived_sessions":
            let expectedLayout = (first == "sessions" && c.count == 5
                && c[1].count == 4 && c[2].count == 2 && c[3].count == 2
                && c[1...3].allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } })
                || (first == "archived_sessions" && c.count == 2)
            if expectedLayout, let last = c.last, last.hasPrefix("rollout-"), last.hasSuffix(".jsonl") {
                let stem = last.dropLast(6)
                let threadID = String(stem.suffix(36))
                if PathRules.isUUID(threadID) {
                    return .init(
                        category: .session, safety: .review, ruleID: "codex.rollout.v1", groupKey: threadID,
                        reason:
                            String(localized: "Thread rollout. Moving it does not update Codex's thread database the way thread/delete does.", bundle: .module)
                    )
                }
            }
            return .unknown("codex.sessions-unknown.v1")
        case "packages":
            return classifyPackage(c, context: context)
        case "thread-writer-locks", "app-server-control", "app-server-daemon", "ipc",
            "tui-thread-reference-capabilities", "shell_snapshots":
            return .init(
                category: .runtimeState, safety: .protected, ruleID: "codex.runtime-state.v1",
                reason: String(localized: "Locks and control files used by running Codex processes.", bundle: .module))
        case "plugins", "skills", "rules":
            return .init(
                category: .extensions, safety: .protected, ruleID: "codex.extensions.v1",
                reason: String(localized: "Installed plugins, skills, or rules.", bundle: .module))
        case "memories":
            return .init(
                category: .memory, safety: .protected, ruleID: "codex.memories.v1",
                reason: String(localized: "Memories shared across threads.", bundle: .module))
        case "generated_images":
            if c.count >= 3, PathRules.isUUID(c[1]) {
                return PathRules.related(
                    c[1], agent: "codex", ruleID: "codex.generated-images.v1",
                    reason: String(localized: "Images generated in one thread. They cannot be regenerated.", bundle: .module), context: context)
            }
        case "cache":
            return Self.cache
        case ".tmp":
            return classifyDotTmp(c)
        case "tmp":
            if c.count >= 3, c[1] == "arg0" {
                return .init(
                    category: .runtimeState, safety: .protected, ruleID: "codex.arg0-helpers.v1",
                    reason: String(localized: "Per-process helper links and locks used by running Codex processes.", bundle: .module))
            }
            return .unknown("codex.temporary-unverified.v1", category: .temporary)
        case "log":
            return .unknown("codex.log-unverified.v1", category: .log)
        default:
            if c.count == 1 { return classifyTopLevelFile(first) }
        }
        return .unknown("codex.unknown.v1")
    }

    public func activityStatus(for classification: ArtifactClassification, context: ProviderContext)
        -> AgentActivityStatus
    {
        guard [.session, .sessionRelated].contains(classification.category), let threadID = classification.groupKey
        else {
            return .notApplicable
        }
        // A held lock proves activity, and a lock that cannot be queried is treated the same way.
        // A free or absent lock is not proof of idleness; the quiet period covers that (design §48).
        let lock = context.root.url.appending(path: "thread-writer-locks/\(threadID).lock").path
        switch ActivityProbe.lockState(path: lock) {
        case .locked, .unavailable: return .active
        case .unlocked, .absent: return .notApplicable
        }
    }

    public func cleanupDirectory(for classification: ArtifactClassification, components c: [String]) -> [String]? {
        switch classification.ruleID {
        case "codex.git-staging.v3", "codex.orphan-related.v1": Array(c.prefix(2))
        case "codex.daemon-release-old.v3": Array(c.prefix(4))
        default: nil
        }
    }

    public func sessionPart(components: [String]) -> SessionPartKind {
        components.first == "generated_images" ? .generatedImages : .rollout
    }

    public func relatedDirectories(for classification: ArtifactClassification, components: [String]) -> [[String]] {
        classification.groupKey.map { [["generated_images", $0]] } ?? []
    }

    /// `session_meta` carries the working directory; the first user message follows the injected
    /// context, which is wrapped in tags.
    public func sessionInfo(components: [String], url: URL) -> SessionInfo? {
        var path: String?
        var title: String?
        var isSubagent = false
        var sawMeta = false
        var recognizedFormat = false
        var unsupportedContent = false
        // As in ClaudeCodeProvider: an unknown record type only matters if no title was found.
        var unknownRecord = false
        let report = SessionHead.scan(url) { record in
            let kind = record["type"] as? String
            let payload = record["payload"] as? [String: Any]
            if ["session_meta", "event_msg", "response_item", "turn_context", "compacted"].contains(kind ?? "") {
                if payload != nil { recognizedFormat = true } else { unsupportedContent = true }
            } else {
                unknownRecord = true
            }
            switch (kind, payload?["type"] as? String) {
            case ("session_meta", _) where payload != nil:
                sawMeta = true
                path = payload?["cwd"] as? String
                isSubagent = payload?["parent_thread_id"] != nil || payload?["source"] is [String: Any]
            case ("event_msg", "user_message") where title == nil:
                if let text = payload?["message"] as? String { title = SessionInfo.title(from: text) }
                else { unsupportedContent = true }
            case ("response_item", "message") where payload?["role"] as? String == "user" && title == nil:
                // Codex opens a thread with its own "user" message: the AGENTS.md text and tagged context.
                let result = SessionMessageText.extract(payload?["content"], skip: Self.isInjectedContext)
                unsupportedContent = unsupportedContent || result.unsupported
                if let text = result.text { title = SessionInfo.title(from: text) }
            case ("response_item", "message"):
                if !["user", "assistant", "system", "developer", "tool"].contains(payload?["role"] as? String ?? "") {
                    unsupportedContent = true
                }
            default: break
            }
            return !sawMeta || title == nil
        }
        return SessionInfo(
            projectID: path ?? "", projectPath: path, title: title, isSubagent: isSubagent,
            titleStatus: report.titleStatus(
                title: title, recognizedFormat: recognizedFormat, unsupportedContent: unsupportedContent || (title == nil && unknownRecord)))
    }

    /// Codex opens a thread with its own "user" message: the AGENTS.md text and tagged context.
    static func isInjectedContext(_ text: String) -> Bool {
        let text = text.drop(while: \.isWhitespace)
        return text.hasPrefix("<") || text.hasPrefix("# AGENTS.md instructions for ")
    }

    /// `response_item` records only: Codex also writes each message as an `event_msg`, which would
    /// show it twice. Tool calls show only their names.
    public func transcriptEntries(from record: [String: Any]) -> [TranscriptEntry] {
        guard record["type"] as? String == "response_item", let payload = record["payload"] as? [String: Any],
            let kind = payload["type"] as? String
        else { return [] }
        switch kind {
        case "message":
            let role: TranscriptEntry.Role
            switch payload["role"] as? String {
            case "user": role = .user
            case "assistant": role = .agent
            default: return []
            }
            guard let blocks = payload["content"] as? [[String: Any]] else { return [] }
            let texts = blocks.compactMap { block -> String? in
                switch block["type"] as? String {
                case "input_text", "output_text":
                    guard let text = block["text"] as? String, role == .agent || !Self.isInjectedContext(text) else { return nil }
                    return SessionInfo.messageText(from: text)
                case "input_image": return String(localized: "[Image]", bundle: .module)
                default: return nil
                }
            }
            return texts.isEmpty ? [] : [TranscriptEntry(role: role, text: texts.joined(separator: "\n\n"))]
        case "function_call", "custom_tool_call":
            return [TranscriptEntry(role: .agent, text: nil, tools: [payload["name"] as? String ?? "tool"])]
        case "local_shell_call":
            return [TranscriptEntry(role: .agent, text: nil, tools: ["shell"])]
        case "web_search_call":
            return [TranscriptEntry(role: .agent, text: nil, tools: ["web_search"])]
        default:
            return []
        }
    }

    private func classifyPackage(_ c: [String], context: ProviderContext) -> ArtifactClassification {
        guard c.count >= 4, c[1] == "app-server-daemon", c[2] == "releases" else {
            return .init(
                category: .agentPackage, safety: .protected, ruleID: "codex.package.v1",
                reason: String(localized: "Codex package management files.", bundle: .module))
        }
        let version = c[3]
        guard let current = context.values[Self.currentReleaseKey], current != version else {
            return .init(
                category: .agentPackage, safety: .protected, ruleID: "codex.daemon-release-current.v1",
                groupKey: version, reason: String(localized: "The release referenced by `current`, or the current reference cannot be determined.", bundle: .module))
        }
        guard let old = context.values[Self.oldReleasesKey]?.split(separator: "\n") else {
            return .init(
                category: .agentPackage, safety: .protected, ruleID: "codex.daemon-release-current.v1",
                groupKey: version, reason: String(localized: "The installed releases could not be listed, so none is treated as old.", bundle: .module))
        }
        if old.contains(Substring(version)) {
            return .init(
                category: .agentPackage, safety: .safe, ruleID: "codex.daemon-release-old.v3", groupKey: version,
                reason:
                    String(localized: "An older daemon release. Codex runs the release referenced by `current`, keeps old ones after each update, and can download it again.", bundle: .module))
        }
        return .init(
            category: .agentPackage, safety: .protected, ruleID: "codex.daemon-release-kept.v1", groupKey: version,
            reason:
                String(localized: "The release right before `current`, which a daemon may still be running after an update, or one whose version is not older than `current`.", bundle: .module))
    }

    private func classifyDotTmp(_ c: [String]) -> ArtifactClassification {
        // codex-rs/core-plugins/src/git_policy.rs: a `git-` TempDir holding only HEAD and empty
        // objects/ and refs/, used as GIT_DIR for one command and removed when the guard drops.
        if c.count >= 2, c[1].hasPrefix("git-") {
            guard c.count == 3, c[2] == "HEAD" else {
                return .unknown("codex.git-staging-unexpected.v1", category: .temporary)
            }
            return .init(
                category: .temporary, safety: .safe, ruleID: "codex.git-staging.v3", groupKey: c[1],
                reason:
                    String(localized: "Empty Git staging repository left by one Git command. It holds no data, and Codex removes it itself when the command ends normally.", bundle: .module))
        }
        // .tmp/{plugins,marketplaces,bundled-marketplaces} are plugin sources that Codex resolves
        // installed and discoverable plugins from (core-plugins/src/marketplace_policy.rs);
        // plugins.sha and the lock track their sync.
        if c.count >= 2,
            ["plugins", "marketplaces", "bundled-marketplaces", "plugins.sha", "plugins.sync.lock"].contains(c[1])
                || c[1].hasPrefix("app-server-remote-plugin-sync")
        {
            return .init(
                category: .extensions, safety: .protected, ruleID: "codex.plugin-sync.v1",
                reason: String(localized: "Plugin and marketplace sources that Codex keeps in sync for installed plugins.", bundle: .module))
        }
        return .unknown("codex.temporary-unverified.v1", category: .temporary)
    }

    private func classifyTopLevelFile(_ name: String) -> ArtifactClassification {
        if name == "auth.json" {
            return .init(
                category: .credential, safety: .protected, ruleID: "codex.auth.v1",
                reason: String(localized: "Credentials. Contents are never opened.", bundle: .module))
        }
        if name.contains(".sqlite") {
            return .init(
                category: .database, safety: .protected, ruleID: "codex.database.v1",
                reason: String(localized: "Codex database, including its WAL and shared-memory files.", bundle: .module))
        }
        if name == "history.jsonl" || name == "session_index.jsonl" {
            return .init(
                category: .history, safety: .protected, ruleID: "codex.history.v1",
                reason: String(localized: "History or index shared by all threads.", bundle: .module))
        }
        if name == "models_cache.json" { return Self.cache }
        if name.hasPrefix("config.toml") || name.hasPrefix("hooks.json") || name.hasPrefix(".")
            || ["installation_id", "version.json"].contains(name)
        {
            return .init(
                category: .configuration, safety: .protected, ruleID: "codex.configuration.v1",
                reason: String(localized: "Configuration, its backup, or installation metadata.", bundle: .module))
        }
        return .unknown("codex.unknown.v1")
    }
}
