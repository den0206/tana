import Foundation

public enum CleanupBatchStep: Sendable, Equatable {
    case result(agent: AgentID, unitID: String, outcome: CleanupOutcome)
    case finished
}

/// One review, sequential agent runs. Failure or Stop prevents every remaining move across agents.
/// Each underlying plan keeps its own preflight checks, resource budget, and restore record.
public actor CleanupBatchSession {
    public private(set) var trashed: [AgentID: [TrashedItem]] = [:]
    private let plans: [AgentID: CleanupPlan]
    private let groupIDs: Set<CleanupGroup.ID>
    private let roots: [AuthorizedRoot]
    private let providers: [AgentID: any AgentProvider]
    private let trash: CleanupSession.Trash
    private let allowUnverified: Bool
    private var pending: [AgentID]
    private var current: CleanupSession?
    private var currentAgent: AgentID?
    private var stopped = false

    public init(
        plans: [AgentID: CleanupPlan], groupIDs: Set<CleanupGroup.ID>, roots: [AuthorizedRoot],
        providers: [AgentID: any AgentProvider], trash: @escaping CleanupSession.Trash = TrashService.moveToTrash,
        allowUnverified: Bool = false
    ) {
        self.plans = plans
        self.groupIDs = groupIDs
        self.roots = roots
        self.providers = providers
        self.trash = trash
        self.allowUnverified = allowUnverified
        pending = AgentID.allCases.filter { plans[$0] != nil }
    }

    public func next() async -> CleanupBatchStep {
        while true {
            if Task.isCancelled { await cancel() }
            if current == nil {
                guard !pending.isEmpty else { return .finished }
                let agent = pending.removeFirst()
                guard let plan = plans[agent] else { continue }
                let session = CleanupSession(
                    plan: plan, groupIDs: groupIDs, roots: roots.filter { $0.agent == agent },
                    providers: providers, trash: trash, allowUnverified: allowUnverified)
                current = session
                currentAgent = agent
            }
            guard let current, let agent = currentAgent else { return .finished }
            if stopped { await current.cancel() }
            switch await current.next() {
            case .result(let id, let outcome):
                if case .failed = outcome { stopped = true }
                return .result(agent: agent, unitID: id, outcome: outcome)
            case .finished:
                trashed[agent] = await current.trashed
                self.current = nil
                currentAgent = nil
            }
        }
    }

    public func cancel() async {
        stopped = true
        await current?.cancel()
    }
}
