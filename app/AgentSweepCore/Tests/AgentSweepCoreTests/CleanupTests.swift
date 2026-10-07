import Foundation
import Testing

@testable import AgentSweepCore

/// Codex-like tree in a temporary folder, plus a stand-in Trash so tests never touch the real one.
private final class CleanupFixture: @unchecked Sendable {
    let home: URL
    let trashFolder: URL
    let root: AuthorizedRoot

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "agent-sweep-cleanup-\(UUID().uuidString)")
        home = base.appending(path: ".codex")
        trashFolder = base.appending(path: "Trash")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        root = AuthorizedRoot(id: UUID(), agent: .codex, url: home)
    }

    deinit { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

    func stagingRepository(_ name: String, ageSeconds: TimeInterval) throws {
        let directory = home.appending(path: ".tmp/\(name)")
        for sub in ["objects", "refs"] {
            try FileManager.default.createDirectory(at: directory.appending(path: sub), withIntermediateDirectories: true)
        }
        let head = directory.appending(path: "HEAD")
        try Data("ref: refs/heads/main\n".utf8).write(to: head)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-ageSeconds)], ofItemAtPath: head.path)
    }

    func scan() async -> [Artifact] {
        var store = ScanResultStore()
        let session = ScanSession(roots: [root], providers: AgentProviders.all)
        while case .batch(let batch) = await session.next() { store.add(batch.artifacts) }
        return store.retainedItems
    }

    var fakeTrash: CleanupSession.Trash {
        let folder = trashFolder
        return { url in
            try FileManager.default.moveItem(at: url, to: folder.appending(path: UUID().uuidString))
        }
    }

    func run(_ plan: CleanupPlan, trash: CleanupSession.Trash? = nil) async -> [CleanupOutcome] {
        let session = CleanupSession(plan: plan, roots: [root], providers: AgentProviders.all, trash: trash ?? fakeTrash)
        var outcomes: [CleanupOutcome] = []
        while case .result(_, let outcome) = await session.next() { outcomes.append(outcome) }
        return outcomes
    }
}

@Suite struct CleanupTests {
    @Test func plansOnlySafeDirectoriesAndMovesThem() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("git-old", ageSeconds: 7200)
        try fixture.stagingRepository("git-new", ageSeconds: 10)
        try Data("{}".utf8).write(to: fixture.home.appending(path: "config.toml"))

        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: AgentProviders.all, scanID: 1)

        #expect(plan.units.map(\.relativePath) == [".tmp/git-old"])
        #expect(plan.units.first?.isDirectory == true)
        #expect(await fixture.run(plan) == [.moved])
        #expect(!FileManager.default.fileExists(atPath: fixture.home.appending(path: ".tmp/git-old").path))
        #expect(FileManager.default.fileExists(atPath: fixture.home.appending(path: ".tmp/git-new").path))
        #expect(FileManager.default.fileExists(atPath: fixture.home.appending(path: "config.toml").path))
    }

    @Test func skipsDirectoryThatChangedAfterPlanning() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("git-old", ageSeconds: 7200)
        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: AgentProviders.all, scanID: 1)

        try Data("x".utf8).write(to: fixture.home.appending(path: ".tmp/git-old/objects/pack"))

        #expect(await fixture.run(plan) == [.skipped(.itemChanged)])
        #expect(FileManager.default.fileExists(atPath: fixture.home.appending(path: ".tmp/git-old/HEAD").path))
    }

    @Test func refusesDirectoryWithUnexpectedContents() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("git-old", ageSeconds: 7200)
        try Data("x".utf8).write(to: fixture.home.appending(path: ".tmp/git-old/objects/pack"))

        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: AgentProviders.all, scanID: 1)

        #expect(plan.units.isEmpty)
        #expect(plan.unplannableCount == 1)
    }

    @Test func trashFailureStopsRemainingMoves() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("git-a", ageSeconds: 7200)
        try fixture.stagingRepository("git-b", ageSeconds: 7200)
        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: AgentProviders.all, scanID: 1)

        struct Refused: Error {}
        let outcomes = await fixture.run(plan) { _ in throw Refused() }

        #expect(outcomes.count == 2)
        #expect(outcomes.first.map { if case .failed = $0 { true } else { false } } == true)
        #expect(outcomes.last == .notAttempted)
    }

    @Test func cancelLeavesRestNotAttempted() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("git-a", ageSeconds: 7200)
        try fixture.stagingRepository("git-b", ageSeconds: 7200)
        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: AgentProviders.all, scanID: 1)

        let session = CleanupSession(
            plan: plan, roots: [fixture.root], providers: AgentProviders.all, trash: fixture.fakeTrash)
        guard case .result(_, .moved) = await session.next() else {
            Issue.record("expected the first move")
            return
        }
        await session.cancel()
        guard case .result(_, .notAttempted) = await session.next() else {
            Issue.record("expected not attempted")
            return
        }
    }
}
