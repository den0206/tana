import TanaCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var keepDays = 30

    var body: some View {
        // The chosen days survive a rescan; only the value in use is capped by the oldest conversation.
        let scanned = !model.lastCompletion.isEmpty && !model.isScanning
        let oldest = SweepEstimate(store: model.results, keepDays: keepDays).maximumKeepDays
        let days = scanned ? min(keepDays, oldest) : keepDays
        let estimate = SweepEstimate(store: model.results, keepDays: days)
        let completion = ScanCompletion.combined(Array(model.lastCompletion.values))
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ScanStatusRow(completion: completion)
                        if !model.isScanning, !model.lastCompletion.isEmpty, completion != .complete {
                            WarningBanner(text: partialNote(completion), radius: 12)
                        }
                        if model.grantedRoots.isEmpty {
                            FirstRunIntro()
                        } else {
                            KeepDaysSection(keepDays: Binding(get: { days }, set: { keepDays = $0 }), estimate: estimate)
                                .opacity(model.isScanning ? 0.4 : 1)
                        }
                        Spacer(minLength: 0)
                        FolderAccessSection().id("folders")
                    }
                    .padding(.horizontal, 56).padding(.top, 26).padding(.bottom, 24)
                    .frame(minHeight: geometry.size.height, alignment: .top)
                }
                .onChange(of: model.folderFocusRequest, initial: true) {
                    if model.folderFocusRequest > 0 { proxy.scrollTo("folders", anchor: .bottom) }
                }
            }
        }
    }

    private func partialNote(_ completion: ScanCompletion) -> String {
        var note = completion == .cancelled ? String(localized: "The scan was cancelled, so results cover only what was read.") : String(localized: "Results cover only the folders that could be read.")
        if case .incomplete(let reasons) = completion { note += " " + reasons.map(\.message).joined(separator: " ") }
        return note + String(localized: " Totals are partial, and anything depending on unread items is not offered for cleanup.")
    }
}

private struct ScanStatusRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppModel.scanOnLaunchKey) private var scanOnLaunch = false
    let completion: ScanCompletion

    var body: some View {
        HStack(spacing: 12) {
            if case .scanning(let agents, let count) = model.scanState {
                ProgressView().controlSize(.small)
                Text("Scanning \(AgentID.allCases.filter(agents.contains).map(\.displayName).formatted())…").fontWeight(.semibold)
                Text("\(count.formatted()) items so far").foregroundStyle(Palette.muted)
                Spacer()
                Button("Cancel Scan") { model.cancelScan() }.buttonStyle(SweepButtonStyle())
            } else {
                let status = status
                Circle().fill(status.dot).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(status.text).fontWeight(.semibold).foregroundStyle(status.ink)
                Text(status.detail).foregroundStyle(Palette.muted).lineLimit(1)
                Spacer()
                Toggle("Scan at launch", isOn: $scanOnLaunch)
                    .toggleStyle(.checkbox)
                    .help(String(localized: "Scans every agent with a granted folder when tana opens."))
                Button("Scan All Agents", systemImage: "arrow.clockwise") { model.startScan() }
                    .buttonStyle(SweepButtonStyle())
                    .disabled(model.grantedRoots.isEmpty || model.cleanup != nil)
            }
        }
    }

    private var status: (text: String, detail: String, dot: Color, ink: Color) {
        guard let date = model.lastScanAt, !model.lastCompletion.isEmpty else {
            return (
                String(localized: "Ready to scan"), model.grantedRoots.isEmpty ? String(localized: "Select at least one agent folder first") : String(localized: "Scan to see what your agents are keeping"),
                Palette.grey, Palette.ink
            )
        }
        let when = Calendar.current.isDateInToday(date) ? String(localized: "Today \(date.clock)") : "\(date.shortDay) \(date.clock)"
        let amount = String(localized: "\(model.results.total().bytes.fileSize) in \(model.results.aggregatedCount.formatted()) files")
        switch completion {
        case .complete: return (String(localized: "Scan complete"), "\(when) · \(amount)", Palette.green, Palette.okInk)
        case .cancelled: return (String(localized: "Scan cancelled"), String(localized: "\(when) · partial results: \(amount)"), Palette.orange, Palette.warnInk)
        case .incomplete: return (String(localized: "Scan incomplete"), String(localized: "\(when) · partial results: \(amount)"), Palette.orange, Palette.warnInk)
        }
    }
}

private struct Headline: View {
    let lead: String
    var chip: String?
    let rest: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(lead)
                if let chip {
                    Text(chip).padding(.horizontal, 10).background(Palette.lime, in: .rect(cornerRadius: 8))
                }
            }
            .font(.system(size: 44, weight: .heavy)).tracking(-1.5)
            Text(rest).font(.system(size: 30, weight: .semibold)).tracking(-1).foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct FirstRunIntro: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Headline(lead: String(localized: "Choose your agents’ folders"), rest: String(localized: "to see what they are keeping."))
            Text("tana only reads the folders you pick, never sends anything off this Mac, and only ever moves files to the Trash. Select each folder below — they are hidden, so the picker opens right inside your home folder.")
                .font(.system(size: 16)).foregroundStyle(Palette.body).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 760, alignment: .leading)
        .padding(.top, 40).padding(.bottom, 10)
    }
}

private struct KeepDaysSection: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Binding var keepDays: Int
    @State private var knobInset: CGFloat = 0
    let estimate: SweepEstimate

    var body: some View {
        let scanned = !model.lastCompletion.isEmpty && !model.isScanning
        VStack(alignment: .leading, spacing: 18) {
            if keepDays <= 1 {
                Headline(lead: String(localized: "Organize"), chip: String(localized: "every"), rest: String(localized: "conversation older than 24 hours."))
            } else {
                Headline(lead: String(localized: "Keep the last"), chip: String(localized: "\(keepDays) days"), rest: String(localized: "of conversations. Organize the rest."))
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 20) {
                    Label {
                        Text("Candidates for Trash")
                    } icon: {
                        RoundedRectangle(cornerRadius: 2).fill(Palette.orange).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    }
                    Label {
                        Text("Conversations to keep")
                    } icon: {
                        RoundedRectangle(cornerRadius: 2).fill(Palette.green).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    }
                }
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .padding(.bottom, 4)
                ConversationHistogram(
                    weeks: estimate.weeks, position: estimate.timelinePosition(keepDays: keepDays), dimmed: !scanned)
                    .padding(.horizontal, knobInset)
                GeometryReader { geometry in
                    // The last 24 hours stay green, outside the slider's selectable range.
                    let end = estimate.canAdjustDays ? estimate.timelinePosition(keepDays: 1) : 1
                    TimelineSlider(keepDays: $keepDays, knobInset: $knobInset, estimate: estimate)
                        .frame(width: max(0, geometry.size.width - 2 * knobInset) * end + 2 * knobInset)
                        .disabled(!estimate.canAdjustDays || !scanned)
                }
                .frame(height: 24)
                HStack {
                    if let oldest = estimate.oldest {
                        Text("Oldest · \(oldest.formatted(.dateTime.month(.abbreviated).day())) (\(estimate.maximumKeepDays) days ago)")
                    }
                    Spacer()
                    Text("Today")
                }.font(.system(size: 12)).foregroundStyle(Palette.muted)
                Group {
                    if scanned, !estimate.canAdjustDays {
                        Text("No conversations older than 24 hours. Safe files can still be moved.")
                    } else {
                        Text("Conversations shown in orange and safe-to-remove files move to the Trash together.\nYou can put them back for 30 days, until the Trash is emptied.\nThe amount is an estimate: every item is checked again before moving, and Not verified files are excluded.")
                    }
                }
                .foregroundStyle(Palette.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                if model.results.omittedSessionCount > 0 {
                    Text("\(model.results.omittedSessionCount.formatted()) conversations exceed the summary limit and are excluded from this estimate.")
                        .font(.system(size: 12)).foregroundStyle(Palette.warnInk)
                }
            }
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    // Presets longer than the oldest conversation are hidden; before a scan the age is unknown, so all show, disabled.
                    ForEach([7, 30, 90, 1].filter { !scanned || $0 <= estimate.maximumKeepDays }, id: \.self) { days in
                        let on = keepDays == days
                        Button(days == 1 ? String(localized: "All") : String(localized: "\(days) days")) { keepDays = days }
                            .buttonStyle(.plain)
                            .fontWeight(.semibold)
                            .foregroundStyle(on ? Palette.paper : Palette.ink)
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(on ? Palette.ink : Palette.card, in: .capsule)
                            .overlay { Capsule().strokeBorder(Palette.line, lineWidth: on ? 0 : 1) }
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: on)
                            .contentShape(.capsule)
                            .disabled(!estimate.canAdjustDays || !scanned)
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .help(days == 1 ? String(localized: "All conversations older than 24 hours") : String(localized: "Keep the last \(days) days"))
                    }
                }
                .accessibilityElement(children: .contain).accessibilityLabel("Presets")
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(scanned ? String(localized: "\(estimate.bytes.fileSize) estimated") : "—")
                        .font(.system(size: 24, weight: .heavy)).tracking(-0.5).monospacedDigit()
                    Text(scanned
                        ? String(localized: "\(estimate.conversations.count.formatted()) conversations + \(estimate.safeFiles.bytes.fileSize) safe to remove")
                        : String(localized: "Appears when the scan finishes"))
                        .foregroundStyle(Palette.muted)
                }
                Button("Move to Trash…", systemImage: "trash") { model.reviewSweep(keepDays: keepDays) }
                    .buttonStyle(SweepButtonStyle(prominent: true, height: 46, padding: 20, radius: 10, weight: .bold))
                    .disabled(!scanned || model.cleanup != nil || estimate.conversations.count + estimate.safeFiles.count == 0)
            }
        }
    }
}

private struct ConversationHistogram: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let weeks: [SessionAgeBucket]
    let position: Double
    let dimmed: Bool
    @State private var hovered: Int?

    var body: some View {
        let maximum = max(Int64(1), weeks.map { $0.total.bytes }.max() ?? 1)
        GeometryReader { chart in
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(weeks.enumerated()), id: \.element.id) { index, week in
                    let shape = UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                    let columnStart = Double(index) / Double(weeks.count) * chart.size.width + 2
                    // Split the weekly bar at the same coordinate as the slider's knob.
                    shape.fill(dimmed ? Palette.barDimmed : Palette.green)
                        .overlay(alignment: .leading) {
                            if !dimmed {
                                GeometryReader { column in
                                    Rectangle().fill(Palette.orange)
                                        .frame(width: min(column.size.width, max(0, chart.size.width * position - columnStart)))
                                }
                            }
                        }
                        .clipShape(shape)
                        .brightness(hovered == week.week ? -0.12 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: dimmed)
                        .frame(height: max(2, 116 * Double(week.total.bytes) / Double(maximum)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.horizontal, 2)
                        .contentShape(.rect)
                        .onHover { inside in
                            if inside { hovered = week.week } else if hovered == week.week { hovered = nil }
                        }
                }
            }
        }
        .frame(height: 120)
        .overlay {
            GeometryReader { chart in
                if let index = weeks.firstIndex(where: { $0.week == hovered }) {
                    let week = weeks[index]
                    VStack(spacing: 1) {
                        Text(period(week)).fontWeight(.semibold)
                        Text("\(week.total.count) conversations · \(week.total.bytes.fileSize)")
                            .foregroundStyle(Palette.muted)
                    }
                    .font(.system(size: 12)).monospacedDigit().fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .paperCard(radius: 8)
                    .shadow(color: Palette.ink.opacity(0.12), radius: 6, y: 2)
                    // Follows the bar, but stays inside the chart at either end.
                    .position(
                        x: min(max((Double(index) + 0.5) / Double(weeks.count) * chart.size.width, 90), chart.size.width - 90),
                        y: 22)
                    .allowsHitTesting(false)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conversation size by week, oldest to newest")
        .accessibilityValue(weeks.map { String(localized: "\($0.week) weeks ago: \($0.total.count) conversations") }.joined(separator: ", "))
    }

    /// "Sep 28 – Oct 5". The last of 26 bars also holds everything older.
    private func period(_ week: SessionAgeBucket) -> String {
        let end = Date().addingTimeInterval(-Double(week.week) * 7 * 86_400)
        let start = end.addingTimeInterval(-7 * 86_400)
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if week.week == 25 { return String(localized: "Before \(end.formatted(day))") }
        return "\(start.formatted(day)) – \(week.week == 0 ? String(localized: "Today") : end.formatted(day))"
    }
}

struct FolderAccessSection: View {
    @Environment(AppModel.self) private var model
    @State private var changing: RootEntry?
    @State private var addsFolder = false
    /// Agents whose optional folders are shown under their main folder.
    @State private var showsOptional: Set<AgentID> = []

    private struct Row: Identifiable {
        let id: String
        var agent: String
        let path: String
        let status: String
        let statusColor: Color
        let dot: Color
        var size = ""
        let action: String
        var prominent = false
        /// Set on an agent's last folder row when it has optional folders to disclose.
        var optionalFor: (agent: AgentID, count: Int)?
        var isOptional = false
        let run: () -> Void
    }

    var body: some View {
        let firstRun = model.grantedRoots.isEmpty
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Agent folders").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Text("tana only reads folders you choose.").font(.system(size: 12)).foregroundStyle(Palette.muted)
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 12).hairline()
            ForEach(rows) { row in
                HStack(spacing: 14) {
                    Text(row.agent).fontWeight(.semibold).frame(width: 110, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Circle().fill(row.dot).frame(width: 8, height: 8).accessibilityHidden(true)
                            Text(row.path).font(.system(size: row.isOptional ? 12 : 13, design: .monospaced)).lineLimit(1)
                                .truncationMode(.middle).layoutPriority(1)
                            Text(row.status).font(.system(size: 12)).foregroundStyle(row.statusColor).lineLimit(1).help(row.status)
                        }
                        if let optional = row.optionalFor {
                            let expanded = showsOptional.contains(optional.agent)
                            Button {
                                if expanded { showsOptional.remove(optional.agent) } else { showsOptional.insert(optional.agent) }
                            } label: {
                                Label("Optional folders (\(optional.count))", systemImage: expanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 12)).foregroundStyle(Palette.link)
                            }
                            .buttonStyle(.plain).padding(.leading, 16)
                            .accessibilityValue(expanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
                        }
                    }
                    .padding(.leading, row.isOptional ? 16 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.size).monospacedDigit().foregroundStyle(Palette.muted).frame(width: 72, alignment: .trailing)
                    Button(row.action, action: row.run)
                        .buttonStyle(SweepButtonStyle(
                            prominent: row.prominent, height: row.isOptional ? 28 : 32, padding: 12, radius: 8, size: row.isOptional ? 12 : 13))
                }
                .padding(.horizontal, 18).padding(.vertical, row.isOptional ? 8 : 12).hairline(Palette.rowHair)
            }
        }
        .paperCard(ring: firstRun ? Palette.lime : Palette.ring, lineWidth: firstRun ? 2 : 1)
        .disabled(model.cleanup != nil)
        .confirmationDialog(
            "Change \(changing?.url.map(RealHome.abbreviate) ?? String(localized: "this folder"))?",
            isPresented: Binding(get: { changing != nil }, set: { if !$0 { changing = nil } }), presenting: changing
        ) { root in
            Button("Select Another Folder…") { model.addFolder(for: root.agent, replacing: root.id) }
            Button("Remove from tana", role: .destructive) { model.removeRoot(root.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Removing a folder only stops tana from reading it. Nothing in the folder changes.")
        }
        .confirmationDialog("Add a folder for which agent?", isPresented: $addsFolder) {
            ForEach(AgentID.allCases) { agent in
                Button(agent.displayName) { model.addFolder(for: agent) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var rows: [Row] {
        var rows: [Row] = []
        for agent in AgentID.allCases {
            let optional = model.optionalFolders(for: agent)
            let optionalIDs = Set(optional.compactMap(\.root?.id))
            let roots = model.roots(for: agent).filter { !optionalIDs.contains($0.id) }
            if roots.isEmpty {
                let found = model.foundBeforeGrant.contains(agent)
                let path = AgentFolders.suggested(for: agent)
                rows.append(Row(
                    id: agent.rawValue, agent: agent.displayName, path: path ?? "—",
                    status: found ? String(localized: "Found — access not granted") : String(localized: "Access not granted"),
                    statusColor: Palette.warnInk, dot: found ? Palette.orange : Palette.grey,
                    action: path.map { String(localized: "Select \($0)…") } ?? String(localized: "Select Folder…"), prominent: true
                ) { model.addFolder(for: agent) })
            }
            for (index, root) in roots.enumerated() {
                let size = index == 0 && model.lastCompletion[agent] != nil ? model.results.total(agent: agent).bytes.fileSize : ""
                rows.append(row(for: root, size: size))
            }
            guard !optional.isEmpty else { continue }
            rows[rows.count - 1].optionalFor = (agent, optional.count)
            guard showsOptional.contains(agent) else { continue }
            for (folder, root) in optional {
                if let root {
                    var row = row(for: root)
                    row.agent = ""
                    row.isOptional = true
                    rows.append(row)
                } else {
                    rows.append(Row(
                        id: folder.path, agent: "", path: RealHome.abbreviate(folder),
                        status: String(localized: "Access not granted"), statusColor: Palette.muted, dot: Palette.grey,
                        action: String(localized: "Select Folder…"), isOptional: true
                    ) { model.addFolder(for: agent, at: folder) })
                }
            }
        }
        rows.append(Row(
            id: "other", agent: String(localized: "Other folder"), path: "—",
            status: model.grantedRoots.isEmpty ? String(localized: "Not found? Add any agent folder by hand") : String(localized: "Add another agent folder, e.g. a second CODEX_HOME"),
            statusColor: Palette.muted, dot: Palette.grey, action: String(localized: "Add Folder…")
        ) { addsFolder = true })
        return rows
    }

    private func row(for root: RootEntry, size: String = "") -> Row {
        let agent = root.agent
        let path = root.url.map(RealHome.abbreviate) ?? AgentFolders.suggested(for: agent) ?? String(localized: "Unavailable folder")
        switch root.status {
        case .needsReselect(let message):
            return Row(
                id: root.id.uuidString, agent: agent.displayName, path: path, status: message,
                statusColor: Palette.danger, dot: Palette.dangerDot, action: String(localized: "Select Again…"), prominent: true
            ) { model.addFolder(for: agent, replacing: root.id) }
        case .granted(let detected):
            var status = (String(localized: "Access granted"), Palette.okInk, Palette.green)
            if !detected {
                status = (String(localized: "Not an agent data folder — not scanned"), Palette.warnInk, Palette.orange)
            } else if case .scanning(let agents, _) = model.scanState, agents.contains(agent) {
                status = (String(localized: "Scanning…"), Palette.body, Palette.green)
            } else if let completion = model.lastCompletion[agent], completion != .complete {
                status = (String(localized: "Scanned · partial results"), Palette.warnInk, Palette.orange)
            }
            return Row(
                id: root.id.uuidString, agent: agent.displayName, path: path, status: status.0,
                statusColor: status.1, dot: status.2, size: size, action: String(localized: "Change…")
            ) { changing = root }
        }
    }
}

extension ScanStopReason {
    var message: String {
        switch self {
        case .itemLimit(let limit): String(localized: "Stopped after \(limit.formatted()) items.")
        case .unreadableEntries(let count): String(localized: "\(count.formatted()) items could not be read.")
        case .enumerationFailed: String(localized: "A folder could not be scanned. Reselect it if access has expired.")
        }
    }
}
