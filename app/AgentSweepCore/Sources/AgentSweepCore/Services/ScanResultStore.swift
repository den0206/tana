import Foundation

public struct ScanTotalKey: Hashable, Sendable {
    public let agent: AgentID
    public let category: ArtifactCategory
    public let safety: SafetyLevel
    public let awaitingActivityCheck: Bool
}

public struct ScanTotal: Sendable, Equatable {
    public var count = 0
    public var bytes: Int64 = 0
}

private struct ItemGroupKey: Hashable, Sendable {
    let agent: AgentID
    let safety: SafetyLevel
}

/// Aggregates every scanned artifact but retains only the largest `maxItemsPerGroup` per agent and
/// safety level (design §3.2), so small Safe items are not crowded out by large sessions.
/// Totals are keyed by enum values, so their size is bounded regardless of input size.
public struct ScanResultStore: Sendable {
    public private(set) var totals: [ScanTotalKey: ScanTotal] = [:]
    private var groups: [ItemGroupKey: [Artifact]] = [:]
    private let maxItemsPerGroup: Int

    public init(maxItemsPerGroup: Int = ResourceLimits.standard.maxResultItemsPerGroup) {
        self.maxItemsPerGroup = maxItemsPerGroup
    }

    public var aggregatedCount: Int { totals.values.reduce(0) { $0 + $1.count } }

    public var retainedItems: [Artifact] { groups.values.flatMap { $0 } }

    public var omittedItemCount: Int { aggregatedCount - groups.values.reduce(0) { $0 + $1.count } }

    public func items(agent: AgentID, safety: SafetyLevel) -> [Artifact] {
        groups[ItemGroupKey(agent: agent, safety: safety)] ?? []
    }

    public mutating func add(_ artifacts: [Artifact]) {
        guard !artifacts.isEmpty else { return }
        var touched: Set<ItemGroupKey> = []
        for artifact in artifacts {
            let key = ScanTotalKey(
                agent: artifact.agent, category: artifact.classification.category, safety: artifact.effectiveSafety,
                awaitingActivityCheck: artifact.isAwaitingActivityCheck)
            totals[key, default: ScanTotal()].count += 1
            totals[key, default: ScanTotal()].bytes += artifact.sizeBytes

            let group = ItemGroupKey(agent: artifact.agent, safety: artifact.effectiveSafety)
            groups[group, default: []].append(artifact)
            touched.insert(group)
        }
        for group in touched {
            groups[group]?.sort { $0.sizeBytes > $1.sizeBytes }
            if let count = groups[group]?.count, count > maxItemsPerGroup {
                groups[group]?.removeSubrange(maxItemsPerGroup...)
            }
        }
    }

    /// Drops one agent's results before that agent is scanned again.
    public mutating func removeAll(agents: Set<AgentID>) {
        totals = totals.filter { !agents.contains($0.key.agent) }
        groups = groups.filter { !agents.contains($0.key.agent) }
    }

    public func total(
        agent: AgentID? = nil, safety: SafetyLevel? = nil, awaitingActivityCheck: Bool? = nil,
        category: ArtifactCategory? = nil
    ) -> ScanTotal {
        total(agent: agent, safeties: safety.map { [$0] }, awaitingActivityCheck: awaitingActivityCheck, category: category)
    }

    public func total(
        agent: AgentID? = nil, safeties: Set<SafetyLevel>?, awaitingActivityCheck: Bool? = nil,
        category: ArtifactCategory? = nil
    ) -> ScanTotal {
        totals.reduce(into: ScanTotal()) { result, entry in
            guard agent == nil || entry.key.agent == agent, safeties?.contains(entry.key.safety) ?? true,
                awaitingActivityCheck == nil || entry.key.awaitingActivityCheck == awaitingActivityCheck,
                category == nil || entry.key.category == category
            else { return }
            result.count += entry.value.count
            result.bytes += entry.value.bytes
        }
    }
}
