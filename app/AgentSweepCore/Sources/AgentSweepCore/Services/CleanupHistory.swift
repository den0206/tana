import Foundation

/// Aggregate result of one agent's part of a cleanup run. Counts and sizes only, never paths or
/// content (design §3.1, §38).
public struct CleanupHistoryEntry: Codable, Sendable, Identifiable, Equatable {
    public struct CategoryTotal: Codable, Sendable, Equatable {
        public let category: String
        public let count: Int
        public let bytes: Int64
    }

    public let id: UUID
    public let date: Date
    public let agent: AgentID
    /// Items as the review lists them: one Safe item or one conversation.
    public let moved: Int
    public let skipped: Int
    public let failed: Int
    public let notAttempted: Int
    public let movedBytes: Int64
    /// Moved files by rule category (`ArtifactCategory.rawValue`), largest first.
    public let movedByCategory: [CategoryTotal]

    public init(
        id: UUID = UUID(), date: Date = Date(), agent: AgentID, moved: Int, skipped: Int, failed: Int,
        notAttempted: Int, movedBytes: Int64, movedByCategory: [CategoryTotal]
    ) {
        self.id = id
        self.date = date
        self.agent = agent
        self.moved = moved
        self.skipped = skipped
        self.failed = failed
        self.notAttempted = notAttempted
        self.movedBytes = movedBytes
        self.movedByCategory = movedByCategory
    }

    /// Summarizes the selected groups of one agent. Nil when the agent had nothing selected.
    public init?(
        agent: AgentID, groups: [CleanupGroup], outcomes: [CleanupUnit.ID: CleanupOutcome], date: Date = Date()
    ) {
        let groups = groups.filter { $0.units[0].agent == agent }
        guard !groups.isEmpty else { return nil }
        var moved = 0, skipped = 0, failed = 0
        for group in groups {
            switch CleanupGroup.outcome(of: group, in: outcomes) {
            case .moved: moved += 1
            case .skipped: skipped += 1
            case .failed: failed += 1
            case .notAttempted, nil: break
            }
        }
        let units = groups.flatMap(\.units).filter { outcomes[$0.id] == .moved }
        let categories = Dictionary(grouping: units, by: \.category).map { category, units in
            CategoryTotal(category: category.rawValue, count: units.count, bytes: units.reduce(0) { $0 + $1.sizeBytes })
        }
        self.init(
            date: date, agent: agent, moved: moved, skipped: skipped, failed: failed,
            notAttempted: groups.count - moved - skipped - failed, movedBytes: units.reduce(0) { $0 + $1.sizeBytes },
            movedByCategory: categories.sorted { ($0.bytes, $1.category) > ($1.bytes, $0.category) })
    }
}

extension CleanupGroup {
    /// Moved only if every unit moved; otherwise the first unit that did not. Nil while none has a result.
    public static func outcome(of group: CleanupGroup, in outcomes: [CleanupUnit.ID: CleanupOutcome]) -> CleanupOutcome? {
        let results = group.units.compactMap { outcomes[$0.id] }
        guard !results.isEmpty else { return nil }
        return results.first { $0 != .moved } ?? (results.count == group.units.count ? .moved : nil)
    }
}

/// Newest first, bounded by `maxEntries` and `maxBytes` (design §38).
public struct CleanupHistoryStore: Sendable {
    public static let maxEntries = 100
    public static let maxBytes = 256 * 1024
    static let schemaVersion = 1

    private struct File: Codable {
        let schemaVersion: Int
        let entries: [CleanupHistoryEntry]
    }

    let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// An unreadable file or an unknown schema starts the history over (design §38).
    public func load() -> [CleanupHistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL), data.count <= Self.maxBytes,
            let file = try? JSONDecoder().decode(File.self, from: data), file.schemaVersion == Self.schemaVersion
        else { return [] }
        return Array(file.entries.sorted { $0.date > $1.date }.prefix(Self.maxEntries))
    }

    /// Adds entries and returns what was kept. Oldest entries go first when a limit is reached.
    @discardableResult
    public func append(_ new: [CleanupHistoryEntry]) throws -> [CleanupHistoryEntry] {
        var entries = Array((new + load()).sorted { $0.date > $1.date }.prefix(Self.maxEntries))
        var data = try encode(entries)
        while data.count > Self.maxBytes, !entries.isEmpty {
            entries.removeLast()
            data = try encode(entries)
        }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // `.atomic` writes a temporary file and renames it; Foundation removes it if the write fails.
        try data.write(to: fileURL, options: .atomic)
        return entries
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func encode(_ entries: [CleanupHistoryEntry]) throws -> Data {
        try JSONEncoder().encode(File(schemaVersion: Self.schemaVersion, entries: entries))
    }
}
