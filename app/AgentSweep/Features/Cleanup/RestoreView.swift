import AgentSweepCore
import SwiftUI

/// Lists what recent cleanups moved and puts one group back at a time (design §48 D5).
struct RestoreView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let agent: AgentID
    @State private var failure: String?

    var body: some View {
        let batches = model.restoreBatches.filter { $0.agent == agent }

        VStack(alignment: .leading, spacing: 12) {
            Text("Recently Moved: \(agent.displayName)").font(.title2.bold())
            Text(
                "Put Back returns an item to its original place while it is still in the Trash. Nothing is overwritten. Quit \(agent.displayName) first; whether it lists or resumes a restored conversation is not guaranteed."
            )
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Label(failure, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if batches.isEmpty {
                ContentUnavailableView("Nothing to Put Back", systemImage: "trash")
            } else {
                List {
                    ForEach(batches) { batch in
                        Section(batch.date.formatted(date: .abbreviated, time: .shortened)) {
                            ForEach(groups(in: batch), id: \.id) { group in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(group.items[0].relativePath)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        if group.items.count > 1 {
                                            Text("With \(group.items.count - 1) related folders")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .help(group.items.map(\.relativePath).joined(separator: "\n"))
                                    Spacer()
                                    Text(group.items.reduce(Int64(0)) { $0 + $1.sizeBytes }.formatted(.byteCount(style: .file)))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Button("Put Back") { failure = model.restore(groupID: group.id, in: batch.id) }
                                        .disabled(model.isScanning || model.cleanup != nil)
                                }
                            }
                        }
                    }
                }
                .listStyle(.bordered)
            }

            HStack {
                Text("Records cover the last 20 cleanups and expire after 30 days.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 660, height: 520)
    }

    /// Items of one batch grouped by what moved together, in the order they moved.
    private func groups(in batch: RestoreBatch) -> [(id: String, items: [TrashedItem])] {
        var order: [String] = []
        var byGroup: [String: [TrashedItem]] = [:]
        for item in batch.items {
            if byGroup[item.groupID] == nil { order.append(item.groupID) }
            byGroup[item.groupID, default: []].append(item)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }
}
