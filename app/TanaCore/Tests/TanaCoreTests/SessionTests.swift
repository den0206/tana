import Foundation
import Testing

@testable import TanaCore

private let sessionID = "11111111-1111-4111-8111-111111111111"
private let orphanID = "22222222-2222-4222-8222-222222222222"

/// Synthetic agent folder holding JSONL transcripts built from dictionaries.
private final class TranscriptTree {
    let url = FileManager.default.temporaryDirectory.appending(path: "tana-session-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ path: String, lines: [String] = ["x"], ageDays: Double = 2) throws -> URL {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-ageDays * 86_400)], ofItemAtPath: file.path)
        return file
    }

    static func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
}

@Suite struct SessionInfoTests {
    @Test func titleIsOneShortLine() {
        #expect(SessionInfo.title(from: "  Fix the\n\n login   bug ") == "Fix the login bug")
        #expect(SessionInfo.title(from: " \n ") == nil)
        #expect(
            SessionInfo.title(
                from: "<command-message>review</command-message><command-name>/review</command-name><command-args>PR 12</command-args>")
                == "/review PR 12")
        #expect(SessionInfo.title(from: "<pasted_content id=\"1\">notes</pasted_content> summarize") == "notes summarize")
        let long = SessionInfo.title(from: String(repeating: "あ", count: 500))
        #expect(long?.count == SessionInfo.maxTitleLength + 1)
        #expect(long?.hasSuffix("…") == true)
    }

    @Test func headReaderSkipsOversizedAndBrokenLinesAndStopsAtItsLimit() throws {
        let tree = TranscriptTree()
        let huge = try TranscriptTree.json(["n": 0, "pad": String(repeating: "x", count: SessionHead.maxRecordBytes * 3)])
        var lines = [huge, "not json", try TranscriptTree.json(["n": 1])]
        lines += try (0..<40).map { _ in
            try TranscriptTree.json(["pad": String(repeating: "y", count: SessionHead.maxRecordBytes / 2)])
        }
        lines.append(try TranscriptTree.json(["n": 2]))
        let file = try tree.write("big.jsonl", lines: lines)

        var seen: [Int] = []
        SessionHead.scan(file) { record in
            if let n = record["n"] as? Int { seen.append(n) }
            return true
        }
        #expect(seen == [1])

        var visits = 0
        SessionHead.scan(file) { _ in
            visits += 1
            return false
        }
        #expect(visits == 1)
    }

    @Test func claudeTranscriptGivesProjectAndFirstRealUserMessage() throws {
        let tree = TranscriptTree()
        let file = try tree.write(
            "projects/-Users-me-app/\(sessionID).jsonl",
            lines: [
                try TranscriptTree.json(["type": "mode", "mode": "default"]),
                try TranscriptTree.json(["type": "user", "isMeta": true, "cwd": "/Users/me/app", "message": ["content": "meta"]]),
                try TranscriptTree.json(["type": "user", "isSidechain": true, "message": ["content": "subagent"]]),
                try TranscriptTree.json(["type": "user", "message": ["content": [["type": "text", "text": "Add a test"]]]]),
                try TranscriptTree.json(["type": "user", "message": ["content": "second"]]),
            ])
        let info = ClaudeCodeProvider().sessionInfo(
            components: ["projects", "-Users-me-app", "\(sessionID).jsonl"], url: file)
        #expect(info == SessionInfo(projectID: "-Users-me-app", projectPath: "/Users/me/app", title: "Add a test", isSubagent: false))
    }

    @Test func codexRolloutSkipsInjectedContext() throws {
        let tree = TranscriptTree()
        func item(_ role: String, _ text: String) throws -> String {
            try TranscriptTree.json(
                ["type": "response_item", "payload": ["type": "message", "role": role, "content": [["type": "input_text", "text": text]]]])
        }
        let file = try tree.write(
            "rollout.jsonl",
            lines: [
                try TranscriptTree.json(
                    ["type": "session_meta", "payload": ["cwd": "/Users/me/api", "parent_thread_id": orphanID]]),
                try item("developer", "instructions"),
                try item("user", "<environment_context>cwd</environment_context>"),
                try item("user", "Explain the cache"),
            ])
        #expect(
            CodexProvider().sessionInfo(components: [], url: file)
                == SessionInfo(projectID: "/Users/me/api", projectPath: "/Users/me/api", title: "Explain the cache", isSubagent: true))

        let empty = try tree.write(
            "empty.jsonl", lines: [try TranscriptTree.json(["type": "session_meta", "payload": ["cwd": "/Users/me/api"]])])
        #expect(CodexProvider().sessionInfo(components: [], url: empty)?.title == nil)
    }

    @Test func scanGroupsFilesBySessionAndLearnsTheProjectPath() async throws {
        let tree = TranscriptTree()
        let project = "projects/-Users-me-app"
        try tree.write(
            "\(project)/\(sessionID).jsonl",
            lines: [try TranscriptTree.json(["type": "user", "cwd": "/Users/me/app", "message": ["content": "Hello"]])])
        try tree.write("\(project)/\(sessionID)/tool-results/a.txt")
        try tree.write("file-history/\(sessionID)/checkpoint", ageDays: 0)
        try tree.write("file-history/\(orphanID)/checkpoint", ageDays: 9)
        try tree.write("\(project)/memory/MEMORY.md")
        try tree.write("history.jsonl")

        let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: tree.url)
        var store = ScanResultStore()
        let scan = ScanSession(roots: [root], providers: AgentProviders.all)
        while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }

        let sessions = Dictionary(uniqueKeysWithValues: store.sessions(agent: .claudeCode).map { ($0.sessionID, $0) })
        #expect(sessions.count == 2)
        let session = try #require(sessions[sessionID])
        #expect(session.fileCount == 3)
        #expect(session.transcript?.session?.title == "Hello")
        // One related file changed today, so the whole conversation counts as in use.
        #expect(session.safety == .inUse)
        #expect(sessions[orphanID]?.transcript == nil)
        #expect(sessions[orphanID]?.safety == .safe)
        #expect(store.projectPath(agent: .claudeCode, projectID: "-Users-me-app") == "/Users/me/app")
        #expect(store.sessions(agent: .codex).isEmpty)

        // File by file, two of the conversation's files are Review; as a whole it is In Use.
        #expect(store.total(agent: .claudeCode, safety: .review).count == 2)
        #expect(store.groupedTotal(agent: .claudeCode, safeties: [.review]).count == 0)
        #expect(store.groupedTotal(agent: .claudeCode, safeties: [.inUse]).count == 3)
        #expect(store.groupedTotal(agent: .claudeCode, safeties: [.safe]).count == 1)
        #expect(store.groupedTotal(agent: .claudeCode, safeties: [.protected]).count == 2)
        #expect(store.groupedTotal(agent: .claudeCode, safeties: [.inUse], category: .sessionRelated).count == 0)
        #expect(store.groupedTotal(agent: .claudeCode, safeties: [.protected], category: .memory).count == 1)
        #expect(
            store.groupedTotal(safeties: Set(SafetyLevel.allCases)).bytes == store.total(agent: .claudeCode).bytes)

        store.removeAll(agents: [.claudeCode])
        #expect(store.sessions(agent: .claudeCode).isEmpty)
        #expect(store.projectPath(agent: .claudeCode, projectID: "-Users-me-app") == nil)
    }
}

@Suite struct SessionLimitTests {
    private func transcript(_ agent: AgentID, _ id: String) -> Artifact {
        Artifact(
            agent: agent, rootID: UUID(), url: URL(fileURLWithPath: "/synthetic/\(id).jsonl"), relativePath: "projects/p/\(id).jsonl",
            classification: .init(category: .session, safety: .review, ruleID: "claude.session.v1", groupKey: id, reason: "Synthetic"),
            activity: .notApplicable, sizeBytes: 1, modifiedAt: nil, fingerprint: nil)
    }

    @Test func eachAgentHasItsOwnConversationLimit() {
        var results = ScanResultStore()
        results.add((0...ResourceLimits.maxSessions).map { _ in transcript(.claudeCode, UUID().uuidString.lowercased()) })
        results.add([transcript(.codex, UUID().uuidString.lowercased())])
        #expect(results.sessions(agent: .claudeCode).count == ResourceLimits.maxSessions)
        #expect(results.omittedSessionCount(agent: .claudeCode) == 1)
        #expect(results.sessions(agent: .codex).count == 1)

        // Rescanning another agent keeps this agent's notice.
        results.removeAll(agents: [.codex])
        #expect(results.omittedSessionCount(agent: .claudeCode) == 1)
        #expect(results.omittedSessionCount == 1)
    }
}

@Suite struct SessionSearchTests {
    @Test func conversationSearchMatchesEveryWordInTitleOrProject() {
        var results = ScanResultStore()
        results.add([Artifact(
            agent: .claudeCode, rootID: UUID(), url: URL(fileURLWithPath: "/synthetic/projects/p/\(sessionID).jsonl"),
            relativePath: "projects/p/\(sessionID).jsonl",
            classification: .init(category: .session, safety: .review, ruleID: "claude.session.v1", groupKey: sessionID, reason: "Synthetic"),
            activity: .notApplicable, sizeBytes: 1, modifiedAt: Date(timeIntervalSince1970: 1_800_000_000), fingerprint: nil,
            session: SessionInfo(projectID: "p", projectPath: "/Users/me/tana", title: "Fix the HeatMap bar", isSubagent: false))])
        let session = results.sessions(agent: .claudeCode)[0]
        #expect(session.matches(""))
        #expect(session.matches("  "))
        #expect(session.matches("heatmap"))
        #expect(session.matches("tana fix"))
        #expect(!session.matches("heatmap codex"))
    }
}
