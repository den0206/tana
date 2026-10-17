import Foundation
import Testing

@testable import TanaCore

/// Synthetic Claude Code results classified by the real provider. Nothing touches the filesystem.
private struct SelectionFixture {
    static let old = "11111111-1111-4111-8111-111111111111"
    static let fresh = "22222222-2222-4222-8222-222222222222"
    static let active = "33333333-3333-4333-8333-333333333333"

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let root = AuthorizedRoot(id: UUID(), agent: .claudeCode, url: URL(fileURLWithPath: "/synthetic/claude"))
    let providers = AgentProviders.all
    var store = ScanResultStore()

    init() throws {
        store.add([
            try artifact("projects/p/\(Self.old).jsonl", ageDays: 100),
            try artifact("projects/p/\(Self.fresh).jsonl", ageDays: 2),
            try artifact("projects/p/\(Self.active).jsonl", ageDays: 100, active: true),
            try artifact("cache/a", ageDays: 10),
            try artifact("telemetry/t", ageDays: 10),
        ])
    }

    func artifact(_ path: String, ageDays: Double, active: Bool = false) throws -> Artifact {
        let provider = try #require(providers[.claudeCode])
        let classification = provider.classify(
            components: path.split(separator: "/").map(String.init), isSymbolicLink: false,
            context: provider.prepare(root: root))
        return Artifact(
            agent: .claudeCode, rootID: root.id, url: root.url.appending(path: path), relativePath: path,
            classification: classification, activity: active ? .active : .notApplicable, sizeBytes: 10,
            modifiedAt: now.addingTimeInterval(-ageDays * 86_400), fingerprint: nil)
    }

    func item(_ path: String) throws -> Artifact {
        try #require(store.retainedItems.first { $0.relativePath == path })
    }

    func id(_ path: String) throws -> CleanupGroup.ID {
        try #require(store.cleanupGroupID(for: item(path), providers: providers))
    }

    func candidates(_ mode: CleanupSelection.Mode) -> Set<String> {
        Set(CleanupSelection(mode: mode, now: now).candidates(agent: .claudeCode, store: store, providers: providers)
            .map(\.relativePath))
    }

    func conversation(_ sessionID: String, modifiedDaysAgo days: Double?) -> CleanupGroup {
        let path = "projects/p/\(sessionID).jsonl"
        let unit = CleanupUnit(
            agent: .claudeCode, rootID: root.id, url: root.url.appending(path: path), relativePath: path,
            category: .session, safety: .review, ruleID: "claude.session.v1", sizeBytes: 10,
            kind: .file(ArtifactFingerprint.read(path: "/")!))
        return CleanupGroup(units: [unit], modifiedAt: days.map { now.addingTimeInterval(-$0 * 86_400) }, session: nil)
    }
}

@Suite struct CleanupSelectionTests {
    @Test func fixtureMatchesTheRulesItReliesOn() throws {
        let fixture = try SelectionFixture()
        #expect(try fixture.item("cache/a").effectiveSafety == .safe)
        #expect(try fixture.item("telemetry/t").effectiveSafety == .unknown)
        #expect(try fixture.store.cleanupGroupID(for: fixture.item("projects/p/\(SelectionFixture.active).jsonl"), providers: fixture.providers) == nil)
    }

    @Test func sweepTakesOldConversationsAndSafeItemsButNeverUnverified() throws {
        let fixture = try SelectionFixture()
        let selection = CleanupSelection(mode: .sweep(keepDays: 30), now: fixture.now)
        #expect(fixture.candidates(.sweep(keepDays: 30)) == ["projects/p/\(SelectionFixture.old).jsonl", "cache/a"])
        #expect(!selection.includesUnverified)
        #expect(selection.coversAllSafeItems)
    }

    @Test func manualWithoutTicksListsEveryQuietConversationAndSafeItem() throws {
        let fixture = try SelectionFixture()
        let selection = CleanupSelection(mode: .manual(ticked: []), now: fixture.now)
        #expect(fixture.candidates(.manual(ticked: [])) == [
            "projects/p/\(SelectionFixture.old).jsonl", "projects/p/\(SelectionFixture.fresh).jsonl", "cache/a",
        ])
        #expect(!selection.includesUnverified)
        #expect(selection.coversAllSafeItems)
    }

    @Test func onlyUntickedAgentPageDefersConversations() throws {
        let fixture = try SelectionFixture()
        let conversation = try fixture.item("projects/p/\(SelectionFixture.old).jsonl")
        let safe = try fixture.item("cache/a")
        let untick = CleanupSelection(mode: .manual(ticked: []), now: fixture.now)
        #expect(untick.plansLast(conversation))
        #expect(!untick.plansLast(safe))
        #expect(!CleanupSelection(mode: .manual(ticked: [try fixture.id("cache/a")]), now: fixture.now).plansLast(conversation))
        #expect(!CleanupSelection(mode: .sweep(keepDays: 30), now: fixture.now).plansLast(conversation))
    }

    @Test func manualTicksPlanOnlyTheTickedGroupsIncludingUnverified() throws {
        let fixture = try SelectionFixture()
        let ticked: Set = [try fixture.id("projects/p/\(SelectionFixture.fresh).jsonl"), try fixture.id("telemetry/t")]
        let selection = CleanupSelection(mode: .manual(ticked: ticked), now: fixture.now)
        #expect(fixture.candidates(.manual(ticked: ticked)) == ["projects/p/\(SelectionFixture.fresh).jsonl", "telemetry/t"])
        #expect(selection.includesUnverified)
        #expect(!selection.coversAllSafeItems)
    }

    @Test func conversationsStartSelectedOnlyWhenOldEnoughOrTicked() throws {
        let fixture = try SelectionFixture()
        let old = fixture.conversation(SelectionFixture.old, modifiedDaysAgo: 100)
        let fresh = fixture.conversation(SelectionFixture.fresh, modifiedDaysAgo: 2)
        let unknownAge = fixture.conversation(SelectionFixture.active, modifiedDaysAgo: nil)
        let plan = CleanupPlan(scanID: 1, groups: [old, fresh, unknownAge], unplannableCount: 0, rootIdentities: [:])

        #expect(CleanupSelection(mode: .sweep(keepDays: 30), now: fixture.now).initiallyDeselected(in: plan)
            == [fresh.id, unknownAge.id])
        #expect(CleanupSelection(mode: .manual(ticked: []), now: fixture.now).initiallyDeselected(in: plan)
            == [old.id, fresh.id, unknownAge.id])
        #expect(CleanupSelection(mode: .manual(ticked: [fresh.id]), now: fixture.now).initiallyDeselected(in: plan)
            == [old.id, unknownAge.id])
        // Zero kept days still keeps the last day, as the Overview clamps it.
        let today = fixture.conversation(SelectionFixture.fresh, modifiedDaysAgo: 0.5)
        let todayPlan = CleanupPlan(scanID: 1, groups: [today], unplannableCount: 0, rootIdentities: [:])
        #expect(CleanupSelection(mode: .sweep(keepDays: 0), now: fixture.now).initiallyDeselected(in: todayPlan) == [today.id])
    }
}
