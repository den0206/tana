import AgentSweepCore
import SwiftUI

/// How a user should treat an item, derived from its effective safety.
enum Removability: CaseIterable, Identifiable {
    case canRemove
    case checkFirst
    case notVerified
    case keep

    var id: Self { self }

    var safetyLevels: Set<SafetyLevel> {
        switch self {
        case .canRemove: [.safe]
        case .checkFirst: [.review]
        case .notVerified: [.unknown]
        case .keep: [.inUse, .protected]
        }
    }

    var title: String {
        switch self {
        case .canRemove: "Can Be Removed"
        case .checkFirst: "Check Before Removing"
        case .notVerified: "Not Verified Yet"
        case .keep: "Keep"
        }
    }

    var explanation: String {
        switch self {
        case .canRemove:
            "Hold no conversations, settings or history, and unchanged for at least 7 days. The agent recreates or no longer needs them. Tick items to move only those."
        case .checkFirst:
            "Conversations unchanged for at least 24 hours. Moving one loses its history and the ability to resume it. Each moves together with the files that belong only to it. Tick the ones to move."
        case .notVerified:
            "No supported rule describes these items, so they are never moved for you. You can tick items that have been unchanged for 24 hours and move them at your own risk; they go to the Trash and can be put back."
        case .keep:
            "Needed by the agent, changed recently, or locked by it: settings, credentials, plugins, shared history, and recent conversations. A conversation stays here while any of its files changed in the last 24 hours."
        }
    }

    var symbol: String {
        switch self {
        case .canRemove: "checkmark.circle.fill"
        case .checkFirst: "eye.circle.fill"
        case .notVerified: "questionmark.circle.fill"
        case .keep: "lock.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .canRemove: .green
        case .checkFirst: .orange
        case .notVerified: .purple
        case .keep: .secondary
        }
    }
}

struct AgentDetailView: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    @State private var group: Removability = .canRemove
    @State private var showsRestore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AgentScanHeader(agent: agent)

            HStack(spacing: 10) {
                ForEach(Removability.allCases) { candidate in
                    RemovabilityTile(
                        removability: candidate, total: total(of: candidate), isSelected: candidate == group
                    ) { group = candidate }
                }
            }

            HStack(alignment: .top) {
                Text(group.explanation)
                    .font(.callout)
                Spacer()
                let ticked = model.cleanupSelection(for: agent).count
                if ticked > 0 || ((group == .canRemove || group == .checkFirst) && total(of: group).count > 0) {
                    Button(
                        ticked > 0 ? "Move \(ticked.formatted()) Selected to Trash…" : "Move to Trash…",
                        systemImage: "trash"
                    ) { model.reviewCleanup(for: agent) }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isScanning || model.cleanup != nil)
                }
            }

            AgentContentList(agent: agent, safeties: group.safetyLevels)
        }
        .padding()
        .overlay {
            if model.lastCompletion[agent] == nil, !model.isScanning(agent) {
                ContentUnavailableView {
                    Label("Not Scanned", systemImage: "magnifyingglass")
                } description: {
                    Text("Scan \(agent.displayName) to see which files can be removed.")
                } actions: {
                    Button("Scan \(agent.displayName)") { model.startScan(agents: [agent]) }
                        .disabled(!model.canScan(agent))
                }
                .background(.background)
            }
        }
        .navigationTitle(agent.displayName)
        .toolbar {
            Button("Recently Moved", systemImage: "arrow.uturn.backward") { showsRestore = true }
                .disabled(!model.restoreBatches.contains { $0.agent == agent })
        }
        .sheet(isPresented: $showsRestore) { RestoreView(agent: agent) }
        .onChange(of: model.lastCompletion[agent], initial: true) { selectFirstNonEmptyGroup() }
        .onChange(of: agent) { selectFirstNonEmptyGroup() }
    }

    private func selectFirstNonEmptyGroup() {
        group = Removability.allCases.first { total(of: $0).count > 0 } ?? .canRemove
    }

    /// A conversation counts as a whole under its overall safety, matching the list below.
    private func total(of removability: Removability) -> ScanTotal {
        model.results.groupedTotal(agent: agent, safeties: removability.safetyLevels)
    }
}

private struct AgentScanHeader: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID

    var body: some View {
        HStack {
            if model.isScanning(agent) {
                ProgressView().controlSize(.small)
                if case .scanning(_, let scannedItems) = model.scanState {
                    Text("Scanning… \(scannedItems.formatted()) items")
                }
            } else if let completion = model.lastCompletion[agent] {
                let total = model.results.total(agent: agent)
                Text(
                    "\(total.bytes.formatted(.byteCount(style: .file))) in \(total.count.formatted()) files"
                )
                .font(.headline)
                if completion != .complete {
                    Label("Partial results", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if model.isScanning(agent) {
                Button("Cancel Scan") { model.cancelScan() }
            } else {
                Button("Scan \(agent.displayName)", systemImage: "arrow.clockwise") {
                    model.startScan(agents: [agent])
                }
                .disabled(!model.canScan(agent))
            }
        }
    }
}

private struct RemovabilityTile: View {
    let removability: Removability
    let total: ScanTotal
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Label(removability.title, systemImage: removability.symbol)
                    .font(.headline)
                    .foregroundStyle(removability.color)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(total.bytes.formatted(.byteCount(style: .file)))
                    .font(.title2.bold())
                    .monospacedDigit()
                Text("\(total.count.formatted()) files")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(removability.color.opacity(isSelected ? 0.18 : 0.06), in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isSelected ? removability.color : .clear, lineWidth: 1.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct SafetyBadge: View {
    let safety: SafetyLevel

    var body: some View {
        Label(safety.displayName, systemImage: symbol)
            .foregroundStyle(color)
            .help(safety == .inUse ? "Changed recently, or locked by the agent." : "")
    }

    private var symbol: String {
        switch safety {
        case .safe: "checkmark.circle"
        case .review: "eye"
        case .protected: "lock"
        case .unknown: "questionmark.circle"
        case .inUse: "bolt.circle"
        }
    }

    private var color: Color {
        switch safety {
        case .safe: .green
        case .review: .orange
        case .protected: .secondary
        case .unknown: .secondary
        case .inUse: .blue
        }
    }
}
