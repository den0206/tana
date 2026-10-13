import AgentSweepCore
import SwiftUI

enum AgentTab: String, CaseIterable, Identifiable {
    case conversations, safe, unknown, kept
    var id: Self { self }
    var title: String {
        switch self {
        case .conversations: String(localized: "Conversations")
        case .safe: String(localized: "Safe to remove")
        case .unknown: String(localized: "Not verified")
        case .kept: String(localized: "Kept")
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
    var kind: ItemKind {
        switch self {
        case .conversations: .conversation
        case .safe: .safe
        case .unknown: .unverified
        case .kept: .kept
        }
    }
}

struct AgentDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let agent: AgentID
    @State private var tab: AgentTab = .conversations
    @Namespace private var tabHighlight

    var body: some View {
        let picked = picked
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 20) {
                Text(agent.displayName).font(.system(size: 26, weight: .bold)).tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                    .help(model.roots(for: agent).compactMap(\.url).map(RealHome.abbreviate).joined(separator: " · "))
                Spacer()
                HStack(spacing: 4) {
                    ForEach(AgentTab.allCases) { candidate in tabButton(candidate, picked: picked[candidate]?.count ?? 0) }
                }
                .padding(4)
                .background(Palette.chip, in: .rect(cornerRadius: 12))
            }
            .padding(.horizontal, 40).padding(.top, 24).padding(.bottom, 18)

            HStack(spacing: 16) {
                let bytes = picked.values.reduce(Int64(0)) { $0 + $1.bytes }
                Text(bytes.fileSize).font(.system(size: 16, weight: .bold)).monospacedDigit()
                Text(summary(picked)).foregroundStyle(Palette.muted).lineLimit(1)
                Spacer()
                Button(model.isScanning(agent) ? String(localized: "Cancel Scan") : String(localized: "Rescan"), systemImage: model.isScanning(agent) ? "stop.circle" : "arrow.clockwise") {
                    if model.isScanning(agent) { model.cancelScan() } else { model.startScan(agents: [agent]) }
                }
                .buttonStyle(SweepButtonStyle(padding: 14))
                .disabled(!model.isScanning(agent) && !model.canScan(agent))
                .accessibilityLabel(model.isScanning(agent) ? String(localized: "Cancel Scan") : String(localized: "Rescan \(agent.displayName)"))
                let selected = model.cleanupSelection(for: agent).count
                Button(selected > 0 ? String(localized: "Move \(selected) Selected to Trash…") : String(localized: "Move to Trash…"), systemImage: "trash") {
                    model.reviewCleanup(for: agent)
                }
                .buttonStyle(SweepButtonStyle(prominent: true))
                .disabled(selected == 0 || model.isScanning || model.cleanup != nil || model.lastCompletion[agent] == nil)
            }
            .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 12)
            .paperCard(radius: 12)
            .padding(.horizontal, 40).padding(.bottom, 14)

            if model.isScanning(agent) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    if case .scanning(_, let count) = model.scanState { Text("Scanning… \(count.formatted()) items") }
                }
                .padding(.horizontal, 44).padding(.bottom, 14)
            } else if let completion = model.lastCompletion[agent], completion != .complete {
                WarningBanner(text: String(localized: "Partial results — unscanned or unreadable files are excluded."))
                    .padding(.horizontal, 40).padding(.bottom, 14)
            }
            if model.lastCompletion[agent] == nil && !model.isScanning(agent) {
                ContentUnavailableView {
                    Label("Not scanned", systemImage: "magnifyingglass")
                } description: {
                    Text("Choose a folder in Overview, then scan this agent.")
                } actions: {
                    Button("Folder settings") { model.showFolders() }.buttonStyle(SweepButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Group {
                    switch tab {
                    case .conversations: ConversationsPane(agent: agent)
                    case .safe, .unknown, .kept: AgentContentList(agent: agent, tab: tab)
                    }
                }
                .id(tab)
                .transition(reduceMotion ? .identity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: tab)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func tabButton(_ candidate: AgentTab, picked: Int) -> some View {
        let selected = candidate == tab
        let total = total(for: candidate)
        return Button { tab = candidate } label: {
            HStack(spacing: 8) {
                Circle().fill(candidate.kind.dot).frame(width: 8, height: 8)
                Text(candidate.title).fontWeight(selected ? .semibold : .medium)
                    .foregroundStyle(selected ? Palette.ink : Palette.body)
                Text(total.bytes.fileSize).font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.muted)
                if picked > 0 {
                    Text(picked.formatted()).font(.system(size: 11, weight: .bold)).monospacedDigit()
                        .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                        .background(Palette.lime, in: .capsule)
                }
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 14).frame(height: 40)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9).fill(Palette.card)
                        .matchedGeometryEffect(id: "agentTab", in: tabHighlight)
                }
            }
            .shadow(color: selected ? Palette.ink.opacity(0.1) : .clear, radius: 1, y: 1)
            .contentShape(.rect)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue("\(total.count.formatted()) items, \(total.bytes.fileSize)\(picked > 0 ? String(localized: ", \(picked) selected") : "")")
        .help(candidate == .conversations
            ? String(localized: "\(total.count) conversations · \(total.bytes.fileSize)")
            : String(localized: "\(total.count) files · \(total.bytes.fileSize)"))
    }

    /// What is ticked for this agent, per tab: conversations, then listed Safe and Not verified files.
    private var picked: [AgentTab: ScanTotal] {
        let ids = model.cleanupSelection(for: agent)
        var result: [AgentTab: ScanTotal] = [:]
        guard !ids.isEmpty else { return result }
        for session in model.results.sessions(agent: agent) {
            guard let transcript = session.transcript, model.cleanupGroupID(for: transcript).map(ids.contains) == true else { continue }
            result[.conversations, default: ScanTotal()].count += 1
            result[.conversations, default: ScanTotal()].bytes += session.bytes
        }
        for artifact in model.results.retainedItems where artifact.agent == agent {
            guard model.results.session(for: artifact)?.transcript == nil,
                model.cleanupGroupID(for: artifact).map(ids.contains) == true else { continue }
            let tab: AgentTab = model.displaySafety(for: artifact) == .unknown ? .unknown : .safe
            result[tab, default: ScanTotal()].count += 1
            result[tab, default: ScanTotal()].bytes += artifact.sizeBytes
        }
        return result
    }

    private func summary(_ picked: [AgentTab: ScanTotal]) -> String {
        func part(_ tab: AgentTab) -> String? {
            guard let count = picked[tab]?.count, count > 0 else { return nil }
            switch tab {
            case .conversations: return String(localized: "\(count) conversations")
            case .safe: return String(localized: "\(count) safe files")
            case .unknown: return String(localized: "\(count) unverified files")
            case .kept: return nil
            }
        }
        let parts = [part(.conversations), part(.safe), part(.unknown)].compactMap { $0 }
        return parts.isEmpty ? String(localized: "Nothing selected") : parts.joined(separator: " + ")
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
