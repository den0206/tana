import Foundation
import Testing

@testable import TanaCore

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
    func cleanupDirectory(for classification: ArtifactClassification, components: [String]) -> [String]? {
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
        let base = FileManager.default.temporaryDirectory.appending(path: "tana-cleanup-\(UUID().uuidString)")
        home = base.appending(path: ".codex")
        trashFolder = base.appending(path: "Trash")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        root = AuthorizedRoot(id: UUID(), agent: .codex, url: home)
    }

    deinit { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

    func stagingRepository(_ name: String, ageSeconds: TimeInterval, headBytes: Int = 0) throws {
        let directory = home.appending(path: ".tmp/\(name)")
        for sub in ["objects", "refs"] {
            try FileManager.default.createDirectory(at: directory.appending(path: sub), withIntermediateDirectories: true)
        }
        let head = directory.appending(path: "HEAD")
        try (Data("ref: refs/heads/main\n".utf8) + Data(count: headBytes)).write(to: head)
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
            let destination = folder.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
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
        try fixture.stagingRepository("safe-old", ageSeconds: 8 * 86_400)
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

    @Test func refusesSafeItemsInsideTheQuietPeriod() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-recent", ageSeconds: 6 * 86_400)
        let artifacts = await fixture.scan()
        #expect(artifacts.map(\.effectiveSafety) == [.inUse])
        let plan = CleanupPlanner.plan(artifacts: artifacts, roots: [fixture.root], providers: fixture.providers, scanID: 1)
        #expect(plan.units.isEmpty)
    }

    @Test func skipsDirectoryThatChangedAfterPlanning() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-old", ageSeconds: 8 * 86_400)
        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)

        try Data("x".utf8).write(to: fixture.home.appending(path: ".tmp/safe-old/objects/pack"))

        #expect(await fixture.run(plan) == [.skipped(.itemChanged)])
        #expect(FileManager.default.fileExists(atPath: fixture.home.appending(path: ".tmp/safe-old/HEAD").path))
    }

    @Test func refusesDirectoryWithUnexpectedContents() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-old", ageSeconds: 8 * 86_400)
        try Data("x".utf8).write(to: fixture.home.appending(path: ".tmp/safe-old/objects/pack"))

        let plan = CleanupPlanner.plan(
            artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)

        #expect(plan.units.isEmpty)
        #expect(plan.unplannableCount == 1)
    }

    @Test func trashFailureStopsRemainingMoves() async throws {
        let fixture = try CleanupFixture()
        try fixture.stagingRepository("safe-a", ageSeconds: 8 * 86_400)
        try fixture.stagingRepository("safe-b", ageSeconds: 8 * 86_400)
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
        try fixture.stagingRepository("safe-a", ageSeconds: 8 * 86_400)
        try fixture.stagingRepository("safe-b", ageSeconds: 8 * 86_400)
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

@Test func realProvidersMoveOnlyQuietEmptyGitStaging() async throws {
    let fixture = try CleanupFixture()
    try fixture.stagingRepository("git-old", ageSeconds: 8 * 86_400)
    try fixture.stagingRepository("git-recent", ageSeconds: 6 * 86_400)
    try fixture.stagingRepository("git-data", ageSeconds: 8 * 86_400)
    try Data("x".utf8).write(to: fixture.home.appending(path: ".tmp/git-data/objects/pack"))

    let scan = ScanSession(roots: [fixture.root], providers: AgentProviders.all)
    var store = ScanResultStore()
    while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }
    // The recent repository's HEAD, and the stray file written just now.
    #expect(store.total(safety: .inUse).count == 2)
    let plan = CleanupPlanner.plan(
        artifacts: store.retainedItems, roots: [fixture.root], providers: AgentProviders.all, scanID: 1)
    #expect(plan.units.map(\.relativePath) == [".tmp/git-old"])
    #expect(plan.groups.first?.isConversation == false)
    #expect(plan.unplannableCount == 1)
}

@Test func movesOldDaemonReleasesButKeepsCurrentAndPrevious() async throws {
    let fixture = try CleanupFixture()
    let releases = fixture.home.appending(path: "packages/app-server-daemon/releases")
    for version in ["0.1.0", "0.2.0", "0.3.0", "0.4.0"] {
        let bin = releases.appending(path: "\(version)/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data("binary".utf8).write(to: bin.appending(path: "codex"))
        try FileManager.default.createSymbolicLink(
            atPath: releases.appending(path: "\(version)/codex").path, withDestinationPath: "bin/codex")
    }
    // A link that leaves its release keeps that release in place.
    try FileManager.default.createSymbolicLink(
        atPath: releases.appending(path: "0.1.0/bin/escape").path, withDestinationPath: "../../0.4.0/bin/codex")
    try FileManager.default.createSymbolicLink(
        at: fixture.home.appending(path: "packages/app-server-daemon/current"),
        withDestinationURL: releases.appending(path: "0.4.0"))

    let scan = ScanSession(roots: [fixture.root], providers: AgentProviders.all)
    var store = ScanResultStore()
    while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }
    let plan = CleanupPlanner.plan(
        artifacts: store.retainedItems, roots: [fixture.root], providers: AgentProviders.all, scanID: 1)

    #expect(plan.units.map(\.relativePath) == ["packages/app-server-daemon/releases/0.2.0"])
    #expect(plan.unplannableCount == 1)
    let session = CleanupSession(
        plan: plan, roots: [fixture.root], providers: AgentProviders.all, trash: fixture.fakeTrash)
    #expect(await session.next() == .result(unitID: plan.units[0].id, outcome: .moved))
    let trashed = await session.trashed
    #expect(try FileManager.default.contentsOfDirectory(atPath: releases.path).sorted() == ["0.1.0", "0.3.0", "0.4.0"])
    // The folder was removed and added again, so it has a new root ID; other folders still do not match.
    let readded = AuthorizedRoot(id: UUID(), agent: .codex, url: fixture.home)
    let other = AuthorizedRoot(id: UUID(), agent: .codex, url: fixture.trashFolder)
    #expect(Restorer.restore(trashed, root: other) == .invalidPath)
    #expect(Restorer.restore(trashed, root: readded) == nil)
    #expect(FileManager.default.fileExists(atPath: releases.appending(path: "0.2.0/codex").path))
}

@Test func directorySnapshotHonorsEntryAndByteLimits() throws {
    let fixture = try CleanupFixture()
    try fixture.stagingRepository("safe-old", ageSeconds: 8 * 86_400)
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
        try fixture.stagingRepository(name, ageSeconds: 8 * 86_400)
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
        try fixture.stagingRepository("safe-\(i)", ageSeconds: 8 * 86_400)
    }
    let plan = CleanupPlanner.plan(
        artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1)
    #expect(plan.units.count == ResourceLimits.maxPlanItems)
    #expect(plan.unplannableCount == 1)
}

@Test func itemsPlannedLastCannotCrowdOutTheRest() async throws {
    let fixture = try CleanupFixture()
    for i in 0..<ResourceLimits.maxPlanItems {
        try fixture.stagingRepository("safe-\(i)", ageSeconds: 8 * 86_400)
    }
    // Largest, so it would be planned first without `plansLast`.
    try fixture.stagingRepository("safe-option", ageSeconds: 8 * 86_400, headBytes: 4096)
    let plan = CleanupPlanner.plan(
        artifacts: await fixture.scan(), roots: [fixture.root], providers: fixture.providers, scanID: 1,
        plansLast: { $0.relativePath.hasPrefix(".tmp/safe-option/") })
    #expect(plan.units.count == ResourceLimits.maxPlanItems)
    #expect(!plan.units.contains { $0.relativePath == ".tmp/safe-option" })
    #expect(plan.unplannableCount == 1)
}
