import AgentSweepCore
import Observation
import SwiftUI

/// Pages through one transcript (design §12). Messages stay in memory only while the view is open,
/// at most `TranscriptReader.maxLoadedMessages` at a time, and are released when it closes.
@MainActor @Observable
final class TranscriptLoader {
    enum State: Equatable {
        case idle, loading, finished, changed, unreadable, noAccess
    }

    private(set) var messages: [TranscriptMessage] = []
    private(set) var state: State = .idle
    /// Earlier pages were released to stay within the message limit.
    private(set) var releasedEarlier = false
    private(set) var skippedRecords = 0
    private(set) var endsMidRecord = false
    private(set) var bytesRead: Int64 = 0
    private(set) var fileSize: Int64 = 0

    private let url: URL
    private let root: AuthorizedRoot?
    private let provider: (any AgentProvider)?
    private var cursor: TranscriptCursor?
    private var task: Task<Void, Never>?

    /// Pages read for one tap when they hold only records that are not shown, such as tool output.
    nonisolated private static let maxEmptyPagesPerLoad = 8
    /// Pages read by "Load to End" before handing control back, so one tap stays bounded in time.
    nonisolated private static let maxPagesToEnd = 200

    init(url: URL, root: AuthorizedRoot?, provider: (any AgentProvider)?) {
        self.url = url
        self.root = root
        self.provider = provider
    }

    var canLoadMore: Bool { state == .idle && cursor != nil }
    var progress: Double { fileSize > 0 ? min(1, Double(bytesRead) / Double(fileSize)) : 1 }

    func start() {
        guard task == nil, messages.isEmpty, cursor == nil, state == .idle else { return }
        load(toEnd: false)
    }

    func loadMore() {
        guard canLoadMore else { return }
        load(toEnd: false)
    }

    func loadToEnd() {
        guard canLoadMore else { return }
        load(toEnd: true)
    }

    /// Back to the first page, after a change or to see messages that were released.
    func restart() {
        stop()
        load(toEnd: false)
    }

    /// Cancels reading and releases every message, so reopening starts from the first page.
    func stop() {
        task?.cancel()
        task = nil
        messages = []
        cursor = nil
        releasedEarlier = false
        skippedRecords = 0
        endsMidRecord = false
        bytesRead = 0
        fileSize = 0
        state = .idle
    }

    private func load(toEnd: Bool) {
        guard let root, let provider else { state = .noAccess; return }
        state = .loading
        let url = url
        let start = cursor
        // Detached so the read leaves the main actor; cancelling it stops between pages.
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let result = TranscriptLoader.read(url: url, root: root, provider: provider, after: start, toEnd: toEnd)
            guard !Task.isCancelled else { return }
            await self?.apply(result)
        }
    }

    /// Reads pages until one shows something, the file ends, or the per-tap bound is reached.
    nonisolated private static func read(
        url: URL, root: AuthorizedRoot, provider: any AgentProvider, after start: TranscriptCursor?, toEnd: Bool
    ) -> (pages: [TranscriptPage], released: Bool, skipped: Int)? {
        let access = ScopedAccess(urls: [root.url])
        defer { access.stop() }
        guard access.isAccessing(root.url) else { return nil }
        var pages: [TranscriptPage] = []
        var released = false
        var skipped = 0
        var cursor = start
        for _ in 0..<(toEnd ? maxPagesToEnd : maxEmptyPagesPerLoad) {
            if Task.isCancelled { break }
            let page = TranscriptReader.page(of: url, after: cursor, provider: provider)
            pages.append(page)
            // Pages older than the newest `maxLoadedMessages` would be released on arrival, so they
            // are dropped here and never accumulate while reading to the end.
            while pages.count > 1,
                pages.dropFirst().reduce(0, { $0 + $1.messages.count }) >= TranscriptReader.maxLoadedMessages
            {
                let dropped = pages.removeFirst()
                released = released || !dropped.messages.isEmpty
                skipped += dropped.skippedRecords
            }
            guard page.status == .ok, let next = page.next else { break }
            cursor = next
            if !toEnd && !page.messages.isEmpty { break }
        }
        return (pages, released, skipped)
    }

    private func apply(_ result: (pages: [TranscriptPage], released: Bool, skipped: Int)?) {
        guard state == .loading else { return }
        task = nil
        guard let result else { state = .noAccess; return }
        if result.released {
            messages = []
            releasedEarlier = true
        }
        skippedRecords += result.skipped
        for page in result.pages {
            switch page.status {
            case .changed: state = .changed; return
            case .unreadable: state = .unreadable; return
            case .ok: break
            }
            messages.append(contentsOf: page.messages)
            skippedRecords += page.skippedRecords
            endsMidRecord = page.endsMidRecord
            bytesRead = page.bytesRead
            fileSize = page.fileSize
            cursor = page.next
        }
        if messages.count > TranscriptReader.maxLoadedMessages {
            messages.removeFirst(messages.count - TranscriptReader.maxLoadedMessages)
            releasedEarlier = true
        }
        state = cursor == nil ? .finished : .idle
    }
}

struct TranscriptView: View {
    @Environment(AppModel.self) private var model
    let session: SessionSummary
    let project: String
    let onClose: () -> Void
    @State private var loader: TranscriptLoader

    init(session: SessionSummary, project: String, root: AuthorizedRoot?, onClose: @escaping () -> Void) {
        self.session = session
        self.project = project
        self.onClose = onClose
        _loader = State(
            initialValue: TranscriptLoader(
                url: session.transcript?.url ?? URL(fileURLWithPath: "/"), root: session.transcript == nil ? nil : root,
                provider: AgentProviders.all[session.agent]))
    }

    private var ids: Set<CleanupGroup.ID> {
        guard session.isOlder(thanDays: 1), let transcript = session.transcript,
            let id = model.cleanupGroupID(for: transcript) else { return [] }
        return [id]
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(spacing: 16) {
                    if loader.releasedEarlier {
                        notice(String(localized: "Earlier messages were released to limit memory."), action: String(localized: "Back to Start")) { loader.restart() }
                    }
                    if let day = session.modifiedAt {
                        Text(day.shortDay).font(.system(size: 12)).foregroundStyle(Palette.muted)
                            .padding(.horizontal, 12).padding(.vertical, 3).background(Palette.chip, in: .capsule)
                    }
                    ForEach(loader.messages) { message in
                        TranscriptBubble(message: message, agent: session.agent).id(message.id)
                    }
                    footer
                }
                .padding(.horizontal, 32).padding(.top, 22).padding(.bottom, 28)
            }
            .background(Palette.strip)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { loader.start() }
        .onDisappear { loader.stop() }
    }

    private var header: some View {
        let info = session.transcript?.session
        let ids = ids
        let on = !ids.isEmpty && ids.isSubset(of: model.cleanupSelection)
        return HStack(spacing: 12) {
            Button(action: onClose) {
                Label(project, systemImage: "chevron.left").fontWeight(.semibold).lineLimit(1)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8).frame(height: 36).contentShape(.rect)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Back to \(project) conversations")
            VStack(alignment: .leading, spacing: 1) {
                Text(info?.displayTitle ?? String(localized: "Conversation")).fontWeight(.bold).lineLimit(1)
                Text([session.modifiedAt.map { "\($0.shortDay) \($0.clock)" }, session.bytes.fileSize].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if ids.isEmpty {
                Label(session.inUse ? String(localized: "In use") : String(localized: "Not movable yet"), systemImage: "lock.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.faint)
            } else {
                // Selecting adds the conversation to the cleanup and returns to the list, where it shows
                // as ticked. Pressing again while selected removes it and stays here.
                Button {
                    if on {
                        model.cleanupSelection.subtract(ids)
                    } else {
                        model.cleanupSelection.formUnion(ids)
                        onClose()
                    }
                } label: {
                    Label(on ? String(localized: "Selected") : String(localized: "Select"), systemImage: on ? "checkmark" : "circle")
                }
                .buttonStyle(SweepButtonStyle(prominent: on, height: 34, padding: 14, radius: 8))
                .disabled(model.isScanning || model.cleanup != nil)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityHint(on ? String(localized: "Removes it from Move to Trash") : String(localized: "Adds it to Move to Trash and returns to the list"))
            }
        }
        .padding(.leading, 12).padding(.trailing, 20).frame(height: 56)
        .background(Palette.paper)
        .hairline(Palette.ring)
    }

    @ViewBuilder private var footer: some View {
        switch loader.state {
        case .loading:
            ProgressView().controlSize(.small).padding(.vertical, 8).accessibilityLabel("Loading more messages")
        case .idle where loader.canLoadMore:
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Button("Load More", systemImage: "chevron.down") { loader.loadMore() }
                        .buttonStyle(SweepButtonStyle(prominent: true))
                    Button("Load to End") { loader.loadToEnd() }
                        .buttonStyle(SweepButtonStyle())
                }
                progressLine
            }
        case .idle:
            EmptyView()
        case .finished:
            VStack(spacing: 6) {
                divider(loader.messages.isEmpty && !loader.releasedEarlier ? String(localized: "No messages to show") : String(localized: "End of conversation"))
                if loader.endsMidRecord {
                    Text("The last record could not be read yet. It may still be being written.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                if loader.skippedRecords > 0 {
                    Text("\(loader.skippedRecords.formatted()) records were too large or could not be read and are not shown.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
            }
        case .changed:
            notice(String(localized: "The transcript changed since it was opened."), action: String(localized: "Reload")) { loader.restart() }
        case .unreadable:
            notice(String(localized: "The transcript could not be read. It may have been moved or the folder access expired."), action: String(localized: "Try Again")) {
                loader.restart()
            }
        case .noAccess:
            notice(String(localized: "Folder access is needed to read this conversation."), action: String(localized: "Folder settings")) { model.showFolders() }
        }
    }

    private var progressLine: some View {
        HStack(spacing: 10) {
            ProgressView(value: loader.progress).progressViewStyle(.linear).tint(Palette.green).frame(width: 120)
            Text("\(loader.messages.count.formatted()) messages · \(loader.progress.formatted(.percent.precision(.fractionLength(0)))) of the file read")
                .font(.system(size: 12)).foregroundStyle(Palette.muted).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func divider(_ text: String) -> some View {
        HStack(spacing: 12) {
            Palette.line.frame(height: 1)
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.faint).fixedSize()
            Palette.line.frame(height: 1)
        }
    }

    private func notice(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(text).font(.system(size: 13)).foregroundStyle(Palette.warnText)
            Button(action, action: perform).buttonStyle(SweepButtonStyle(height: 30, padding: 12, radius: 8, weight: .regular))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Palette.warnFill, in: .rect(cornerRadius: 10))
    }
}

/// Agent on the left, user on the right. Long messages are collapsed inside the bubble.
private struct TranscriptBubble: View {
    let message: TranscriptMessage
    let agent: AgentID
    @State private var expanded = false

    private static let collapsedLines = 8
    private static let collapseCharacters = 600

    private var isLong: Bool {
        message.text.count > Self.collapseCharacters || message.text.reduce(0) { $0 + ($1 == "\n" ? 1 : 0) } >= Self.collapsedLines
    }

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 120)
                VStack(alignment: .trailing, spacing: 4) {
                    bubbleBody
                        .background(Palette.bubbleSelected, in: UnevenRoundedRectangle(
                            topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 6, topTrailingRadius: 20))
                    Text("You").font(.system(size: 11)).foregroundStyle(Palette.faint)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Image(agent == .codex ? "AgentCodex" : "AgentClaude").resizable().scaledToFit()
                    .frame(width: 30, height: 30).clipShape(.circle).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(agent.displayName).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                    if !message.text.isEmpty {
                        bubbleBody
                            .background(Palette.card, in: UnevenRoundedRectangle(
                                topLeadingRadius: 20, bottomLeadingRadius: 6, bottomTrailingRadius: 20, topTrailingRadius: 20))
                            .overlay {
                                UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 6, bottomTrailingRadius: 20, topTrailingRadius: 20)
                                    .strokeBorder(Palette.ring)
                            }
                    }
                    if !message.tools.isEmpty { tools }
                }
                Spacer(minLength: 120)
            }
        }
    }

    private var bubbleBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message.text).lineSpacing(4).textSelection(.enabled)
                .lineLimit(isLong && !expanded ? Self.collapsedLines : nil)
                .fixedSize(horizontal: false, vertical: true)
            if isLong {
                Button(expanded ? String(localized: "Show less") : String(localized: "Show more")) { expanded.toggle() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.link)
            }
            if message.isTruncated {
                Text("Shortened to \(TranscriptReader.maxMessageCharacters.formatted()) characters.")
                    .font(.system(size: 11)).foregroundStyle(Palette.faint)
            }
            if let time = message.timestamp {
                Text(time.clock).font(.system(size: 11)).foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private static let visibleTools = 4

    private var tools: some View {
        HStack(spacing: 6) {
            ForEach(Array(message.tools.prefix(Self.visibleTools).enumerated()), id: \.offset) { _, name in
                toolChip(name, systemImage: "chevron.left.forwardslash.chevron.right")
            }
            if message.tools.count > Self.visibleTools {
                toolChip("+\(message.tools.count - Self.visibleTools)", systemImage: nil)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tools: \(message.tools.joined(separator: ", "))")
        .help(message.tools.joined(separator: ", "))
    }

    private func toolChip(_ name: String, systemImage: String?) -> some View {
        HStack(spacing: 5) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9)) }
            Text(name).lineLimit(1)
        }
        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.body)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Palette.rowActive, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.ring) }
    }
}
