import Foundation
import Testing
@testable import AgentSweepCore

@Suite struct HeatMapTests {
    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func artifact(agent: AgentID = .claudeCode, bytes: Int64 = 10, modified: Date?, safety: SafetyLevel = .safe, active: Bool = false) -> Artifact {
        Artifact(agent: agent, rootID: UUID(), url: URL(fileURLWithPath: "/synthetic/cache/item"), relativePath: "cache/item",
            classification: .init(category: .cache, safety: safety, ruleID: "synthetic", reason: "Synthetic"),
            activity: active ? .active : .notApplicable, sizeBytes: bytes, modifiedAt: modified, fingerprint: nil)
    }

    @Test func aggregatesEveryFileDespiteRetainedItemLimitAndResetsOnlyRescannedAgent() {
        var store = ScanResultStore(maxItemsPerGroup: 1)
        let now = Date()
        store.add([artifact(bytes: 10, modified: now), artifact(bytes: 20, modified: now),
            artifact(agent: .codex, bytes: 40, modified: now), artifact(modified: nil)])
        let year = store.heatMap.years.first!
        let days = store.heatMap.days(in: year)
        #expect(days.reduce(Int64(0)) { $0 + $1.total().bytes } == 70)
        #expect(store.retainedItems.count == 2)
        #expect(store.heatMap.excludedTotal().bytes == 10)
        store.removeAll(agents: [.claudeCode])
        #expect(store.heatMap.days(in: year).reduce(Int64(0)) { $0 + $1.total().bytes } == 40)
        #expect(store.heatMap.excludedTotal().count == 0)
        store.add([artifact(bytes: 5, modified: now)])
        #expect(store.heatMap.days(in: year).reduce(Int64(0)) { $0 + $1.total().bytes } == 45)
    }

    @Test func localDayAndPerAgentTotalsIncludeProtectedAndActiveFiles() throws {
        var data = HeatMapData(now: date("2026-10-14T04:00:00Z"), timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        data.add(artifact(bytes: 50_000_000, modified: date("2026-10-13T14:59:59Z"), safety: .protected))
        data.add(artifact(agent: .codex, bytes: 150_000_000, modified: date("2026-10-13T15:00:00Z"), active: true))
        let yesterday = try #require(data.days(in: 2026).first { data.calendar.component(.day, from: $0.date) == 13 && data.calendar.component(.month, from: $0.date) == 10 })
        let today = try #require(data.days(in: 2026).last)
        #expect(yesterday.total(agent: .claudeCode).bytes == 50_000_000)
        #expect(today.total(agent: .codex).bytes == 150_000_000)
        #expect(today.total(agent: .claudeCode).bytes == 0)
        #expect(yesterday.level() == 2)
        #expect(today.level() == 3)
    }

    @Test func leapYearsPaddingAndDSTHaveOneCellPerCalendarDay() {
        let data = HeatMapData(now: date("2026-10-14T04:00:00Z"), timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        #expect(data.days(in: 2024).count == 366)
        #expect(data.days(in: 2025).count == 365)
        #expect(data.days(in: 2026).count == 286)
        for year in data.years {
            let grid = data.gridDates(in: year)
            #expect(grid.count % 7 == 0)
            #expect(grid.count <= 378)
            #expect(Set(grid).count == grid.count)
            #expect(data.calendar.component(.weekday, from: grid.first!) == 1)
            #expect(Set(data.days(in: year).map(\.date)).isSubset(of: Set(grid)))
        }
        #expect(data.days(in: 2016).isEmpty)
    }

    @Test func unknownOldAndFutureDatesAreExplicitlyExcludedAndStorageIsBounded() {
        var data = HeatMapData(now: date("2026-10-14T04:00:00Z"), timeZone: TimeZone(secondsFromGMT: 0)!)
        data.add(artifact(modified: nil))
        data.add(artifact(modified: date("2016-12-31T23:59:59Z")))
        data.add(artifact(agent: .codex, bytes: 20, modified: date("2026-10-15T00:00:00Z")))
        #expect(data.years == Array((2017...2026).reversed()))
        #expect(data.excludedTotal().bytes == 40)
        #expect(data.excludedTotal().count == 3)
        #expect(data.excludedTotal(agent: .claudeCode).count == 2)
        for day in data.days(in: 2024) {
            for _ in 0..<3 { data.add(artifact(modified: day.date)) }
        }
        #expect(data.days(in: 2024).filter { $0.total().bytes > 0 }.count == 366)
        #expect(data.days(in: 2024).reduce(0) { $0 + $1.total().count } == 1098)
        data.removeAll(agents: [.claudeCode])
        #expect(data.days(in: 2024).allSatisfy { $0.total().count == 0 })
        #expect(data.excludedTotal().bytes == 20)
    }

    @Test func yearChoicesOnlyIncludeMeasuredYearsForSelectedAgent() {
        var data = HeatMapData(now: date("2026-10-14T04:00:00Z"), timeZone: TimeZone(secondsFromGMT: 0)!)
        #expect(data.measuredYears().isEmpty)
        data.add(artifact(modified: nil))
        data.add(artifact(modified: date("2016-12-31T23:59:59Z")))
        #expect(data.measuredYears().isEmpty)
        data.add(artifact(bytes: 0, modified: date("2024-06-01T00:00:00Z")))
        data.add(artifact(agent: .codex, modified: date("2026-10-01T00:00:00Z")))
        data.add(artifact(modified: date("2024-07-01T00:00:00Z")))
        #expect(data.measuredYears() == [2026, 2024])
        #expect(data.measuredYears(agent: .claudeCode) == [2024])
        #expect(data.measuredYears(agent: .codex) == [2026])
        data.removeAll(agents: [.codex])
        #expect(data.measuredYears() == [2024])
        #expect(data.measuredYears(agent: .codex).isEmpty)
        data.removeAll(agents: [.claudeCode])
        #expect(data.measuredYears().isEmpty)
    }

    @Test func rescanOfOneAgentMovesTheRangeToTheCurrentDay() {
        var data = HeatMapData(now: date("2026-12-31T04:00:00Z"), timeZone: TimeZone(secondsFromGMT: 0)!)
        data.add(artifact(modified: date("2017-03-01T00:00:00Z")))
        data.add(artifact(agent: .codex, bytes: 40, modified: date("2026-12-31T01:00:00Z")))
        data.removeAll(agents: [.claudeCode], now: date("2027-01-01T03:00:00Z"))
        data.add(artifact(bytes: 5, modified: date("2027-01-01T02:00:00Z")))
        #expect(data.excludedTotal().count == 0)
        #expect(data.years.first == 2027)
        #expect(data.days(in: 2027).last?.total().bytes == 5)
        #expect(data.days(in: 2026).last?.total(agent: .codex).bytes == 40)
        #expect(data.measuredYears() == [2027, 2026])
    }

    @Test func yearRolloverMovesOtherAgentsExpiredBucketsToExcludedTotals() {
        var data = HeatMapData(now: date("2026-12-31T04:00:00Z"), timeZone: TimeZone(secondsFromGMT: 0)!)
        data.add(artifact(agent: .codex, bytes: 30, modified: date("2017-03-01T00:00:00Z")))
        data.add(artifact(agent: .codex, bytes: 40, modified: date("2026-12-31T01:00:00Z")))
        data.removeAll(agents: [.claudeCode], now: date("2027-01-01T03:00:00Z"))
        #expect(data.measuredYears(agent: .codex) == [2026])
        #expect(data.excludedTotal(agent: .codex).bytes == 30)
        #expect(data.excludedTotal(agent: .codex).count == 1)
        #expect(data.days(in: 2026).reduce(Int64(0)) { $0 + $1.total().bytes } == 40)
        data.removeAll(agents: [.claudeCode], now: date("2027-01-02T03:00:00Z"))
        #expect(data.excludedTotal(agent: .codex).bytes == 30)
        data.removeAll(agents: [.codex], now: date("2027-01-02T03:00:00Z"))
        #expect(data.excludedTotal().count == 0)
    }

    @Test func daysStayOnBucketKeysWhereDSTSkipsMidnight() {
        var data = HeatMapData(now: date("2025-12-31T12:00:00Z"), timeZone: TimeZone(identifier: "America/Santiago")!)
        data.add(artifact(modified: date("2025-10-10T12:00:00Z")))
        let days = data.days(in: 2025)
        #expect(days.count == 365)
        #expect(days.reduce(Int64(0)) { $0 + $1.total().bytes } == 10)
        #expect(Set(days.map(\.date)).isSubset(of: Set(data.gridDates(in: 2025))))
    }

    @Test func colorThresholdsAndZeroByteFiles() throws {
        var data = HeatMapData(now: date("2026-10-14T04:00:00Z"), timeZone: TimeZone(secondsFromGMT: 0)!)
        let sizes: [Int64] = [0, 1, 49_999_999, 50_000_000, 149_999_999, 150_000_000, 299_999_999, 300_000_000]
        for (index, size) in sizes.enumerated() {
            let day = data.calendar.date(byAdding: .day, value: -index, to: data.today)!
            data.add(artifact(bytes: size, modified: day))
        }
        let days = Array(data.days(in: 2026).suffix(8).reversed())
        #expect(days.map { $0.level() } == [0, 1, 1, 2, 2, 3, 3, 4])
        #expect(days.first?.total().count == 1)
    }
}
