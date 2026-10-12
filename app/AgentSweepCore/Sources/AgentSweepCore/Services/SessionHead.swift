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

    private static func content(of tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"),
            let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex)
        else { return nil }
        return String(text[open.upperBound..<close.lowerBound])
    }
}

/// Bounded reader for the first records of a JSONL transcript (docs/FEASIBILITY.md §4).
enum SessionHead {
    static let maxBytes = 1024 * 1024
    static let maxRecordBytes = 64 * 1024

    /// Passes each complete JSON object line within the first `maxBytes` to `visit` until it returns
    /// false. Longer lines and lines that are not JSON objects are skipped. Never follows a link.
    static func scan(_ url: URL, visit: ([String: Any]) -> Bool) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var buffer = Data()
        var total = 0
        var skipping = false
        while total < maxBytes, let chunk = try? handle.read(upToCount: maxRecordBytes), !chunk.isEmpty {
            total += chunk.count
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                if !skipping, let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                    !visit(record)
                {
                    return
                }
                skipping = false
                buffer.removeSubrange(buffer.startIndex...newline)
            }
            if buffer.count > maxRecordBytes {
                buffer.removeAll(keepingCapacity: true)
                skipping = true
            }
        }
    }
}
