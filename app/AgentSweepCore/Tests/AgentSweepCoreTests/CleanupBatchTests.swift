import Foundation
import Testing

@testable import AgentSweepCore

private final class BatchFixture: @unchecked Sendable {
    let base: URL
    let roots: [AuthorizedRoot]

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "agent-sweep-batch-\(UUID())")
        self.base = base
        roots = AgentID.allCases.map { AuthorizedRoot(id: UUID(), agent: $0, url: base.appending(path: $0.rawValue)) }
        for root in roots {
            for name in ["a", "b"] {
                let file = root.url.appending(path: "cache/\(name)")
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("Synthetic cache".utf8).write(to: file)
                try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-10 * 86_400)], ofItemAtPath: file.path)
            }
        }
        try FileManager.default.createDirectory(at: base.appending(path: "Trash"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    func plans() async -> [AgentID: CleanupPlan] {
        var plans: [AgentID: CleanupPlan] = [:]
        for root in roots {
            let scan = ScanSession(roots: [root], providers: AgentProviders.all)
            var store = ScanResultStore()
            while case .batch(let batch) = await scan.next() { store.add(batch.artifacts) }
            plans[root.agent] = CleanupPlanner.plan(artifacts: store.retainedItems, roots: [root], providers: AgentProviders.all, scanID: 1)
        }
        return plans
    }

    func session(plans: [AgentID: CleanupPlan], failClaude: Bool = false) -> CleanupBatchSession {
        let destination = base.appending(path: "Trash")
        let claudeRoot = roots.first { $0.agent == .claudeCode }!.url
        return CleanupBatchSession(
            plans: plans, groupIDs: Set(plans.values.flatMap(\.groups).map(\.id)), roots: roots, providers: AgentProviders.all,
            trash: { source in
                if failClaude && source.resolvingSymlinksInPath().path.hasPrefix(claudeRoot.resolvingSymlinksInPath().path + "/") { throw CocoaError(.fileWriteUnknown) }
                let target = destination.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: source, to: target)
                return target
            })
    }
}

@Suite struct CleanupBatchTests {
    @Test func reportsMovesOfTheRunningAgentBeforeItFinishes() async throws {
        let fixture = try BatchFixture()
        let session = fixture.session(plans: await fixture.plans())
        guard case .result(let agent, _, .moved) = await session.next() else { Issue.record("first move failed"); return }
        // The app saves the restore record after each move, so the running agent's items must be visible.
        #expect(await session.trashed[agent]?.count == 1)
    }

    @Test func processesAgentsInOrderAndKeepsSeparateRestoreRecords() async throws {
        let fixture = try BatchFixture()
        let session = fixture.session(plans: await fixture.plans())
        var agents: [AgentID] = []
        while case .result(let agent, _, let outcome) = await session.next() {
            agents.append(agent)
            #expect(outcome == .moved)
        }
        #expect(agents.first == .claudeCode)
        #expect(agents.last == .codex)
        let trashed = await session.trashed
        #expect(trashed[.claudeCode]?.count == 2)
        // Both providers move cache files individually.
        #expect(trashed[.codex]?.count == 2)
        for agent in AgentID.allCases {
            let items = try #require(trashed[agent])
            #expect(Restorer.availability(of: items) == .available)
            let root = try #require(fixture.roots.first { $0.agent == agent })
            #expect(Restorer.restore(items, root: root) == nil)
            #expect(Restorer.availability(of: items) == .missing)
        }
    }

    @Test func failureStopsAllRemainingAgents() async throws {
        let fixture = try BatchFixture()
        let session = fixture.session(plans: await fixture.plans(), failClaude: true)
        var outcomes: [CleanupOutcome] = []
        while case .result(_, _, let outcome) = await session.next() { outcomes.append(outcome) }
        #expect(outcomes.count == 4)
        if case .failed = outcomes.first { } else { Issue.record("First move should fail") }
        #expect(outcomes.dropFirst().allSatisfy { $0 == .notAttempted })
        #expect(await session.trashed.values.allSatisfy(\.isEmpty))
    }

    @Test func aSkippedItemDoesNotStopTheOtherAgent() async throws {
        let fixture = try BatchFixture()
        let plans = await fixture.plans()
        let unit = try #require(plans[.claudeCode]?.groups.first?.units.first)
        try Data("Changed after planning".utf8).write(to: unit.url)
        let session = fixture.session(plans: plans)
        var results: [CleanupOutcome] = []
        while case .result(_, _, let outcome) = await session.next() { results.append(outcome) }
        #expect(results.filter { $0 == .skipped(.itemChanged) }.count == 1)
        #expect(results.filter { $0 == .moved }.count == 3)
        #expect(await session.trashed[.codex]?.count == 2)
    }

    @Test func aPartiallyRestoredGroupStillOffersARetry() async throws {
        let fixture = try BatchFixture()
        let session = fixture.session(plans: await fixture.plans())
        while case .result = await session.next() {}
        let items = try #require(await session.trashed[.claudeCode])
        let root = try #require(fixture.roots.first { $0.agent == .claudeCode })
        #expect(Restorer.restore([items[0]], root: root) == nil)
        #expect(Restorer.availability(of: items) == .partiallyAvailable)
        #expect(Restorer.restore(items, root: root) == nil)
    }

    @Test func stopBeforeStartMovesNothing() async throws {
        let fixture = try BatchFixture()
        let session = fixture.session(plans: await fixture.plans())
        await session.cancel()
        var outcomes: [CleanupOutcome] = []
        while case .result(_, _, let outcome) = await session.next() { outcomes.append(outcome) }
        #expect(outcomes.count == 4)
        #expect(outcomes.allSatisfy { $0 == .notAttempted })
    }

    @Test func stopAfterOneMoveReportsTheRestAsNotAttempted() async throws {
        let fixture = try BatchFixture()
        let session = fixture.session(plans: await fixture.plans())
        guard case .result(.claudeCode, _, .moved) = await session.next() else {
            Issue.record("First Claude move should succeed")
            return
        }
        await session.cancel()
        var outcomes: [CleanupOutcome] = []
        while case .result(_, _, let outcome) = await session.next() { outcomes.append(outcome) }
        #expect(outcomes == [.notAttempted, .notAttempted, .notAttempted])
        #expect(await session.trashed[.claudeCode]?.count == 1)
        #expect(await session.trashed[.codex]?.isEmpty == true)
    }
}
