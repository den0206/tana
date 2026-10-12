import Foundation

/// Rules observed for Claude Code 2.1.x (docs/FEASIBILITY.md §1, §3).
public struct ClaudeCodeProvider: AgentProvider {
    public let id = AgentID.claudeCode

    public init() {}

    public func defaultRootCandidates(homeDirectory: URL) -> [URL] {
        [homeDirectory.appending(path: ".claude", directoryHint: .isDirectory)]
    }

    public func detect(rootURL: URL) -> Bool {
        let fm = FileManager.default
        return ["projects", "settings.json", "file-history"].contains {
            fm.fileExists(atPath: rootURL.appending(path: $0).path)
        }
    }

    public func prepare(root: AuthorizedRoot) -> ProviderContext {
        ProviderContext(root: root)
    }

    public func classify(components c: [String], isSymbolicLink: Bool, context: ProviderContext)
        -> ArtifactClassification
    {
        if isSymbolicLink { return PathRules.symlink }
        guard let first = c.first else { return .unknown("claude.unknown.v1") }

        switch first {
        case "projects":
            return classifyProjects(c)
        case "file-history":
            if c.count >= 3, PathRules.isUUID(c[1]) {
                return .init(
                    category: .sessionRelated, safety: .review, ruleID: "claude.file-history.v1", groupKey: c[1],
                    reason: "Edit checkpoints for one session. Removing them loses rewind for that session.")
            }
        case "plugins", "skills", "agents", "commands", "output-styles", "hooks":
            return .init(
                category: .extensions, safety: .protected, ruleID: "claude.extensions.v1",
                reason: "Installed or user-authored extensions.")
        case "agent-memory":
            return .init(
                category: .memory, safety: .protected, ruleID: "claude.agent-memory.v1",
                reason: "Subagent memory shared across sessions.")
        case "tasks":
            return .init(
                category: .runtimeState, safety: .protected, ruleID: "claude.tasks.v1",
                reason: "Task lists that resumed sessions may need.")
        case "uploads":
            return .init(
                category: .sessionRelated, safety: .protected, ruleID: "claude.uploads.v1",
                reason: "Attachments referenced by past Remote Control sessions.")
        case "paste-cache":
            return .init(
                category: .history, safety: .protected, ruleID: "claude.pasted-history.v1",
                reason: "Large pasted text used by recalled prompts. Removing it loses that text.")
        case "ide", "daemon":
            return .init(
                category: .runtimeState, safety: .protected, ruleID: "claude.connection-state.v1",
                reason: "Connection state that may contain secrets. Contents are never opened.")
        case "sessions", "jobs":
            return .init(
                category: .runtimeState, safety: .protected, ruleID: "claude.runtime-state.v1",
                reason: "State used by running or resumable sessions.")
        case "session-env", "shell-snapshots", "todos", "plans":
            return .init(
                category: .runtimeState, safety: .unknown, ruleID: "claude.runtime-unverified.v2",
                reason: "Session metadata, shell environment, plans, or legacy state. Cleanup eligibility is not verified.")
        case "backups":
            return .init(
                category: .configuration, safety: .protected, ruleID: "claude.backups.v1",
                reason: "Earlier copies of Claude Code configuration. Protected here until cleanup is verified.")
        case "history.jsonl":
            return .init(
                category: .history, safety: .protected, ruleID: "claude.prompt-history.v1",
                reason: "Prompt history shared by all sessions.")
        case "cache", "telemetry", "statsig":
            return .unknown("claude.cache-unverified.v1", category: .cache)
        default:
            if c.count == 1 { return classifyTopLevelFile(first) }
        }
        return .unknown("claude.unknown.v1")
    }

    public func activityStatus(for classification: ArtifactClassification, context: ProviderContext)
        -> AgentActivityStatus
    {
        if classification.safety == .protected { return .notApplicable }
        return switch classification.category {
        case .session, .sessionRelated: .unverified
        default: .notApplicable
        }
    }

    private func classifyProjects(_ c: [String]) -> ArtifactClassification {
        // projects/<encoded-cwd>/<session-id>.jsonl
        if c.count == 3, c[2].hasSuffix(".jsonl"), PathRules.isUUID(c[2].dropLast(6)) {
            return .init(
                category: .session, safety: .review, ruleID: "claude.session.v1", groupKey: String(c[2].dropLast(6)),
                reason: "Conversation transcript. Removing it loses the conversation and the ability to resume it.")
        }
        if c.count >= 4, c[2] == "memory" {
            return .init(
                category: .memory, safety: .protected, ruleID: "claude.project-memory.v1",
                reason: "Project memory shared across sessions.")
        }
        // projects/<encoded-cwd>/<session-id>/{subagents,tool-results}/...
        if c.count >= 5, PathRules.isUUID(c[2]), ["subagents", "tool-results"].contains(c[3]) {
            return .init(
                category: .sessionRelated, safety: .review, ruleID: "claude.session-sidecar.v1", groupKey: c[2],
                reason: "Subagent transcripts or tool output belonging to one session.")
        }
        return .unknown("claude.projects-unknown.v1")
    }

    private func classifyTopLevelFile(_ name: String) -> ArtifactClassification {
        if name.hasPrefix(".credentials") {
            return .init(
                category: .credential, safety: .protected, ruleID: "claude.credentials.v1",
                reason: "Credentials. Contents are never opened.")
        }
        if name.hasPrefix("settings") || name == "CLAUDE.md" || name.hasSuffix(".json") || name.hasPrefix(".") {
            return .init(
                category: .configuration, safety: .protected, ruleID: "claude.configuration.v1",
                reason: "Configuration or its backup.")
        }
        return .unknown("claude.unknown.v1")
    }
}
