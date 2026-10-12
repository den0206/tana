import AgentSweepCore
import SwiftUI

/// All selected agents share one review, one Stop action, and one result report.
struct CleanupReviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let state = model.cleanup {
                Text(title(state)).font(.title2.bold())
                if state.phase == .preparing {
                    ProgressView("Checking items again…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack {
                        Spacer()
                        Button("Cancel", role: .cancel) { model.closeCleanup() }
                            .buttonStyle(SweepButtonStyle()).keyboardShortcut(.cancelAction)
                    }
                } else {
                    CleanupContent(state: state)
                }
            }
        }
        .padding(24)
        .frame(width: 760, height: 740)
        .background(Palette.paper)
        .foregroundStyle(Palette.ink)
        .interactiveDismissDisabled(model.cleanup?.phase == .running)
    }

    private func title(_ state: CleanupState) -> String {
        switch state.phase {
        case .preparing, .reviewing: "Move to Trash"
        case .running: "Moving to Trash…"
        case .finished: "Cleanup finished"
        }
    }
}

private enum ReviewKind: String, CaseIterable, Identifiable {
    case conversations, safe, unverified
    var id: Self { self }
    var title: String {
        switch self {
        case .conversations: "Conversations"
        case .safe: "Safe to remove"
        case .unverified: "Not verified"
        }
    }
    func contains(_ group: CleanupGroup) -> Bool {
        switch self {
        case .conversations: group.isConversation
        case .safe: !group.isConversation && !group.isUnverified
        case .unverified: group.isUnverified
        }
    }
}

private struct CleanupContent: View {
    @Environment(AppModel.self) private var model
    let state: CleanupState

    var body: some View {
        let selected = state.selectedGroups
        let selectedBytes = selected.reduce(Int64(0)) { $0 + $1.sizeBytes }
        if state.phase == .finished {
            CleanupSummary(state: state)
        } else {
            Text("\(selectedBytes.formatted(.byteCount(style: .file))) · \(selected.count.formatted()) verified move groups")
                .font(.headline).monospacedDigit()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Quit \(state.agents.map(\.displayName).formatted()) first — CLI, IDE extensions and app. Each item is checked again right before it moves.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.review)
                    if state.groups.contains(where: \.isConversation) {
                        Text("選択した会話は本体と専用関連ファイルをまとめて移動します。履歴と再開能力を失い、参照している別の会話にも影響する場合があります。24時間の静止を確認していますが、Agentの終了は保証できません。")
                        if state.plans[.codex]?.groups.contains(where: \.isConversation) == true {
                            Text("Codex の DB / index は更新しません。一覧に開けない項目が残り、会話内容の写しも DB と thread_history_1.sqlite に残ります。")
                        }
                    }
                    if state.phase == .reviewing, selected.contains(where: \.isUnverified) {
                        Text("Not verified のファイルは Agent が必要としている可能性があります。用途が不明なため、移動すると動作しなくなる場合があります。")
                            .foregroundStyle(Palette.unknown)
                        Toggle("リスクを理解し、自分の判断で移動します", isOn: Binding(
                            get: { model.cleanup?.unverifiedConfirmed ?? false },
                            set: { model.cleanup?.unverifiedConfirmed = $0 }))
                    }
                }.font(.callout).fixedSize(horizontal: false, vertical: true)
            }.frame(maxHeight: 155)
        }
        if state.phase == .running {
            ProgressView(value: Double(state.outcomes.count), total: Double(max(1, selected.flatMap(\.units).count)))
            Text(state.stopRequested ? "Stopping after the current move…" : "\(state.outcomes.count) units processed · failure or Stop also stops the remaining agents")
                .font(.caption).foregroundStyle(Palette.muted)
        }
        if state.groups.isEmpty {
            ContentUnavailableView("Nothing to move", systemImage: "checkmark.circle", description: Text("No matching items passed verification. Scan again and retry."))
                .frame(maxHeight: .infinity)
        } else {
            List {
                ForEach(state.agents) { agent in
                    Section(agent.displayName) {
                        ForEach(ReviewKind.allCases) { kind in
                            let groups = (state.plans[agent]?.groups ?? []).filter(kind.contains)
                            if !groups.isEmpty {
                                Section(kind.title) {
                                    ForEach(groups) { group in CleanupGroupRow(group: group, state: state) }
                                }
                            }
                        }
                        if let count = state.plans[agent]?.unplannableCount, count > 0 {
                            Text("\(count.formatted()) candidates excluded: verification failed or the plan reached its resource limit.")
                                .font(.caption).foregroundStyle(Palette.review)
                        }
                    }
                }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
        }
        VStack(alignment: .leading, spacing: 4) {
            if state.outsidePlanSafeFileCount > 0 {
                Text("\(state.outsidePlanSafeFileCount.formatted()) Safe files are outside this plan because of list or plan limits, or failed verification. Folder units include their unlisted files. Rescan after cleanup to include more.")
            }
            Text("Only the verified amount above can move. Trash moves do not immediately free disk space. Restore records cover the last 20 runs for 30 days.")
        }.font(.caption).foregroundStyle(Palette.muted)
        HStack {
            Spacer()
            switch state.phase {
            case .preparing, .reviewing:
                Button("Cancel", role: .cancel) { model.closeCleanup() }
                    .buttonStyle(SweepButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Move to Trash", systemImage: "trash") { model.runCleanup() }
                    .buttonStyle(SweepButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || state.needsUnverifiedConfirmation)
            case .running:
                Button("Stop") { model.stopCleanup() }
                    .buttonStyle(SweepButtonStyle()).disabled(state.stopRequested)
            case .finished:
                Button("View in Recently moved") {
                    model.closeCleanup()
                    model.selectedRoute = .recentlyMoved
                }.buttonStyle(SweepButtonStyle())
                Button("Done") { model.closeCleanup() }
                    .buttonStyle(SweepButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct CleanupGroupRow: View {
    @Environment(AppModel.self) private var model
    let group: CleanupGroup
    let state: CleanupState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                if state.phase == .reviewing {
                    Toggle(group.title, isOn: Binding(
                        get: { !(model.cleanup?.deselected.contains(group.id) ?? true) },
                        set: { isOn in
                            if isOn { model.cleanup?.deselected.remove(group.id) }
                            else { model.cleanup?.deselected.insert(group.id) }
                        }))
                        .labelsHidden().accessibilityLabel("Select \(group.session?.displayTitle ?? group.title)")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.session?.displayTitle ?? group.title).lineLimit(2).truncationMode(.middle)
                    if let notice = group.session?.titleNotice {
                        Text(notice).font(.caption).foregroundStyle(Palette.review)
                    }
                    if let date = group.modifiedAt {
                        Text("Last changed · \(date.dayStamp)").font(.caption).foregroundStyle(Palette.muted)
                    }
                }
                Spacer()
                Text(group.sizeBytes.formatted(.byteCount(style: .file))).monospacedDigit()
                if let outcome = state.outcome(of: group) { OutcomeBadge(outcome: outcome) }
                else if state.phase != .reviewing && state.deselected.contains(group.id) {
                    Text("Not selected").font(.caption).foregroundStyle(Palette.muted)
                }
            }
            if group.isConversation || state.phase == .finished {
                DisclosureGroup(group.isConversation ? "Transcript and \(group.units.count - 1) related folders" : "Move details") {
                    ForEach(group.units) { unit in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(unit.relativePath).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                                Spacer()
                                Text(unit.sizeBytes.formatted(.byteCount(style: .file))).monospacedDigit()
                            }
                            if let outcome = state.outcomes[unit.id] { OutcomeBadge(outcome: outcome) }
                        }.font(.caption).padding(.vertical, 4)
                    }
                }.font(.caption).foregroundStyle(Palette.muted)
            }
        }.padding(.vertical, 4).listRowBackground(Palette.card)
    }
}

private struct OutcomeBadge: View {
    let outcome: CleanupOutcome
    var body: some View {
        switch outcome {
        case .moved: Label("Moved", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.limeInk)
        case .failed(let message): Label("Failed · \(message)", systemImage: "xmark.octagon").foregroundStyle(Palette.review)
        case .skipped(let reason): Label("Skipped · \(reason.message)", systemImage: "forward.circle").foregroundStyle(Palette.review)
        case .notAttempted: Label("Not attempted", systemImage: "circle.dashed").foregroundStyle(Palette.muted)
        }
    }
}

private struct CleanupSummary: View {
    let state: CleanupState
    var body: some View {
        let units = state.selectedGroups.flatMap(\.units)
        let moved = units.filter { state.outcomes[$0.id] == .moved }
        let failed = units.filter { if case .failed = state.outcomes[$0.id] { true } else { false } }.count
        let skipped = units.filter { if case .skipped = state.outcomes[$0.id] { true } else { false } }.count
        VStack(alignment: .leading, spacing: 6) {
            Label("Moved \(moved.count) of \(units.count) units · \(moved.reduce(Int64(0)) { $0 + $1.sizeBytes }.formatted(.byteCount(style: .file)))", systemImage: moved.count == units.count ? "checkmark.circle.fill" : "exclamationmark.triangle")
                .font(.headline).foregroundStyle(moved.count == units.count ? Palette.limeInk : Palette.review)
            Text("Skipped \(skipped) · Failed \(failed) · Not attempted \(units.count - moved.count - failed - skipped)")
                .font(.callout).foregroundStyle(Palette.muted)
            Text("Expand a row for each unit's result. Closing rescans the agents whose items were attempted.")
                .font(.caption).foregroundStyle(Palette.muted)
        }
    }
}
