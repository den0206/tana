import AgentSweepCore
import SwiftUI

enum AgentTab: String, CaseIterable, Identifiable {
    case conversations, safe, unknown, kept
    var id: Self { self }
    var title: String {
        switch self {
        case .conversations: "Conversations"
        case .safe: "Safe to remove"
        case .unknown: "Not verified"
        case .kept: "Kept"
        }
    }
    var safeties: Set<SafetyLevel> {
        switch self {
        case .conversations: [.review]
        case .safe: [.safe]
        case .unknown: [.unknown]
        case .kept: [.protected, .inUse]
        }
    }
}

struct AgentDetailView: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    @State private var tab: AgentTab = .conversations

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(agent.displayName).font(.largeTitle.bold())
                    Text(model.roots(for: agent).compactMap(\.url).map(RealHome.abbreviate).joined(separator: " · "))
                        .font(.callout).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(model.isScanning(agent) ? "Cancel Scan" : "Rescan", systemImage: model.isScanning(agent) ? "stop.circle" : "arrow.clockwise") {
                    if model.isScanning(agent) { model.cancelScan() } else { model.startScan(agents: [agent]) }
                }
                .buttonStyle(SweepButtonStyle())
                .disabled(!model.isScanning(agent) && !model.canScan(agent))
            }
            HStack(spacing: 8) {
                ForEach(AgentTab.allCases) { candidate in
                    Button { tab = candidate } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(candidate.title).font(.body.weight(.semibold))
                            let total = total(for: candidate)
                            Text("\(total.count.formatted()) · \(total.bytes.formatted(.byteCount(style: .file)))")
                                .font(.caption).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(candidate == tab ? Palette.bubbleSelected : Palette.card, in: .rect(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(candidate == tab ? .isSelected : [])
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(model.results.total(agent: agent).bytes.formatted(.byteCount(style: .file))) in scanned folders").font(.headline)
                    let ids = model.cleanupSelection(for: agent)
                    let conversationCount = model.results.sessions(agent: agent).filter {
                        $0.transcript.flatMap(model.cleanupGroupID).map(ids.contains) == true
                    }.count
                    Text("\(conversationCount) conversations · \(max(0, ids.count - conversationCount)) file groups selected")
                        .font(.caption).foregroundStyle(Palette.muted)
                }
                Spacer()
                let selected = model.cleanupSelection(for: agent).count
                Button(selected > 0 ? "Move \(selected) Selected to Trash…" : "Move to Trash…", systemImage: "trash") {
                    model.reviewCleanup(for: agent)
                }
                .buttonStyle(SweepButtonStyle(prominent: true))
                .disabled(model.isScanning || model.cleanup != nil || model.lastCompletion[agent] == nil)
            }
            if model.isScanning(agent) {
                HStack {
                    ProgressView().controlSize(.small)
                    if case .scanning(_, let count) = model.scanState { Text("Scanning… \(count.formatted()) items") }
                }
            } else if let completion = model.lastCompletion[agent], completion != .complete {
                Label("Partial results — unscanned or unreadable files are excluded.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Palette.review)
            }
            if model.lastCompletion[agent] == nil && !model.isScanning(agent) {
                ContentUnavailableView {
                    Label("Not scanned", systemImage: "magnifyingglass")
                } description: {
                    Text("Choose a folder in Overview, then scan this agent.")
                } actions: {
                    Button("Folder settings") { model.showFolders() }.buttonStyle(SweepButtonStyle())
                }
            } else {
                switch tab {
                case .conversations: ConversationsPane(agent: agent)
                case .safe, .unknown, .kept: AgentContentList(agent: agent, safeties: tab.safeties)
                }
            }
        }
        .padding(28)
    }

    private func total(for tab: AgentTab) -> ScanTotal {
        if tab == .conversations {
            return model.results.sessions(agent: agent).filter { $0.transcript != nil }.reduce(into: ScanTotal()) {
                $0.count += 1
                $0.bytes += $1.bytes
            }
        }
        return model.results.fileTreeTotal(agent: agent, safeties: tab.safeties)
    }
}
