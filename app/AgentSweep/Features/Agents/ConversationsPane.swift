import AgentSweepCore
import SwiftUI

struct ConversationsPane: View {
    @Environment(AppModel.self) private var model
    let agent: AgentID
    @State private var selectedProject: String?
    /// The conversation whose transcript is open in place of the bubble list.
    @State private var openSessionID: String?
    /// Matches titles and project locations only; transcripts are not searched (design §12).
    @State private var query = ""

    private struct Project: Identifiable {
        let id: String
        /// Newest first.
        let sessions: [SessionSummary]
        var bytes: Int64 { sessions.reduce(0) { $0 + $1.bytes } }
        var name: String { id.isEmpty ? String(localized: "Unknown project") : URL(fileURLWithPath: id).lastPathComponent }
    }

    var body: some View {
        let sessions = model.results.sessions(agent: agent).filter { $0.transcript != nil && $0.matches(query) }
        let projects = Dictionary(grouping: sessions, by: projectID)
            .map { Project(id: $0.key, sessions: $0.value.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }) }
            .sorted { ($0.sessions.first?.modifiedAt ?? .distantPast, $1.id) > ($1.sessions.first?.modifiedAt ?? .distantPast, $0.id) }
        let current = projects.first { $0.id == selectedProject } ?? projects.first
        HStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    searchField.padding(.bottom, 12)
                    Text("PROJECTS").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10).padding(.bottom, 8)
                    // Avatar colours follow the list order, as in the design; grey marks an unknown project.
                    let tints: [UInt32] = [0xe2f2b8, 0xfbe3c2, 0xe2dcf7, 0xd6ecf7]
                    ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                        projectButton(
                            project, tint: Color(hex: project.id.isEmpty ? 0xeeece6 : tints[index % tints.count]),
                            isOpen: project.id == current?.id)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 14)
            }
            .frame(width: 280)
            Palette.ring.frame(width: 1)
            if let current, let open = current.sessions.first(where: { $0.id == openSessionID }) {
                TranscriptView(
                    session: open, project: current.name, root: model.grantedRoots.first { $0.id == open.rootID },
                    onClose: { openSessionID = nil })
                    .id(open.id)
            } else if let current {
                // A fresh scroll view per project, so the list always opens at its newest conversation.
                ProjectConversations(
                    project: current.name, path: current.id, sessions: current.sessions, bytes: current.bytes,
                    onOpen: { openSessionID = $0 })
                    .id(current.id)
            } else if !query.isEmpty {
                // Fills the pane, so the project column stays at the leading edge.
                ContentUnavailableView.search(text: query).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No conversations", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { Palette.ring.frame(height: 1) }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted).accessibilityHidden(true)
            TextField("Search titles and projects", text: $query)
                .textFieldStyle(.plain)
                .accessibilityLabel(String(localized: "Search conversations"))
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted)
                    .accessibilityLabel(String(localized: "Clear search"))
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Palette.card, in: .rect(cornerRadius: 8))
    }

    private func projectID(_ session: SessionSummary) -> String {
        let info = session.transcript?.session
        return info?.projectPath ?? info?.projectID ?? ""
    }

    private func projectButton(_ project: Project, tint: Color, isOpen: Bool) -> some View {
        // The badge counts what can be moved: conversations in use or changed in the last 24 hours are left out.
        let ids = Set(project.sessions.filter { $0.isOlder(thanDays: 1) }.compactMap { $0.transcript.flatMap(model.cleanupGroupID) })
        let picked = ids.intersection(model.cleanupSelection).count
        return Button {
            selectedProject = project.id
            openSessionID = nil
        } label: {
            HStack(spacing: 12) {
                Text(project.id.isEmpty ? "—" : String(project.name.prefix(1)).uppercased()).fontWeight(.bold)
                    .frame(width: 38, height: 38).background(tint, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Text(project.sessions.first?.transcript?.session?.displayTitle ?? "")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !ids.isEmpty {
                    Text((picked > 0 ? picked : ids.count).formatted())
                        .font(.system(size: 11, weight: .bold)).monospacedDigit()
                        .foregroundStyle(picked > 0 ? Palette.ink : .white)
                        .padding(.horizontal, 3).frame(minWidth: 20, minHeight: 20)
                        // A square as wide as the text, so more digits grow the circle instead of stretching it.
                        .background { Circle().fill(picked > 0 ? Palette.lime : Palette.dangerDot).aspectRatio(1, contentMode: .fill) }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(isOpen ? Palette.card : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityValue(picked > 0 ? String(localized: "\(picked) selected") : String(localized: "\(ids.count) of \(project.sessions.count) conversations can be moved"))
        .help(project.id.isEmpty ? String(localized: "Conversations with no recorded project folder") : RealHome.abbreviate(URL(fileURLWithPath: project.id)))
    }
}

private struct ProjectConversations: View {
    @Environment(AppModel.self) private var model
    let project: String
    let path: String
    let sessions: [SessionSummary]
    let bytes: Int64
    let onOpen: (SessionSummary.ID) -> Void

    /// Claude Code keeps one folder of transcripts per project. Codex files them by date, so the
    /// only per-project location it has is the working directory.
    private var folder: String? {
        if sessions.first?.agent.keepsTranscriptsPerProject == true, let transcript = sessions.first?.transcript {
            return RealHome.abbreviate(transcript.url.deletingLastPathComponent())
        }
        // Only a recorded working directory is a path; the fallback ID is a folder name.
        return path.hasPrefix("/") ? RealHome.abbreviate(URL(fileURLWithPath: path)) : nil
    }

    var body: some View {
        let ids = Set(sessions.filter { $0.isOlder(thanDays: 1) }.compactMap { $0.transcript.flatMap(model.cleanupGroupID) })
        let allOn = !ids.isEmpty && ids.isSubset(of: model.cleanupSelection)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(project).font(.system(size: 17, weight: .bold)).lineLimit(1).layoutPriority(1)
                Text("\(sessions.count.formatted()) conversations · \(bytes.fileSize)")
                    .font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1).layoutPriority(1)
                if let folder {
                    Text(folder).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.faint)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(folder)
                }
                Spacer()
                Button(allOn ? String(localized: "Clear all") : String(localized: "Select all")) {
                    if allOn { model.cleanupSelection.subtract(ids) } else { model.cleanupSelection.formUnion(ids) }
                }
                .buttonStyle(SweepButtonStyle(height: 34, padding: 14, radius: 8, weight: .regular))
                .disabled(ids.isEmpty || model.isScanning || model.cleanup != nil)
            }
            .padding(.horizontal, 28).frame(height: 56).hairline(Palette.ring)
            GeometryReader { geometry in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                            let day = session.modifiedAt.map { Calendar.current.startOfDay(for: $0) }
                            if index == 0 || day != sessions[index - 1].modifiedAt.map({ Calendar.current.startOfDay(for: $0) }) {
                                Text(day?.shortDay ?? String(localized: "Unknown date")).font(.system(size: 12)).foregroundStyle(Palette.muted)
                                    .padding(.horizontal, 12).padding(.vertical, 3).background(Palette.chip, in: .capsule)
                            }
                            SessionBubbleRow(
                                session: session, bubbleWidth: (geometry.size.width - 56 - 40) * 0.84,
                                onOpen: { onOpen(session.id) })
                        }
                        if model.results.omittedSessionCount > 0 {
                            Text("Some conversations exceed the summary limit and are not listed.")
                                .font(.system(size: 12)).foregroundStyle(Palette.warnInk)
                        }
                    }
                    .padding(.horizontal, 28).padding(.top, 16).padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SessionBubbleRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let session: SessionSummary
    let bubbleWidth: CGFloat
    let onOpen: () -> Void
    @State private var showsFiles = false

    private var ids: Set<CleanupGroup.ID> {
        guard session.isOlder(thanDays: 1), let transcript = session.transcript,
            let id = model.cleanupGroupID(for: transcript) else { return [] }
        return [id]
    }

    var body: some View {
        let info = session.transcript?.session
        let ids = ids
        let locked = ids.isEmpty
        let on = !locked && ids.isSubset(of: model.cleanupSelection)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 6, topTrailingRadius: 20)
        HStack(alignment: .center, spacing: 16) {
            if locked {
                Circle().fill(Palette.rowActive).overlay { Circle().strokeBorder(Palette.grey, lineWidth: 2) }
                    .overlay { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Palette.faint) }
                    .frame(width: 24, height: 24)
                    .accessibilityLabel(session.inUse ? String(localized: "In use — cannot be moved") : String(localized: "Cannot be moved yet"))
            } else {
                SelectionBox(ids: ids, label: String(localized: "Select conversation: \(info?.displayTitle ?? session.sessionID)"), round: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                // Hug short messages; wrap long ones at the bubble's maximum width.
                ViewThatFits(in: .horizontal) {
                    bubbleText(info, locked: locked, on: on).fixedSize(horizontal: true, vertical: false)
                    bubbleText(info, locked: locked, on: on)
                }
                .padding(.horizontal, 16).padding(.top, 11).padding(.bottom, 9)
                .background(locked ? Palette.rowActive : on ? Palette.bubbleSelected : Palette.card, in: shape)
                .overlay {
                    if locked { shape.strokeBorder(Palette.greyBorder, lineWidth: 1.5) }
                    else if !on { shape.strokeBorder(Palette.ring) }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: on)
                .contentShape(shape)
                // The bubble opens the transcript; the circle beside it selects the conversation.
                .onTapGesture(perform: onOpen)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the conversation")
                .accessibilityAction { onOpen() }
                .help("Open conversation")
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showsFiles.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrowtriangle.right.fill").font(.system(size: 7))
                            .rotationEffect(.degrees(showsFiles ? 90 : 0))
                        Text(showsFiles ? String(localized: "Hide files") : session.fileCount == 1 ? String(localized: "1 file moves with it") : String(localized: "\(session.fileCount.formatted()) files move with it"))
                    }
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 8).frame(height: 24).contentShape(.rect)
                }
                .buttonStyle(.plain)
                if showsFiles {
                    TrailingFlow(spacing: 6) {
                        ForEach(SessionPartKind.allCases.filter { session.parts[$0] != nil }, id: \.self) { kind in
                            SessionPartTile(kind: kind, total: session.parts[kind] ?? ScanTotal())
                        }
                    }
                    .opacity(locked ? 0.55 : 1)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -4)))
                }
            }
            .frame(maxWidth: bubbleWidth, alignment: .trailing)
        }
    }

    private func bubbleText(_ info: SessionInfo?, locked: Bool, on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(info?.displayTitle ?? String(localized: "Title unavailable")).lineSpacing(4)
                .foregroundStyle(locked ? Palette.muted : Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let notice = info?.titleNotice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(Palette.warnInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Text(meta(info))
                Text(session.bytes.fileSize).fontWeight(.bold).monospacedDigit()
                    .foregroundStyle(locked ? Palette.muted : on ? Palette.limeInk : Palette.ink)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
            }
            .font(.system(size: 11)).lineLimit(1)
            .foregroundStyle(locked ? Palette.faint : on ? Color(hex: 0x4a6a12) : Palette.faint)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func meta(_ info: SessionInfo?) -> String {
        var parts = [session.modifiedAt?.clock ?? String(localized: "Unknown time"), String(session.sessionID.prefix(8))]
        if info?.isSubagent == true || (session.parts[.subagents]?.count ?? 0) > 0 { parts.append(String(localized: "Subagent")) }
        if session.inUse { parts.append(String(localized: "in use")) }
        else if ids.isEmpty { parts.append(String(localized: "needs a known date and 24 quiet hours")) }
        return parts.joined(separator: " · ")
    }
}

private struct SessionPartTile: View {
    let kind: SessionPartKind
    let total: ScanTotal

    private var colors: (bar: UInt32, tint: UInt32) {
        switch kind {
        case .transcript, .rollout: (0xe08a00, 0xfdf0dc)
        case .subagents: (0xd9a63a, 0xfbf4e2)
        case .toolResults, .generatedImages: (0x4e7bea, 0xe9effc)
        case .fileHistory: (0x8e63e0, 0xf1ecfb)
        case .sessionEnvironment, .other: (0x8f8e87, 0xefeee9)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 4).fill(Color(hex: colors.tint)).frame(width: 20, height: 24)
                .overlay(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 1).fill(Color(hex: colors.bar)).frame(width: 11, height: 3).padding(.bottom, 3)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.displayName).font(.system(size: 12, weight: .semibold))
                Text(total.count > 1 ? String(localized: "\(total.count) files · \(total.bytes.fileSize)") : total.bytes.fileSize)
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.leading, 6).padding(.trailing, 10).padding(.vertical, 5)
        .paperCard(radius: 10)
        .accessibilityElement(children: .combine)
    }
}

/// Wraps tiles onto rows that hug the trailing edge, like the bubble they belong to.
private struct TrailingFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(
            width: rows.map(\.width).max() ?? 0,
            height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.maxX - row.width
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}
