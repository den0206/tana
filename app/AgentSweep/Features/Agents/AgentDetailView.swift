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
            "Verified to hold no conversations, settings or history. The agent recreates or no longer needs them."
        case .checkFirst:
            "Recognized data whose removal loses history or output. Conversation transcripts can be moved through manual history cleanup after you confirm the risks. Other Review items remain unavailable."
        case .notVerified:
            "Not removable until verified. Sessions wait for proof the agent is no longer using them; other items have no supported rule yet."
        case .keep:
            "Needed by the agent or in use now, such as settings, credentials, plugins and history. These are never removed."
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

    var body: some View {
        @Bindable var model = model
        let items = group.safetyLevels
            .flatMap { model.results.items(agent: agent, safety: $0) }
            .sorted { $0.sizeBytes > $1.sizeBytes }
        let groupTotal = total(of: group)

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
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.explanation)
                    if let breakdown = categoryBreakdown(of: group) {
                        Text(breakdown).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                Spacer()
                if group == .canRemove, groupTotal.count > 0 {
                    Button("Move to Trash…", systemImage: "trash") { model.reviewCleanup(for: agent) }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isScanning || model.cleanup != nil)
                }
            }

            Table(items, selection: $model.selectedArtifactID) {
                TableColumn("Name") { Text($0.displayName).help($0.relativePath) }
                    .width(min: 60, ideal: 200)
                TableColumn("Type") { Text($0.classification.category.displayName) }
                    .width(min: 50, ideal: 110)
                TableColumn("Size") { Text($0.sizeBytes.formatted(.byteCount(style: .file))).monospacedDigit() }
                    .width(min: 50, ideal: 80)
                TableColumn("Modified") {
                    Text($0.modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                }
                .width(min: 60, ideal: 140)
                TableColumn("Safety") {
                    SafetyBadge(safety: $0.effectiveSafety, awaitingActivityCheck: $0.isAwaitingActivityCheck)
                }
                .width(min: 60, ideal: 180)
            }
            .overlay {
                if model.lastCompletion[agent] != nil, items.isEmpty {
                    ContentUnavailableView("Nothing Here", systemImage: group.symbol)
                }
            }

            if groupTotal.count > items.count {
                Text(
                    "Showing the largest \(items.count.formatted()) of \(groupTotal.count.formatted()) files. Totals include every file."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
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
            Button("整理：会話履歴", systemImage: "clock.arrow.circlepath") {
                model.reviewCleanup(for: agent, mode: .conversationHistory)
            }
            .disabled(model.isScanning || model.cleanup != nil
                || !model.results.retainedItems.contains { $0.agent == agent && CleanupMode.conversationHistory.accepts($0) })
        }
        .onChange(of: model.lastCompletion[agent], initial: true) { selectFirstNonEmptyGroup() }
        .onChange(of: agent) { selectFirstNonEmptyGroup() }
    }

    private func selectFirstNonEmptyGroup() {
        group = Removability.allCases.first { total(of: $0).count > 0 } ?? .canRemove
    }

    private func total(of removability: Removability) -> ScanTotal {
        model.results.total(agent: agent, safeties: removability.safetyLevels)
    }

    /// e.g. "Includes Session 405 MB · Cache 51 MB · Temporary 28 KB"
    private func categoryBreakdown(of removability: Removability) -> String? {
        let parts = ArtifactCategory.allCases
            .map { ($0, model.results.total(agent: agent, safeties: removability.safetyLevels, category: $0)) }
            .filter { $0.1.count > 0 }
            .sorted { $0.1.bytes > $1.1.bytes }
            .prefix(4)
            .map { "\($0.0.displayName) \($0.1.bytes.formatted(.byteCount(style: .file)))" }
        return parts.isEmpty ? nil : "Includes " + parts.joined(separator: " · ")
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
    var awaitingActivityCheck = false

    var body: some View {
        Label(title, systemImage: symbol)
            .foregroundStyle(color)
            .help(awaitingActivityCheck ? "Recognized, but whether the agent still uses it cannot be verified." : "")
    }

    private var title: String {
        awaitingActivityCheck ? "Unknown · activity not verified" : safety.displayName
    }

    private var symbol: String {
        switch safety {
        case .safe: "checkmark.circle"
        case .review: "eye"
        case .protected: "lock"
        case .unknown: awaitingActivityCheck ? "clock.badge.questionmark" : "questionmark.circle"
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
