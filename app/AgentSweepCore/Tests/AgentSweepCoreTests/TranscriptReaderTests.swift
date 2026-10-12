import Foundation
import Testing

@testable import AgentSweepCore

/// Independently generated transcripts; no imported source code, real sessions or third-party fixtures.
private final class TranscriptFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "agent-sweep-transcript-\(UUID())")
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ lines: [String], name: String = "transcript.jsonl", trailingNewline: Bool = true) throws -> URL {
        let url = root.appending(path: name)
        try Data((lines.joined(separator: "\n") + (trailingNewline ? "\n" : "")).utf8).write(to: url)
        return url
    }

    static func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
    static func claudeUser(_ text: String, extra: [String: Any] = [:]) throws -> String {
        let record: [String: Any] = [
            "type": "user", "timestamp": "2026-10-03T09:42:00.000Z", "message": ["role": "user", "content": text],
        ]
        return try json(record.merging(extra) { $1 })
    }
    static func claudeAssistant(_ blocks: [[String: Any]]) throws -> String {
        try json(["type": "assistant", "message": ["role": "assistant", "content": blocks] as [String: Any]])
    }
    static func text(_ value: String) -> [String: Any] { ["type": "text", "text": value] }
    static func tool(_ name: String) -> [String: Any] { ["type": "tool_use", "name": name, "input": ["path": "x"]] }

    static let claude = ClaudeCodeProvider()
    static let codex = CodexProvider()
}

/// Reads every page, as the view does when the user keeps loading.
private func readAll(
    _ url: URL, provider: any AgentProvider, maxPageBytes: Int = TranscriptReader.maxPageBytes, maxMessages: Int = 3
)
    -> (messages: [TranscriptMessage], pages: Int, skipped: Int)
{
    var cursor: TranscriptCursor?
    var messages: [TranscriptMessage] = []
    var pages = 0
    var skipped = 0
    repeat {
        let page = TranscriptReader.page(of: url, after: cursor, provider: provider, maxPageBytes: maxPageBytes, maxMessages: maxMessages)
        #expect(page.status == .ok)
        if let next = page.next, let cursor { #expect(next.offset > cursor.offset || next.insideOversizedRecord) }
        messages += page.messages
        skipped += page.skippedRecords
        cursor = page.next
        pages += 1
    } while cursor != nil && pages < 1_000
    return (messages, pages, skipped)
}

@Suite struct TranscriptReaderTests {
    @Test func pagesReachEveryMessageInOrder() throws {
        let fixture = try TranscriptFixture()
        let lines = try (1...10).map { try TranscriptFixture.claudeUser("message \($0)") }
        let file = try fixture.write(lines)
        let result = readAll(file, provider: TranscriptFixture.claude, maxMessages: 3)
        #expect(result.messages.map(\.text) == (1...10).map { "message \($0)" })
        #expect(result.pages == 4)
        #expect(Set(result.messages.map(\.id)).count == 10)
        #expect(result.messages.first?.timestamp != nil)
    }

    @Test func toolCallsJoinTheAgentMessageBeforeThem() throws {
        let fixture = try TranscriptFixture()
        let file = try fixture.write([
            try TranscriptFixture.claudeUser("fix the scan"),
            try TranscriptFixture.claudeAssistant([TranscriptFixture.text("Reading it."), TranscriptFixture.tool("Read")]),
            try TranscriptFixture.json(["type": "user", "message": ["content": [["type": "tool_result", "content": "secret body"]]] as [String: Any]]),
            try TranscriptFixture.claudeAssistant([TranscriptFixture.tool("Edit")]),
            try TranscriptFixture.claudeAssistant([TranscriptFixture.text("Done.")]),
        ])
        let page = TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.claude)
        #expect(page.messages.map(\.role) == [.user, .agent, .agent])
        #expect(page.messages[1].text == "Reading it.")
        #expect(page.messages[1].tools == ["Read", "Edit"])
        #expect(page.messages[2].text == "Done.")
        #expect(!page.messages.contains { $0.text.contains("secret body") })
        #expect(page.next == nil)
    }

    @Test func sidechainMetaAndInjectedBlocksAreLeftOut() throws {
        let fixture = try TranscriptFixture()
        let file = try fixture.write([
            try TranscriptFixture.claudeUser("subagent prompt", extra: ["isSidechain": true]),
            try TranscriptFixture.claudeUser("caveat", extra: ["isMeta": true]),
            try TranscriptFixture.claudeUser("<system-reminder>internal</system-reminder>\nkeep this\nand this"),
            try TranscriptFixture.claudeUser("<command-name>/review</command-name><command-args>main</command-args>"),
            try TranscriptFixture.json(["type": "summary", "summary": "x"]),
        ])
        let page = TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.claude)
        #expect(page.messages.map(\.text) == ["keep this\nand this", "/review main"])
    }

    @Test func codexUsesResponseItemsOnceAndSkipsInjectedContext() throws {
        let fixture = try TranscriptFixture()
        let json = TranscriptFixture.json
        let file = try fixture.write([
            try json(["type": "session_meta", "payload": ["cwd": "/synthetic"]]),
            try json(["type": "response_item", "payload": ["type": "message", "role": "user",
                "content": [["type": "input_text", "text": "# AGENTS.md instructions for /synthetic\n..."],
                            ["type": "input_text", "text": "<environment_context>x</environment_context>"]]] as [String: Any]]),
            try json(["type": "event_msg", "payload": ["type": "user_message", "message": "run the tests"]]),
            try json(["type": "response_item", "payload": ["type": "message", "role": "user",
                "content": [["type": "input_text", "text": "run the tests"]]] as [String: Any]]),
            try json(["type": "response_item", "payload": ["type": "message", "role": "assistant",
                "content": [["type": "output_text", "text": "Running."]]] as [String: Any]]),
            try json(["type": "response_item", "payload": ["type": "function_call", "name": "shell", "arguments": "{}"]]),
            try json(["type": "response_item", "payload": ["type": "message", "role": "developer",
                "content": [["type": "input_text", "text": "policy"]]] as [String: Any]]),
        ])
        let page = TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.codex)
        #expect(page.messages.map(\.text) == ["run the tests", "Running."])
        #expect(page.messages.last?.tools == ["shell"])
    }

    @Test func oversizedRecordsAreSkippedAndPagingStillAdvances() throws {
        let fixture = try TranscriptFixture()
        let huge = try TranscriptFixture.claudeUser(String(repeating: "x", count: TranscriptReader.maxRecordBytes * 5))
        let file = try fixture.write([try TranscriptFixture.claudeUser("before"), huge, try TranscriptFixture.claudeUser("after")])
        let result = readAll(file, provider: TranscriptFixture.claude, maxPageBytes: 1)
        #expect(result.messages.map(\.text) == ["before", "after"])
        #expect(result.skipped == 1)
        #expect(result.pages > 2)
    }

    @Test func aPageBudgetEndingMidRecordRereadsItFromTheStart() throws {
        let fixture = try TranscriptFixture()
        let lines = try (1...400).map { try TranscriptFixture.claudeUser("\($0) " + String(repeating: "x", count: 900)) }
        let file = try fixture.write(lines)
        let result = readAll(file, provider: TranscriptFixture.claude, maxPageBytes: 1, maxMessages: 1_000)
        #expect(result.pages >= 2)
        #expect(result.messages.count == 400)
        #expect(result.messages.map { message in message.text.prefix { $0 != " " } } == (1...400).map { Substring("\($0)") })
        #expect(result.skipped == 0)
    }

    @Test func longMessagesAreBoundedForDisplay() throws {
        let fixture = try TranscriptFixture()
        let file = try fixture.write([try TranscriptFixture.claudeUser(String(repeating: "あ", count: TranscriptReader.maxMessageCharacters + 50))])
        let message = try #require(TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.claude).messages.first)
        #expect(message.isTruncated)
        #expect(message.text.count == TranscriptReader.maxMessageCharacters + 1)
    }

    @Test func anIncompleteFinalRecordIsNotCalledCorrupt() throws {
        let fixture = try TranscriptFixture()
        let file = try fixture.write([try TranscriptFixture.claudeUser("whole"), "{\"type\":\"user\",\"mess"], trailingNewline: false)
        let page = TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.claude)
        #expect(page.messages.map(\.text) == ["whole"])
        #expect(page.skippedRecords == 0)
        #expect(page.endsMidRecord)
        #expect(page.next == nil)
    }

    @Test func aReplacedOrTruncatedFileIsReportedAsChanged() throws {
        let fixture = try TranscriptFixture()
        let lines = try (1...5).map { try TranscriptFixture.claudeUser("m\($0)") }
        let file = try fixture.write(lines)
        let first = TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.claude, maxMessages: 2)
        let cursor = try #require(first.next)

        try FileManager.default.removeItem(at: file)
        _ = try fixture.write(lines)
        #expect(TranscriptReader.page(of: file, after: cursor, provider: TranscriptFixture.claude).status == .changed)

        let fresh = TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.claude, maxMessages: 2)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 0)
        try handle.close()
        #expect(TranscriptReader.page(of: file, after: fresh.next, provider: TranscriptFixture.claude).status == .changed)
    }

    @Test func appendedRecordsAreReadOnTheNextPage() throws {
        let fixture = try TranscriptFixture()
        let file = try fixture.write([try TranscriptFixture.claudeUser("one"), try TranscriptFixture.claudeUser("two")])
        let first = TranscriptReader.page(of: file, after: nil, provider: TranscriptFixture.claude, maxMessages: 1)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((try TranscriptFixture.claudeUser("three") + "\n").utf8))
        try handle.close()
        let second = TranscriptReader.page(of: file, after: first.next, provider: TranscriptFixture.claude)
        #expect(second.messages.map(\.text) == ["two", "three"])
    }

    @Test func symlinksAndMissingFilesAreUnreadable() throws {
        let fixture = try TranscriptFixture()
        let target = try fixture.write([try TranscriptFixture.claudeUser("hidden")])
        let link = fixture.root.appending(path: "link.jsonl")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(TranscriptReader.page(of: link, after: nil, provider: TranscriptFixture.claude).status == .unreadable)
        #expect(TranscriptReader.page(of: fixture.root, after: nil, provider: TranscriptFixture.claude).status == .unreadable)
        let missing = fixture.root.appending(path: "missing.jsonl")
        #expect(TranscriptReader.page(of: missing, after: nil, provider: TranscriptFixture.claude).status == .unreadable)
    }
}
