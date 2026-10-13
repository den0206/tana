import Foundation

public struct SessionAgeBucket: Identifiable, Sendable {
    public let week: Int
    public var id: Int { week }
    public var total = ScanTotal()
}

/// Snapshot of scan aggregates. The review plan, not this estimate, determines what can move.
public struct SweepEstimate: Sendable {
    public let conversations: ScanTotal
    public let safeFiles: ScanTotal
    public let maximumKeepDays: Int
    /// Latest change of the oldest conversation, for the slider's far-end label.
    public let oldest: Date?
    public let canAdjustDays: Bool
    public let weeks: [SessionAgeBucket]

    public var bytes: Int64 { conversations.bytes + safeFiles.bytes }

    /// Left is oldest, right is today. Each weekly bucket has the same display width.
    public func timelinePosition(keepDays: Int) -> Double {
        let days = min(max(1, keepDays), maximumKeepDays)
        let week = min(weeks.count - 1, days / 7)
        let lower = week * 7
        let upper = week == weeks.count - 1 ? maximumKeepDays : (week + 1) * 7
        let fraction = Double(days - lower) / Double(max(1, upper - lower))
        return Double(weeks.count - week) / Double(weeks.count) - fraction / Double(weeks.count)
    }

    public func keepDays(atTimelinePosition position: Double) -> Int {
        guard position.isFinite else { return maximumKeepDays }
        let offset = (1 - min(max(0, position), 1)) * Double(weeks.count)
        let week = min(weeks.count - 1, Int(offset))
        let lower = week * 7
        let upper = week == weeks.count - 1 ? maximumKeepDays : (week + 1) * 7
        let days = Int((Double(lower) + (offset - Double(week)) * Double(upper - lower)).rounded())
        return min(max(1, days), maximumKeepDays)
    }

    public init(store: ScanResultStore, keepDays: Int, now: Date = Date()) {
        let sessions = AgentID.allCases.flatMap { store.sessions(agent: $0) }.filter { $0.transcript != nil }
        let oldest = sessions.compactMap(\.modifiedAt).min()
        self.oldest = oldest
        let age = oldest.map { max(0, now.timeIntervalSince($0) / 86_400) } ?? 0
        maximumKeepDays = max(1, Int(ceil(age)))
        canAdjustDays = age > 1
        conversations = sessions.filter { $0.isOlder(thanDays: keepDays, now: now) }.reduce(into: ScanTotal()) {
            $0.count += 1
            $0.bytes += $1.bytes
        }
        safeFiles = store.groupedTotal(safeties: [.safe])
        // At most 26 bars; the last also covers older weeks. No unbounded series for old imports.
        var buckets = (0..<min(26, max(1, (maximumKeepDays - 1) / 7 + 1))).map { SessionAgeBucket(week: $0) }
        for session in sessions {
            guard let modified = session.modifiedAt else { continue }
            let week = min(buckets.count - 1, max(0, Int(now.timeIntervalSince(modified) / (7 * 86_400))))
            buckets[week].total.count += 1
            buckets[week].total.bytes += session.bytes
        }
        weeks = buckets.reversed()
    }
}
