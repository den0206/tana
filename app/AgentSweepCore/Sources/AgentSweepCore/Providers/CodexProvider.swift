import Foundation

/// Rules observed for Codex 0.160.x (docs/FEASIBILITY.md §1–§3).
public struct CodexProvider: AgentProvider {
    public let id = AgentID.codex

    static let currentReleaseKey = "codex.currentRelease"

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
            values[Self.currentReleaseKey] = URL(fileURLWithPath: destination).lastPathComponent
        }
        return ProviderContext(root: root, values: values)
    }

    public func classify(components c: [String], isSymbolicLink: Bool, context: ProviderContext)
        -> ArtifactClassification
    {
        if isSymbolicLink { return PathRules.symlink }
        guard let first = c.first else { return .unknown("codex.unknown.v1") }

        switch first {
        case "sessions", "archived_sessions":
            if let last = c.last, last.hasPrefix("rollout-"), last.hasSuffix(".jsonl") {
                let stem = last.dropLast(6)
                let threadID = String(stem.suffix(36))
                if PathRules.isUUID(threadID) {
                    return .init(
                        category: .session, safety: .review, ruleID: "codex.rollout.v1", groupKey: threadID,
                        reason:
                            "Thread rollout. Moving it does not update Codex's thread database the way thread/delete does."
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
                reason: "Locks and control files used by running Codex processes.")
        case "plugins", "skills", "rules":
            return .init(
                category: .extensions, safety: .protected, ruleID: "codex.extensions.v1",
                reason: "Installed plugins, skills, or rules.")
        case "memories":
            return .init(
                category: .memory, safety: .protected, ruleID: "codex.memories.v1",
                reason: "Memories shared across threads.")
        case "generated_images":
            if c.count >= 3, PathRules.isUUID(c[1]) {
                return .init(
                    category: .sessionRelated, safety: .review, ruleID: "codex.generated-images.v1", groupKey: c[1],
                    reason: "Images generated in one thread. They cannot be regenerated.")
            }
        case "cache":
            return .unknown("codex.cache-unverified.v1", category: .cache)
        case ".tmp":
            return classifyDotTmp(c)
        case "tmp":
            if c.count >= 3, c[1] == "arg0" {
                return .init(
                    category: .runtimeState, safety: .protected, ruleID: "codex.arg0-helpers.v1",
                    reason: "Per-process helper links and locks used by running Codex processes.")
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
        if classification.ruleID == "codex.git-staging.v1", let directory = classification.groupKey {
            let head = context.root.url.appending(path: ".tmp/\(directory)/HEAD").path
            guard let modified = ArtifactFingerprint.read(path: head)?.modifiedAt.seconds else { return .unverified }
            let age = Int64(Date().timeIntervalSince1970) - modified
            return age >= Self.stagingRepositoryIdleSeconds ? .notApplicable : .unverified
        }
        guard [.session, .sessionRelated].contains(classification.category), let threadID = classification.groupKey
        else {
            return .notApplicable
        }
        // A held lock proves activity. A missing or free lock is not yet proof of idleness.
        let lock = context.root.url.appending(path: "thread-writer-locks/\(threadID).lock").path
        return ActivityProbe.lockState(path: lock) == .locked ? .active : .unverified
    }

    private func classifyPackage(_ c: [String], context: ProviderContext) -> ArtifactClassification {
        guard c.count >= 4, c[1] == "app-server-daemon", c[2] == "releases" else {
            return .init(
                category: .agentPackage, safety: .protected, ruleID: "codex.package.v1",
                reason: "Codex package management files.")
        }
        let version = c[3]
        guard let current = context.values[Self.currentReleaseKey], current != version else {
            return .init(
                category: .agentPackage, safety: .protected, ruleID: "codex.daemon-release-current.v1",
                groupKey: version, reason: "The release the app-server daemon currently runs, or it cannot be determined.")
        }
        return .init(
            category: .agentPackage, safety: .review, ruleID: "codex.daemon-release-old.v1", groupKey: version,
            reason: "An older app-server release not referenced by `current`. Directory-unit cleanup is pending verification."
        )
    }

    public func cleanupDirectory(for classification: ArtifactClassification) -> [String]? {
        guard classification.ruleID == "codex.git-staging.v1", let directory = classification.groupKey else {
            return nil
        }
        return [".tmp", directory]
    }

    /// A staging repository is in use only while one git command runs; anything newer may be in flight.
    static let stagingRepositoryIdleSeconds: Int64 = 3600

    private func classifyDotTmp(_ c: [String]) -> ArtifactClassification {
        // codex-rs/core-plugins/src/git_policy.rs: a `git-` TempDir holding only HEAD and empty
        // objects/ and refs/, used as GIT_DIR for one command and removed when the guard drops.
        if c.count >= 2, c[1].hasPrefix("git-") {
            guard c.count == 3, c[2] == "HEAD" else {
                return .unknown("codex.git-staging-unexpected.v1", category: .temporary)
            }
            return .init(
                category: .temporary, safety: .safe, ruleID: "codex.git-staging.v1", groupKey: c[1],
                reason:
                    "Empty Git repository Codex creates for one plugin-sync command and normally removes. It holds no data.")
        }
        // .tmp/{plugins,marketplaces} are synced plugin sources; plugins.sha and the lock track that sync.
        if c.count >= 2,
            ["plugins", "marketplaces", "plugins.sha", "plugins.sync.lock"].contains(c[1])
                || c[1].hasPrefix("app-server-remote-plugin-sync")
        {
            return .init(
                category: .extensions, safety: .protected, ruleID: "codex.plugin-sync.v1",
                reason: "Plugin and marketplace sources that Codex keeps in sync for installed plugins.")
        }
        return .unknown("codex.temporary-unverified.v1", category: .temporary)
    }

    private func classifyTopLevelFile(_ name: String) -> ArtifactClassification {
        if name == "auth.json" {
            return .init(
                category: .credential, safety: .protected, ruleID: "codex.auth.v1",
                reason: "Credentials. Contents are never opened.")
        }
        if name.contains(".sqlite") {
            return .init(
                category: .database, safety: .protected, ruleID: "codex.database.v1",
                reason: "Codex database, including its WAL and shared-memory files.")
        }
        if name == "history.jsonl" || name == "session_index.jsonl" {
            return .init(
                category: .history, safety: .protected, ruleID: "codex.history.v1",
                reason: "History or index shared by all threads.")
        }
        if name == "models_cache.json" {
            return .unknown("codex.cache-unverified.v1", category: .cache)
        }
        if name.hasPrefix("config.toml") || name.hasPrefix("hooks.json") || name.hasPrefix(".")
            || ["installation_id", "version.json"].contains(name)
        {
            return .init(
                category: .configuration, safety: .protected, ruleID: "codex.configuration.v1",
                reason: "Configuration, its backup, or installation metadata.")
        }
        return .unknown("codex.unknown.v1")
    }
}
