import Darwin
import Foundation

/// What the start of a conversation transcript says about it. Held in memory for display only;
/// never written to disk (design §12).
public struct SessionInfo: Sendable, Hashable {
    /// Stable key for grouping conversations of one project.
    public let projectID: String
    /// Working directory recorded in the transcript, if any.
    public let projectPath: String?
    /// Start of the first user message, shortened.
    public let title: String?
    public let isSubagent: Bool
    public let titleStatus: SessionTitleStatus

    public init(projectID: String, projectPath: String?, title: String?, isSubagent: Bool, titleStatus: SessionTitleStatus? = nil) {
        self.projectID = projectID
        self.projectPath = projectPath
        self.title = title
        self.isSubagent = isSubagent
        self.titleStatus = titleStatus ?? (title == nil ? .unsupportedFormat : .available)
    }

    public var displayTitle: String { title ?? titleStatus.displayName }
    public var titleNotice: String? {
        switch titleStatus {
        case .available, .noUserText: nil
        default: titleStatus.explanation
        }
    }

    static let maxTitleLength = 120

    /// One line of at most `maxTitleLength` characters. Slash commands are shown as typed, and other
    /// markup the agent wraps around a message is dropped.
    static func title(from text: String) -> String? {
        var text = text
        if let name = content(of: "command-name", in: text) {
            text = name + " " + (content(of: "command-args", in: text) ?? "")
        } else {
            text = text.replacing(/<[^>]*>/, with: " ")
        }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count > maxTitleLength ? line.prefix(maxTitleLength) + "…" : line
    }

    /// Blocks an agent adds to a user turn that the user did not type.
    private static let injectedBlocks = ["system-reminder", "local-command-caveat", "local-command-stdout", "local-command-stderr"]

    /// A whole message for the transcript view, keeping its line breaks. Slash commands are shown
    /// as typed and injected blocks are dropped. Length is bounded by `TranscriptReader`.
    static func messageText(from text: String) -> String? {
        if let name = content(of: "command-name", in: text) {
            let command = (name + " " + (content(of: "command-args", in: text) ?? "")).trimmingCharacters(in: .whitespacesAndNewlines)
            return command.isEmpty ? nil : command
        }
        var text = text
        for tag in injectedBlocks {
            while let open = text.range(of: "<\(tag)>"),
                let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex)
            {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func content(of tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"),
            let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex)
        else { return nil }
        return String(text[open.upperBound..<close.lowerBound])
    }
}

/// Display metadata only. These states never change an artifact's safety or eligibility for cleanup.
public enum SessionTitleStatus: String, Sendable, Hashable, CaseIterable {
    case available
    case noUserText
    case readLimitReached
    case invalidData
    case unsupportedFormat
    case unreadable

    public var displayName: String {
        switch self {
        case .available: String(localized: "Conversation", bundle: .module)
        case .noUserText: String(localized: "Conversation without user text", bundle: .module)
        case .readLimitReached: String(localized: "Title unavailable within reading limits", bundle: .module)
        case .invalidData: String(localized: "Title could not be fully verified", bundle: .module)
        case .unsupportedFormat: String(localized: "Unrecognized conversation format", bundle: .module)
        case .unreadable: String(localized: "Conversation could not be read", bundle: .module)
        }
    }

    public var explanation: String {
        switch self {
        case .available: String(localized: "The first user text was found.", bundle: .module)
        case .noUserText: String(localized: "The transcript was fully read, but no supported user text was found.", bundle: .module)
        case .readLimitReached: String(localized: "Only part of the transcript could be inspected. Title information may be incomplete.", bundle: .module)
        case .invalidData: String(localized: "Some transcript records could not be parsed. Title information may be incomplete.", bundle: .module)
        case .unsupportedFormat: String(localized: "The transcript contains an unrecognized format. This does not mean it has no messages.", bundle: .module)
        case .unreadable: String(localized: "The transcript could not be read. Check folder access and scan again.", bundle: .module)
        }
    }
}

/// Only known text blocks contribute titles; malformed or new shapes are reported separately.
enum SessionMessageText {
    /// `skip` drops text the agent injected rather than the user typed.
    static func extract(_ content: Any?, skip: (String) -> Bool = { _ in false }) -> (text: String?, unsupported: Bool) {
        if let text = content as? String { return (skip(text) ? nil : text, false) }
        guard let blocks = content as? [[String: Any]] else { return (nil, true) }
        var text: String?
        var unsupported = false
        for block in blocks {
            let kind = block["type"] as? String
            if let value = block["text"] as? String {
                if text == nil && !value.allSatisfy(\.isWhitespace) && !skip(value) { text = value }
                if let kind, !["text", "input_text", "output_text"].contains(kind) { unsupported = true }
            } else if !["image", "input_image", "image_url", "tool_use", "tool_result"].contains(kind ?? "") {
                unsupported = true
            }
        }
        return (text, unsupported)
    }
}

/// Bounded JSONL reader. A report distinguishes an actual end of file from incomplete inspection.
enum SessionHead {
    static let maxBytes = 1024 * 1024
    static let maxRecordBytes = 256 * 1024

    struct Report: Equatable {
        enum End: Equatable { case endOfFile, visitorStopped, byteLimit, unreadable }
        var end: End = .endOfFile
        var bytesRead = 0
        var recordsRead = 0
        var invalidRecords = 0
        var oversizedRecords = 0

        func titleStatus(title: String?, recognizedFormat: Bool, unsupportedContent: Bool) -> SessionTitleStatus {
            if end == .unreadable { return .unreadable }
            if invalidRecords > 0 { return .invalidData }
            if oversizedRecords > 0 { return .readLimitReached }
            if unsupportedContent { return .unsupportedFormat }
            if title != nil { return .available }
            if end == .byteLimit { return .readLimitReached }
            if recordsRead > 0 && !recognizedFormat { return .unsupportedFormat }
            return end == .endOfFile ? .noUserText : .unsupportedFormat
        }
    }

    /// Reads at most 1MiB and parses records of at most 256KiB, without following the final symlink.
    /// LF/CRLF and a complete final record without a newline are supported. An incomplete suffix at
    /// the byte limit is never parsed or mistaken for a corrupt record.
    @discardableResult
    static func scan(_ url: URL, visit: ([String: Any]) -> Bool) -> Report {
        // Read buffers and parsed records are autoreleased; without a per-file pool, a scan batch of
        // conversations holds up to 1MiB each until the batch ends.
        autoreleasepool { scanInPool(url, visit: visit) }
    }

    private static func scanInPool(_ url: URL, visit: ([String: Any]) -> Bool) -> Report {
        var report = Report()
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { report.end = .unreadable; return report }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            report.end = .unreadable
            return report
        }

        var buffer = Data()
        var skipping = false
        func append(_ fragment: Data.SubSequence) {
            guard !skipping else { return }
            if fragment.count > maxRecordBytes - buffer.count {
                buffer.removeAll(keepingCapacity: true)
                skipping = true
                report.oversizedRecords += 1
            } else {
                buffer.append(contentsOf: fragment)
            }
        }
        func consume() -> Bool {
            defer { buffer.removeAll(keepingCapacity: true) }
            if buffer.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) { return true }
            guard String(data: buffer, encoding: .utf8) != nil,
                let record = try? JSONSerialization.jsonObject(with: buffer) as? [String: Any] else {
                report.invalidRecords += 1
                return true
            }
            report.recordsRead += 1
            return visit(record)
        }
        func finish() -> Report {
            if !skipping && !consume() { report.end = .visitorStopped }
            return report
        }

        while report.bytesRead < maxBytes {
            let chunk: Data
            do {
                guard let next = try handle.read(upToCount: min(maxRecordBytes, maxBytes - report.bytesRead)), !next.isEmpty else {
                    return finish()
                }
                chunk = next
            } catch {
                report.end = .unreadable
                return report
            }
            report.bytesRead += chunk.count
            var start = chunk.startIndex
            while let newline = chunk[start...].firstIndex(of: 0x0A) {
                append(chunk[start..<newline])
                if !skipping && !consume() { report.end = .visitorStopped; return report }
                skipping = false
                buffer.removeAll(keepingCapacity: true)
                start = chunk.index(after: newline)
            }
            append(chunk[start...])
        }
        // Checking file size avoids reading an extra byte merely to distinguish an exact-boundary EOF.
        guard fstat(fd, &metadata) == 0 else { report.end = .unreadable; return report }
        if metadata.st_size <= report.bytesRead { return finish() }
        report.end = .byteLimit
        return report
    }
}
