import AgentSweepCore
import SwiftUI

/// The three file tabs. Intact conversations live only in ConversationsPane; orphan files stay here.
struct AgentContentList: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    let safeties: Set<SafetyLevel>
    @State private var expanded: Set<String> = []

    private struct Bundle: Identifiable {
        let id: String
        let files: [Artifact]
        var bytes: Int64 { files.reduce(0) { $0 + $1.sizeBytes } }
    }

    var body: some View {
        let retained = model.results.retainedItems.filter { artifact in
            guard artifact.agent == agent, safeties.contains(model.displaySafety(for: artifact)) else { return false }
            return model.results.session(for: artifact)?.transcript == nil
        }
        let categories = ArtifactCategory.allCases.filter {
            model.results.fileTreeTotal(agent: agent, safeties: safeties, category: $0).count > 0
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(explanation).font(.callout).foregroundStyle(Palette.muted)
            List {
                ForEach(categories, id: \.self) { category in
                    let files = retained.filter { $0.classification.category == category }
                    let total = model.results.fileTreeTotal(agent: agent, safeties: safeties, category: category)
                    DisclosureGroup(isExpanded: expansion("category/\(category.rawValue)")) {
                        ForEach(bundles(files)) { bundle in
                            if bundle.files.count == 1, let file = bundle.files.first {
                                ArtifactFileRow(artifact: file)
                            } else {
                                DisclosureGroup(isExpanded: expansion(bundle.id)) {
                                    ForEach(bundle.files) { ArtifactFileRow(artifact: $0) }
                                } label: {
                                    FileGroupLabel(title: bundle.id, count: bundle.files.count, bytes: bundle.bytes, ids: ids(bundle.files))
                                }
                            }
                        }
                        if total.count > files.count {
                            Text("\((total.count - files.count).formatted()) smaller files are not listed. Totals include them.")
                                .font(.caption).foregroundStyle(Palette.muted)
                        }
                    } label: {
                        FileGroupLabel(title: category.displayName, count: total.count, bytes: total.bytes, ids: ids(files))
                    }
                    .listRowBackground(Palette.card)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .overlay {
                if categories.isEmpty { ContentUnavailableView("Nothing here", systemImage: "tray") }
            }
        }
    }

    private var explanation: String {
        if safeties.contains(.safe) { return "Safe files start selected. Each folder and file is checked again before it moves. Old Codex releases use version rules; other Safe files need 7 quiet days." }
        if safeties.contains(.unknown) { return "Select files yourself. Their purpose is not verified; the review requires explicit risk confirmation. Recent files stay in Kept." }
        return "Protected or In Use. These files cannot be selected. Conversations, including active ones, appear in Conversations."
    }

    private func ids(_ files: [Artifact]) -> Set<CleanupGroup.ID> { Set(files.compactMap(model.cleanupGroupID)) }
    private func bundles(_ files: [Artifact]) -> [Bundle] {
        Dictionary(grouping: files, by: { $0.classification.groupKey ?? $0.id })
            .map { Bundle(id: $0.key, files: $0.value.sorted { $0.sizeBytes > $1.sizeBytes }) }
            .sorted { $0.bytes > $1.bytes }
    }
    private func expansion(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) }, set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }
}

private struct FileGroupLabel: View {
    let title: String
    let count: Int
    let bytes: Int64
    let ids: Set<CleanupGroup.ID>

    var body: some View {
        HStack {
            if !ids.isEmpty { SelectionBox(ids: ids, label: "Select listed items in \(title)") }
            else { Image(systemName: "lock.fill").foregroundStyle(Palette.muted).accessibilityHidden(true) }
            Text(title).lineLimit(1).truncationMode(.middle).help(title)
            Spacer()
            Text("\(count.formatted()) files").font(.caption).foregroundStyle(Palette.muted)
            Text(bytes.formatted(.byteCount(style: .file))).monospacedDigit().frame(minWidth: 75, alignment: .trailing)
        }
    }
}

private struct ArtifactFileRow: View {
    @Environment(AppModel.self) private var model
    let artifact: Artifact
    @State private var showsDetails = false

    var body: some View {
        HStack(spacing: 10) {
            if let id = model.cleanupGroupID(for: artifact) { SelectionBox(ids: [id], label: "Select \(artifact.relativePath)") }
            else { Image(systemName: "lock.fill").foregroundStyle(Palette.muted).accessibilityHidden(true) }
            Button { showsDetails = true } label: {
                HStack {
                    Text(artifact.relativePath).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let date = artifact.modifiedAt { Text(date.dayStamp).foregroundStyle(Palette.muted) }
                    Text(artifact.sizeBytes.formatted(.byteCount(style: .file))).monospacedDigit().frame(minWidth: 75, alignment: .trailing)
                }.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show details: \(artifact.relativePath)")
            .popover(isPresented: $showsDetails) { FileDetailPopover(artifact: artifact) }
        }.font(.callout)
    }
}
