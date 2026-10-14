import AgentSweepCore
import SwiftUI

/// Aggregates of past cleanups (design §38). Counts and sizes only; nothing here can be put back.
struct CleanupHistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Cleanup History").font(.system(size: 26, weight: .bold)).tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                Text("What each cleanup moved to the Trash.").foregroundStyle(Palette.muted).lineLimit(1)
            }
            if model.history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 30, weight: .light))
                        .foregroundStyle(Palette.disabled).accessibilityHidden(true)
                    Text("No cleanups yet").fontWeight(.semibold)
                    Text("Each cleanup is summarized here after it finishes.").foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.history) { entry in row(entry) }
                    }
                    .paperCard()
                    .padding(1)
                }
            }
            HStack(spacing: 14) {
                Text("Keeps the last \(CleanupHistoryStore.maxEntries) cleanups. Only counts and sizes are stored — no file names or paths.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                Spacer()
                Button("Clear History…") { confirmsClear = true }
                    .buttonStyle(SweepButtonStyle(height: 34, padding: 14, radius: 8, weight: .regular, foreground: Palette.danger))
                    .disabled(model.history.isEmpty || model.cleanup != nil)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 48).padding(.top, 28).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog("Clear cleanup history?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only the summaries are removed. Items in the Trash and restore records are not affected.")
        }
    }

    private func row(_ entry: CleanupHistoryEntry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("\(entry.date.shortDay), \(entry.date.clock)").fontWeight(.semibold)
                    Text(entry.agent.displayName).font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(entry.agent.tagColor, in: .rect(cornerRadius: 8))
                }
                Text(breakdown(entry)).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                    .help(breakdown(entry))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(entry.movedBytes.fileSize).fontWeight(.semibold).monospacedDigit()
                Text(result(entry)).font(.system(size: 12))
                    .foregroundStyle(entry.failed > 0 || entry.skipped > 0 ? Palette.warnInk : Palette.muted)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .hairline(Color(hex: 0xf6f5f1))
        .accessibilityElement(children: .combine)
    }

    private func result(_ entry: CleanupHistoryEntry) -> String {
        let total = entry.moved + entry.skipped + entry.failed + entry.notAttempted
        guard entry.moved != total else { return String(localized: "Moved \(entry.moved) items") }
        return String(localized: "Moved \(entry.moved) of \(total) · Skipped \(entry.skipped) · Failed \(entry.failed)")
    }

    private func breakdown(_ entry: CleanupHistoryEntry) -> String {
        guard !entry.movedByCategory.isEmpty else { return String(localized: "Nothing moved") }
        return entry.movedByCategory.map { total in
            let name = ArtifactCategory(rawValue: total.category)?.displayName ?? total.category
            return "\(name) \(total.bytes.fileSize)"
        }.joined(separator: " · ")
    }
}
