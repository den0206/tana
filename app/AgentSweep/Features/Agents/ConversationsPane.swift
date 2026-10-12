import AgentSweepCore
import SwiftUI

struct ConversationsPane: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    @State private var selectedProject: String?

    private struct Project: Identifiable {
        let id: String
        let sessions: [SessionSummary]
        var bytes: Int64 { sessions.reduce(0) { $0 + $1.bytes } }
    }
    private struct Day: Identifiable {
        let id: Date
        let sessions: [SessionSummary]
    }

    var body: some View {
        let sessions = model.results.sessions(agent: agent).filter { $0.transcript != nil }
        let projects = Dictionary(grouping: sessions, by: projectID).map { Project(id: $0.key, sessions: $0.value) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        let visible = sessions.filter { selectedProject == nil || projectID($0) == selectedProject }
        let days = Dictionary(grouping: visible) { Calendar.current.startOfDay(for: $0.modifiedAt ?? .distantPast) }
            .map { Day(id: $0.key, sessions: $0.value.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }) }
            .sorted { $0.id > $1.id }
        HStack(alignment: .top, spacing: 20) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    projectButton(id: nil, title: "All projects", count: sessions.count, bytes: sessions.reduce(0) { $0 + $1.bytes })
                    ForEach(projects) { project in
                        projectButton(id: project.id, title: project.id.isEmpty ? "Unknown project" : RealHome.abbreviate(URL(fileURLWithPath: project.id)), count: project.sessions.count, bytes: project.bytes)
                    }
                }
            }.frame(width: 190)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: 14) {
                            Text(day.id == Calendar.current.startOfDay(for: .distantPast) ? "Unknown date" : day.id.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Palette.sidebar, in: .capsule)
                            ForEach(day.sessions) { session in SessionBubbleRow(session: session) }
                        }
                    }
                    if days.isEmpty { ContentUnavailableView("No conversations", systemImage: "bubble.left.and.bubble.right") }
                    if model.results.omittedSessionCount > 0 {
                        Text("Some conversations exceed the summary limit and are not listed.").font(.caption).foregroundStyle(Palette.review)
                    }
                }.padding(.trailing, 4)
            }
        }
        .onChange(of: projects.map(\.id)) {
            if let selectedProject, !projects.contains(where: { $0.id == selectedProject }) { self.selectedProject = nil }
        }
    }

    private func projectID(_ session: SessionSummary) -> String {
        let info = session.transcript?.session
        return info?.projectPath ?? info?.projectID ?? ""
    }

    private func projectButton(id: String?, title: String, count: Int, bytes: Int64) -> some View {
        Button { selectedProject = id } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.body.weight(.semibold)).lineLimit(2).truncationMode(.head)
                Text("\(count) · \(bytes.formatted(.byteCount(style: .file)))").font(.caption).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(selectedProject == id ? Palette.sidebar : .clear, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedProject == id ? .isSelected : [])
        .help(title)
    }
}

private struct SessionBubbleRow: View {
    @Environment(AppModel.self) private var model
    let session: SessionSummary
    @State private var expanded = false

    private var ids: Set<CleanupGroup.ID> {
        guard session.isOlder(thanDays: 1), let transcript = session.transcript,
            let id = model.cleanupGroupID(for: transcript) else { return [] }
        return [id]
    }

    var body: some View {
        let info = session.transcript?.session
        let selected = !ids.isEmpty && !ids.isDisjoint(with: model.cleanupSelection)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                if ids.isEmpty {
                    Image(systemName: "lock.fill").foregroundStyle(Palette.muted)
                        .accessibilityLabel("Cannot select this conversation")
                } else {
                    SelectionBox(ids: ids, label: "Select conversation: \(info?.displayTitle ?? session.sessionID)")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(info?.displayTitle ?? "Title unavailable").font(.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if let notice = info?.titleNotice {
                        Label(notice, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Palette.review)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Text(session.modifiedAt?.formatted(date: .omitted, time: .shortened) ?? "Unknown time")
                        Text("· \(String(session.sessionID.prefix(8)))")
                        if info?.isSubagent == true || (session.parts[.subagents]?.count ?? 0) > 0 { Text("· Subagent") }
                        Spacer()
                        Text(session.bytes.formatted(.byteCount(style: .file))).monospacedDigit()
                    }.font(.caption).foregroundStyle(Palette.muted)
                    if ids.isEmpty {
                        Text(session.inUse ? "In Use · changed recently or locked" : "Not eligible · a known date and 24 quiet hours are required")
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                    DisclosureGroup("\(session.fileCount) files move with this conversation", isExpanded: $expanded) {
                        SessionFilesTiles(session: session).padding(.top, 8)
                    }
                    .font(.caption)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Palette.bubbleSelected : Palette.card, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.line) }
        .foregroundStyle(ids.isEmpty ? Palette.muted : Palette.ink)
    }
}

private struct SessionFilesTiles: View {
    let session: SessionSummary
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145))], alignment: .leading, spacing: 8) {
            ForEach(SessionPartKind.allCases.filter { session.parts[$0] != nil }, id: \.self) { kind in
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.displayName).fontWeight(.semibold)
                    if let total = session.parts[kind] {
                        Text("\(total.count) files · \(total.bytes.formatted(.byteCount(style: .file)))")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .background(Palette.paper, in: .rect(cornerRadius: 8))
                .accessibilityElement(children: .combine)
            }
        }
    }
}
