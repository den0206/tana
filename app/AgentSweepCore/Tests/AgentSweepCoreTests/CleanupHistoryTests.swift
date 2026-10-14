import Foundation
import Testing

@testable import AgentSweepCore

@Suite struct CleanupHistoryTests {
    private let root = UUID()

    private func unit(_ path: String, agent: AgentID = .claudeCode, category: ArtifactCategory, bytes: Int64) -> CleanupUnit {
        CleanupUnit(
            agent: agent, rootID: root, url: URL(fileURLWithPath: "/synthetic/\(path)"), relativePath: path,
            category: category, safety: .safe, ruleID: "synthetic.v1", sizeBytes: bytes,
            kind: .file(ArtifactFingerprint.read(path: "/")!))
    }

    private func store() -> (CleanupHistoryStore, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "agent-sweep-history-\(UUID())")
        return (CleanupHistoryStore(fileURL: folder.appending(path: "History/cleanup-history.json")), folder)
    }

    private func entry(daysAgo: Double) -> CleanupHistoryEntry {
        CleanupHistoryEntry(
            date: Date(timeIntervalSince1970: 1_800_000_000 - daysAgo * 86_400), agent: .codex, moved: 1, skipped: 0,
            failed: 0, notAttempted: 0, movedBytes: 10,
            movedByCategory: [.init(category: ArtifactCategory.cache.rawValue, count: 1, bytes: 10)])
    }

    @Test func summarizesGroupsByOutcomeAndMovedCategories() throws {
        let conversation = CleanupGroup(
            units: [unit("t.jsonl", category: .session, bytes: 100), unit("t/sub", category: .sessionRelated, bytes: 50)],
            modifiedAt: nil, session: nil)
        let cache = CleanupGroup(units: [unit("cache/a", category: .cache, bytes: 7)], modifiedAt: nil, session: nil)
        let skipped = CleanupGroup(units: [unit("cache/b", category: .cache, bytes: 9)], modifiedAt: nil, session: nil)
        let untouched = CleanupGroup(units: [unit("cache/c", category: .cache, bytes: 9)], modifiedAt: nil, session: nil)
        let other = CleanupGroup(units: [unit("x", agent: .codex, category: .cache, bytes: 1)], modifiedAt: nil, session: nil)
        let outcomes: [CleanupUnit.ID: CleanupOutcome] = [
            conversation.units[0].id: .moved, conversation.units[1].id: .moved, cache.units[0].id: .moved,
            skipped.units[0].id: .skipped(.inUse), untouched.units[0].id: .notAttempted, other.units[0].id: .moved,
        ]

        let summary = try #require(CleanupHistoryEntry(
            agent: .claudeCode, groups: [conversation, cache, skipped, untouched, other], outcomes: outcomes))
        #expect((summary.moved, summary.skipped, summary.failed, summary.notAttempted) == (2, 1, 0, 1))
        #expect(summary.movedBytes == 157)
        #expect(summary.movedByCategory.map(\.category) == ["session", "sessionRelated", "cache"])
        #expect(CleanupHistoryEntry(agent: .codex, groups: [cache], outcomes: outcomes) == nil)
    }

    @Test func keepsTheNewestEntriesWithinTheCountLimit() throws {
        let (store, folder) = store()
        defer { try? FileManager.default.removeItem(at: folder) }
        try store.append((0..<(CleanupHistoryStore.maxEntries + 5)).map { entry(daysAgo: Double($0)) })
        let loaded = store.load()
        #expect(loaded.count == CleanupHistoryStore.maxEntries)
        #expect(loaded.first?.date == entry(daysAgo: 0).date)
        #expect(loaded.last?.date == entry(daysAgo: Double(CleanupHistoryStore.maxEntries - 1)).date)
    }

    @Test func dropsOldestEntriesToStayWithinTheByteLimit() throws {
        let (store, folder) = store()
        defer { try? FileManager.default.removeItem(at: folder) }
        let wide = (0..<CleanupHistoryStore.maxEntries).map { i in
            CleanupHistoryEntry(
                date: Date(timeIntervalSince1970: 1_800_000_000 - Double(i) * 86_400), agent: .claudeCode, moved: 1,
                skipped: 0, failed: 0, notAttempted: 0, movedBytes: 1,
                movedByCategory: (0..<80).map { .init(category: "category-\($0)", count: 1, bytes: 1) })
        }
        let kept = try store.append(wide)
        let size = try #require(try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.size] as? Int)
        #expect(size <= CleanupHistoryStore.maxBytes)
        #expect(kept.count < wide.count)
        #expect(kept.first?.date == wide.first?.date)
        #expect(store.load().count == kept.count)
    }

    @Test func unknownSchemaOrDamagedFileStartsOverAndClearRemovesTheFile() throws {
        let (store, folder) = store()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":99,"entries":[]}"#.utf8).write(to: store.fileURL)
        #expect(store.load().isEmpty)
        try Data("not json".utf8).write(to: store.fileURL)
        #expect(try store.append([entry(daysAgo: 0)]).count == 1)
        store.clear()
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(store.load().isEmpty)
    }
}
