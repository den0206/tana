import Foundation

/// Rules observed for Cursor 3.24 / cursor-agent 2026.10.01 (design §50). Two roots: `~/.cursor`
/// (required) and `~/Library/Application Support/Cursor` (optional). Nothing here is Safe until
/// verified (design §48 D8).
public struct CursorProvider: AgentProvider {
    public let id = AgentID.cursor

    static let rootKindKey = "cursor.root"
    static let keptVersionsKey = "cursor.keptVersions"
    private static let agentCLI = ["User", "globalStorage", "anysphere.cursor-agent-worker", "agent-cli", ".local"]

    public init() {}

    public func defaultRootCandidates(homeDirectory: URL) -> [URL] {
        [
            homeDirectory.appending(path: ".cursor", directoryHint: .isDirectory),
            homeDirectory.appending(path: "Library/Application Support/Cursor", directoryHint: .isDirectory),
        ]
    }

    public func detect(rootURL: URL) -> Bool {
        Self.isHome(rootURL) || Self.isAppSupport(rootURL)
    }

    /// `projects` alone also matches `~/.claude`, so only Cursor-specific names count.
    static func isHome(_ url: URL) -> Bool {
        ["ide_state.json", "cli-config.json", "skills-cursor"].contains {
            FileManager.default.fileExists(atPath: url.appending(path: $0).path)
        }
    }

    /// `User/globalStorage` alone also matches VS Code.
    private static func isAppSupport(_ url: URL) -> Bool {
        let fm = FileManager.default
        let global = url.appending(path: "User/globalStorage").path
        guard fm.fileExists(atPath: global) else { return false }
        if fm.fileExists(atPath: url.appending(path: "AgentStores").path) { return true }
        return (try? fm.contentsOfDirectory(atPath: global))?.contains { $0.hasPrefix("anysphere.") } == true
    }

    public func prepare(root: AuthorizedRoot) -> ProviderContext {
        guard !Self.isHome(root.url) else {
            return ProviderContext(
                root: root, values: [Self.rootKindKey: "home"], conversationIDs: Self.conversationIDs(in: root.url))
        }
        var values = [Self.rootKindKey: "appSupport"]
        // `.local/bin/cursor-agent` links to `versions/<version>/cursor-agent`.
        let local = root.url.appending(path: Self.agentCLI.joined(separator: "/"))
        if let destination = try? FileManager.default.destinationOfSymbolicLink(
            atPath: local.appending(path: "bin/cursor-agent").path),
            let all = try? FileManager.default.contentsOfDirectory(
                atPath: local.appending(path: "share/cursor-agent/versions").path)
        {
            let current = URL(fileURLWithPath: destination).deletingLastPathComponent().lastPathComponent
            let old = Set(CodexProvider.oldReleases(current: current, all: all))
            values[Self.keptVersionsKey] = all.filter { !old.contains($0) }.joined(separator: "\n")
        }
        return ProviderContext(root: root, values: values)
    }

    /// IDs of `projects/<slug>/agent-transcripts/<id>/<id>.jsonl`. Nil if any folder cannot be
    /// listed or the listing is implausibly large, as for Claude Code.
    private static func conversationIDs(in root: URL) -> Set<String>? {
        let fm = FileManager.default
        let projects = root.appending(path: "projects")
        guard let names = try? fm.contentsOfDirectory(atPath: projects.path) else { return nil }
        var ids: Set<String> = []
        var visited = names.count
        for name in names {
            let complete: Bool = autoreleasepool {
                let folder = projects.appending(path: "\(name)/agent-transcripts").path
                guard ArtifactFingerprint.read(path: folder)?.isDirectory == true else { return true }
                guard let entries = try? fm.contentsOfDirectory(atPath: folder) else { return false }
                visited += entries.count
                guard visited <= ResourceLimits.standard.maxScannedItems else { return false }
                for id in entries where PathRules.isUUID(id)
                    && fm.fileExists(atPath: "\(folder)/\(id)/\(id).jsonl")
                {
                    ids.insert(id)
                }
                return true
            }
            if !complete { return nil }
        }
        return ids
    }

    public func classify(components c: [String], isSymbolicLink: Bool, context: ProviderContext)
        -> ArtifactClassification
    {
        if isSymbolicLink { return PathRules.symlink }
        return context.values[Self.rootKindKey] == "home"
            ? classifyHome(c, context: context) : classifyAppSupport(c, context: context)
    }

    // Cursor holds no lock that tana can query, so only the quiet period applies (design §50).

    public func cleanupDirectory(for classification: ArtifactClassification, components c: [String]) -> [String]? {
        classification.ruleID == "cursor.orphan-related.v1" ? Array(c.prefix(4)) : nil
    }

    public func sessionPart(components c: [String]) -> SessionPartKind {
        c.count == 5 && c[4].hasSuffix(".jsonl") ? .transcript : .other
    }

    /// No cwd is recorded, so the project is the `projects/<slug>` folder.
    public func sessionInfo(components c: [String], url: URL) -> SessionInfo? {
        guard c.count == 5 else { return nil }
        var title: String?
        var recognizedFormat = false
        var unsupportedContent = false
        var unknownRecord = false
        let report = SessionHead.scan(url) { record in
            let role = record["role"] as? String
            if role == "user" || role == "assistant" {
                guard let message = record["message"] as? [String: Any] else {
                    unsupportedContent = true
                    return true
                }
                recognizedFormat = true
                if role == "user", title == nil {
                    let result = SessionMessageText.extract(message["content"])
                    unsupportedContent = unsupportedContent || result.unsupported
                    title = result.text.flatMap { SessionInfo.title(from: Self.userQuery($0)) }
                }
            } else if record["type"] as? String == "turn_ended" {
                recognizedFormat = true
            } else {
                unknownRecord = true
            }
            return title == nil
        }
        return SessionInfo(
            projectID: c[1], projectPath: nil, title: title, isSubagent: false,
            titleStatus: report.titleStatus(
                title: title, recognizedFormat: recognizedFormat, unsupportedContent: unsupportedContent || (title == nil && unknownRecord)))
    }

    /// Cursor wraps what the user typed in `<user_query>`, after a `<timestamp>` it adds itself.
    static func userQuery(_ text: String) -> String {
        SessionInfo.content(of: "user_query", in: text) ?? text
    }

    /// User and assistant turns; tool calls show only their names.
    public func transcriptEntries(from record: [String: Any]) -> [TranscriptEntry] {
        let role: TranscriptEntry.Role
        switch record["role"] as? String {
        case "user": role = .user
        case "assistant": role = .agent
        default: return []
        }
        guard let message = record["message"] as? [String: Any], let blocks = message["content"] as? [[String: Any]]
        else { return [] }
        var texts: [String] = []
        var tools: [String] = []
        for block in blocks {
            switch block["type"] as? String {
            case "text":
                guard let text = block["text"] as? String else { continue }
                if let text = SessionInfo.messageText(from: role == .user ? Self.userQuery(text) : text) { texts.append(text) }
            case "image": texts.append(String(localized: "[Image]", bundle: .module))
            case "tool_use": if let name = block["name"] as? String { tools.append(name) }
            default: break
            }
        }
        guard !texts.isEmpty || !tools.isEmpty else { return [] }
        return [TranscriptEntry(role: role, text: texts.isEmpty ? nil : texts.joined(separator: "\n\n"), tools: tools)]
    }

    private func classifyHome(_ c: [String], context: ProviderContext) -> ArtifactClassification {
        guard let first = c.first else { return .unknown("cursor.unknown.v1") }
        switch first {
        case "projects":
            return classifyProjects(c, context: context)
        case "extensions", "plugins", "skills-cursor", "skills", "agents", "rules", "commands":
            return .init(
                category: .extensions, safety: .protected, ruleID: "cursor.extensions.v1",
                reason: String(localized: "Installed or user-authored extensions.", bundle: .module))
        case "ai-tracking":
            return .init(
                category: .database, safety: .protected, ruleID: "cursor.database.v1",
                reason: String(localized: "Cursor database. Contents are never opened.", bundle: .module))
        case "sandbox-policies":
            return Self.configuration
        default:
            if c.count == 1 {
                if first == "mcp.json" {
                    return .init(
                        category: .credential, safety: .protected, ruleID: "cursor.mcp.v1",
                        reason: String(localized: "MCP server settings, which may contain secrets. Contents are never opened.", bundle: .module))
                }
                if first.hasSuffix(".json") || first.hasPrefix(".") || first == "blocklist" { return Self.configuration }
            }
        }
        return .unknown("cursor.unknown.v1")
    }

    private func classifyProjects(_ c: [String], context: ProviderContext) -> ArtifactClassification {
        if c.count == 2, c[1].hasPrefix(".agent-data-cleanup-") {
            return .init(
                category: .runtimeState, safety: .protected, ruleID: "cursor.cleanup-marker.v1",
                reason: String(localized: "Marker of Cursor’s own daily cleanup.", bundle: .module))
        }
        guard c.count >= 4 else { return .unknown("cursor.projects-unknown.v1") }
        switch c[2] {
        case "agent-transcripts":
            guard PathRules.isUUID(c[3]) else { break }
            // projects/<slug>/agent-transcripts/<id>/<id>.jsonl
            if c.count == 5, c[4] == "\(c[3]).jsonl" {
                return .init(
                    category: .session, safety: .review, ruleID: "cursor.transcript.v1", groupKey: c[3],
                    reason: String(localized: "Agent conversation transcript. Removing it loses the conversation and the ability to resume it.", bundle: .module))
            }
            return PathRules.related(
                c[3], agent: "cursor", ruleID: "cursor.transcript-related.v1",
                reason: String(localized: "Files belonging to one agent conversation.", bundle: .module), context: context)
        case "agent-notes":
            return .init(
                category: .memory, safety: .protected, ruleID: "cursor.agent-notes.v1",
                reason: String(localized: "Notes shared by the agent across conversations in this project.", bundle: .module))
        case "mcps", "canvases":
            return .init(
                category: .extensions, safety: .protected, ruleID: "cursor.project-extensions.v1",
                reason: String(localized: "MCP tool descriptions or canvases for this project.", bundle: .module))
        case "agent-tools":
            return .unknown("cursor.agent-tools-unverified.v1", category: .temporary)
        case "terminals":
            return .unknown("cursor.terminals-unverified.v1", category: .log)
        default: break
        }
        return .unknown("cursor.projects-unknown.v1")
    }

    private func classifyAppSupport(_ c: [String], context: ProviderContext) -> ArtifactClassification {
        guard let first = c.first else { return .unknown("cursor.unknown.v1") }
        if c.count > Self.agentCLI.count + 3, Array(c.prefix(Self.agentCLI.count)) == Self.agentCLI,
            c[Self.agentCLI.count...].starts(with: ["share", "cursor-agent", "versions"])
        {
            let version = c[Self.agentCLI.count + 3]
            guard let kept = context.values[Self.keptVersionsKey]?.split(separator: "\n"),
                !kept.contains(Substring(version))
            else {
                return .init(
                    category: .agentPackage, safety: .protected, ruleID: "cursor.agent-version-current.v1", groupKey: version,
                    reason: String(localized: "The cursor-agent version in use or the one before it, or the version in use cannot be determined.", bundle: .module))
            }
            return .init(
                category: .agentPackage, safety: .unknown, ruleID: "cursor.agent-version-old.v1", groupKey: version,
                reason: String(localized: "An older cursor-agent version. Whether Cursor can download it again is not verified.", bundle: .module))
        }
        switch first {
        case "User":
            guard c.count >= 2 else { break }
            if c.last?.contains(".vscdb") == true || c.last?.contains(".sqlite") == true || c.last?.hasSuffix(".db") == true {
                return .init(
                    category: .database, safety: .protected, ruleID: "cursor.database.v1",
                    reason: String(localized: "Cursor database. Contents are never opened.", bundle: .module))
            }
            if ["settings.json", "keybindings.json", "snippets", "mcp.json"].contains(c[1]) || c[1].hasSuffix(".bak") {
                return Self.configuration
            }
            if c[1] == "History" { return Self.editorHistory }
            if ["globalStorage", "workspaceStorage"].contains(c[1]) {
                return .init(
                    category: .runtimeState, safety: .protected, ruleID: "cursor.editor-state.v1",
                    reason: String(localized: "Editor and extension state for Cursor and its workspaces.", bundle: .module))
            }
        case "Backups":
            return Self.editorHistory
        case "code.lock", "machineid", "Local State", "Preferences", "Network Persistent State", "TransportSecurity",
            "Trust Tokens", "Trust Tokens-journal", "DIPS", "DIPS-wal", "SharedStorage", "SharedStorage-wal",
            "Service Worker", "Shared Dictionary", "blob_storage", "languagepacks.json", "CachedConfigurations":
            return .init(
                category: .runtimeState, safety: .protected, ruleID: "cursor.runtime-state.v1",
                reason: String(localized: "State used by the running Cursor app.", bundle: .module))
        case "AgentStores":
            return .init(
                category: .sessionRelated, safety: .protected, ruleID: "cursor.agent-stores.v1",
                reason: String(localized: "Agent conversation state kept by Cursor. Protected until cleanup is verified.", bundle: .module))
        case "Cookies", "Cookies-journal", "Local Storage", "Session Storage", "WebStorage", "Partitions", "IndexedDB":
            return .init(
                category: .credential, safety: .protected, ruleID: "cursor.web-storage.v1",
                reason: String(localized: "Browser storage that may hold sign-in data. Contents are never opened.", bundle: .module))
        case "Cache", "CachedData", "Code Cache", "GPUCache", "DawnWebGPUCache", "DawnGraphiteCache", "CachedExtensionVSIXs",
            "CachedProfilesData":
            return .unknown("cursor.cache-unverified.v1", category: .cache)
        case "logs":
            return .unknown("cursor.log-unverified.v1", category: .log)
        default: break
        }
        return .unknown("cursor.unknown.v1")
    }

    /// Hot-exit backups of unsaved editors and local file history: the user's own edits.
    private static let editorHistory = ArtifactClassification(
        category: .history, safety: .protected, ruleID: "cursor.editor-history.v1",
        reason: String(localized: "Unsaved editor contents or local file history. Removing it can lose your edits.", bundle: .module))

    private static let configuration = ArtifactClassification(
        category: .configuration, safety: .protected, ruleID: "cursor.configuration.v1",
        reason: String(localized: "Configuration or its backup.", bundle: .module))
}
