import Foundation
import Testing

@testable import AgentSweepCore

private let sessionID = "0b0f6c7e-6f7c-4c55-9a43-2b0c1f9e8a11"

private func claude(_ path: String) -> ArtifactClassification {
    let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: URL(fileURLWithPath: "/nonexistent/.claude"))
    return ClaudeCodeProvider().classify(
        components: path.split(separator: "/").map(String.init), isSymbolicLink: false,
        context: ProviderContext(root: root))
}

private func codex(_ path: String, currentRelease: String? = "0.160.1") -> ArtifactClassification {
    let root = AuthorizedRoot(id: UUID(), agent: .codex, url: URL(fileURLWithPath: "/nonexistent/.codex"))
    let values = currentRelease.map { [CodexProvider.currentReleaseKey: $0] } ?? [:]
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

    @Test func unrecognizedIsUnknown() {
        #expect(claude("projects/-Users-me-app/not-a-session.jsonl").safety == .unknown)
        #expect(claude("brand-new-dir/file").safety == .unknown)
        #expect(claude("cache/changelog.md").safety == .unknown)
        for path in ["plans/plan.md", "session-env/id/env", "shell-snapshots/snap.sh", "todos/old.json"] {
            #expect(claude(path).safety == .unknown)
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

    @Test func unreferencedReleasesAreUnverified() {
        #expect(codex("packages/app-server-daemon/releases/0.160.1/bin/codex").safety == .protected)
        #expect(codex("packages/app-server-daemon/releases/0.159.3/bin/codex").safety == .unknown)
        #expect(
            codex("packages/app-server-daemon/releases/0.159.3/bin/codex", currentRelease: nil).safety == .protected)
    }

    @Test func protectedData() {
        for path in [
            "auth.json", "config.toml", "state_5.sqlite", "logs_2.sqlite-wal", "session_index.jsonl",
            "thread-writer-locks/\(sessionID).lock", "hooks.json.backup",
            ".tmp/plugins/plugins/x/README.md", ".tmp/marketplaces/m/.git/HEAD", ".tmp/plugins.sync.lock",
            "tmp/arg0/codex-arg0AbCdEf/.lock", "shell_snapshots/snap.sh",
        ] {
            #expect(codex(path).safety == .protected, "\(path)")
        }
        #expect(codex("auth.json").category == .credential)
    }

    @Test func unverifiedDataIsUnknown() {
        #expect(codex(".tmp/git-abc/objects/ab/cdef").safety == .unknown)
        #expect(codex(".tmp/git-abc/HEAD").safety == .unknown)
        #expect(codex("packages/app-server-daemon/releases/99.0.0/bin/codex").safety == .unknown)
        #expect(codex("cache/x.json").safety == .unknown)
        #expect(codex("sessions/2026/10/07/notes.txt").safety == .unknown)
        #expect(codex("tmp/other/file").safety == .unknown)
    }

    @Test func gitStagingAgeDoesNotProveEligibility() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "agentsweep-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let root = AuthorizedRoot(id: UUID(), agent: .codex, url: home)
        let context = ProviderContext(root: root)
        let provider = CodexProvider()

        func activity(_ name: String, age: TimeInterval) throws -> AgentActivityStatus {
            let head = home.appending(path: ".tmp/\(name)/HEAD")
            try FileManager.default.createDirectory(
                at: head.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("ref: refs/heads/main\n".utf8).write(to: head)
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: head.path)
            let classification = provider.classify(
                components: [".tmp", name, "HEAD"], isSymbolicLink: false, context: context)
            #expect(classification.safety == .unknown)
            return provider.activityStatus(for: classification, context: context)
        }

        #expect(try activity("git-old", age: 2 * 3600) == .notApplicable)
        #expect(try activity("git-new", age: 60) == .notApplicable)
    }

    @Test func generatedImagesBelongToThread() {
        let image = codex("generated_images/\(sessionID)/ig_1.png")
        #expect(image.category == .sessionRelated)
        #expect(image.groupKey == sessionID)
        #expect(codex("generated_images/not-a-thread/ig_1.png").safety == .unknown)
    }

    @Test func sessionRelatedNeedsActivityCheck() {
        let root = AuthorizedRoot(id: UUID(), agent: .codex, url: URL(fileURLWithPath: "/nonexistent/.codex"))
        let activity = CodexProvider().activityStatus(
            for: codex("generated_images/\(sessionID)/ig_1.png"), context: ProviderContext(root: root))
        #expect(activity == .unverified)
    }
}

@Test func symlinksAreProtected() {
    let root = AuthorizedRoot(id: UUID(), agent: .codex, url: URL(fileURLWithPath: "/nonexistent/.codex"))
    let link = CodexProvider().classify(
        components: ["tmp", "arg0", "x", "apply_patch"], isSymbolicLink: true, context: ProviderContext(root: root))
    #expect(link.category == .symbolicLink)
    #expect(link.safety == .protected)
}
