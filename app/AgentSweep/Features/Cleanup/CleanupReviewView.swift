import AgentSweepCore
import SwiftUI

/// All selected agents share one review, one Stop action, and one result report.
struct CleanupReviewView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let state = model.cleanup {
                Text(title(state))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.phase)
                    .font(.system(size: 22, weight: .bold)).tracking(-0.2)
                    .accessibilityAddTraits(.isHeader)
                if state.phase == .preparing {
                    ProgressView("Checking items again…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack {
                        Spacer()
                        Button("Cancel", role: .cancel) { model.closeCleanup() }
                            .buttonStyle(SweepButtonStyle(height: 36, radius: 8, weight: .regular)).keyboardShortcut(.cancelAction)
                    }
                } else {
                    CleanupContent(state: state)
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.cleanup?.phase == .preparing)
        .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 22)
        .frame(width: 680, height: 680)
        .background(Palette.card)
        .font(.system(size: 14))
        .foregroundStyle(Palette.ink)
        .interactiveDismissDisabled(model.cleanup?.phase == .running)
    }

    private func title(_ state: CleanupState) -> String {
        switch state.phase {
        case .preparing, .reviewing:
            state.agents.count == 1 ? String(localized: "Move \(state.agents[0].displayName) Items to Trash") : String(localized: "Move Items to Trash")
        case .running: String(localized: "Moving to Trash…")
        case .finished: String(localized: "Cleanup Finished")
        }
    }
}

private func itemKind(of group: CleanupGroup) -> ItemKind {
    group.isConversation ? .conversation : group.isUnverified ? .unverified : .safe
}

private struct CleanupContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let state: CleanupState

    var body: some View {
        let selected = state.selectedGroups
        let names = state.agents.map(\.displayName).formatted()
        let moved = selected.filter { state.outcome(of: $0) == .moved }
        Group {
            switch state.phase {
            case .running:
                let done = selected.filter { state.outcome(of: $0) != nil }.count
                let movedBytes = selected.flatMap(\.units).filter { state.outcomes[$0.id] == .moved }.reduce(Int64(0)) { $0 + $1.sizeBytes }
                VStack(alignment: .leading, spacing: 8) {
                    Text(state.stopRequested
                        ? String(localized: "Stopping after the current move…")
                        : String(localized: "Moving \(min(done + 1, selected.count)) of \(selected.count) · \(movedBytes.fileSize) moved so far"))
                        .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    Capsule().fill(Palette.chip).frame(height: 8)
                        .overlay(alignment: .leading) {
                            GeometryReader { bar in
                                Capsule().fill(Palette.green).frame(width: bar.size.width * Double(done) / Double(max(1, selected.count)))
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: done)
                            }
                        }
                        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(done) of \(selected.count)")
                    Text(String(localized: "Each item is checked again right before it moves. Stop finishes the current item and leaves the rest in place.")
                        + (state.agents.count > 1 ? String(localized: " A failed move or Stop also stops the remaining agents.") : ""))
                        .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            case .finished where moved.count == selected.count:
                Label("Moved all \(selected.count) items (\(bytes(moved))) to the Trash.", systemImage: "checkmark.circle")
                    .fontWeight(.semibold).foregroundStyle(Palette.limeInk)
                    .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.okFill, in: .rect(cornerRadius: 10))
            case .finished:
                let outcomes = selected.map { state.outcome(of: $0) }
                let skipped = outcomes.filter { if case .skipped = $0 { true } else { false } }.count
                let failed = outcomes.filter { if case .failed = $0 { true } else { false } }.count
                VStack(alignment: .leading, spacing: 4) {
                    Label("Moved \(moved.count) of \(selected.count) items (\(bytes(moved))).", systemImage: "exclamationmark.triangle")
                        .fontWeight(.semibold)
                    Text("Skipped \(skipped) · Failed \(failed) · Not attempted \(selected.count - moved.count - skipped - failed). Items that did not move are untouched — scan again and retry.")
                        .font(.system(size: 13)).padding(.leading, 28).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Palette.warnText)
                .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.warnFill, in: .rect(cornerRadius: 10))
            case .preparing, .reviewing:
                Text("\(selected.count) items · \(bytes(selected)) will move to the Trash.")
                    .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                WarningBanner(text: state.agents.count == 1
                    ? String(localized: "Quit \(names) first — its CLI, IDE extensions and app. Each item is checked again right before it moves, and skipped if anything changed.")
                    : String(localized: "Quit \(names) first — their CLIs, IDE extensions and apps. Each item is checked again right before it moves, and skipped if anything changed."))
                Group {
                    if selected.contains(where: { $0.isConversation && $0.units[0].agent == .claudeCode }) {
                        Text("Each conversation moves together with the files that belong only to it. A moved conversation can no longer be resumed. It has been unchanged for 24 hours, but quitting the agent cannot be verified.")
                    }
                    if selected.contains(where: { $0.isConversation && $0.units[0].agent == .codex }) {
                        Text("Each Codex thread moves together with its generated images. A moved thread can no longer be resumed. Codex’s database is not updated: the thread list may keep an entry that no longer opens, and a copy of the text stays in thread_history_1.sqlite.")
                    }
                }
                .font(.system(size: 13)).foregroundStyle(Palette.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                let unverified = selected.filter(\.isUnverified).count
                if unverified > 0 {
                    Toggle(isOn: Binding(
                        get: { model.cleanup?.unverifiedConfirmed ?? false },
                        set: { model.cleanup?.unverifiedConfirmed = $0 })
                    ) {
                        Text("\(Text("\(unverified) files are not verified.").fontWeight(.semibold).foregroundStyle(Palette.purpleInk)) \(names) may still need them. I understand the risk and will move them anyway — they can be put back from the Trash.")
                            .font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 4)
                    }
                    .toggleStyle(.checkbox).tint(Palette.purpleCheck)
                    .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.purpleFill, in: .rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.purpleRing) }
                }
            }
        }
        .id(state.phase)
        .transition(reduceMotion ? .identity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: state.phase)

        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(state.agents) { agent in
                    let groups = (state.plans[agent]?.groups ?? []).filter { state.phase == .reviewing || !state.deselected.contains($0.id) }
                    if state.agents.count > 1, !groups.isEmpty {
                        Text(agent.displayName).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 7).background(Palette.strip).hairline()
                            .accessibilityAddTraits(.isHeader)
                    }
                    // Conversations, then Safe, then Not verified.
                    ForEach([ItemKind.conversation, .safe, .unverified], id: \.self) { kind in
                        ForEach(groups.filter { itemKind(of: $0) == kind }) { group in
                            CleanupGroupRow(group: group, state: state, isCurrent: group.id == selected.first { state.outcome(of: $0) == nil }?.id)
                        }
                    }
                }
                if state.groups.isEmpty {
                    ContentUnavailableView("Nothing to move", systemImage: "checkmark.circle", description: Text("No matching items passed verification. Scan again and retry."))
                        .padding(.vertical, 40)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .paperCard(radius: 12)

        Text(caption).font(.system(size: 12)).foregroundStyle(Palette.faint).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)

        HStack(spacing: 10) {
            switch state.phase {
            case .preparing, .reviewing:
                Spacer()
                Button("Cancel", role: .cancel) { model.closeCleanup() }
                    .buttonStyle(SweepButtonStyle(height: 36, radius: 8, weight: .regular)).keyboardShortcut(.cancelAction)
                Button("Move to Trash") { model.runCleanup() }
                    .buttonStyle(SweepButtonStyle(prominent: true, height: 36, padding: 18, radius: 8, weight: .bold))
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || state.needsUnverifiedConfirmation)
            case .running:
                Spacer()
                Button("Stop") { model.stopCleanup() }
                    .buttonStyle(SweepButtonStyle(height: 36, padding: 18, radius: 8, weight: .regular)).disabled(state.stopRequested)
            case .finished:
                Button("Open Recently moved") {
                    model.closeCleanup()
                    model.selectedRoute = .recentlyMoved
                }
                .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.link)
                Spacer()
                Button("Done") { model.closeCleanup() }
                    .buttonStyle(SweepButtonStyle(prominent: true, height: 36, padding: 22, radius: 8, weight: .bold))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func bytes(_ groups: [CleanupGroup]) -> String {
        groups.reduce(Int64(0)) { $0 + $1.sizeBytes }.fileSize
    }

    private var caption: String {
        let names = state.agents.map(\.displayName).formatted()
        switch state.phase {
        case .running: return String(localized: "You can keep using your Mac. Items already moved stay in the Trash if you stop.")
        case .finished: return String(localized: "Done rescans \(names). Put items back from Recently moved for 30 days, until the Trash is emptied.")
        case .preparing, .reviewing:
            var notes: [String] = []
            let excluded = state.agents.reduce(0) { $0 + (state.plans[$1]?.unplannableCount ?? 0) }
            if excluded > 0 { notes.append(String(localized: "\(excluded.formatted()) candidates were left out: verification failed or the plan reached its resource limit.")) }
            if state.outsidePlanSafeFileCount > 0 {
                notes.append(String(localized: "\(state.outsidePlanSafeFileCount.formatted()) Safe files are outside this plan (list limits or failed verification); rescan after cleanup to include more."))
            }
            notes.append(String(localized: "Moved items can be put back from Recently moved until the Trash is emptied. Disk space is freed when the Trash is emptied."))
            return notes.joined(separator: " ")
        }
    }
}

private struct CleanupGroupRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let group: CleanupGroup
    let state: CleanupState
    /// The item being moved right now.
    let isCurrent: Bool
    @State private var showsUnits = false

    var body: some View {
        let on = !state.deselected.contains(group.id)
        let outcome = outcome
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                if state.phase == .reviewing {
                    Toggle(group.title, isOn: Binding(
                        get: { !(model.cleanup?.deselected.contains(group.id) ?? true) },
                        set: { isOn in
                            if isOn { model.cleanup?.deselected.remove(group.id) }
                            else { model.cleanup?.deselected.insert(group.id) }
                        }))
                        .toggleStyle(.checkbox).labelsHidden().tint(Palette.check)
                        .accessibilityLabel("Include \(group.session?.displayTitle ?? group.title)")
                }
                AgentBadge(agent: group.units[0].agent)
                KindTile(kind: itemKind(of: group))
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.session?.displayTitle ?? group.title).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(on ? Palette.ink : Palette.faint)
                        .help(group.session?.titleNotice ?? group.session?.displayTitle ?? group.title)
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsUnits.toggle() }
                    } label: {
                        Text(outcome?.detail ?? detail).font(.system(size: 12))
                            .foregroundStyle(outcome?.detail == nil ? Palette.faint : outcome?.color ?? Palette.faint)
                            .lineLimit(showsUnits ? nil : 1).truncationMode(.middle).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .help("Show what moves")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(group.sizeBytes.fileSize).monospacedDigit().foregroundStyle(Palette.muted)
                if let outcome {
                    Text(outcome.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(outcome.color)
                        .frame(width: 92, alignment: .trailing)
                }
            }
            if showsUnits {
                ForEach(group.units) { unit in
                    HStack {
                        Text(unit.relativePath + (unit.isDirectory ? "/" : "")).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer()
                        Text(unit.sizeBytes.fileSize).monospacedDigit()
                    }
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.muted)
                    .padding(.leading, state.phase == .reviewing ? 96 : 68)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(on ? Palette.card : Palette.strip)
        .hairline()
    }

    private var detail: String {
        if group.isConversation {
            var parts: [String] = []
            if let path = group.session?.projectPath { parts.append(RealHome.abbreviate(URL(fileURLWithPath: path))) }
            let related = group.units.count - 1
            if related > 0 { parts.append(String(localized: "\(related) related folders")) }
            if let date = group.modifiedAt { parts.append(String(localized: "last changed \(date.shortDay)")) }
            return parts.joined(separator: " · ")
        }
        if group.isUnverified { return String(localized: "Not verified · File") }
        let files = group.units.reduce(0) { $0 + $1.fileCount }
        return String(localized: "Safe · \(files) files")
    }

    private var outcome: (label: String, color: Color, detail: String?)? {
        guard state.phase != .reviewing else { return nil }
        switch state.outcome(of: group) {
        case .moved: return (String(localized: "✓ Moved"), Palette.okInk, nil)
        case .skipped(let reason): return (String(localized: "Skipped"), Palette.warnInk, String(localized: "Skipped — \(reason.message) Nothing in this item moved."))
        case .failed(let message): return (String(localized: "Failed"), Palette.danger, String(localized: "Failed — \(message)"))
        case .notAttempted: return (String(localized: "Not attempted"), Palette.faint, nil)
        case nil:
            if state.phase == .finished { return (String(localized: "Not attempted"), Palette.faint, nil) }
            return isCurrent && !state.stopRequested ? (String(localized: "Moving…"), Palette.ink, nil) : (String(localized: "Waiting"), Palette.faint, nil)
        }
    }
}
