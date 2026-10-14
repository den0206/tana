import AgentSweepCore
import SwiftUI

struct RecentlyMovedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmsClear = false
    @State private var failure: String?
    @State private var refreshID = 0
    /// Batches as first shown, so a row that was put back stays visible as "✓ Put back" until the
    /// view goes away. The stored record itself drops the row, as before.
    @State private var seen: [RestoreBatch] = []
    @State private var back: Set<String> = []

    private struct Group: Identifiable {
        let id: String
        let items: [TrashedItem]
        let isBack: Bool
    }

    var body: some View {
        let batches = seen.map { ($0, groups(of: $0)) }.filter { !$0.1.isEmpty }
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Recently moved").font(.system(size: 26, weight: .bold)).tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                Text("Put items back to where they were, while they are still in the Trash.")
                    .foregroundStyle(Palette.muted).lineLimit(1)
            }
            WarningBanner(text: String(localized: "Quit the agent first. Nothing is overwritten when putting back, but whether the agent lists or resumes a restored conversation is not guaranteed."))
            if model.restoreSaveFailed {
                Text("These records could not be saved and will be lost when Agent Sweep quits. Put items back now, or use Finder later.")
                    .font(.system(size: 13)).foregroundStyle(Palette.danger)
            }
            if let failure {
                Text(failure).font(.system(size: 13)).foregroundStyle(Palette.danger).textSelection(.enabled)
            }
            if batches.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "trash").font(.system(size: 30, weight: .light)).foregroundStyle(Palette.disabled)
                        .accessibilityHidden(true)
                    Text("Nothing to put back").fontWeight(.semibold)
                    Text("Items you move to the Trash appear here for 30 days.").foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(batches, id: \.0.id) { batch, groups in
                            batchCard(batch, groups)
                        }
                    }
                    .padding(1)
                }
            }
            HStack(spacing: 14) {
                Text("Records cover the last 20 cleanups and expire after 30 days. Only paths are stored — Agent Sweep keeps no copies.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                Spacer()
                Button("Clear Records…") { confirmsClear = true }
                    .buttonStyle(SweepButtonStyle(height: 34, padding: 14, radius: 8, weight: .regular, foreground: Palette.danger))
                    .disabled(model.restoreBatches.isEmpty || model.isScanning || model.cleanup != nil)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 48).padding(.top, 28).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog("Clear restore records?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Records", role: .destructive) {
                model.clearRestoreRecords()
                seen = []
                back = []
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items stay in the Trash. Agent Sweep will no longer be able to put them back; use Finder instead.")
        }
        // The Trash changes outside the app, so every return to it asks again.
        .onChange(of: scenePhase) { if scenePhase == .active { refreshID += 1; model.refreshRestoreRecords() } }
        .onChange(of: model.restoreBatches.map(\.id), initial: true) {
            let known = Set(seen.map(\.id))
            seen = (model.restoreBatches.filter { !known.contains($0.id) } + seen).sorted { $0.date > $1.date }
        }
        .onAppear { model.refreshRestoreRecords() }
    }

    /// Rows still on record, plus the ones put back from this view.
    private func groups(of batch: RestoreBatch) -> [Group] {
        let live = Set(model.restoreBatches.first { $0.id == batch.id }?.items.map(\.groupID) ?? [])
        var order: [String] = []
        var items: [String: [TrashedItem]] = [:]
        for item in batch.items {
            if items[item.groupID] == nil { order.append(item.groupID) }
            items[item.groupID, default: []].append(item)
        }
        return order.compactMap { id in
            let isBack = back.contains("\(batch.id)/\(id)")
            return live.contains(id) || isBack ? Group(id: id, items: items[id] ?? [], isBack: isBack) : nil
        }
    }

    private func batchCard(_ batch: RestoreBatch, _ groups: [Group]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(batch.date.shortDay), \(batch.date.clock)").fontWeight(.bold)
                Text(batch.agent.displayName).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(batch.agent.tagColor, in: .rect(cornerRadius: 8))
                Text("\(groups.count) items · \(groups.flatMap(\.items).reduce(Int64(0)) { $0 + $1.sizeBytes }.fileSize)")
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                Spacer()
                Text("Expires \(batch.date.addingTimeInterval(RestoreStore.maxAge).formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.system(size: 12)).foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 18).padding(.vertical, 12).background(Palette.strip).hairline()
            ForEach(groups) { group in
                RestoreGroupRow(items: group.items, isBack: group.isBack, refreshID: refreshID) {
                    failure = model.restore(groupID: group.id, in: batch.id)
                    if failure == nil { back.insert("\(batch.id)/\(group.id)") }
                    refreshID += 1
                }
            }
        }
        .paperCard()
    }
}

private struct RestoreGroupRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let items: [TrashedItem]
    let isBack: Bool
    let refreshID: Int
    let restore: () -> Void
    @State private var availability: RestoreAvailability = .unavailable

    /// Records hold paths only, so the kind is read from where a transcript lives.
    private var kind: ItemKind {
        guard let path = items.first?.relativePath, path.hasSuffix(".jsonl"),
            path.hasPrefix("projects/") || path.hasPrefix("sessions/") else { return .kept }
        return .conversation
    }

    var body: some View {
        let gone = !isBack && availability == .missing
        HStack(spacing: 12) {
            KindTile(kind: kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(items.first?.relativePath ?? String(localized: "Moved item")).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(gone ? Palette.faint : Palette.ink)
                    .help(items.map(\.relativePath).joined(separator: "\n"))
                Text(detail).font(.system(size: 12))
                    .foregroundStyle(!isBack && availability == .partiallyAvailable ? Palette.warnInk : Palette.faint)
                    .lineLimit(1).help(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(items.reduce(Int64(0)) { $0 + $1.sizeBytes }.fileSize).monospacedDigit().foregroundStyle(Palette.muted)
            Group {
                if isBack {
                    Text("✓ Put back").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.okInk)
                } else if gone {
                    Text("Not in Trash").font(.system(size: 12)).foregroundStyle(Palette.faint)
                } else {
                    Button(action: restore) { Text("Put Back").frame(width: 104) }
                        .buttonStyle(SweepButtonStyle(height: 32, padding: 0, radius: 8, size: 13))
                        .disabled(model.isScanning || model.cleanup != nil)
                }
            }
            .frame(width: 104)
            .transition(reduceMotion ? .identity : .opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isBack)
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
        .hairline(Color(hex: 0xf6f5f1))
        .task(id: refreshID) {
            guard !isBack else { return }
            let items = items
            availability = await Task.detached { Restorer.availability(of: items) }.value
        }
    }

    private var detail: String {
        let related = items.count > 1 ? String(localized: "with \(items.count - 1) related folders") : String(localized: "1 item")
        if isBack { return related }
        switch availability {
        case .partiallyAvailable: return String(localized: "\(related) · some parts are no longer in the Trash; Put Back checks before retrying")
        case .unavailable: return String(localized: "\(related) · Trash status could not be verified; if Put Back fails, use Finder")
        case .available, .missing: return related
        }
    }
}
