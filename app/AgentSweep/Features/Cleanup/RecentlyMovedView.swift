import AgentSweepCore
import SwiftUI

struct RecentlyMovedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmsClear = false
    @State private var failure: String?
    @State private var refreshID = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Recently moved").font(.largeTitle.bold())
            Text("Put items back to their original location while they are still in the Trash.")
                .foregroundStyle(Palette.muted)
            Label("Quit the agent first. Nothing is overwritten, but listing or resuming a restored conversation is not guaranteed.", systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(Palette.review)
            if let failure { Text(failure).font(.callout).foregroundStyle(Palette.review).textSelection(.enabled) }
            if model.restoreBatches.isEmpty {
                ContentUnavailableView("Nothing to put back", systemImage: "trash", description: Text("Recent moves appear here for up to 30 days."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(model.restoreBatches) { batch in
                            RestoreBatchCard(batch: batch, refreshID: refreshID) { groupID in
                                failure = model.restore(groupID: groupID, in: batch.id)
                                refreshID += 1
                            }
                        }
                    }
                }
            }
            HStack {
                Text("Records cover the last 20 cleanups and expire after 30 days. Only paths are stored — Agent Sweep keeps no copies.")
                    .font(.caption).foregroundStyle(Palette.muted)
                Spacer()
                Button("Refresh status", systemImage: "arrow.clockwise") { refreshID += 1 }
                    .buttonStyle(SweepButtonStyle())
                Button("Clear Records…", role: .destructive) { confirmsClear = true }
                    .buttonStyle(SweepButtonStyle())
                    .disabled(model.restoreBatches.isEmpty || model.isScanning || model.cleanup != nil)
            }
        }
        .padding(28)
        .confirmationDialog("Clear restore records?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Records", role: .destructive) { model.clearRestoreRecords() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items stay in the Trash. Agent Sweep will no longer be able to put them back; use Finder instead.")
        }
        .onChange(of: scenePhase) { if scenePhase == .active { refreshID += 1; model.refreshRestoreRecords() } }
        .onAppear { model.refreshRestoreRecords() }
    }
}

private struct RestoreBatchCard: View {
    let batch: RestoreBatch
    let refreshID: Int
    let restore: (String) -> Void
    @State private var expanded = true

    private struct Group: Identifiable {
        let id: String
        let items: [TrashedItem]
    }
    private var groups: [Group] {
        var order: [String] = []
        var items: [String: [TrashedItem]] = [:]
        for item in batch.items {
            if items[item.groupID] == nil { order.append(item.groupID) }
            items[item.groupID, default: []].append(item)
        }
        return order.map { Group(id: $0, items: items[$0] ?? []) }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(groups) { group in
                RestoreGroupRow(items: group.items, refreshID: refreshID) { restore(group.id) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(batch.date.formatted(date: .abbreviated, time: .shortened)) · \(batch.agent.displayName)").font(.headline)
                Text("\(groups.count) groups · \(batch.items.reduce(Int64(0)) { $0 + $1.sizeBytes }.formatted(.byteCount(style: .file))) · expires \(batch.date.addingTimeInterval(RestoreStore.maxAge).dayStamp)")
                    .font(.caption).foregroundStyle(Palette.muted)
            }
        }.paperCard()
    }
}

private struct RestoreGroupRow: View {
    @Environment(AppModel.self) private var model
    let items: [TrashedItem]
    let refreshID: Int
    let restore: () -> Void
    @State private var availability: RestoreAvailability = .unavailable

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder").foregroundStyle(Palette.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(items.first?.relativePath ?? "Moved item").lineLimit(2).truncationMode(.middle)
                if items.count > 1 { Text("With \(items.count - 1) related folders").font(.caption).foregroundStyle(Palette.muted) }
                if availability == .partiallyAvailable {
                    Text("Some units are no longer in Trash. Put Back checks their original locations before retrying.")
                        .font(.caption).foregroundStyle(Palette.review)
                }
                if availability == .unavailable {
                    Text("Trash status could not be verified. If Put Back fails, use Finder.").font(.caption).foregroundStyle(Palette.muted)
                }
            }
            Spacer()
            Text(items.reduce(Int64(0)) { $0 + $1.sizeBytes }.formatted(.byteCount(style: .file))).monospacedDigit()
            if availability == .missing {
                Text("Not in Trash").font(.caption).foregroundStyle(Palette.muted)
            } else {
                Button("Put Back", action: restore).buttonStyle(SweepButtonStyle())
                    .disabled(model.isScanning || model.cleanup != nil)
            }
        }
        .padding(.vertical, 10)
        .task(id: refreshID) {
            let items = items
            availability = await Task.detached { Restorer.availability(of: items) }.value
        }
    }
}
