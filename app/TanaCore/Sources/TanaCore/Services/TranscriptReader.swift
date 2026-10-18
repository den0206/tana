import Darwin
import Foundation

/// One record's worth of conversation, as a provider reads it. Display only.
public struct TranscriptEntry: Sendable, Hashable {
    public enum Role: Sendable, Hashable { case user, agent }

    public let role: Role
    /// Nil when the record only ran tools.
    public let text: String?
    /// Tool names only; inputs and results are never read into memory beyond the record itself.
    public let tools: [String]

    public init(role: Role, text: String?, tools: [String] = []) {
        self.role = role
        self.text = text
        self.tools = tools
    }
}

/// A message shown in the transcript view. Held in memory for display only and released when the
/// view closes (design §12).
public struct TranscriptMessage: Sendable, Hashable, Identifiable {
    /// Derived from the byte offset of the record that started the message; stable across reloads.
    public let id: Int64
    public let role: TranscriptEntry.Role
    public internal(set) var text: String
    public internal(set) var tools: [String]
    /// The text was shortened to `TranscriptReader.maxMessageCharacters`.
    public internal(set) var isTruncated: Bool
    public let timestamp: Date?
}

/// Where the next page starts. Bound to the file it was read from, so a replaced or truncated
/// transcript is reported instead of being read from a meaningless offset.
public struct TranscriptCursor: Sendable, Hashable {
    let offset: Int64
    /// The page ended inside a record that is being skipped as oversized.
    let insideOversizedRecord: Bool
    let device: Int64
    let inode: UInt64
}

public struct TranscriptPage: Sendable {
    public enum Status: Sendable, Equatable {
        case ok
        /// The file was replaced or became shorter than the cursor. Start again from the beginning.
        case changed
        case unreadable
    }

    public let status: TranscriptPage.Status
    public let messages: [TranscriptMessage]
    /// Nil once the end of the file has been read.
    public let next: TranscriptCursor?
    /// Records over the size limit or that could not be parsed. They are skipped, never guessed at.
    public let skippedRecords: Int
    /// The file ended in a record that could not be parsed yet, such as one still being written.
    public let endsMidRecord: Bool
    /// Bytes of the file read so far, for a progress indicator; never a message count.
    public let bytesRead: Int64
    public let fileSize: Int64

    static func failed(_ status: Status) -> TranscriptPage {
        TranscriptPage(
            status: status, messages: [], next: nil, skippedRecords: 0, endsMidRecord: false, bytesRead: 0, fileSize: 0)
    }
}

/// Reads a transcript one bounded page at a time (design §12). Each page reads at most
/// `maxPageBytes`, parses records of at most `maxRecordBytes`, and returns at most
/// `maxMessagesPerPage` messages. Nothing is cached or written anywhere.
public enum TranscriptReader {
    public static let maxPageBytes = 1024 * 1024
    public static let maxRecordBytes = 256 * 1024
    public static let maxMessagesPerPage = 20
    public static let maxMessageCharacters = 4_000
    public static let maxToolsPerMessage = 12
    /// Messages a transcript view keeps in memory. Older pages are released beyond this.
    public static let maxLoadedMessages = 300

    static let chunkBytes = 64 * 1024

    /// Reads the page after `cursor`, or the first page when `cursor` is nil. The final path
    /// component is never followed if it is a symlink, and only regular files are read.
    public static func page(
        of url: URL, after cursor: TranscriptCursor?, provider: any AgentProvider,
        maxPageBytes: Int = TranscriptReader.maxPageBytes, maxMessages: Int = TranscriptReader.maxMessagesPerPage
    ) -> TranscriptPage {
        // Read chunks and parsed records are autoreleased; "Load to End" reads up to 200 pages in one
        // task, so without a per-page pool each page's 1MiB stays alive until the task ends.
        autoreleasepool {
            pageInPool(of: url, after: cursor, provider: provider, maxPageBytes: maxPageBytes, maxMessages: maxMessages)
        }
    }

    private static func pageInPool(
        of url: URL, after cursor: TranscriptCursor?, provider: any AgentProvider, maxPageBytes: Int, maxMessages: Int
    ) -> TranscriptPage {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return .failed(.unreadable) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else { return .failed(.unreadable) }
        let device = Int64(metadata.st_dev)
        let inode = UInt64(metadata.st_ino)
        let fileSize = Int64(metadata.st_size)

        var position: Int64 = 0
        var skipping = false
        if let cursor {
            guard cursor.device == device, cursor.inode == inode, cursor.offset <= fileSize else { return .failed(.changed) }
            position = cursor.offset
            skipping = cursor.insideOversizedRecord
        }
        do { try handle.seek(toOffset: UInt64(position)) } catch { return .failed(.unreadable) }

        var builder = PageBuilder(maxMessages: maxMessages)
        var buffer = Data()
        var recordStart = position
        // At least one record's worth plus a byte, so a page that starts at a record always either
        // completes it or finds it oversized: every page makes progress.
        var budget = max(maxPageBytes, maxRecordBytes + 1)
        var reachedEnd = false

        func makeCursor(at offset: Int64, skipping: Bool) -> TranscriptCursor {
            TranscriptCursor(offset: offset, insideOversizedRecord: skipping, device: device, inode: inode)
        }

        reading: while budget > 0 && !builder.isFull {
            let chunk: Data
            do {
                guard let next = try handle.read(upToCount: min(chunkBytes, budget)), !next.isEmpty else {
                    reachedEnd = true
                    break reading
                }
                chunk = next
            } catch {
                return .failed(.unreadable)
            }
            budget -= chunk.count
            let chunkStart = position
            position += Int64(chunk.count)

            var start = chunk.startIndex
            while let newline = chunk[start...].firstIndex(of: 0x0A) {
                if !skipping { append(chunk[start..<newline], to: &buffer, skipping: &skipping, builder: &builder) }
                if !skipping { builder.consume(buffer, offset: recordStart, provider: provider) }
                buffer.removeAll(keepingCapacity: true)
                skipping = false
                recordStart = chunkStart + Int64(chunk.distance(from: chunk.startIndex, to: newline)) + 1
                start = chunk.index(after: newline)
                if builder.isFull {
                    return finish(builder, next: makeCursor(at: recordStart, skipping: false), fileSize: fileSize)
                }
            }
            if !skipping { append(chunk[start...], to: &buffer, skipping: &skipping, builder: &builder) }
        }

        if reachedEnd {
            // A final record without a newline is used only if it parses; a transcript still being
            // written may end mid-record, which is left for a later page rather than called corrupt.
            let complete = skipping || buffer.isEmpty
                || builder.consumeIfComplete(buffer, offset: recordStart, provider: provider)
            return finish(builder, next: nil, fileSize: fileSize, endsMidRecord: !complete)
        }
        // The page budget ran out. An oversized record keeps being skipped from where it stopped, so
        // every page makes progress; a normal partial record is read again from its start.
        if skipping { return finish(builder, next: makeCursor(at: position, skipping: true), fileSize: fileSize) }
        return finish(builder, next: makeCursor(at: recordStart, skipping: false), fileSize: fileSize)
    }

    private static func append(
        _ fragment: Data.SubSequence, to buffer: inout Data, skipping: inout Bool, builder: inout PageBuilder
    ) {
        if fragment.count > maxRecordBytes - buffer.count {
            buffer.removeAll(keepingCapacity: true)
            skipping = true
            builder.skippedRecords += 1
        } else {
            buffer.append(contentsOf: fragment)
        }
    }

    private static func finish(
        _ builder: PageBuilder, next: TranscriptCursor?, fileSize: Int64, endsMidRecord: Bool = false
    ) -> TranscriptPage {
        TranscriptPage(
            status: .ok, messages: builder.messages, next: next, skippedRecords: builder.skippedRecords,
            endsMidRecord: endsMidRecord, bytesRead: next?.offset ?? fileSize, fileSize: max(fileSize, next?.offset ?? 0))
    }

    /// Shortens text for display, marking whether anything was cut.
    static func bounded(_ text: String) -> (String, Bool) {
        guard text.count > maxMessageCharacters else { return (text, false) }
        return (String(text.prefix(maxMessageCharacters)) + "…", true)
    }

    static func timestamp(_ record: [String: Any]) -> Date? {
        guard let value = record["timestamp"] as? String else { return nil }
        if let date = try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        return try? Date(value, strategy: Date.ISO8601FormatStyle())
    }
}

/// Turns entries into messages. A record that only ran tools joins the agent message before it,
/// so each bubble reads as "what the agent said, then the tools it ran".
private struct PageBuilder {
    let maxMessages: Int
    var messages: [TranscriptMessage] = []
    var skippedRecords = 0

    var isFull: Bool { messages.count >= maxMessages }

    mutating func consume(_ record: Data, offset: Int64, provider: any AgentProvider) {
        if record.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) { return }
        guard let object = Self.parse(record) else { skippedRecords += 1; return }
        add(provider.transcriptEntries(from: object), offset: offset, timestamp: TranscriptReader.timestamp(object))
    }

    /// Like `consume`, but an unparsable record is left unread instead of counted as skipped.
    mutating func consumeIfComplete(_ record: Data, offset: Int64, provider: any AgentProvider) -> Bool {
        if record.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) { return true }
        guard let object = Self.parse(record) else { return false }
        add(provider.transcriptEntries(from: object), offset: offset, timestamp: TranscriptReader.timestamp(object))
        return true
    }

    private static func parse(_ record: Data) -> [String: Any]? {
        guard String(data: record, encoding: .utf8) != nil else { return nil }
        return (try? JSONSerialization.jsonObject(with: record)) as? [String: Any]
    }

    private mutating func add(_ entries: [TranscriptEntry], offset: Int64, timestamp: Date?) {
        for (index, entry) in entries.enumerated() {
            let text = entry.text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
            if text == nil, entry.role == .agent, !entry.tools.isEmpty, let last = messages.indices.last,
                messages[last].role == .agent
            {
                let room = max(0, TranscriptReader.maxToolsPerMessage - messages[last].tools.count)
                messages[last].tools.append(contentsOf: entry.tools.prefix(room))
                continue
            }
            guard text != nil || !entry.tools.isEmpty else { continue }
            if isFull { return }
            let (bounded, truncated) = TranscriptReader.bounded(text ?? "")
            messages.append(
                TranscriptMessage(
                    id: offset &* 16 &+ Int64(min(index, 15)), role: entry.role, text: bounded,
                    tools: Array(entry.tools.prefix(TranscriptReader.maxToolsPerMessage)),
                    isTruncated: truncated, timestamp: timestamp))
        }
    }
}
