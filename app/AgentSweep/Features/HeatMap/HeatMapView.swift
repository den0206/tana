import AgentSweepCore
import SwiftUI

struct HeatMapView: View {
    @Environment(AppModel.self) private var model
    @State private var year = Calendar(identifier: .gregorian).component(.year, from: Date())
    @State private var agent: AgentID?
    @State private var selectedDate: Date?

    private var data: HeatMapData { model.results.heatMap }
    private var measuredYears: [Int] { data.measuredYears(agent: agent) }
    private var displayedYear: Int? { measuredYears.contains(year) ? year : measuredYears.first }
    private var days: [HeatMapDay] { displayedYear.map { data.days(in: $0) } ?? [] }
    /// Agents in the current filter that have a granted folder.
    private var grantedAgents: [AgentID] {
        AgentID.allCases.filter { value in (agent == nil || value == agent) && model.grantedRoots.contains { $0.agent == value } }
    }
    private var hasScanResults: Bool {
        agent.map { model.lastCompletion[$0] != nil } ?? !model.lastCompletion.isEmpty
    }
    private var completion: ScanCompletion {
        ScanCompletion.combined(AgentID.allCases.filter { agent == nil || $0 == agent }.compactMap { model.lastCompletion[$0] })
    }

    var body: some View {
        let days = days
        let total = days.reduce(Int64(0)) { $0 + $1.total(agent: agent).bytes }
        let ranked = days.filter { $0.total(agent: agent).bytes > 0 }.sorted {
            let lhs = $0.total(agent: agent).bytes, rhs = $1.total(agent: agent).bytes
            return lhs == rhs ? $0.date < $1.date : lhs > rhs
        }
        let selected = days.first { $0.date == selectedDate } ?? days.last
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                status
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("HeatMap").font(.system(size: 29, weight: .semibold))
                        Text("See when the data still on this Mac was last updated.").foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    if let displayedYear {
                        Picker("Year", selection: Binding(get: { displayedYear }, set: { year = $0 })) {
                            ForEach(measuredYears, id: \.self) { value in
                                Text(verbatim: String(value)).tag(value)
                            }
                        }.fixedSize()
                    }
                }
                if grantedAgents.isEmpty {
                    notice("Grant folder access in Overview to see your HeatMap.")
                } else if !model.isScanning, grantedAgents.contains(where: { model.lastCompletion[$0] == nil }) {
                    notice("Scan your agents in Overview to see your HeatMap.")
                }
                if !model.isScanning, hasScanResults, completion != .complete {
                    WarningBanner(text: partialNote)
                }
                HStack(spacing: 14) {
                    HeatMapMetric(title: "Data updated in this year", value: total.fileSize,
                        detail: agent?.displayName ?? String(localized: "All agents"))
                    HeatMapMetric(title: "Largest day", value: ranked.first.map { $0.total(agent: agent).bytes.fileSize } ?? "—",
                        detail: ranked.first.map { dateLabel($0.date) } ?? String(localized: "No data"))
                    HeatMapMetric(title: "Days with data", value: String(localized: "\(ranked.count) days"),
                        detail: String(localized: "Counts days with remaining data"))
                }
                heatMap(days: days)
                HStack(alignment: .top, spacing: 20) {
                    dayDetail(selected)
                    ranking(Array(ranked.prefix(4)))
                }
                Text("Logical sizes of scanned files. No historical usage snapshots are saved.")
                    .font(.system(size: 11)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 48).padding(.top, 28).padding(.bottom, 30)
        }
        .onChange(of: displayedYear) { selectedDate = nil }
        .onChange(of: agent) { selectedDate = nil }
    }

    private func dateLabel(_ date: Date) -> String {
        heatMapDateLabel(date, calendar: data.calendar)
    }

    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(model.isScanning ? Palette.orange : !hasScanResults ? Palette.grey : completion == .complete ? Palette.green : Palette.orange)
                .frame(width: 7, height: 7).accessibilityHidden(true)
            if model.isScanning {
                Text("Scanning… Partial results").fontWeight(.semibold)
            } else if !hasScanResults {
                Text("Ready to scan")
            } else if let date = model.lastScanAt {
                Text("Last scan: \(date.shortDay) \(date.clock)")
            } else {
                Text("Ready to scan")
            }
            Spacer()
        }.font(.system(size: 12)).foregroundStyle(Palette.muted)
    }

    private var partialNote: String {
        if completion == .cancelled { return String(localized: "The scan was cancelled, so results cover only what was read.") }
        let reasons: String
        if case .incomplete(let stops) = completion { reasons = stops.map(\.message).joined(separator: " ") }
        else { reasons = "" }
        return String(localized: "The HeatMap covers only files read by the scan. Unread files are not included.") + (reasons.isEmpty ? "" : " " + reasons)
    }

    private func notice(_ message: LocalizedStringKey) -> some View {
        HStack {
            Text(message).foregroundStyle(Palette.muted)
            Spacer()
            Button("Overview") { model.selectedRoute = .overview }.buttonStyle(SweepButtonStyle(height: 32, size: 12))
        }.padding(16).paperCard()
    }

    private func heatMap(days: [HeatMapDay]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Daily accumulation").fontWeight(.semibold)
                    Text("Darker squares mean more remaining data was updated that day.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 12)
                HStack(spacing: 2) {
                    filterButton(nil)
                    ForEach(AgentID.allCases) { filterButton($0) }
                }.padding(3).background(Palette.hair, in: .rect(cornerRadius: 8))
            }
            if let displayedYear {
                HeatMapCalendar(data: data, year: displayedYear, days: days, agent: agent, selected: selectedDate ?? days.last?.date) {
                    selectedDate = $0
                }
            } else {
                Text("No data for this year and agent.").foregroundStyle(Palette.muted).padding(.vertical, 24)
            }
            HStack {
                if let first = days.first, let last = days.last {
                    Text("\(dateLabel(first.date)) — \(dateLabel(last.date))")
                }
                Spacer()
                HStack(spacing: 5) {
                    Text("0")
                    ForEach(0..<5) { level in
                        RoundedRectangle(cornerRadius: 2).fill(heatMapColors[level]).frame(width: 11, height: 11)
                    }
                    Text("300 MB+")
                }.accessibilityElement(children: .ignore)
                    .accessibilityLabel("Color scale: 0, under 50 MB, under 150 MB, under 300 MB, 300 MB or more")
            }.font(.system(size: 11)).foregroundStyle(Palette.muted)
            Rectangle().fill(Palette.hair).frame(height: 1)
            VStack(alignment: .leading, spacing: 5) {
                Text("Current files are grouped by their last modification day, not historical usage or daily growth.")
                Text("Select a day to see the breakdown. Blank squares are future dates or outside the selected year.")
                Text("The last 10 calendar years are shown, using the time zone at the start of the scan.")
                let excluded = data.excludedTotal(agent: agent)
                if excluded.count > 0 {
                    Text("Not plotted: \(excluded.bytes.fileSize) in \(excluded.count) files (missing dates or outside the displayed range).")
                }
            }.font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(3)
        }.padding(24).paperCard()
    }

    private func filterButton(_ value: AgentID?) -> some View {
        Button { agent = value } label: {
            Text(verbatim: value?.displayName ?? String(localized: "All agents"))
                .font(.system(size: 12, weight: agent == value ? .semibold : .regular))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(agent == value ? Palette.card : .clear, in: .rect(cornerRadius: 6))
        }.buttonStyle(.plain)
            .accessibilityAddTraits(agent == value ? .isSelected : [])
    }

    private func dayDetail(_ day: HeatMapDay?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(day.map { dateLabel($0.date) } ?? String(localized: "No data")).fontWeight(.semibold)
                Text("Selected").font(.system(size: 10)).foregroundStyle(Palette.okInk)
                    .padding(.horizontal, 7).padding(.vertical, 4).background(Palette.okFill, in: .rect(cornerRadius: 5))
            }
            Text((day?.total(agent: agent).bytes ?? 0).fileSize)
                .font(.system(size: 29, weight: .semibold)).monospacedDigit()
            Text("\(agent?.displayName ?? String(localized: "All agents")) · Remaining data updated on this day")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            let total = day?.total().bytes ?? 0
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(AgentID.allCases) { value in
                        let bytes = day?.total(agent: value).bytes ?? 0
                        Rectangle().fill(agentColor(value)).frame(width: total > 0 ? geometry.size.width * Double(bytes) / Double(total) : 0)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).background(Palette.chip).clipShape(.capsule)
            }.frame(height: 8).accessibilityHidden(true)
            ForEach(AgentID.allCases) { value in
                VStack(spacing: 12) {
                    Rectangle().fill(Palette.hair).frame(height: 1)
                    HStack(spacing: 8) {
                        AgentBadge(agent: value).accessibilityHidden(true)
                        Text(verbatim: value.displayName)
                        Spacer()
                        Text((day?.total(agent: value).bytes ?? 0).fileSize).fontWeight(.semibold).monospacedDigit()
                    }.font(.system(size: 12))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24).paperCard()
    }

    private func ranking(_ days: [HeatMapDay]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Largest days").fontWeight(.semibold)
            Text("Compared within the selected year and agent").font(.system(size: 11)).foregroundStyle(Palette.muted)
            if days.isEmpty {
                Text("No data for this year and agent.").foregroundStyle(Palette.muted).padding(.vertical, 24)
            }
            ForEach(days) { day in
                HStack(spacing: 10) {
                    Button { selectedDate = day.date } label: {
                        Text(dateLabel(day.date)).underline().lineLimit(1)
                    }.buttonStyle(.plain)
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).fill(Palette.chip).frame(width: 64, height: 5)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(heatMapColors[3])
                                .frame(width: 64 * Double(day.total(agent: agent).bytes) / Double(days.first!.total(agent: agent).bytes), height: 5)
                        }.accessibilityHidden(true)
                    Text(day.total(agent: agent).bytes.fileSize).fontWeight(.semibold).monospacedDigit()
                }.font(.system(size: 12)).padding(.vertical, 10).hairline()
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24).paperCard()
    }
}

private let heatMapColors: [Color] = [Color(hex: 0xeeede7), Color(hex: 0xe2efc9), Color(hex: 0xbbdb87), Color(hex: 0x8fbc48), Color(hex: 0x578820)]

private func agentColor(_ agent: AgentID) -> Color {
    agent == .claudeCode ? Color(hex: 0x8fbc48) : Color(hex: 0xc9dd9e)
}

private func heatMapDateLabel(_ date: Date, calendar: Calendar) -> String {
    date.formatted(Date.FormatStyle(date: .complete, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
}

private struct HeatMapMetric: View {
    let title: LocalizedStringKey
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.system(size: 12)).foregroundStyle(Palette.muted)
            Text(value).font(.system(size: 30, weight: .semibold)).monospacedDigit()
            Text(detail).font(.system(size: 11)).foregroundStyle(Palette.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22).paperCard()
    }
}

private struct HeatMapCalendar: View {
    let data: HeatMapData
    let year: Int
    let days: [HeatMapDay]
    let agent: AgentID?
    let selected: Date?
    let select: (Date) -> Void

    var body: some View {
        let dates = data.gridDates(in: year)
        let weeks = stride(from: 0, to: dates.count, by: 7).map { Array(dates[$0..<($0 + 7)]) }
        let lookup = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0) })
        GeometryReader { geometry in
            let width = max(760, geometry.size.width)
            let side = min(17, (width - 29 - Double(max(0, weeks.count - 1)) * 4) / Double(max(1, weeks.count)))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 9) {
                    VStack(spacing: 4) {
                        Color.clear.frame(height: 24)
                        ForEach(1...7, id: \.self) { weekday in
                            Text([2, 4, 6].contains(weekday) ? data.calendar.veryShortStandaloneWeekdaySymbols[weekday - 1] : "")
                                .font(.system(size: 10)).foregroundStyle(Palette.muted).frame(width: 20, height: side)
                        }
                    }.accessibilityHidden(true)
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(weeks, id: \.first) { week in
                            VStack(spacing: 4) {
                                Color.clear.frame(width: side, height: 24)
                                    .overlay(alignment: .topLeading) {
                                        if let first = week.first(where: { data.calendar.component(.year, from: $0) == year && data.calendar.component(.day, from: $0) == 1 }) {
                                            Text(first.formatted(Date.FormatStyle(calendar: data.calendar, timeZone: data.calendar.timeZone).month(.abbreviated)))
                                                .font(.system(size: 10)).foregroundStyle(Palette.muted).fixedSize()
                                        }
                                    }
                                ForEach(week, id: \.self) { date in
                                    if let day = lookup[date] {
                                        Button { select(date) } label: {
                                            RoundedRectangle(cornerRadius: 3).fill(heatMapColors[day.level(agent: agent)])
                                                .overlay {
                                                    if selected == date {
                                                        RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.ink, lineWidth: 2)
                                                    }
                                                }
                                                .frame(width: side, height: side)
                                        }.buttonStyle(.plain)
                                            .help("\(heatMapDateLabel(date, calendar: data.calendar)) · \(day.total(agent: agent).bytes.fileSize)")
                                            .accessibilityLabel("\(heatMapDateLabel(date, calendar: data.calendar)), \(day.total(agent: agent).bytes.fileSize)")
                                            .accessibilityAddTraits(selected == date ? .isSelected : [])
                                    } else {
                                        RoundedRectangle(cornerRadius: 3).fill(Palette.paper).frame(width: side, height: side)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                        }
                    }
                }.padding(.vertical, 4)
            }
        }.frame(height: 180)
    }
}
