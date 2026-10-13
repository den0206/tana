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
        ProviderContext(root: root, conversationIDs: Self.conversationIDs(in: root.url))
    }

    /// Lists `projects/<encoded-cwd>/<session-id>.jsonl`. Nil if any folder cannot be listed.
    private static func conversationIDs(in root: URL) -> Set<String>? {
        let fm = FileManager.default
        let projects = root.appending(path: "projects")
        guard let names = try? fm.contentsOfDirectory(atPath: projects.path) else { return nil }
        var ids: Set<String> = []
        for name in names {
            let project = projects.appending(path: name).path
            guard ArtifactFingerprint.read(path: project)?.isDirectory == true else { continue }
            guard let files = try? fm.contentsOfDirectory(atPath: project) else { return nil }
            for file in files where file.hasSuffix(".jsonl") && PathRules.isUUID(file.dropLast(6)) {
                ids.insert(String(file.dropLast(6)))
            }
        }
        return ids
    }

    public func classify(components c: [String], isSymbolicLink: Bool, context: ProviderContext)
        -> ArtifactClassification
    {
        if isSymbolicLink { return PathRules.symlink }
        guard let first = c.first else { return .unknown("claude.unknown.v1") }

        switch first {
        case "projects":
            return classifyProjects(c, context: context)
        case "file-history":
            if c.count >= 3, PathRules.isUUID(c[1]) {
                return PathRules.related(
                    c[1], agent: "claude", ruleID: "claude.file-history.v1",
                    reason: "Edit checkpoints for one session. Removing them loses rewind for that session.",
                    context: context)
            }
        case "session-env":
            if c.count >= 3, PathRules.isUUID(c[1]) {
                return PathRules.related(
                    c[1], agent: "claude", ruleID: "claude.session-env.v1",
                    reason: "Shell environment captured for one session.", context: context)
            }
            return .init(
                category: .runtimeState, safety: .unknown, ruleID: "claude.runtime-unverified.v2",
                reason: "Session environment in an unrecognized layout. Cleanup eligibility is not verified.")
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
        // The rules below follow "Clear local data" in the Claude Code directory reference
        // (code.claude.com/docs/en/claude-directory), which lists what deleting each path loses.
        case "shell-snapshots":
            return .init(
                category: .temporary, safety: .safe, ruleID: "claude.shell-snapshot.v1",
                reason: "Shell setup captured when a session started. Claude Code removes it on a clean exit, so an old one is left over from a crash.")
        case "debug":
            return .init(
                category: .log, safety: .safe, ruleID: "claude.debug-log.v1",
                reason: "Debug logs written while debug logging was on. Nothing reads them back.")
        case "todos", "statsig", "logs", "image-cache":
            return .init(
                category: .temporary, safety: .safe, ruleID: "claude.legacy.v1",
                reason: "Left by an older Claude Code version. Current versions no longer write or read it.")
        case "plans":
            return .init(
                category: .runtimeState, safety: .unknown, ruleID: "claude.plans-kept.v1",
                reason: "Plans written in plan mode. Claude Code does not need them, but you may still want to read them, so they are not offered for cleanup.")
        case "backups":
            return .init(
                category: .configuration, safety: .protected, ruleID: "claude.backups.v1",
                reason: "Earlier copies of Claude Code configuration. Protected here until cleanup is verified.")
        case "history.jsonl":
            return .init(
                category: .history, safety: .protected, ruleID: "claude.prompt-history.v1",
                reason: "Prompt history shared by all sessions.")
        case "cache":
            return .init(
                category: .cache, safety: .safe, ruleID: "claude.cache.v2",
                reason: "Cached copies, such as the changelog and model catalog, that Claude Code fetches again when missing.")
        case "telemetry":
            return .init(
                category: .other, safety: .unknown, ruleID: "claude.telemetry-unverified.v1",
                reason: "Usage events waiting to be sent. Not described in the Claude Code directory reference, so cleanup is not verified.")
        default:
            if c.count == 1 { return classifyTopLevelFile(first) }
        }
        return .unknown("claude.unknown.v1")
    }

    // Claude Code holds no lock, so only the quiet period applies (design §21).

    public func cleanupDirectory(for classification: ArtifactClassification, components c: [String]) -> [String]? {
        guard classification.category == .sessionRelated, classification.groupKey != nil else { return nil }
        return Array(c.prefix(c.first == "projects" ? 3 : 2))
    }

    public func sessionPart(components c: [String]) -> SessionPartKind {
        if c.first == "file-history" { return .fileHistory }
        if c.first == "session-env" { return .sessionEnvironment }
        if c.first == "projects", c.count == 3 { return .transcript }
        if c.first == "projects", c.count > 3 {
            if c[3] == "subagents" { return .subagents }
            if c[3] == "tool-results" { return .toolResults }
        }
        return .other
    }

    public func relatedDirectories(for classification: ArtifactClassification, components c: [String]) -> [[String]] {
        guard let id = classification.groupKey, c.count == 3 else { return [] }
        return [["projects", c[1], id], ["file-history", id], ["session-env", id]]
    }

    /// The project is the `projects/<encoded-cwd>` folder; its real path is the `cwd` a record carries.
    public func sessionInfo(components c: [String], url: URL) -> SessionInfo? {
        guard c.count == 3 else { return nil }
        var path: String?
        var title: String?
        var recognizedFormat = false
        var unsupportedContent = false
        // Agents keep adding bookkeeping record types. One only matters if no title was found,
        // because it might then be where the user's text lives.
        var unknownRecord = false
        let report = SessionHead.scan(url) { record in
            if path == nil { path = record["cwd"] as? String }
            let kind = record["type"] as? String
            if ["user", "assistant", "system", "progress", "mode", "summary", "file-history-snapshot",
                "queue-operation", "last-prompt", "custom-title", "permission-mode", "attachment", "cost-state"].contains(kind ?? "") {
                recognizedFormat = true
            } else {
                unknownRecord = true
            }
            if title == nil, kind == "user", record["isSidechain"] as? Bool != true, record["isMeta"] as? Bool != true {
                if let message = record["message"] as? [String: Any] {
                    let result = SessionMessageText.extract(message["content"])
                    unsupportedContent = unsupportedContent || result.unsupported
                    title = result.text.flatMap(SessionInfo.title(from:))
                } else {
                    unsupportedContent = true
                }
            }
            return path == nil || title == nil
        }
        return SessionInfo(
            projectID: c[1], projectPath: path, title: title, isSubagent: false,
            titleStatus: report.titleStatus(
                title: title, recognizedFormat: recognizedFormat, unsupportedContent: unsupportedContent || (title == nil && unknownRecord)))
    }

    /// User and assistant turns of the main conversation. Sidechain (subagent) and meta records,
    /// tool results and thinking are left out; tool calls show only their names.
    public func transcriptEntries(from record: [String: Any]) -> [TranscriptEntry] {
        guard let kind = record["type"] as? String, kind == "user" || kind == "assistant",
            record["isSidechain"] as? Bool != true, record["isMeta"] as? Bool != true,
            let message = record["message"] as? [String: Any]
        else { return [] }
        let role: TranscriptEntry.Role = kind == "user" ? .user : .agent
        if let text = message["content"] as? String {
            return SessionInfo.messageText(from: text).map { [TranscriptEntry(role: role, text: $0)] } ?? []
        }
        guard let blocks = message["content"] as? [[String: Any]] else { return [] }
        var texts: [String] = []
        var tools: [String] = []
        for block in blocks {
            switch block["type"] as? String {
            case "text": if let text = (block["text"] as? String).flatMap(SessionInfo.messageText(from:)) { texts.append(text) }
            case "image": texts.append("[Image]")
            case "tool_use": if let name = block["name"] as? String { tools.append(name) }
            default: break
            }
        }
        guard !texts.isEmpty || !tools.isEmpty else { return [] }
        return [TranscriptEntry(role: role, text: texts.isEmpty ? nil : texts.joined(separator: "\n\n"), tools: tools)]
    }

    private func classifyProjects(_ c: [String], context: ProviderContext) -> ArtifactClassification {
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
        // projects/<encoded-cwd>/<session-id>/... (subagents, tool-results, and other per-session output)
        if c.count >= 4, PathRules.isUUID(c[2]) {
            return PathRules.related(
                c[2], agent: "claude", ruleID: "claude.session-sidecar.v2",
                reason: "Subagent transcripts or tool output belonging to one session.", context: context)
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
