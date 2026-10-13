import AgentSweepCore
import SwiftUI

/// The three file tabs. Intact conversations live only in ConversationsPane; orphan files stay here.
struct AgentContentList: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    let tab: AgentTab
    @State private var expanded: Set<String> = []
    @State private var inspected: Artifact?

    /// A folder or file row. Folders are the top-level directory, then the unit that moves together.
    private struct Node: Identifiable {
        let id: String
        let name: String
        var note = ""
        let files: [Artifact]
        var children: [Node] = []
        var artifact: Artifact?
        var bytes: Int64 { files.reduce(0) { $0 + $1.sizeBytes } }
        var modified: Date? { files.compactMap(\.modifiedAt).max() }
    }

    private struct Row: Identifiable {
        let node: Node
        let level: Int
        var id: String { node.id }
    }

    var body: some View {
        let retained = model.results.retainedItems.filter { artifact in
            guard artifact.agent == agent, tab.safeties.contains(model.displaySafety(for: artifact)) else { return false }
            return model.results.session(for: artifact)?.transcript == nil
        }
        let total = model.results.fileTreeTotal(agent: agent, safeties: tab.safeties)
        let tree = tree(retained)
        let rows = rows(tree, level: 1)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(explanation).foregroundStyle(Palette.muted).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text("Name").padding(.leading, 4).frame(maxWidth: .infinity, alignment: .leading)
                        Text("Modified").frame(width: 100, alignment: .leading)
                        Text("Size").frame(width: 80, alignment: .trailing)
                    }
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 20).frame(height: 36).hairline(Palette.chip)
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in treeRow(row) }
                        if total.count != retained.count || rows.isEmpty {
                            Text(total.count > retained.count
                                ? String(localized: "\((total.count - retained.count).formatted()) smaller files are not listed one by one. Totals include them.")
                                : String(localized: "Nothing here."))
                                .font(.system(size: 12)).foregroundStyle(Palette.faint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 24).frame(height: 38)
                        }
                    }
                }
                .paperCard()
            }
            .padding(.horizontal, 40).padding(.top, 4).padding(.bottom, 24)
        }
        .overlay(alignment: .topTrailing) {
            if let inspected {
                FileDetailPopover(artifact: inspected, safety: model.displaySafety(for: inspected)) { self.inspected = nil }
                    .padding(.trailing, 56).padding(.top, 60)
            }
        }
        // Like Finder, open on the largest folder rather than a column of closed ones.
        .onAppear { if expanded.isEmpty, let first = tree.first(where: { !$0.children.isEmpty }) { expanded.insert(first.id) } }
        .onChange(of: retained.map(\.id)) { inspected = nil }
    }

    private var explanation: String {
        switch tab {
        case .safe:
            agent == .codex
                ? String(localized: "Codex recreates these or no longer needs them. Old releases are picked by version; everything else has been unchanged for 7+ days. Nothing is selected for you — tick what you want to move.")
                : String(localized: "\(agent.displayName) recreates these or no longer needs them, and they have been unchanged for 7+ days. Nothing is selected for you — tick what you want to move.")
        case .unknown:
            String(localized: "No rule describes these files, so nothing here is selected for you. Tick a file only if you know what it is — you will be asked to confirm before it moves.")
        default:
            String(localized: "These always stay. Agent Sweep never moves settings, credentials, databases, shared history or anything in use.")
        }
    }

    private func tree(_ files: [Artifact]) -> [Node] {
        func leaf(_ artifact: Artifact, dropping prefix: String) -> Node {
            Node(
                id: artifact.id, name: String(artifact.relativePath.dropFirst(prefix.count)),
                note: tab == .kept ? (model.displaySafety(for: artifact) == .inUse ? String(localized: "in use") : artifact.classification.category.displayName.lowercased()) : "",
                files: [artifact], artifact: artifact)
        }
        // Files that move as one unit (a release, an orphaned conversation's folder) fold into one row.
        func units(_ files: [Artifact], prefix: String) -> [Node] {
            Dictionary(grouping: files) { $0.classification.groupKey ?? $0.id }.map { key, files in
                files.count == 1
                    ? leaf(files[0], dropping: prefix)
                    : Node(id: "\(prefix)#\(key)", name: key + "/", files: files,
                        children: files.sorted { $0.sizeBytes > $1.sizeBytes }.map { leaf($0, dropping: prefix) })
            }.sorted { $0.bytes > $1.bytes }
        }
        let top = Dictionary(grouping: files) { file -> String in
            let parts = file.relativePath.split(separator: "/", maxSplits: 1)
            return parts.count > 1 ? String(parts[0]) + "/" : ""
        }
        return top.flatMap { folder, files -> [Node] in
            folder.isEmpty
                ? units(files, prefix: "")
                : [Node(id: "dir/" + folder, name: folder, files: files, children: units(files, prefix: folder))]
        }.sorted { $0.bytes > $1.bytes }
    }

    private func rows(_ nodes: [Node], level: Int) -> [Row] {
        nodes.flatMap { node in
            [Row(node: node, level: level)] + (expanded.contains(node.id) ? rows(node.children, level: level + 1) : [])
        }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    private func treeRow(_ row: Row) -> some View {
        let node = row.node
        let isFolder = node.artifact == nil
        let open = expanded.contains(node.id)
        let ids = Set(node.files.compactMap(model.cleanupGroupID))
        let ticked = !ids.isEmpty && !ids.isDisjoint(with: model.cleanupSelection)
        let shown = inspected != nil && inspected?.id == node.artifact?.id
        return HStack(spacing: 10) {
            if isFolder {
                Button { toggle(node.id) } label: {
                    Image(systemName: "arrowtriangle.right.fill").font(.system(size: 8)).foregroundStyle(Palette.muted)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 20, height: 20).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel(open ? String(localized: "Collapse") : String(localized: "Expand"))
            } else {
                Color.clear.frame(width: 20, height: 20)
            }
            if tab == .kept || ids.isEmpty {
                Image(systemName: "lock").font(.system(size: 13)).foregroundStyle(Palette.faint).frame(width: 18)
                    .accessibilityLabel("Cannot be moved")
            } else {
                SelectionBox(
                    ids: ids, label: isFolder ? String(localized: "Select listed items in \(node.name)") : String(localized: "Select \(node.name)"),
                    accent: tab == .unknown ? Palette.purpleCheck : Palette.check)
            }
            Image(systemName: isFolder ? "folder.fill" : "doc")
                .font(.system(size: 13)).foregroundStyle(Color(hex: 0xa8a499))
                .frame(width: 16).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button {
                    if let artifact = node.artifact { inspected = shown ? nil : artifact } else { toggle(node.id) }
                } label: {
                    Text(node.name).fontWeight(isFolder ? .semibold : .regular).underline(shown)
                        .lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help(isFolder ? node.name : String(localized: "Show details: \(node.name)"))
                Text(isFolder ? String(localized: "\(node.files.count.formatted()) files") : node.note)
                    .font(.system(size: 12)).foregroundStyle(Palette.faint).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(node.modified?.dayStamp ?? "").font(.system(size: 13)).monospacedDigit().foregroundStyle(Palette.muted)
                .frame(width: 100, alignment: .leading)
            Text(node.bytes.fileSize).fontWeight(isFolder ? .bold : .regular).monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.leading, CGFloat(20 + (row.level - 1) * 26)).padding(.trailing, 20)
        .frame(height: 38)
        .background(shown ? Palette.rowActive : ticked && tab != .kept ? (tab == .unknown ? Palette.purpleRow : Palette.safeRow) : Palette.card)
        .hairline(Color(hex: 0xf3f2ee))
    }
}
