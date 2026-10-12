import Foundation
import Testing

@testable import AgentSweepCore

/// Fictional rule for exercising the cleanup engine; never used by the app.
private struct TestDirectoryProvider: AgentProvider {
    let id = AgentID.codex
    func defaultRootCandidates(homeDirectory: URL) -> [URL] { [] }
    func detect(rootURL: URL) -> Bool { true }
    func prepare(root: AuthorizedRoot) -> ProviderContext { ProviderContext(root: root) }
    func classify(components c: [String], isSymbolicLink: Bool, context: ProviderContext) -> ArtifactClassification {
        guard !isSymbolicLink, c.count == 3, c[0] == ".tmp", c[1].hasPrefix("safe-"), c[2] == "HEAD" else {
            return .unknown("test.unknown")
        }
        return .init(category: .temporary, safety: .safe, ruleID: "test.directory", groupKey: c[1], reason: "Synthetic")
    }
    func activityStatus(for classification: ArtifactClassification, context: ProviderContext) -> AgentActivityStatus {
        .notApplicable
    }
    func cleanupDirectory(for classification: ArtifactClassification) -> [String]? {
        classification.groupKey.map { [".tmp", $0] }
    }
}

/// Synthetic tree in a temporary folder, plus a stand-in Trash so tests never touch the real one.
private final class CleanupFixture: @unchecked Sendable {
    let home: URL
    let trashFolder: URL
    let root: AuthorizedRoot
    let providers: [AgentID: any AgentProvider] = [.codex: TestDirectoryProvider()]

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
        var store = ScanResultStore(maxItemsPerGroup: ResourceLimits.maxPlanItems + 1)
        let session = ScanSession(roots: [root], providers: providers)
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
        let session = CleanupSession(plan: plan, roots: [root], providers: providers, trash: trash ?? fakeTrash)
        var outcomes: [CleanupOutcome] = []
        while case .result(_, let outcome) = await session.next() { outcomes.append(outcome) }
        return outcomes
    }
}

@Suite struct CleanupTests {
    @Test func plansOnlySafeDirectoriesAndMovesThem() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-old", ageSeconds: 7200)
        try fixture.stagingRepository("keep-new", ageSeconds: 10)
        try Data("{}".utf8).write(to: fixture.home.appending(path: "config.toml"))

        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)

        #expect(plan.units.map(\.relativePath) == [".tmp/safe-old"])
        #expect(plan.units.first?.isDirectory == true)
        #expect(await fixture.run(plan) == [.moved])
        #expect(!FileManager.default.fileExists(atPath: fixture.home.appending(path: ".tmp/safe-old").path))
        #expect(FileManager.default.fileExists(atPath: fixture.home.appending(path: ".tmp/keep-new").path))
        #expect(FileManager.default.fileExists(atPath: fixture.home.appending(path: "config.toml").path))
    }

    @Test func skipsDirectoryThatChangedAfterPlanning() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-old", ageSeconds: 7200)
        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)

        try Data("x".utf8).write(to: fixture.home.appending(path: ".tmp/safe-old/objects/pack"))

        #expect(await fixture.run(plan) == [.skipped(.itemChanged)])
        #expect(FileManager.default.fileExists(atPath: fixture.home.appending(path: ".tmp/safe-old/HEAD").path))
    }

    @Test func refusesDirectoryWithUnexpectedContents() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-old", ageSeconds: 7200)
        try Data("x".utf8).write(to: fixture.home.appending(path: ".tmp/safe-old/objects/pack"))

        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)

        #expect(plan.units.isEmpty)
        #expect(plan.unplannableCount == 1)
    }

    @Test func trashFailureStopsRemainingMoves() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-a", ageSeconds: 7200)
        try fixture.stagingRepository("safe-b", ageSeconds: 7200)
        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)

        struct Refused: Error {}
        let outcomes = await fixture.run(plan) { _ in throw Refused() }

        #expect(outcomes.count == 2)
        #expect(outcomes.first.map { if case .failed = $0 { true } else { false } } == true)
        #expect(outcomes.last == .notAttempted)
    }

    @Test func cancelLeavesRestNotAttempted() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-a", ageSeconds: 7200)
        try fixture.stagingRepository("safe-b", ageSeconds: 7200)
        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)

        let session = CleanupSession(
            plan: plan, roots: [fixture.root], providers: fixture.providers, trash: fixture.fakeTrash)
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

@Test func realProvidersRejectGitStagingRegardlessOfContents() async throws {
    let fixture = try CleanupFixture()
    try fixture.stagingRepository("git-old", ageSeconds: 7200)
    let head = fixture.home.appending(path: ".tmp/git-old/HEAD")
    try Data("not a Git HEAD".utf8).write(to: head)
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: head.path)
    try FileManager.default.createDirectory(
        at: fixture.home.appending(path: ".tmp/git-old/unexpected"), withIntermediateDirectories: true)
    let scan = ScanSession(roots: [fixture.root], providers: AgentProviders.all)
    var store = ScanResultStore()
    while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }
    #expect(store.total(safety: .safe).count == 0)
    let plan = CleanupPlanner.plan(
        artifacts: store.retainedItems, roots: [fixture.root], providers: AgentProviders.all, scanID: 1)
    #expect(plan.units.isEmpty)
}

@Test func directorySnapshotHonorsEntryAndByteLimits() throws {
    let fixture = try CleanupFixture()
    try fixture.stagingRepository("safe-old", ageSeconds: 7200)
    let directory = fixture.home.appending(path: ".tmp/safe-old")
    #expect(DirectorySnapshot.read(directory, maxEntries: 3) == nil)
    #expect(DirectorySnapshot.read(directory, maxEntries: 4)?.count == 4)
    #expect(DirectorySnapshot.read(directory, maxBytes: 256) == nil)
    #expect(DirectorySnapshot.read(directory, maxEntries: 0) == nil)
}

@Test(arguments: [false, true])
func cleanupPlanHonorsTotalEntryAndByteLimits(longNames: Bool) async throws {
    let fixture = try CleanupFixture()
    for name in ["safe-a", "safe-b"] {
        try fixture.stagingRepository(name, ageSeconds: 7200)
        for i in 0..<(longNames ? 3000 : 5000) {
            let child = (longNames ? String(repeating: "x", count: 230) : "") + String(i)
            try FileManager.default.createDirectory(
                at: fixture.home.appending(path: ".tmp/\(name)/refs/\(child)"), withIntermediateDirectories: true)
        }
    }
    let plan = CleanupPlanner.plan(
        artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)
    #expect(plan.units.count == 1)
    #expect(plan.unplannableCount == 1)
}

@Test func cleanupPlanHonorsUnitLimit() async throws {
    let fixture = try CleanupFixture()
    for i in 0...ResourceLimits.maxPlanItems {
        try fixture.stagingRepository("safe-\(i)", ageSeconds: 7200)
    }
    let plan = CleanupPlanner.plan(
        artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)
    #expect(plan.units.count == ResourceLimits.maxPlanItems)
    #expect(plan.unplannableCount == 1)
}
