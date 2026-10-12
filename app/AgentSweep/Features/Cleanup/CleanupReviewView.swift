import AgentSweepCore
import SwiftUI

/// Review and report one cleanup: Safe items and the conversations the user selects (design §48).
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
        .frame(width: 660, height: 620)
        .interactiveDismissDisabled(model.cleanup?.phase == .running)
    }
}

private struct CleanupContent: View {
    @Environment(AppModel.self) private var model
    let state: CleanupState
    let plan: CleanupPlan

    var body: some View {
        let selected = state.selectedGroups
        let selectedBytes = selected.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let hasConversations = plan.groups.contains(where: \.isConversation)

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
            if hasConversations {
                Text(
                    "\(state.isSelection ? "" : "会話は初期状態で未選択です。")選択した会話は、本体と専用の関連ファイルをまとめて移動します。移動した会話は再開できなくなり、参照している別の会話にも影響する場合があります。24時間変更がないことは確認していますが、Agentの終了は保証できません。"
                )
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                if state.agent == .codex {
                    Text("Codexのデータベースは更新しません。一覧に開けない項目が残る場合があり、会話内容の写しもデータベース内に残ります。")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        if state.phase == .reviewing, selected.contains(where: \.isUnverified) {
            let count = selected.filter(\.isUnverified).count
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    "\(count.formatted()) 件は用途を確認できていないファイルです。Agent が必要としている可能性があり、移動すると動作しなくなる場合があります。",
                    systemImage: "questionmark.diamond.fill"
                )
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                Toggle(
                    "リスクを理解し、自分の判断で移動します（ゴミ箱から元に戻せます）",
                    isOn: Binding(
                        get: { state.unverifiedConfirmed }, set: { model.cleanup?.unverifiedConfirmed = $0 }))
            }
            .font(.callout)
        }

        if plan.groups.isEmpty {
            ContentUnavailableView(
                "Nothing to Move", systemImage: "checkmark.circle",
                description: Text("No matching items passed the checks. In-use or changed items are excluded. Scan again and retry."))
                .frame(maxHeight: .infinity)
        } else {
            List(plan.groups) { group in
                CleanupGroupRow(group: group, state: state)
            }
            .listStyle(.bordered)
        }

        VStack(alignment: .leading, spacing: 2) {
            if plan.unplannableCount > 0 {
                Text("\(plan.unplannableCount.formatted()) items were left out because verification failed or the cleanup plan reached its limit.")
            }
            if state.unlistedItemCount > 0 {
                Text("\(state.unlistedItemCount.formatted()) more files were not listed. Scan again after this cleanup to include them.")
            }
            Text("Moved items can be put back from Recently Moved until the Trash is emptied. Disk space is freed when the Trash is emptied.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)

        HStack {
            if hasConversations, !state.isSelection, state.phase == .reviewing {
                Menu("Select Conversations") {
                    ForEach([7, 30, 90], id: \.self) { days in
                        Button("Unchanged for \(days) Days or More") { model.selectConversations(olderThanDays: days) }
                    }
                    Divider()
                    Button("None") { model.selectConversations(olderThanDays: nil) }
                }
                .fixedSize()
            }
            Spacer()
            switch state.phase {
            case .preparing, .reviewing:
                Button("Cancel", role: .cancel) { model.closeCleanup() }
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash") { model.runCleanup() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || state.needsUnverifiedConfirmation)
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
        case .preparing, .reviewing: "Move \(state.agent.displayName) Items to Trash"
        case .running: "Moving to Trash…"
        case .finished: "Cleanup Finished"
        }
    }
}

private struct CleanupGroupRow: View {
    @Environment(AppModel.self) private var model
    let group: CleanupGroup
    let state: CleanupState

    var body: some View {
        HStack(spacing: 8) {
            if state.phase == .reviewing {
                Toggle(
                    group.title,
                    isOn: Binding(
                        get: { !state.deselected.contains(group.id) },
                        set: { isOn in
                            if isOn { model.cleanup?.deselected.remove(group.id) } else { model.cleanup?.deselected.insert(group.id) }
                        })
                )
                .labelsHidden()
            }
            Image(systemName: group.isConversation ? "bubble.left.and.text.bubble.right" : group.units[0].isDirectory ? "folder" : "doc")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.session?.title ?? group.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(group.units.map(\.relativePath).joined(separator: "\n"))
            }
            Spacer()
            Text(group.sizeBytes.formatted(.byteCount(style: .file)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if let outcome = state.outcome(of: group) {
                OutcomeBadge(outcome: outcome)
            } else if state.deselected.contains(group.id), state.phase != .reviewing {
                Text("Not selected").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var detail: String {
        guard group.isConversation else {
            return (group.isUnverified ? "Not verified · " : "") + group.units[0].category.displayName
        }
        var parts: [String] = []
        if let session = group.session {
            let path = model.results.projectPath(agent: group.units[0].agent, projectID: session.projectID)
            parts.append(path.map { RealHome.abbreviate(URL(fileURLWithPath: $0)) } ?? session.projectID)
        }
        if parts.last?.isEmpty != false { parts = ["Conversation"] }
        if group.units.count > 1 { parts.append("\(group.units.count - 1) related folders") }
        if let modified = group.modifiedAt {
            parts.append("last changed \(modified.dayStamp)")
        }
        return parts.joined(separator: " · ")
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
        let groups = state.selectedGroups
        let units = groups.flatMap(\.units)
        let movedBytes = units.filter { state.outcomes[$0.id] == .moved }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let outcomes = groups.map { state.outcome(of: $0) }
        let moved = outcomes.filter { $0 == .moved }.count
        let skipped = outcomes.filter { if case .skipped = $0 { true } else { false } }.count
        let failed = outcomes.filter { if case .failed = $0 { true } else { false } }.count

        VStack(alignment: .leading, spacing: 4) {
            if moved == groups.count {
                Label(
                    "Moved all \(groups.count.formatted()) items (\(movedBytes.formatted(.byteCount(style: .file)))) to the Trash.",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
            } else {
                Label(
                    "Moved \(moved.formatted()) of \(groups.count.formatted()) items (\(movedBytes.formatted(.byteCount(style: .file)))).",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
                Text(
                    "Skipped \(skipped.formatted()) · Failed \(failed.formatted()) · Not attempted \((groups.count - moved - skipped - failed).formatted()). Hover over a status for the reason."
                )
                .foregroundStyle(.secondary)
            }
            Text("Done rescans \(state.agent.displayName). To put items back, open Recently Moved on the agent's page.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.headline)
    }
}
