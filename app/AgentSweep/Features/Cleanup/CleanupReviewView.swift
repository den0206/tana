import AgentSweepCore
import SwiftUI

/// Review and report Safe cleanup or explicitly acknowledged manual history cleanup.
struct CleanupReviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let state = model.cleanup {
                if state.phase == .preparing {
                    ProgressView("Checking items again…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let plan = state.plan {
                    CleanupContent(state: state, plan: plan)
                }
            }
        }
        .padding(20)
        .frame(width: 660, height: model.cleanup?.mode == .conversationHistory ? 720 : 520)
        .interactiveDismissDisabled(model.cleanup?.phase == .running)
    }
}

private struct CleanupContent: View {
    @Environment(AppModel.self) private var model
    let state: CleanupState
    let plan: CleanupPlan

    var body: some View {
        let selected = state.selectedUnits
        let selectedBytes = selected.reduce(Int64(0)) { $0 + $1.sizeBytes }

        Text(title).font(.title2.bold())

        switch state.phase {
        case .finished:
            CleanupSummary(state: state)
        default:
            Text(
                "\(selectedBytes.formatted(.byteCount(style: .file))) in \(selected.count.formatted()) items will move to the Trash."
            )
            .font(.headline)
            Label(
                "Quit \(state.agent.displayName) first — its CLI, IDE extensions and app. Each item is checked again right before it moves, and skipped if anything changed.",
                systemImage: "exclamationmark.triangle"
            )
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            if state.mode == .conversationHistory {
                Text("会話履歴の本体のみを移動します。関連ファイルは残ります。移動した履歴は再開できなくなり、別の会話にも影響する場合があります。元の場所への復元後も、Agentでの再開・一覧復旧は保証できません。")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if state.agent == .codex {
                    Text("Codexの一覧・DB情報は更新しないため、開けない項目が一覧に残る場合があります。")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("AgentのCLI・IDE・アプリ・バックグラウンド処理を終了し、履歴の喪失・他の会話への影響・一覧情報が残る可能性を確認しました", isOn: Binding(
                    get: { state.historyConfirmed },
                    set: { model.cleanup?.historyConfirmed = $0 }))
                    .fixedSize(horizontal: false, vertical: true)
                    .disabled(state.phase != .reviewing)
                Text("このアプリでは終了を保証できません。整理が終わるまでAgentを再起動しないでください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        if plan.units.isEmpty {
            ContentUnavailableView(
                "Nothing to Move", systemImage: "checkmark.circle",
                description: Text("No matching files passed the checks. In-use or changed files are excluded. Scan again and retry."))
        } else {
            List(plan.units) { unit in
                CleanupUnitRow(unit: unit, state: state)
            }
            .listStyle(.bordered)
        }

        VStack(alignment: .leading, spacing: 2) {
            if plan.unplannableCount > 0 {
                Text("\(plan.unplannableCount.formatted()) files were left out because verification failed or the cleanup plan reached its limit.")
            }
            if state.unlistedItemCount > 0 {
                Text("\(state.unlistedItemCount.formatted()) more files were not listed. Scan again after this cleanup to include them.")
            }
            Text("Restore items from the Trash in Finder if needed. Disk space is freed when the Trash is emptied.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)

        HStack {
            Spacer()
            switch state.phase {
            case .preparing, .reviewing:
                Button("Cancel", role: .cancel) { model.closeCleanup() }
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash") { model.runCleanup() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || (state.mode == .conversationHistory && !state.historyConfirmed))
            case .running:
                ProgressView().controlSize(.small)
                Button("Stop") { model.stopCleanup() }
            case .finished:
                Button("Done") { model.closeCleanup() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var title: String {
        switch state.phase {
        case .preparing, .reviewing:
            state.mode == .conversationHistory ? "会話履歴を手動で整理：\(state.agent.displayName)" : "Move \(state.agent.displayName) Items to Trash"
        case .running: "Moving to Trash…"
        case .finished: "Cleanup Finished"
        }
    }
}

private struct CleanupUnitRow: View {
    @Environment(AppModel.self) private var model
    let unit: CleanupUnit
    let state: CleanupState

    var body: some View {
        HStack(spacing: 8) {
            if state.phase == .reviewing {
                Toggle(
                    unit.relativePath,
                    isOn: Binding(
                        get: { !state.deselected.contains(unit.id) },
                        set: { isOn in
                            if isOn { model.cleanup?.deselected.remove(unit.id) } else { model.cleanup?.deselected.insert(unit.id) }
                        })
                )
                .labelsHidden()
            }
            Image(systemName: unit.isDirectory ? "folder" : "doc")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(unit.relativePath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(unit.category.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(unit.sizeBytes.formatted(.byteCount(style: .file)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if let outcome = state.outcomes[unit.id] {
                OutcomeBadge(outcome: outcome)
            } else if state.deselected.contains(unit.id), state.phase != .reviewing {
                Text("Not selected").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct OutcomeBadge: View {
    let outcome: CleanupOutcome

    var body: some View {
        switch outcome {
        case .moved:
            Label("Moved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Label("Failed", systemImage: "xmark.octagon.fill").foregroundStyle(.red).help(message)
        case .skipped(let reason):
            Label("Skipped", systemImage: "forward.circle").foregroundStyle(.orange).help(reason.message)
        case .notAttempted:
            Label("Not attempted", systemImage: "circle.dashed").foregroundStyle(.secondary)
        }
    }
}

private struct CleanupSummary: View {
    let state: CleanupState

    var body: some View {
        let units = state.selectedUnits
        let moved = units.filter { state.outcomes[$0.id] == .moved }
        let movedBytes = moved.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let skipped = units.filter { if case .skipped = state.outcomes[$0.id] { true } else { false } }.count
        let failed = units.filter { if case .failed = state.outcomes[$0.id] { true } else { false } }.count
        let notAttempted = units.count - moved.count - skipped - failed

        VStack(alignment: .leading, spacing: 4) {
            if moved.count == units.count {
                Label(
                    "Moved all \(units.count.formatted()) items (\(movedBytes.formatted(.byteCount(style: .file)))) to the Trash.",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
            } else {
                Label(
                    "Moved \(moved.count.formatted()) of \(units.count.formatted()) items (\(movedBytes.formatted(.byteCount(style: .file)))).",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
                Text(
                    "Skipped \(skipped.formatted()) · Failed \(failed.formatted()) · Not attempted \(notAttempted.formatted()). Hover over a status for the reason."
                )
                .foregroundStyle(.secondary)
            }
            Text("Done rescans \(state.agent.displayName). To retry, review again after the scan.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.headline)
    }
}
