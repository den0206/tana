import Foundation
import Testing

@testable import TanaCore

private let sessionID = "0b0f6c7e-6f7c-4c55-9a43-2b0c1f9e8a11"

private func claude(_ path: String) -> ArtifactClassification {
    let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: URL(fileURLWithPath: "/nonexistent/.claude"))
    return ClaudeCodeProvider().classify(
        components: path.split(separator: "/").map(String.init), isSymbolicLink: false,
        context: ProviderContext(root: root))
}

private let installedReleases = ["0.158.0", "0.159.3", "0.160.0", "0.160.1", "99.0.0", "nightly"]

private func codex(_ path: String, currentRelease: String? = "0.160.1") -> ArtifactClassification {
    let root = AuthorizedRoot(id: UUID(), agent: .codex, url: URL(fileURLWithPath: "/nonexistent/.codex"))
    let values = currentRelease.map {
        [
            CodexProvider.currentReleaseKey: $0,
            CodexProvider.oldReleasesKey: CodexProvider.oldReleases(current: $0, all: installedReleases)
                .joined(separator: "\n"),
        ]
    } ?? [:]
    return CodexProvider().classify(
        components: path.split(separator: "/").map(String.init), isSymbolicLink: false,
        context: ProviderContext(root: root, values: values))
}

@Suite struct ClaudeRules {
    @Test func sessionAndSidecarsShareGroupKey() {
        let session = claude("projects/-Users-me-app/\(sessionID).jsonl")
        #expect(session.category == .session)
        #expect(session.safety == .review)
        #expect(session.groupKey == sessionID)

        for path in [
            "projects/-Users-me-app/\(sessionID)/subagents/agent-a1.jsonl",
            "projects/-Users-me-app/\(sessionID)/tool-results/out.txt",
            "file-history/\(sessionID)/0123456789abcdef@v2",
        ] {
            let related = claude(path)
            #expect(related.category == .sessionRelated, "\(path)")
            #expect(related.groupKey == sessionID, "\(path)")
        }
    }

    @Test func protectedData() {
        for path in [
            "settings.json", "settings.json.backup", ".credentials.json", "history.jsonl",
            "projects/-Users-me-app/memory/MEMORY.md", "agent-memory/reviewer/MEMORY.md",
            "tasks/list/1.json", "uploads/session/attachment.txt", "paste-cache/paste.txt",
            "ide/1234.lock", "daemon/control.key", "plugins/x/y.json",
        ] {
            #expect(claude(path).safety == .protected, "\(path)")
        }
    }

    @Test func protectedAttachmentsStayProtectedInTheUI() {
        let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: URL(fileURLWithPath: "/nonexistent/.claude"))
        let classification = claude("uploads/session/attachment.txt")
        let artifact = Artifact(
            agent: .claudeCode, rootID: root.id, url: root.url.appending(path: "uploads/session/attachment.txt"),
            relativePath: "uploads/session/attachment.txt", classification: classification,
            activity: ClaudeCodeProvider().activityStatus(for: classification, context: ProviderContext(root: root)),
            sizeBytes: 1, modifiedAt: nil, fingerprint: nil)
        #expect(artifact.effectiveSafety == .protected)
    }

    @Test func documentedLeftoversAndCachesAreSafe() {
        for path in [
            "cache/changelog.md", "cache/model-catalog/published.json", "shell-snapshots/snap.sh", "debug/a.txt",
            "todos/old.json", "statsig/x", "logs/x.log", "image-cache/id/1.png",
        ] {
            #expect(claude(path).safety == .safe, "\(path)")
            #expect(claude(path).quietPeriod == TimeInterval(7 * 86_400))
        }
    }

    @Test func unrecognizedIsUnknown() {
        #expect(claude("projects/-Users-me-app/not-a-session.jsonl").safety == .unknown)
        #expect(claude("brand-new-dir/file").safety == .unknown)
        for path in ["plans/plan.md", "session-env/id/env", "telemetry/1p_failed_events.a.json"] {
            #expect(claude(path).safety == .unknown, "\(path)")
        }
        #expect(claude("paste-cache/paste.txt").category == .history)
    }
}

@Suite struct CodexRules {
    @Test func rolloutCarriesThreadID() {
        let rollout = codex("sessions/2026/10/07/rollout-2026-10-07T10-00-00-\(sessionID).jsonl")
        #expect(rollout.category == .session)
        #expect(rollout.groupKey == sessionID)
    }

    @Test func onlyReleasesOlderThanThePreviousOneAreSafe() {
        func release(_ version: String, current: String? = "0.160.1") -> SafetyLevel {
            codex("packages/app-server-daemon/releases/\(version)/bin/codex", currentRelease: current).safety
        }
        #expect(release("0.160.1") == .protected)
        #expect(release("0.160.0") == .protected)
        #expect(release("0.159.3") == .safe)
        #expect(release("0.158.0") == .safe)
        #expect(release("99.0.0") == .protected)
        #expect(release("nightly") == .protected)
        #expect(release("0.159.3", current: nil) == .protected)
        #expect(release("0.159.3", current: "nightly") == .protected)
        #expect(codex("packages/app-server-daemon/releases/0.159.3/bin/codex").quietPeriod == 0)

        #expect(
            CodexProvider.oldReleases(
                current: "0.162.1-aarch64-apple-darwin",
                all: ["0.160.0-aarch64-apple-darwin", "0.162.0-aarch64-apple-darwin", "0.162.1-aarch64-apple-darwin",
                      "0.9.0-aarch64-apple-darwin", "0.161.0-x", ".DS_Store"])
                == ["0.161.0-x", "0.160.0-aarch64-apple-darwin", "0.9.0-aarch64-apple-darwin"])
    }

    @Test func protectedData() {
        for path in [
            "auth.json", "config.toml", "state_5.sqlite", "logs_2.sqlite-wal", "session_index.jsonl",
            "thread-writer-locks/\(sessionID).lock", "hooks.json.backup",
            ".tmp/plugins/plugins/x/README.md", ".tmp/marketplaces/m/.git/HEAD", ".tmp/plugins.sync.lock",
            ".tmp/bundled-marketplaces/openai-bundled/plugin.json",
            "tmp/arg0/codex-arg0AbCdEf/.lock", "shell_snapshots/snap.sh",
        ] {
            #expect(codex(path).safety == .protected, "\(path)")
        }
        #expect(codex("auth.json").category == .credential)
    }

    @Test func unverifiedDataIsUnknown() {
        #expect(codex(".tmp/git-abc/objects/ab/cdef").safety == .unknown)
        #expect(codex(".tmp/git-abc/HEAD").safety == .safe)
        #expect(codex("cache/remote_plugin_catalog/x.json").safety == .safe)
        #expect(codex("models_cache.json").safety == .safe)
        #expect(codex("log/x.log").safety == .unknown)
        #expect(codex("sessions/2026/10/07/notes.txt").safety == .unknown)
        #expect(codex("tmp/other/file").safety == .unknown)
    }

    @Test func quietPeriodGatesSafeAndReviewItems() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "tana-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let context = ProviderContext(root: AuthorizedRoot(id: UUID(), agent: .codex, url: home))
        let provider = CodexProvider()

        func activity(_ path: String, ageDays: Double) throws -> AgentActivityStatus {
            let file = home.appending(path: path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-ageDays * 86_400)], ofItemAtPath: file.path)
            let classification = provider.classify(
                components: path.split(separator: "/").map(String.init), isSymbolicLink: false, context: context)
            return provider.activity(
                of: classification, fingerprint: try #require(ArtifactFingerprint.read(path: file.path)),
                context: context)
        }

        let rollout = "sessions/2026/10/07/rollout-2026-10-07T10-00-00-\(sessionID).jsonl"
        #expect(try activity(".tmp/git-a/HEAD", ageDays: 8) == .notApplicable)
        #expect(try activity(".tmp/git-b/HEAD", ageDays: 6) == .active)
        #expect(try activity(rollout, ageDays: 2) == .notApplicable)
        #expect(try activity(rollout, ageDays: 0.5) == .active)
        #expect(try activity("config.toml", ageDays: 0) == .notApplicable)
    }

    @Test func generatedImagesBelongToThread() {
        let image = codex("generated_images/\(sessionID)/ig_1.png")
        #expect(image.category == .sessionRelated)
        #expect(image.groupKey == sessionID)
        #expect(codex("generated_images/not-a-thread/ig_1.png").safety == .unknown)
    }

    @Test func relatedFilesAreOrphansOnlyWhenEveryTranscriptIsKnown() {
        let root = AuthorizedRoot(id: UUID(), agent: .codex, url: URL(fileURLWithPath: "/nonexistent/.codex"))
        func image(_ ids: Set<String>?) -> ArtifactClassification {
            CodexProvider().classify(
                components: ["generated_images", sessionID, "ig_1.png"], isSymbolicLink: false,
                context: ProviderContext(root: root, conversationIDs: ids))
        }
        #expect(image(nil).safety == .review)
        #expect(image([sessionID]).safety == .review)
        #expect(image([]).safety == .safe)
        #expect(image([]).ruleID == "codex.orphan-related.v1")
    }
}

@Test func symlinksAreProtected() {
    let root = AuthorizedRoot(id: UUID(), agent: .codex, url: URL(fileURLWithPath: "/nonexistent/.codex"))
    let link = CodexProvider().classify(
        components: ["tmp", "arg0", "x", "apply_patch"], isSymbolicLink: true, context: ProviderContext(root: root))
    #expect(link.category == .symbolicLink)
    #expect(link.safety == .protected)
}

private func cursor(_ path: String, root kind: String = "home", keptVersions: String? = nil) -> ArtifactClassification {
    let root = AuthorizedRoot(id: UUID(), agent: .cursor, url: URL(fileURLWithPath: "/nonexistent/Cursor"))
    var values = [CursorProvider.rootKindKey: kind]
    values[CursorProvider.keptVersionsKey] = keptVersions
    return CursorProvider().classify(
        components: path.split(separator: "/").map(String.init), isSymbolicLink: false,
        context: ProviderContext(root: root, values: values, conversationIDs: [sessionID]))
}

@Suite struct CursorRules {
    private static let cli = "User/globalStorage/anysphere.cursor-agent-worker/agent-cli/.local/share/cursor-agent/versions"

    @Test func transcriptIsAConversationAndItsFolderIsRelated() {
        let transcript = cursor("projects/-Users-me-app/agent-transcripts/\(sessionID)/\(sessionID).jsonl")
        #expect(transcript.isConversation)
        #expect(transcript.groupKey == sessionID)
        let related = cursor("projects/-Users-me-app/agent-transcripts/\(sessionID)/extra.txt")
        #expect(related.category == .sessionRelated)
        #expect(related.safety == .review)
        let orphan = "projects/p/agent-transcripts/22222222-2222-4222-8222-222222222222/extra.txt"
        #expect(cursor(orphan).safety == .safe)
        #expect(
            CursorProvider().cleanupDirectory(for: cursor(orphan), components: orphan.split(separator: "/").map(String.init))
                == ["projects", "p", "agent-transcripts", "22222222-2222-4222-8222-222222222222"])
    }

    @Test func nothingIsSafeOutsideOrphans() {
        for path in [
            "mcp.json", "cli-config.json", "ide_state.json", "statsig-cache.json", "extensions/x/package.json",
            "ai-tracking/ai-code-tracking.db", "projects/.agent-data-cleanup-2026-10-20", "projects/p/mcps/a/tool.json",
            "projects/p/agent-notes/n.md", "projects/p/canvases/a.tsx",
        ] {
            #expect(cursor(path).safety == .protected, "\(path)")
        }
        for path in ["projects/p/agent-tools/a.txt", "projects/p/terminals/1.txt", "unexpected/file"] {
            #expect(cursor(path).safety == .unknown, "\(path)")
        }
        for path in [
            "User/globalStorage/state.vscdb", "User/globalStorage/state.vscdb-wal", "User/workspaceStorage/a/state.vscdb",
            "User/settings.json", "Cookies", "AgentStores/cursor_agent_stores/x/files/y", "Backups/a/file",
            "User/History/a/entries.json", "User/workspaceStorage/a/workspace.json", "Local State", "code.lock",
        ] {
            #expect(cursor(path, root: "appSupport").safety == .protected, "\(path)")
        }
        for path in ["Cache/Cache_Data/f_0001", "logs/20261020/main.log"] {
            #expect(cursor(path, root: "appSupport").safety == .unknown, "\(path)")
        }
    }

    @Test func onlyAgentVersionsOlderThanThePreviousOneAreUnverified() {
        let kept = "2026.10.01-e373342\n2026.09.20-aaaaaaa"
        #expect(cursor("\(Self.cli)/2026.10.01-e373342/index.js", root: "appSupport", keptVersions: kept).safety == .protected)
        #expect(cursor("\(Self.cli)/2026.09.20-aaaaaaa/index.js", root: "appSupport", keptVersions: kept).safety == .protected)
        #expect(cursor("\(Self.cli)/2026.09.01-bbbbbbb/index.js", root: "appSupport", keptVersions: kept).safety == .unknown)
        // Without the link to the version in use, nothing is offered.
        #expect(cursor("\(Self.cli)/2026.09.01-bbbbbbb/index.js", root: "appSupport").safety == .protected)
    }

    @Test func titleAndTranscriptUseTheUserQuery() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tana-cursor-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "\(sessionID).jsonl")
        let lines: [[String: Any]] = [
            ["role": "user", "message": ["content": [["type": "text", "text": "<timestamp>Monday</timestamp>\n<user_query>\nfix the build\n</user_query>"]]]],
            ["role": "assistant", "message": ["content": [["type": "text", "text": "Looking."], ["type": "tool_use", "name": "Read", "input": [:]]]]],
            ["type": "turn_ended", "status": "success"],
        ]
        try Data(lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
            .joined(separator: "\n").appending("\n").utf8).write(to: file)

        let info = try #require(
            CursorProvider().sessionInfo(components: ["projects", "p", "agent-transcripts", sessionID, "\(sessionID).jsonl"], url: file))
        #expect(info.title == "fix the build")
        #expect(info.projectID == "p")
        let page = TranscriptReader.page(of: file, after: nil, provider: CursorProvider())
        #expect(page.messages.map(\.text) == ["fix the build", "Looking."])
        #expect(page.messages.last?.tools == ["Read"])
    }
}
