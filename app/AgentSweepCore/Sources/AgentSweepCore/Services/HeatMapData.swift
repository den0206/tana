import Foundation

public struct HeatMapDay: Identifiable, Sendable {
    public var id: Date { date }
    public let date: Date
    public var agents: [AgentID: ScanTotal] = [:]

    public func total(agent: AgentID? = nil) -> ScanTotal {
        agents.reduce(into: ScanTotal()) { result, entry in
            guard agent == nil || agent == entry.key else { return }
            result.count += entry.value.count
            result.bytes += entry.value.bytes
        }
    }

    public func level(agent: AgentID? = nil) -> Int {
        switch total(agent: agent).bytes {
        case ...0: 0
        case ..<50_000_000: 1
        case ..<150_000_000: 2
        case ..<300_000_000: 3
        default: 4
        }
    }
}

/// In-memory, per-file modification-day aggregates; no paths or conversation contents.
/// At most 366 days × 10 years × AgentID.allCases.count buckets, independent of file count.
public struct HeatMapData: Sendable {
    public let calendar: Calendar
    public private(set) var today: Date
    public private(set) var years: [Int]
    private var firstDay: Date
    private var buckets: [Date: HeatMapDay] = [:]
    private var excluded: [AgentID: ScanTotal] = [:]

    public init(now: Date = Date(), timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        (today, years, firstDay) = Self.range(now: now, calendar: calendar)
    }

    private static func range(now: Date, calendar: Calendar) -> (Date, [Int], Date) {
        let year = calendar.component(.year, from: now)
        let years = Array(((year - ResourceLimits.heatMapYears + 1)...year).reversed())
        return (calendar.startOfDay(for: now), years, calendar.date(from: DateComponents(year: years.last!, month: 1, day: 1))!)
    }

    mutating func add(_ artifact: Artifact) {
        guard let date = artifact.modifiedAt else {
            exclude(artifact)
            return
        }
        let day = calendar.startOfDay(for: date)
        guard day >= firstDay, day <= today else {
            exclude(artifact)
            return
        }
        var bucket = buckets[day] ?? HeatMapDay(date: day)
        bucket.agents[artifact.agent, default: ScanTotal()].count += 1
        bucket.agents[artifact.agent, default: ScanTotal()].bytes += artifact.sizeBytes
        buckets[day] = bucket
    }

    private mutating func exclude(_ artifact: Artifact) {
        excluded[artifact.agent, default: ScanTotal()].count += 1
        excluded[artifact.agent, default: ScanTotal()].bytes += artifact.sizeBytes
    }

    /// Also moves the date range to `now`: a rescan of one agent keeps the other's buckets,
    /// so the range would otherwise stay at the day this value was created.
    mutating func removeAll(agents: Set<AgentID>, now: Date = Date()) {
        (today, years, firstDay) = Self.range(now: now, calendar: calendar)
        for date in Array(buckets.keys) {
            for agent in agents { buckets[date]?.agents[agent] = nil }
            if date < firstDay || date > today {
                for (agent, total) in buckets[date]?.agents ?? [:] {
                    excluded[agent, default: ScanTotal()].count += total.count
                    excluded[agent, default: ScanTotal()].bytes += total.bytes
                }
                buckets[date] = nil
            } else if buckets[date]?.agents.isEmpty == true {
                buckets[date] = nil
            }
        }
        for agent in agents { excluded[agent] = nil }
    }

    public func excludedTotal(agent: AgentID? = nil) -> ScanTotal {
        excluded.reduce(into: ScanTotal()) { result, entry in
            guard agent == nil || agent == entry.key else { return }
            result.count += entry.value.count
            result.bytes += entry.value.bytes
        }
    }

    /// Only years containing scanned files for the current agent filter, newest first.
    public func measuredYears(agent: AgentID? = nil) -> [Int] {
        Set(buckets.values.lazy.filter { $0.total(agent: agent).count > 0 }
            .map { calendar.component(.year, from: $0.date) }).filter(years.contains).sorted(by: >)
    }

    public func days(in year: Int) -> [HeatMapDay] {
        guard years.contains(year),
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
            let end = calendar.date(byAdding: .year, value: 1, to: start)
        else { return [] }
        var result: [HeatMapDay] = []
        var date = start
        while date < end, date <= today {
            result.append(buckets[date] ?? HeatMapDay(date: date))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            // Where DST skips midnight, adding a day lands on 01:00 and would stay there.
            date = calendar.startOfDay(for: next)
        }
        return result
    }

    /// Sunday-first whole weeks, including padding outside the year and future dates.
    public func gridDates(in year: Int) -> [Date] {
        guard years.contains(year),
            let first = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
            let end = calendar.date(byAdding: .year, value: 1, to: first),
            let start = calendar.date(byAdding: .day, value: 1 - calendar.component(.weekday, from: first), to: first)
        else { return [] }
        let count = calendar.dateComponents([.day], from: start, to: end).day ?? 0
        return (0..<((count + 6) / 7 * 7)).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}
