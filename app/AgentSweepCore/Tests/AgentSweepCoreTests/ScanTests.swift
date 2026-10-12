import Darwin
import Foundation
import Testing

@testable import AgentSweepCore

private let threadA = "11111111-1111-4111-8111-111111111111"
private let threadB = "22222222-2222-4222-8222-222222222222"
private let threadC = "33333333-3333-4333-8333-333333333333"

/// Synthetic agent folder that is removed when the test ends.
private final class TempTree {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "agent-sweep-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func write(_ path: String, bytes: Int = 1, ageDays: Double = 0) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: bytes).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-ageDays * 86_400)], ofItemAtPath: file.path)
    }
}

private func drain(_ session: ScanSession, into store: inout ScanResultStore) async -> ScanCompletion {
    while true {
        switch await session.next() {
        case .batch(let batch): store.add(batch.artifacts)
        case .finished(let completion): return completion
        }
    }
}

@Suite struct ScanSessionTests {
    @Test func aggregatesCodexTreeAndDetectsHeldLock() async throws {
        let tree = try TempTree()
        try tree.write("sessions/2026/10/07/rollout-2026-10-07T10-00-00-\(threadA).jsonl", bytes: 100, ageDays: 2)
        try tree.write("sessions/2026/10/07/rollout-2026-10-07T11-00-00-\(threadB).jsonl", bytes: 50, ageDays: 2)
        try tree.write("sessions/2026/10/07/rollout-2026-10-07T12-00-00-\(threadC).jsonl", bytes: 0)
        try tree.write("thread-writer-locks/\(threadA).lock", bytes: 0)
        try tree.write("auth.json", bytes: 10)
        try tree.write("packages/app-server-daemon/releases/0.1.0/bin/codex", bytes: 1000)
        try tree.write("packages/app-server-daemon/releases/0.2.0/bin/codex", bytes: 1000)
        try FileManager.default.createSymbolicLink(
            at: tree.url.appending(path: "packages/app-server-daemon/current"),
            withDestinationURL: tree.url.appending(path: "packages/app-server-daemon/releases/0.2.0"))

        let lockFD = open(tree.url.appending(path: "thread-writer-locks/\(threadA).lock").path, O_RDWR)
        #expect(flock(lockFD, LOCK_EX) == 0)
        defer { close(lockFD) }

        let root = AuthorizedRoot(id: UUID(), agent: .codex, url: tree.url)
        var store = ScanResultStore()
        let completion = await drain(ScanSession(roots: [root], providers: AgentProviders.all), into: &store)

        #expect(completion == .complete)
        let byName = Dictionary(uniqueKeysWithValues: store.retainedItems.map { ($0.relativePath, $0) })
        #expect(byName.values.first { $0.classification.groupKey == threadA }?.effectiveSafety == .inUse)
        #expect(byName.values.first { $0.classification.groupKey == threadB }?.effectiveSafety == .review)
        #expect(byName.values.first { $0.classification.groupKey == threadC }?.effectiveSafety == .inUse)
        #expect(byName["packages/app-server-daemon/releases/0.1.0/bin/codex"]?.effectiveSafety == .protected)
        #expect(byName["packages/app-server-daemon/releases/0.2.0/bin/codex"]?.effectiveSafety == .protected)
        #expect(byName["packages/app-server-daemon/current"]?.classification.category == .symbolicLink)
        #expect(store.total(agent: .codex).bytes == 2160)
    }

    @Test func doesNotFollowSymlinkOutsideRoot() async throws {
        let outside = try TempTree()
        try outside.write("secret/data.bin", bytes: 4096)
        let tree = try TempTree()
        try tree.write("projects/p/\(threadA).jsonl", bytes: 10)
        try FileManager.default.createSymbolicLink(
            at: tree.url.appending(path: "projects/escape"), withDestinationURL: outside.url)

        let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: tree.url)
        var store = ScanResultStore()
        _ = await drain(ScanSession(roots: [root], providers: AgentProviders.all), into: &store)

        #expect(store.total().bytes == 10)
        #expect(store.retainedItems.contains { $0.relativePath == "projects/escape" && $0.sizeBytes == 0 })
        #expect(!store.retainedItems.contains { $0.relativePath.contains("secret") })
    }

    @Test func stopsAtItemLimitAndReportsIncomplete() async throws {
        let tree = try TempTree()
        for i in 0..<50 { try tree.write("cache/\(i).json") }
        let root = AuthorizedRoot(id: UUID(), agent: .codex, url: tree.url)
        let limits = ResourceLimits(maxScannedItems: 20, maxBatchSize: 7, maxResultItemsPerGroup: 5)

        var store = ScanResultStore(maxItemsPerGroup: limits.maxResultItemsPerGroup)
        var maxBatch = 0
        let session = ScanSession(roots: [root], providers: AgentProviders.all, limits: limits)
        var completion: ScanCompletion?
        while completion == nil {
            switch await session.next() {
            case .batch(let batch):
                maxBatch = max(maxBatch, batch.artifacts.count)
                store.add(batch.artifacts)
            case .finished(let result):
                completion = result
            }
        }

        #expect(completion == .incomplete([.itemLimit(20)]))
        #expect(maxBatch <= 7)
        #expect(store.retainedItems.count == 5)
        #expect(store.aggregatedCount < 20)
        #expect(store.omittedItemCount == store.aggregatedCount - 5)
    }

    @Test func smallSafeItemsAreNotCrowdedOut() async throws {
        let tree = try TempTree()
        for i in 0..<10 { try tree.write("log/\(i).log", bytes: 1000, ageDays: 2) }
        let codex = AuthorizedRoot(id: UUID(), agent: .codex, url: tree.url)
        let claudeTree = try TempTree()
        try claudeTree.write("history.jsonl", bytes: 5)
        let claude = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: claudeTree.url)

        var store = ScanResultStore(maxItemsPerGroup: 3)
        _ = await drain(ScanSession(roots: [codex, claude], providers: AgentProviders.all), into: &store)

        let sample = try #require(store.retainedItems.first { $0.agent == .codex })
        store.add([Artifact(
            agent: .codex, rootID: codex.id, url: tree.url.appending(path: "test-safe"), relativePath: "test-safe",
            classification: .init(category: .temporary, safety: .safe, ruleID: "test.safe", reason: "Synthetic"),
            activity: .notApplicable, sizeBytes: 1, modifiedAt: nil, fingerprint: sample.fingerprint)])
        #expect(store.items(agent: .codex, safety: .unknown).count == 3)
        #expect(store.items(agent: .codex, safety: .safe).map(\.relativePath) == ["test-safe"])
        #expect(store.total(agent: .codex).count == 11)

        store.removeAll(agents: [.codex])
        #expect(store.total(agent: .codex).count == 0)
        #expect(store.total(agent: .claudeCode).count == 1)
        #expect(store.retainedItems.allSatisfy { $0.agent == .claudeCode })
    }

    @Test func cancellationFinishesSession() async throws {
        let tree = try TempTree()
        for i in 0..<30 { try tree.write("cache/\(i).json") }
        let root = AuthorizedRoot(id: UUID(), agent: .codex, url: tree.url)
        let session = ScanSession(
            roots: [root], providers: AgentProviders.all,
            limits: ResourceLimits(maxScannedItems: 1000, maxBatchSize: 5, maxResultItemsPerGroup: 10))

        guard case .batch = await session.next() else {
            Issue.record("expected a batch first")
            return
        }
        await session.cancel()
        guard case .finished(.cancelled) = await session.next() else {
            Issue.record("expected cancelled")
            return
        }
    }
}

@Suite struct SecurityTests {
    @Test func lockProbeDoesNotAcquire() throws {
        let tree = try TempTree()
        try tree.write("a.lock", bytes: 0)
        let path = tree.url.appending(path: "a.lock").path
        #expect(ActivityProbe.lockState(path: path) == .unlocked)

        let fd = open(path, O_RDWR)
        defer { close(fd) }
        #expect(flock(fd, LOCK_EX) == 0)
        #expect(ActivityProbe.lockState(path: path) == .locked)
        #expect(ActivityProbe.lockState(path: tree.url.appending(path: "missing.lock").path) == .absent)
    }

    @Test func overlappingRootsAreRejected() throws {
        let tree = try TempTree()
        try tree.write("inner/x")
        let other = try TempTree()
        #expect(AuthorizedRootValidator.overlaps(tree.url.appending(path: "inner"), existing: [tree.url]))
        #expect(AuthorizedRootValidator.overlaps(tree.url, existing: [tree.url.appending(path: "inner")]))
        #expect(AuthorizedRootValidator.overlaps(tree.url, existing: [tree.url]))
        #expect(!AuthorizedRootValidator.overlaps(tree.url, existing: [other.url]))
    }

    @Test func validatorRejectsSymlinkAndFile() throws {
        let tree = try TempTree()
        try tree.write("file")
        try FileManager.default.createSymbolicLink(
            at: tree.url.appending(path: "link"), withDestinationURL: tree.url)
        #expect(AuthorizedRootValidator.validate(tree.url.appending(path: "file")) == .notADirectory)
        #expect(AuthorizedRootValidator.validate(tree.url.appending(path: "link")) == .symbolicLink)
        #expect(AuthorizedRootValidator.validate(tree.url) == nil)
    }
}

@Test func combinedCompletionRetainsEarlierPartialResults() {
    let reason = ScanStopReason.itemLimit(20)
    #expect(ScanCompletion.combined([.incomplete([reason]), .complete]) == .incomplete([reason]))
    #expect(ScanCompletion.combined([.cancelled, .complete]) == .cancelled)
    #expect(ScanCompletion.combined([.cancelled, .incomplete([reason])]) == .incomplete([reason]))
    #expect(ScanCompletion.combined([.complete, .complete]) == .complete)
}
