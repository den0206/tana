import Foundation

extension ScanResultStore {
    /// Every dedicated file shares its conversation or orphan bundle's activity state.
    public func displaySafety(for artifact: Artifact) -> SafetyLevel {
        session(for: artifact)?.safety ?? artifact.effectiveSafety
    }

    /// Group this file moves in, if it can be ticked on its own.
    public func cleanupGroupID(for artifact: Artifact, providers: [AgentID: any AgentProvider]) -> CleanupGroup.ID? {
        guard ![SafetyLevel.inUse, .protected].contains(displaySafety(for: artifact)) else { return nil }
        return CleanupPlanner.groupID(for: artifact, providers: providers)
    }
}

/// What one agent's review starts from (design §48): which files are planned, and which planned
/// conversations start selected.
public struct CleanupSelection: Sendable {
    public enum Mode: Sendable, Equatable {
        /// Overview: conversations older than the kept days, plus Safe items. Never inherits ticks.
        case sweep(keepDays: Int)
        /// Agent page: the ticked groups, or every Safe item when nothing is ticked.
        case manual(ticked: Set<CleanupGroup.ID>)
    }

    public let mode: Mode
    public let now: Date

    public init(mode: Mode, now: Date = Date()) {
        self.mode = mode
        self.now = now
    }

    private var ticked: Set<CleanupGroup.ID>? {
        if case .manual(let ticked) = mode, !ticked.isEmpty { ticked } else { nil }
    }

    /// Unverified files enter only through explicit ticks.
    public var includesUnverified: Bool { ticked != nil }

    /// True when the review lists every Safe item rather than only ticked ones.
    public var coversAllSafeItems: Bool { ticked == nil }

    /// Artifacts to plan for one agent.
    public func candidates(
        agent: AgentID, store: ScanResultStore, providers: [AgentID: any AgentProvider]
    ) -> [Artifact] {
        // Summaries retain all bounded session transcripts, not just the 500 largest files.
        let transcripts = store.sessions(agent: agent).filter { session in
            guard session.safety == .review, let transcript = session.transcript else { return false }
            if case .sweep(let days) = mode { return session.isOlder(thanDays: days, now: now) }
            guard let ticked else { return true }
            return store.cleanupGroupID(for: transcript, providers: providers).map(ticked.contains) == true
        }.compactMap(\.transcript)
        let files = store.retainedItems.filter { artifact in
            guard artifact.agent == agent, !artifact.classification.isConversation,
                let id = store.cleanupGroupID(for: artifact, providers: providers)
            else { return false }
            guard let ticked else { return artifact.effectiveSafety == .safe }
            return ticked.contains(id)
        }
        return files + transcripts
    }

    /// Conversations listed only as unselected options: every one on the agent page without ticks.
    /// They are planned after the Safe items the review starts with (`CleanupPlanner.plan`).
    public func plansLast(_ artifact: Artifact) -> Bool {
        guard case .manual = mode, ticked == nil else { return false }
        return artifact.isCleanableConversation
    }

    /// Planned conversations that start unselected. Conversations are never selected by default on
    /// the agent page; the Overview selects those older than the kept days.
    public func initiallyDeselected(in plan: CleanupPlan) -> Set<CleanupGroup.ID> {
        Set(plan.groups.filter(\.isConversation).filter { group in
            switch mode {
            case .sweep(let days):
                !(group.modifiedAt.map { $0 < now.addingTimeInterval(-Double(max(1, days)) * 86_400) } ?? false)
            case .manual(let ticked):
                !ticked.contains(group.id)
            }
        }.map(\.id))
    }
}
