import AgentSweepCore
import SwiftUI

extension Date {
    /// Numeric date in the order of the user's region, zero-padded so rows line up:
    /// "2026/10/05" in Japan, "10/05/2026" in the United States.
    var dayStamp: String {
        formatted(Date.FormatStyle().year().month(.twoDigits).day(.twoDigits))
    }
}

/// One list for everything in a removability group: conversations by project, each with the files
/// that belong to it, then the remaining files by type.
struct AgentContentList: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    let safeties: Set<SafetyLevel>
    @State private var expanded: Set<String> = []

    private struct Project: Identifiable {
        let id: String
        let name: String
        let sessions: [SessionSummary]
        var bytes: Int64 { sessions.reduce(0) { $0 + $1.bytes } }
    }

    /// Stands in for the project of files whose transcript is gone.
    private static let leftoverID = "\u{0}leftover"

    var body: some View {
        let retained = model.results.retainedItems.filter { $0.agent == agent }
        let sessionFiles = Dictionary(
            grouping: retained.filter(ScanResultStore.isSessionFile), by: { $0.classification.groupKey ?? "" })
        let otherFiles = Dictionary(
            grouping: retained.filter { !ScanResultStore.isSessionFile($0) && safeties.contains($0.effectiveSafety) },
            by: \.classification.category)
        let projects = projects
        let empty = emptySessions
        let categories = ArtifactCategory.allCases
            .map { ($0, model.results.groupedTotal(agent: agent, safeties: safeties, category: $0)) }
            .filter { $0.1.count > 0 }
            .sorted { $0.1.bytes > $1.1.bytes }

        List {
            ForEach(projects) { project in
                DisclosureGroup(isExpanded: isExpanded("project/\(project.id)")) {
                    ForEach(project.sessions) { session in
                        DisclosureGroup(isExpanded: isExpanded("session/\(session.id)")) {
                            let listed = (sessionFiles[session.sessionID] ?? []).sorted { $0.sizeBytes > $1.sizeBytes }
                            ForEach(listed) { FileRow(artifact: $0, selectable: session.transcript == nil) }
                            NotListedNote(count: session.fileCount - listed.count)
                        } label: {
                            SessionRow(session: session, ids: ids(of: session, files: sessionFiles))
                        }
                    }
                } label: {
                    GroupLabel(
                        title: project.name, symbol: "folder", truncation: .head,
                        count: "\(project.sessions.count.formatted()) conversations", bytes: project.bytes,
                        ids: project.sessions.reduce(into: []) { $0.formUnion(ids(of: $1, files: sessionFiles)) })
                }
            }
            if !empty.isEmpty {
                DisclosureGroup(isExpanded: isExpanded("empty")) {
                    ForEach(empty) { session in
                        DisclosureGroup(isExpanded: isExpanded("session/\(session.id)")) {
                            ForEach(sessionFiles[session.sessionID] ?? []) { FileRow(artifact: $0, selectable: false) }
                        } label: {
                            SessionRow(
                                session: session, ids: ids(of: session, files: sessionFiles),
                                fallbackTitle: name(ofProject: session.transcript?.session?.projectID ?? ""))
                        }
                    }
                } label: {
                    GroupLabel(
                        title: "Conversations without messages", symbol: "bubble.left", truncation: .tail,
                        count: "\(empty.count.formatted()) conversations", bytes: empty.reduce(0) { $0 + $1.bytes },
                        ids: empty.reduce(into: []) { $0.formUnion(ids(of: $1, files: sessionFiles)) })
                }
            }
            ForEach(categories, id: \.0) { category, total in
                let listed = otherFiles[category] ?? []
                DisclosureGroup(isExpanded: isExpanded("category/\(category.rawValue)")) {
                    ForEach(bundles(of: listed), id: \.key) { bundle in
                        if bundle.files.count == 1 {
                            FileRow(artifact: bundle.files[0])
                        } else {
                            DisclosureGroup(isExpanded: isExpanded("bundle/\(category.rawValue)/\(bundle.key)")) {
                                ForEach(bundle.files) { FileRow(artifact: $0) }
                            } label: {
                                GroupLabel(
                                    title: bundle.key, symbol: "shippingbox", truncation: .middle,
                                    count: "\(bundle.files.count.formatted()) files",
                                    bytes: bundle.files.reduce(0) { $0 + $1.sizeBytes }, ids: ids(of: bundle.files))
                            }
                        }
                    }
                    NotListedNote(count: total.count - listed.count)
                } label: {
                    GroupLabel(
                        title: category.displayName, symbol: "square.stack.3d.up", truncation: .tail,
                        count: "\(total.count.formatted()) files", bytes: total.bytes, ids: ids(of: listed))
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .overlay {
            if model.lastCompletion[agent] != nil, projects.isEmpty, empty.isEmpty, categories.isEmpty {
                ContentUnavailableView("Nothing Here", systemImage: "tray")
            }
        }
    }

    /// Conversations in this group. Those with a transcript but no user message are listed apart,
    /// so they do not clutter the projects.
    private var sessions: [SessionSummary] {
        model.results.sessions(agent: agent).filter { safeties.contains($0.safety) }
    }

    private static func hasNoMessages(_ session: SessionSummary) -> Bool {
        session.transcript != nil && session.transcript?.session?.title == nil
    }

    private var emptySessions: [SessionSummary] {
        sessions.filter(Self.hasNoMessages).sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
    }

    private var projects: [Project] {
        Dictionary(grouping: sessions.filter { !Self.hasNoMessages($0) }) {
            $0.transcript.map { $0.session?.projectID ?? "" } ?? Self.leftoverID
        }
        .map { id, sessions in
            Project(
                id: id, name: name(ofProject: id),
                sessions: sessions.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) })
        }
        .sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
    }

    private func name(ofProject id: String) -> String {
        if id == Self.leftoverID { return "Leftover files without a transcript" }
        if let path = model.results.projectPath(agent: agent, projectID: id) {
            return RealHome.abbreviate(URL(fileURLWithPath: path))
        }
        return id.isEmpty ? "Unknown project" : id
    }

    /// Files that a rule keeps together, such as one release, largest bundle first.
    private func bundles(of files: [Artifact]) -> [(key: String, files: [Artifact])] {
        Dictionary(grouping: files, by: { $0.classification.groupKey ?? $0.id })
            .map { (key: $0.key, files: $0.value.sorted { $0.sizeBytes > $1.sizeBytes }) }
            .sorted {
                let (a, b) = ($0.files.reduce(0) { $0 + $1.sizeBytes }, $1.files.reduce(0) { $0 + $1.sizeBytes })
                return (a, $1.key) > (b, $0.key)
            }
    }

    private func ids(of files: [Artifact]) -> Set<CleanupGroup.ID> {
        Set(files.compactMap(model.cleanupGroupID))
    }

    /// A conversation is ticked as a whole through its transcript. Leftover files are ticked per folder.
    private func ids(of session: SessionSummary, files: [String: [Artifact]]) -> Set<CleanupGroup.ID> {
        guard let transcript = session.transcript else { return ids(of: files[session.sessionID] ?? []) }
        return session.safety == .review ? ids(of: [transcript]) : []
    }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }
}

private struct GroupLabel: View {
    let title: String
    let symbol: String
    let truncation: Text.TruncationMode
    let count: String
    let bytes: Int64
    var ids: Set<CleanupGroup.ID> = []

    var body: some View {
        HStack {
            SelectionBox(ids: ids)
            Label(title, systemImage: symbol)
                .lineLimit(1)
                .truncationMode(truncation)
                .help(title)
            Spacer()
            Text(count).foregroundStyle(.secondary)
            Text(bytes.formatted(.byteCount(style: .file)))
                .monospacedDigit()
                .frame(minWidth: 80, alignment: .trailing)
        }
    }
}

/// Ticks every cleanup group under a row. Hidden when nothing under the row can be moved on its own.
private struct SelectionBox: View {
    @Environment(AppModel.self) private var model
    let ids: Set<CleanupGroup.ID>

    var body: some View {
        if !ids.isEmpty {
            let ticked = ids.intersection(model.cleanupSelection).count
            Button {
                if ticked == ids.count {
                    model.cleanupSelection.subtract(ids)
                } else {
                    model.cleanupSelection.formUnion(ids)
                }
            } label: {
                Image(systemName: ticked == 0 ? "square" : ticked == ids.count ? "checkmark.square.fill" : "minus.square.fill")
                    .foregroundStyle(ticked == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    .imageScale(.large)
            }
            .buttonStyle(.plain)
            .help("Select to move to the Trash")
            .accessibilityLabel("Select to move to the Trash")
            .accessibilityValue(ticked == 0 ? "Not selected" : ticked == ids.count ? "Selected" : "Partly selected")
        }
    }
}

private struct NotListedNote: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count.formatted()) smaller files are not listed. Totals include them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SessionRow: View {
    let session: SessionSummary
    var ids: Set<CleanupGroup.ID> = []
    var fallbackTitle = "Leftover files"

    var body: some View {
        let info = session.transcript?.session
        HStack {
            SelectionBox(ids: ids)
            Text(session.modifiedAt?.dayStamp ?? "—")
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(minWidth: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(info?.title ?? fallbackTitle)
                    .lineLimit(1)
                    .foregroundStyle(info?.title == nil ? .secondary : .primary)
                    .help(info?.title ?? "")
                Text(detail(isSubagent: info?.isSubagent == true))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            SafetyBadge(safety: session.safety)
                .font(.caption)
            Text(session.bytes.formatted(.byteCount(style: .file)))
                .monospacedDigit()
                .frame(minWidth: 80, alignment: .trailing)
        }
    }

    private func detail(isSubagent: Bool) -> String {
        var parts: [String] = []
        if let modified = session.modifiedAt { parts.append(modified.formatted(date: .omitted, time: .shortened)) }
        parts.append("\(session.fileCount.formatted()) files")
        if isSubagent { parts.append("Subagent") }
        parts.append(String(session.sessionID.prefix(8)))
        return parts.joined(separator: " · ")
    }
}

/// Selecting a file shows it in the inspector.
private struct FileRow: View {
    @Environment(AppModel.self) private var model
    let artifact: Artifact
    /// False for a conversation's files, which move only with the conversation.
    var selectable = true

    var body: some View {
        HStack {
            if selectable { SelectionBox(ids: Set([model.cleanupGroupID(for: artifact)].compactMap { $0 })) }
            row
        }
    }

    private var row: some View {
        Button {
            model.selectedArtifactID = artifact.id
        } label: {
            HStack {
                Label(artifact.relativePath, systemImage: artifact.classification.isConversation ? "text.bubble" : "doc")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(artifact.relativePath)
                Spacer()
                if let modified = artifact.modifiedAt {
                    Text(modified.dayStamp)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(artifact.sizeBytes.formatted(.byteCount(style: .file)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 80, alignment: .trailing)
            }
            .fontWeight(model.selectedArtifactID == artifact.id ? .semibold : .regular)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .font(.callout)
    }
}
