import AgentSweepCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                ScanStatusHeader()
            }
            Section("Agents") {
                ForEach(AgentID.allCases) { agent in
                    AgentSummaryRow(agent: agent)
                }
            }
            if model.results.aggregatedCount > 0 {
                Section {
                    ForEach(SafetyLevel.allCases, id: \.self) { safety in
                        if safety == .unknown {
                            SafetyTotalRow(
                                title: "Unknown · activity not verified",
                                total: model.results.total(safety: safety, awaitingActivityCheck: true))
                            SafetyTotalRow(
                                title: "Unknown · not identified",
                                total: model.results.total(safety: safety, awaitingActivityCheck: false))
                        } else {
                            SafetyTotalRow(title: safety.displayName, total: model.results.total(safety: safety))
                        }
                    }
                } header: {
                    Text("By Safety")
                } footer: {
                    Text(
                        "Logical sizes within the granted folders. Sessions and their files are recognized, but stay Unknown until the agent's idle state can be verified."
                    )
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Overview")
    }
}

private struct SafetyTotalRow: View {
    let title: String
    let total: ScanTotal

    var body: some View {
        LabeledContent(title) {
            Text(total.bytes.formatted(.byteCount(style: .file)))
                .monospacedDigit()
        }
    }
}

private struct ScanStatusHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.scanState {
            case .idle:
                Text("Ready to scan").font(.title2.bold())
                Text("Find sessions, logs and cache created by your AI coding agents.")
                    .foregroundStyle(.secondary)
            case .scanning(let agents, let scannedItems):
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Scanning \(AgentID.allCases.filter(agents.contains).map(\.displayName).formatted())… \(scannedItems.formatted()) items")
                        .font(.title2.bold())
                }
            case .finished:
                FinishedHeader(
                    completion: ScanCompletion.combined(Array(model.lastCompletion.values)),
                    total: model.results.total())
            }

            HStack {
                if model.isScanning {
                    Button("Cancel Scan") { model.cancelScan() }
                } else {
                    Button("Scan All Agents") { model.startScan() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.grantedRoots.isEmpty)
                }
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 4)
    }
}

private struct FinishedHeader: View {
    let completion: ScanCompletion
    let total: ScanTotal

    var body: some View {
        switch completion {
        case .complete:
            Text("Scan complete").font(.title2.bold())
            Text("\(total.bytes.formatted(.byteCount(style: .file))) in \(total.count.formatted()) files")
        case .cancelled:
            Text("Scan cancelled").font(.title2.bold())
            Text("Partial results: \(total.bytes.formatted(.byteCount(style: .file))) in scanned folders only.")
                .foregroundStyle(.secondary)
        case .incomplete(let reasons):
            Text("Scan incomplete").font(.title2.bold())
            Text("Partial results: \(total.bytes.formatted(.byteCount(style: .file))) in scanned folders only.")
                .foregroundStyle(.secondary)
            ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
                Label(reason.message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct AgentSummaryRow: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID

    var body: some View {
        let roots = model.roots(for: agent)
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                HStack {
                    if model.isScanning(agent) {
                        ProgressView().controlSize(.small)
                    } else if model.lastCompletion[agent] != nil {
                        Text(model.results.total(agent: agent).bytes.formatted(.byteCount(style: .file)))
                            .monospacedDigit()
                    }
                    Button("Scan") { model.startScan(agents: [agent]) }
                        .disabled(!model.canScan(agent))
                    Button("Add Folder…") { model.addFolder(for: agent) }
                }
            } label: {
                Text(agent.displayName)
                if roots.isEmpty {
                    Text(model.foundBeforeGrant.contains(agent) ? "Found — access not granted" : "Access not granted")
                    if let folder = AgentFolders.suggested(for: agent) {
                        Text("Select \(folder) in your home folder")
                    }
                }
            }
            ForEach(roots) { root in
                RootStatusLine(root: root)
            }
        }
    }
}

/// One registered folder with a success or error state. Wrong folders are not scanned.
struct RootStatusLine: View {
    @Environment(AppModel.self) private var model
    let root: RootEntry
    var alwaysShowsRemove = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isValid ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(isValid ? .green : .red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(root.url.map(RealHome.abbreviate) ?? "Unavailable folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(isValid ? Color.secondary : Color.red)
            }
            Spacer()
            if !isValid || alwaysShowsRemove {
                Button("Remove", role: .destructive) { model.removeRoot(root.id) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var isValid: Bool { root.status == .granted(detected: true) }

    private var statusText: String {
        switch root.status {
        case .granted(detected: true):
            return "Access granted"
        case .granted(detected: false):
            let folder = AgentFolders.suggested(for: root.agent).map { " Select \($0) instead." } ?? ""
            return "Not a \(root.agent.displayName) data folder. Not scanned.\(folder)"
        case .needsReselect(let message):
            return message
        }
    }
}

extension ScanStopReason {
    var message: String {
        switch self {
        case .itemLimit(let limit): "Stopped after \(limit.formatted()) items."
        case .unreadableEntries(let count): "\(count.formatted()) items could not be read."
        case .enumerationFailed: "A folder could not be scanned."
        }
    }
}
