import Foundation
import Testing

@testable import AgentSweepCore

@Suite struct SweepEstimateTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let sessionID = "11111111-1111-4111-8111-111111111111"

    private func artifact(rootID: UUID, path: String, ageDays: Double, safety: SafetyLevel = .review, active: Bool = false, bytes: Int64 = 10) -> Artifact {
        let transcript = path.hasSuffix(".jsonl")
        return Artifact(
            agent: .claudeCode, rootID: rootID, url: URL(fileURLWithPath: "/synthetic/\(path)"), relativePath: path,
            classification: ArtifactClassification(category: transcript ? .session : .sessionRelated, safety: safety,
                ruleID: transcript ? "claude.session.v1" : "claude.session-sidecar.v2", groupKey: sessionID, reason: "Synthetic"),
            activity: active ? .active : .notApplicable, sizeBytes: bytes,
            modifiedAt: now.addingTimeInterval(-ageDays * 86_400), fingerprint: nil)
    }

    @Test func latestRelatedChangeControlsSelectionAndBreakdown() throws {
        let root = UUID()
        var store = ScanResultStore()
        store.add([
            artifact(rootID: root, path: "projects/project/\(sessionID).jsonl", ageDays: 100),
            artifact(rootID: root, path: "projects/project/\(sessionID)/tool-results/a", ageDays: 5, bytes: 20),
        ])
        let session = try #require(store.sessions(agent: .claudeCode).first)
        #expect(session.modifiedAt == now.addingTimeInterval(-5 * 86_400))
        #expect(session.parts[.transcript]?.count == 1)
        #expect(session.parts[.toolResults]?.bytes == 20)
        #expect(!session.isOlder(thanDays: 30, now: now))
        #expect(session.isOlder(thanDays: 1, now: now))
        #expect(SweepEstimate(store: store, keepDays: 30, now: now).conversations.count == 0)
        #expect(SweepEstimate(store: store, keepDays: 1, now: now).conversations.bytes == 30)
    }

    @Test func activeRelatedFileKeepsWholeConversationOutOfSweepAndFileTabs() {
        let root = UUID()
        var store = ScanResultStore()
        store.add([
            artifact(rootID: root, path: "projects/project/\(sessionID).jsonl", ageDays: 100),
            artifact(rootID: root, path: "projects/project/\(sessionID)/subagents/a", ageDays: 10, active: true),
        ])
        #expect(store.sessions(agent: .claudeCode).first?.inUse == true)
        #expect(SweepEstimate(store: store, keepDays: 1, now: now).conversations.count == 0)
        #expect(store.fileTreeTotal(agent: .claudeCode, safeties: [.inUse]).count == 0)
    }

    @Test func emptyAndFreshConversationsDisableSliderWithoutHidingSafeFiles() {
        var store = ScanResultStore()
        #expect(!SweepEstimate(store: store, keepDays: 30, now: now).canAdjustDays)
        let root = UUID()
        store.add([
            artifact(rootID: root, path: "projects/project/\(sessionID).jsonl", ageDays: 0.5, active: true),
            Artifact(agent: .claudeCode, rootID: root, url: URL(fileURLWithPath: "/synthetic/cache/a"), relativePath: "cache/a",
                classification: .init(category: .cache, safety: .safe, ruleID: "claude.cache.v1", reason: "Synthetic"),
                activity: .notApplicable, sizeBytes: 50, modifiedAt: now.addingTimeInterval(-10 * 86_400), fingerprint: nil),
        ])
        let estimate = SweepEstimate(store: store, keepDays: 1, now: now)
        #expect(!estimate.canAdjustDays)
        #expect(estimate.maximumKeepDays == 1)
        #expect(estimate.conversations.count == 0)
        #expect(estimate.safeFiles.bytes == 50)
    }

    @Test func histogramIsBoundedAndSummariesDoNotMergeAcrossRoots() {
        var store = ScanResultStore(maxItemsPerGroup: 1)
        for root in [UUID(), UUID()] {
            store.add([artifact(rootID: root, path: "projects/project/\(sessionID).jsonl", ageDays: 2_000)])
        }
        let sessions = store.sessions(agent: .claudeCode)
        #expect(sessions.count == 2)
        #expect(Set(sessions.map(\.id)).count == 2)
        let estimate = SweepEstimate(store: store, keepDays: 30, now: now)
        #expect(estimate.weeks.count == 26)
        #expect(estimate.weeks.reduce(0) { $0 + $1.total.count } == 2)
        #expect(estimate.conversations.count == 2)
        #expect(store.retainedItems.count == 1)
    }

    @Test func timelineMatchesWeeklyBoundariesAndRoundTripsEveryDay() {
        for age in [1.0, 2, 6.5, 7, 7.1, 14, 30, 120, 175, 182, 2_000] {
            var store = ScanResultStore()
            store.add([artifact(rootID: UUID(), path: "projects/project/\(sessionID).jsonl", ageDays: age)])
            let estimate = SweepEstimate(store: store, keepDays: 1, now: now)
            #expect(estimate.weeks.count == min(26, (estimate.maximumKeepDays - 1) / 7 + 1))
            #expect(estimate.weeks.reduce(0) { $0 + $1.total.count } == 1)
            #expect(estimate.timelinePosition(keepDays: 1) < 1)
            #expect(estimate.keepDays(atTimelinePosition: estimate.timelinePosition(keepDays: 1)) == 1)
            #expect(abs(estimate.timelinePosition(keepDays: estimate.maximumKeepDays)) < 0.000001)
            var previous = 1.0
            for days in 1...estimate.maximumKeepDays {
                let position = estimate.timelinePosition(keepDays: days)
                #expect(position >= 0 && position <= previous)
                #expect(estimate.keepDays(atTimelinePosition: position) == days)
                previous = position
            }
            for week in 1..<estimate.weeks.count {
                let expected = 1 - Double(week) / Double(estimate.weeks.count)
                #expect(abs(estimate.timelinePosition(keepDays: week * 7) - expected) < 0.000001)
            }
            #expect(estimate.keepDays(atTimelinePosition: -1) == estimate.maximumKeepDays)
            #expect(estimate.keepDays(atTimelinePosition: 2) == 1)
            #expect(estimate.keepDays(atTimelinePosition: .nan) == estimate.maximumKeepDays)
        }
    }

    @Test func orphanFilesRemainInSafeTreeAndNeverBecomeConversations() {
        var store = ScanResultStore()
        let file = artifact(rootID: UUID(), path: "file-history/\(sessionID)/checkpoint", ageDays: 10, safety: .safe)
        store.add([file])
        #expect(SweepEstimate(store: store, keepDays: 1, now: now).conversations.count == 0)
        #expect(store.fileTreeTotal(agent: .claudeCode, safeties: [.safe], category: .sessionRelated).count == 1)
        #expect(store.sessions(agent: .claudeCode).first?.parts[.fileHistory]?.count == 1)
    }
}
