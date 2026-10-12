import AgentSweepCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var keepDays = 30

    var body: some View {
        let estimate = SweepEstimate(store: model.results, keepDays: keepDays)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    OverviewHeader()
                    if model.grantedRoots.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Choose your agent folders").font(.title2.bold())
                            Text("Grant access to a Claude Code or Codex data folder below. Only the folders you choose are scanned.")
                                .foregroundStyle(Palette.muted)
                            Button("Choose folders") { proxy.scrollTo("folders", anchor: .top) }
                                .buttonStyle(SweepButtonStyle(prominent: true))
                        }.frame(maxWidth: .infinity, alignment: .leading).paperCard()
                    } else {
                        KeepDaysCard(keepDays: $keepDays, estimate: estimate)
                        VStack(spacing: 0) {
                            ForEach(AgentID.allCases) { agent in
                                AgentSummaryRow(agent: agent)
                                if agent != AgentID.allCases.last { Divider() }
                            }
                        }.paperCard()
                    }
                    FolderAccessSection().id("folders")
                    Text("Logical sizes in granted folders. Moving items to the Trash does not immediately free disk space.")
                        .font(.caption).foregroundStyle(Palette.muted)
                }
                .padding(28)
            }
            .onChange(of: model.folderFocusRequest, initial: true) {
                if model.folderFocusRequest > 0 { proxy.scrollTo("folders", anchor: .top) }
            }
            .onChange(of: estimate.maximumKeepDays, initial: true) {
                keepDays = min(max(1, keepDays), estimate.maximumKeepDays)
            }
        }
    }
}

private struct OverviewHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Overview").font(.largeTitle.bold())
                    if let date = model.lastScanAt {
                        Text("Last scan · \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.callout).foregroundStyle(Palette.muted)
                    }
                }
                Spacer()
                if model.isScanning {
                    Button("Cancel Scan", systemImage: "stop.circle") { model.cancelScan() }
                        .buttonStyle(SweepButtonStyle())
                } else {
                    Button("Scan All Agents", systemImage: "arrow.clockwise") { model.startScan() }
                        .buttonStyle(SweepButtonStyle())
                        .disabled(model.grantedRoots.isEmpty || model.cleanup != nil)
                }
            }
            switch model.scanState {
            case .idle:
                Text("Ready to scan").foregroundStyle(Palette.muted)
            case .scanning(let agents, let count):
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Scanning \(AgentID.allCases.filter(agents.contains).map(\.displayName).formatted())… \(count.formatted()) items")
                }
            case .finished:
                let completion = ScanCompletion.combined(Array(model.lastCompletion.values))
                if completion == .complete {
                    Label("Scan complete", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.limeInk)
                } else {
                    Label(completion == .cancelled ? "Scan cancelled · partial results" : "Scan incomplete · partial results", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.review)
                    Text("Amounts cover scanned files only. Unreadable or unscanned files are excluded.")
                        .font(.callout).foregroundStyle(Palette.muted)
                    if case .incomplete(let reasons) = completion {
                        Text(reasons.map(\.message).joined(separator: "\n"))
                            .font(.caption).foregroundStyle(Palette.review)
                    }
                }
            }
        }
    }
}

private struct KeepDaysCard: View {
    @Environment(AppModel.self) private var model
    @Binding var keepDays: Int
    let estimate: SweepEstimate

    private var daysLabel: String {
        keepDays >= 14 && keepDays % 7 == 0 ? "\(keepDays / 7) weeks" : "\(keepDays) days"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if keepDays == 1 {
                Text("Move conversations older than 24 hours.").font(.title2.bold())
            } else {
                (Text("Keep the last ") + Text(daysLabel).foregroundColor(Palette.limeInk) + Text(" of conversations. Move the rest."))
                    .font(.title2.bold())
            }
            if !model.lastCompletion.isEmpty {
                ConversationHistogram(weeks: estimate.weeks, keepDays: keepDays)
                Slider(
                    value: Binding(get: { Double(keepDays) }, set: { keepDays = Int($0) }),
                    in: 1...Double(max(2, estimate.maximumKeepDays)), step: 1
                )
                .disabled(!estimate.canAdjustDays || model.isScanning)
                .accessibilityLabel("Days of conversations to keep")
                .accessibilityValue(keepDays == 1 ? "Keep the last 24 hours" : daysLabel)
                HStack {
                    Text("24 hours")
                    Spacer()
                    Text("Oldest · \(estimate.maximumKeepDays) days")
                }.font(.caption).foregroundStyle(Palette.muted)
                HStack(spacing: 8) {
                    ForEach([7, 30, 90, 1], id: \.self) { days in
                        Button(days == 1 ? "All" : "\(days) days") { keepDays = days }
                            .buttonStyle(SweepButtonStyle(prominent: keepDays == days))
                            .disabled(!estimate.canAdjustDays || days > estimate.maximumKeepDays || model.isScanning)
                            .help(days == 1 ? "All conversations older than 24 hours" : "Keep the last \(days) days")
                    }
                }
                if !estimate.canAdjustDays {
                    Text("No conversations older than 24 hours. Safe files can still be moved.")
                        .font(.callout).foregroundStyle(Palette.muted)
                }
            } else {
                Text("Scan your agents to estimate what can move.").foregroundStyle(Palette.muted)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(estimate.bytes.formatted(.byteCount(style: .file))) estimated")
                        .font(.title2.bold()).monospacedDigit()
                    Text("\(estimate.conversations.count.formatted()) conversations + \(estimate.safeFiles.count.formatted()) Safe files")
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                Button("Move to Trash…", systemImage: "trash") { model.reviewSweep(keepDays: keepDays) }
                    .buttonStyle(SweepButtonStyle(prominent: true))
                    .disabled(model.isScanning || model.cleanup != nil || estimate.conversations.count + estimate.safeFiles.count == 0)
            }
            Text("The review checks each item again. Limits, recent changes, or missing access may reduce the actual amount. Not verified files are excluded.")
                .font(.caption).foregroundStyle(Palette.muted)
            if model.results.omittedSessionCount > 0 {
                Text("\(model.results.omittedSessionCount.formatted()) conversations exceed the summary limit and are excluded from this estimate.")
                    .font(.caption).foregroundStyle(Palette.review)
            }
        }.paperCard()
    }
}

private struct ConversationHistogram: View {
    let weeks: [SessionAgeBucket]
    let keepDays: Int

    var body: some View {
        let maximum = max(Int64(1), weeks.map { $0.total.bytes }.max() ?? 1)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(weeks) { week in
                RoundedRectangle(cornerRadius: 3)
                    .fill(week.week * 7 >= keepDays ? Palette.lime : Palette.line)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(4, 58 * Double(week.total.bytes) / Double(maximum)))
                    .help("\(week.week == 25 ? "25+" : String(week.week)) weeks ago · \(week.total.count) conversations · \(week.total.bytes.formatted(.byteCount(style: .file)))")
            }
        }
        .frame(height: 62)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conversation size by week, oldest to newest")
        .accessibilityValue(weeks.map { "\($0.week) weeks ago: \($0.total.count) conversations" }.joined(separator: ", "))
    }
}

private struct AgentSummaryRow: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID

    var body: some View {
        let sessions = model.results.sessions(agent: agent).filter { $0.transcript != nil }
        Button { model.selectedRoute = .agent(agent) } label: {
            HStack(spacing: 18) {
                Text(agent.displayName).font(.headline).frame(minWidth: 130, alignment: .leading)
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(model.results.total(agent: agent).bytes.formatted(.byteCount(style: .file))).font(.headline)
                    Text("\(sessions.count) conversations · \(model.results.fileTreeTotal(agent: agent, safeties: [.safe]).bytes.formatted(.byteCount(style: .file))) Safe")
                        .font(.caption).foregroundStyle(Palette.muted)
                }
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
            }.padding(.vertical, 14).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}

struct FolderAccessSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Agent folders").font(.title2.bold())
            ForEach(AgentID.allCases) { agent in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(agent.displayName).font(.headline)
                            if model.roots(for: agent).isEmpty {
                                Text(model.foundBeforeGrant.contains(agent) ? "Found — access not granted" : "Access not granted")
                                    .font(.callout).foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer()
                        Button(model.roots(for: agent).isEmpty ? "Choose Folder…" : "Add Folder…") { model.addFolder(for: agent) }
                            .buttonStyle(SweepButtonStyle())
                    }
                    ForEach(model.roots(for: agent)) { root in RootStatusLine(root: root) }
                }
            }
        }
        .paperCard()
        .disabled(model.cleanup != nil)
    }
}

private struct RootStatusLine: View {
    @Environment(AppModel.self) private var model
    let root: RootEntry

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: root.status == .granted(detected: true) ? "checkmark.circle.fill" : "exclamationmark.triangle")
                .foregroundStyle(root.status == .granted(detected: true) ? Palette.limeInk : Palette.review)
            VStack(alignment: .leading, spacing: 4) {
                Text(root.url.map(RealHome.abbreviate) ?? "Unavailable folder").lineLimit(1).truncationMode(.middle)
                Text(statusText).font(.caption).foregroundStyle(Palette.muted)
            }
            Spacer()
            Button("Reselect…") { model.addFolder(for: root.agent, replacing: root.id) }.buttonStyle(SweepButtonStyle())
            Button("Remove", role: .destructive) { model.removeRoot(root.id) }.buttonStyle(SweepButtonStyle())
        }
    }

    private var statusText: String {
        switch root.status {
        case .granted(detected: true): "Access granted"
        case .granted(detected: false): "Not an agent data folder — not scanned"
        case .needsReselect(let message): message
        }
    }
}

extension ScanStopReason {
    var message: String {
        switch self {
        case .itemLimit(let limit): "Stopped after \(limit.formatted()) items."
        case .unreadableEntries(let count): "\(count.formatted()) items could not be read."
        case .enumerationFailed: "A folder could not be scanned. Reselect it if access has expired."
        }
    }
}
