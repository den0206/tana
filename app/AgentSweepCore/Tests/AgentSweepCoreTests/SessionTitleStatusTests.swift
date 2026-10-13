import Darwin
import Foundation
import Testing

@testable import AgentSweepCore

/// Independently generated transcripts; no imported source code or third-party fixtures.
private final class TitleFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "agent-sweep-title-\(UUID())")
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ bytes: Data, name: String = "transcript.jsonl") throws -> URL {
        let url = root.appending(path: name)
        try bytes.write(to: url)
        return url
    }
    func write(_ text: String, name: String = "transcript.jsonl") throws -> URL {
        try write(Data(text.utf8), name: name)
    }
    static func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
    static func user(_ text: String, agent: AgentID) throws -> String {
        if agent == .claudeCode {
            return try json(["type": "user", "cwd": "/synthetic/project", "message": ["content": text]])
        }
        return try json(["type": "event_msg", "payload": ["type": "user_message", "message": text]])
    }
    static func info(_ file: URL, agent: AgentID) -> SessionInfo? {
        AgentProviders.all[agent]?.sessionInfo(components: ["projects", "synthetic", "session.jsonl"], url: file)
    }
}

@Suite struct SessionTitleStatusTests {
    @Test(arguments: ["\n", "\r\n"])
    func lineEndingsAndFinalRecordWithoutNewline(ending: String) throws {
        let fixture = try TitleFixture()
        let first = try TitleFixture.json(["n": 1])
        let second = try TitleFixture.json(["n": 2])
        let file = try fixture.write(first + ending + second)
        var values: [Int] = []
        let report = SessionHead.scan(file) { if let n = $0["n"] as? Int { values.append(n) }; return true }
        #expect(values == [1, 2])
        #expect(report.end == .endOfFile)
        #expect(report.invalidRecords == 0)
        #expect(report.recordsRead == 2)
    }

    @Test func mixedEndingsBlankLinesAndUnicodeAreAccepted() throws {
        let fixture = try TitleFixture()
        let title = "修正 👩🏽‍💻 café e\u{301}"
        let user = try TitleFixture.user(title, agent: .claudeCode)
        let file = try fixture.write(" \t\r\n\n" + user + "\r\n\t\n")
        let info = try #require(TitleFixture.info(file, agent: .claudeCode))
        #expect(info.title == title)
        #expect(info.titleStatus == .available)
        #expect(info.titleNotice == nil)
    }

    @Test func malformedRecordsDoNotHideRecoveredTitleOrPretendThereAreNoMessages() throws {
        let fixture = try TitleFixture()
        let user = try TitleFixture.user("Recovered title", agent: .claudeCode)
        let file = try fixture.write("broken json\n" + user + "\n")
        let info = try #require(TitleFixture.info(file, agent: .claudeCode))
        #expect(info.title == "Recovered title")
        #expect(info.titleStatus == .invalidData)
        #expect(info.titleNotice != nil)
        #expect(info.displayTitle == "Recovered title")
        let broken = try fixture.write("{unfinished", name: "broken.jsonl")
        #expect(TitleFixture.info(broken, agent: .claudeCode)?.titleStatus == .invalidData)
    }

    @Test func invalidUTF8IsReportedAndLaterRecordsCanStillBeRead() throws {
        let fixture = try TitleFixture()
        var bytes = Data([0xFF, 0xFE, 0x0A])
        bytes.append(Data(try TitleFixture.user("Visible title", agent: .claudeCode).utf8))
        let file = try fixture.write(bytes)
        let info = try #require(TitleFixture.info(file, agent: .claudeCode))
        #expect(info.title == "Visible title")
        #expect(info.titleStatus == .invalidData)
    }

    @Test func singleRecordLimitIsEnforcedEvenWhenNewlineArrivesInTheNextChunk() throws {
        let fixture = try TitleFixture()
        let huge = try TitleFixture.user(String(repeating: "x", count: SessionHead.maxRecordBytes + 20), agent: .claudeCode)
        let next = try TitleFixture.user("Later title", agent: .claudeCode)
        let file = try fixture.write(huge + "\n" + next + "\n")
        var visits = 0
        let report = SessionHead.scan(file) { _ in visits += 1; return true }
        #expect(visits == 1)
        #expect(report.oversizedRecords == 1)
        #expect(report.end == .endOfFile)
        let info = try #require(TitleFixture.info(file, agent: .claudeCode))
        #expect(info.title == "Later title")
        #expect(info.titleStatus == .readLimitReached)
    }

    @Test func oversizedFinalRecordIsNotClassifiedAsAnEmptyConversation() throws {
        let fixture = try TitleFixture()
        let file = try fixture.write(String(repeating: "x", count: SessionHead.maxRecordBytes + 1))
        let report = SessionHead.scan(file) { _ in Issue.record("Oversized record must not be parsed"); return true }
        #expect(report.oversizedRecords == 1)
        #expect(report.end == .endOfFile)
        #expect(TitleFixture.info(file, agent: .claudeCode)?.titleStatus == .readLimitReached)
    }

    @Test func exactRecordLimitCanBeParsed() throws {
        let fixture = try TitleFixture()
        let overhead = Data("{\"padding\":\"\"}".utf8).count
        let json = "{\"padding\":\"" + String(repeating: "x", count: SessionHead.maxRecordBytes - overhead) + "\"}"
        let file = try fixture.write(json + "\n")
        var visits = 0
        let report = SessionHead.scan(file) { _ in visits += 1; return true }
        #expect(visits == 1)
        #expect(report.oversizedRecords == 0)
    }

    @Test func byteLimitDoesNotReadOrParseTheSuffix() throws {
        let fixture = try TitleFixture()
        let metadata = try TitleFixture.json(["type": "mode", "mode": "default"]) + "\n"
        var bytes = Data(metadata.utf8)
        bytes.append(Data(repeating: 0x0A, count: SessionHead.maxBytes - bytes.count - 8))
        bytes.append(Data("{\"type\":\"user\",\"message\":{\"content\":\"Beyond limit\"}}\n".utf8))
        let file = try fixture.write(bytes)
        let report = SessionHead.scan(file) { _ in true }
        #expect(report.bytesRead == SessionHead.maxBytes)
        #expect(report.end == .byteLimit)
        #expect(report.invalidRecords == 0)
        let info = try #require(TitleFixture.info(file, agent: .claudeCode))
        #expect(info.title == nil)
        #expect(info.titleStatus == .readLimitReached)
    }

    @Test func exactByteLimitAtEOFStillParsesCompleteFinalRecord() throws {
        let fixture = try TitleFixture()
        let final = try TitleFixture.json(["n": 42])
        var bytes = Data(repeating: 0x0A, count: SessionHead.maxBytes - Data(final.utf8).count)
        bytes.append(Data(final.utf8))
        let file = try fixture.write(bytes)
        var values: [Int] = []
        let report = SessionHead.scan(file) { if let n = $0["n"] as? Int { values.append(n) }; return true }
        #expect(values == [42])
        #expect(report.bytesRead == SessionHead.maxBytes)
        #expect(report.end == .endOfFile)
    }

    @Test func unicodeSplitAcrossReadChunksSurvives() throws {
        let fixture = try TitleFixture()
        let prefix = "{\"n\":\""
        // The first byte of a four-byte scalar lands at the last byte of a 256KiB read.
        var bytes = Data(repeating: 0x0A, count: SessionHead.maxRecordBytes - Data(prefix.utf8).count - 1)
        bytes.append(Data((prefix + "🧪\"}\n").utf8))
        let file = try fixture.write(bytes)
        var value: String?
        let report = SessionHead.scan(file) { value = $0["n"] as? String; return true }
        #expect(value == "🧪")
        #expect(report.invalidRecords == 0)
    }

    @Test func visitorStopDoesNotParseLaterBrokenRecords() throws {
        let fixture = try TitleFixture()
        let file = try fixture.write("{\"n\":1}\ninvalid after visitor\n")
        let report = SessionHead.scan(file) { _ in false }
        #expect(report.end == .visitorStopped)
        #expect(report.recordsRead == 1)
        #expect(report.invalidRecords == 0)
    }

    @Test(arguments: [AgentID.claudeCode, .codex])
    func emptyOrMetadataOnlyTranscriptHasNoUserText(agent: AgentID) throws {
        let fixture = try TitleFixture()
        let empty = try fixture.write(" \t\r\n\n")
        #expect(TitleFixture.info(empty, agent: agent)?.titleStatus == .noUserText)
        let record: [String: Any] = agent == .claudeCode
            ? ["type": "mode", "mode": "default"]
            : ["type": "session_meta", "payload": ["cwd": "/synthetic/project"]]
        let metadata = try fixture.write(TitleFixture.json(record), name: "metadata.jsonl")
        let info = try #require(TitleFixture.info(metadata, agent: agent))
        #expect(info.titleStatus == .noUserText)
        #expect(info.titleNotice == nil)
    }

    @Test(arguments: [AgentID.claudeCode, .codex])
    func unrecognizedRecordIsNotAnEmptyConversation(agent: AgentID) throws {
        let fixture = try TitleFixture()
        let file = try fixture.write("{\"type\":\"future_format\",\"content\":\"Not yet supported\"}\n")
        let info = try #require(TitleFixture.info(file, agent: agent))
        #expect(info.title == nil)
        #expect(info.titleStatus == .unsupportedFormat)
        #expect(info.titleNotice != nil)
    }

    @Test(arguments: [AgentID.claudeCode, .codex])
    func malformedUserContentIsNotAnEmptyConversation(agent: AgentID) throws {
        let fixture = try TitleFixture()
        let record: [String: Any] = agent == .claudeCode
            ? ["type": "user", "message": ["content": ["unknown": "shape"]]]
            : ["type": "response_item", "payload": ["type": "message", "role": "user", "content": ["unknown": "shape"]]]
        let file = try fixture.write(TitleFixture.json(record))
        #expect(TitleFixture.info(file, agent: agent)?.titleStatus == .unsupportedFormat)
    }

    @Test func imageOnlyMessageIsDescribedAsNoUserTextRatherThanNoMessages() throws {
        let fixture = try TitleFixture()
        let file = try fixture.write(TitleFixture.json(["type": "user", "message": ["content": [["type": "image", "source": ["type": "base64"]]]]]))
        let info = try #require(TitleFixture.info(file, agent: .claudeCode))
        #expect(info.titleStatus == .noUserText)
        #expect(info.displayTitle == "Conversation without user text")
    }

    @Test func codexKeepsFirstTitleWhenMetadataIsAbsent() throws {
        let fixture = try TitleFixture()
        let first = try TitleFixture.user("First title", agent: .codex)
        let second = try TitleFixture.user("Second title", agent: .codex)
        let file = try fixture.write(first + "\n" + second + "\n")
        let info = try #require(TitleFixture.info(file, agent: .codex))
        #expect(info.title == "First title")
        #expect(info.titleStatus == .available)
    }

    @Test func unavailableFilesAndSymlinksAreNeverDescribedAsEmpty() throws {
        let fixture = try TitleFixture()
        let real = try fixture.write(TitleFixture.user("Do not follow", agent: .claudeCode))
        let link = fixture.root.appending(path: "link.jsonl")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let absent = fixture.root.appending(path: "missing.jsonl")
        for url in [link, absent, fixture.root] {
            let report = SessionHead.scan(url) { _ in Issue.record("Unavailable target must not be visited"); return true }
            #expect(report.end == .unreadable)
            #expect(report.bytesRead == 0)
            #expect(TitleFixture.info(url, agent: .claudeCode)?.titleStatus == .unreadable)
        }
    }

    @Test func fifoIsRejectedWithoutWaitingForAWriter() throws {
        let fixture = try TitleFixture()
        let fifo = fixture.root.appending(path: "fifo.jsonl")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        let report = SessionHead.scan(fifo) { _ in Issue.record("FIFO must not be parsed"); return true }
        #expect(report.end == .unreadable)
        #expect(report.bytesRead == 0)
    }

    @Test func shorteningDoesNotSplitComposedCharacters() {
        let family = "👨‍👩‍👧‍👦"
        let text = SessionInfo.title(from: String(repeating: family, count: 130))
        #expect(text == String(repeating: family, count: 120) + "…")
    }

    @Test func unrecognizedRecordAfterKnownMetadataStillReportsUnsupported() throws {
        let fixture = try TitleFixture()
        let metadata = try TitleFixture.json(["type": "session_meta", "payload": ["cwd": "/synthetic"]])
        let file = try fixture.write(metadata + "\n{\"type\":\"future_user_record\",\"text\":\"User text\"}\n")
        #expect(TitleFixture.info(file, agent: .codex)?.titleStatus == .unsupportedFormat)
    }

    @Test(arguments: [AgentID.claudeCode, .codex])
    func unknownBookkeepingRecordDoesNotQualifyAFoundTitle(agent: AgentID) throws {
        let fixture = try TitleFixture()
        let file = try fixture.write("{\"type\":\"future_bookkeeping\"}\n" + (try TitleFixture.user("Hello", agent: agent)) + "\n")
        let info = try #require(TitleFixture.info(file, agent: agent))
        #expect(info.title == "Hello")
        #expect(info.titleStatus == .available)
    }

    @Test func codexInjectedContextIsNotTheTitle() throws {
        let fixture = try TitleFixture()
        func user(_ blocks: [String]) throws -> String {
            try TitleFixture.json(["type": "response_item", "payload": [
                "type": "message", "role": "user", "content": blocks.map { ["type": "input_text", "text": $0] },
            ]])
        }
        let metadata = try TitleFixture.json(["type": "session_meta", "payload": ["cwd": "/synthetic"]])
        let injected = try user(["# AGENTS.md instructions for /synthetic\n\nBe brief.", "<environment_context>\n</environment_context>"])
        let file = try fixture.write([metadata, injected, try user(["Fix the build"])].joined(separator: "\n") + "\n")
        let info = try #require(TitleFixture.info(file, agent: .codex))
        #expect(info.title == "Fix the build")
        #expect(info.titleStatus == .available)
    }

    @Test func cancellationStopsBeforeReadingTheRemainingTranscripts() async throws {
        let fixture = try TitleFixture()
        let project = fixture.root.appending(path: "projects/synthetic")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for _ in 0..<8 {
            try Data(String(repeating: "x", count: SessionHead.maxRecordBytes + 1).utf8)
                .write(to: project.appending(path: "\(UUID().uuidString).jsonl"))
        }
        let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: fixture.root)
        let limits = ResourceLimits(maxScannedItems: 1_000, maxBatchSize: 1, maxResultItemsPerGroup: 2)
        let scan = ScanSession(roots: [root], providers: AgentProviders.all, limits: limits)
        guard case .batch(let batch) = await scan.next() else { Issue.record("Expected one bounded batch"); return }
        #expect(batch.artifacts.count == 1)
        #expect(batch.artifacts.first?.session?.titleStatus == .readLimitReached)
        await scan.cancel()
        guard case .finished(.cancelled) = await scan.next() else { Issue.record("Cancellation must stop further batches"); return }
    }

    @Test func repeatedScansKeepAllTitleStatesBeyondTheRetainedListLimit() async throws {
        let fixture = try TitleFixture()
        let project = fixture.root.appending(path: "projects/synthetic")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for index in 0..<24 {
            let file = project.appending(path: "\(UUID().uuidString).jsonl")
            let contents = index.isMultiple(of: 2) ? try TitleFixture.user("Synthetic \(index)", agent: .claudeCode) : "broken JSON"
            try Data(contents.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 86_400)], ofItemAtPath: file.path)
        }
        let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: fixture.root)
        var store = ScanResultStore(maxItemsPerGroup: 2)
        for _ in 0..<2 {
            store.removeAll(agents: [.claudeCode])
            let scan = ScanSession(roots: [root], providers: AgentProviders.all)
            while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }
            #expect(store.retainedItems.count == 2)
            let sessions = store.sessions(agent: .claudeCode)
            #expect(sessions.count == 24)
            #expect(sessions.filter { $0.transcript?.session?.titleStatus == .available }.count == 12)
            #expect(sessions.filter { $0.transcript?.session?.titleStatus == .invalidData }.count == 12)
            // Title extraction is display metadata, not a new cleanup safety rule.
            #expect(sessions.allSatisfy { $0.safety == .review })
            #expect(store.total(agent: .claudeCode).count == 24)
        }
    }
}
