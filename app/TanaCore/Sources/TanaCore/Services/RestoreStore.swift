import Foundation
import Darwin

/// Where one moved unit came from and where it went. Paths only; never content (design §48 D5).
public struct TrashedItem: Codable, Sendable, Hashable {
    public let groupID: String
    public let rootID: UUID
    public let relativePath: String
    public let trashPath: String
    public let sizeBytes: Int64
    /// Identity of the agent folder, so the record still matches after the folder is removed and
    /// added again under a new root ID. Absent in records written before it was kept.
    public let rootDevice: UInt64?
    public let rootInode: UInt64?

    public init(
        groupID: String, rootID: UUID, relativePath: String, trashPath: String, sizeBytes: Int64,
        rootIdentity: ArtifactFingerprint? = nil
    ) {
        self.groupID = groupID
        self.rootID = rootID
        self.relativePath = relativePath
        self.trashPath = trashPath
        self.sizeBytes = sizeBytes
        rootDevice = rootIdentity?.deviceID
        rootInode = rootIdentity?.inode
    }

    /// The item came from `root`: the same root ID, or the same folder registered again.
    /// Must be called inside the root's security-scoped access.
    public func belongs(to root: AuthorizedRoot) -> Bool {
        if rootID == root.id { return true }
        guard let rootDevice, let rootInode, let current = ArtifactFingerprint.read(path: root.url.path) else {
            return false
        }
        return current.isDirectory && current.deviceID == rootDevice && current.inode == rootInode
    }
}

/// The items one cleanup run moved.
public struct RestoreBatch: Codable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public let agent: AgentID
    public var items: [TrashedItem]

    public init(id: UUID = UUID(), date: Date = Date(), agent: AgentID, items: [TrashedItem]) {
        self.id = id
        self.date = date
        self.agent = agent
        self.items = items
    }
}

/// Bounded record of recent moves: the newest 20 runs, each kept for 30 days, within 1MiB.
public struct RestoreStore: Sendable {
    public static let maxBatches = 20
    public static let maxAge: TimeInterval = 30 * 86_400
    public static let maxBytes = 1024 * 1024

    let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load(now: Date = Date()) -> [RestoreBatch] {
        guard let data = try? Data(contentsOf: fileURL), data.count <= Self.maxBytes,
            let batches = try? JSONDecoder().decode([RestoreBatch].self, from: data)
        else { return [] }
        return Array(
            batches.filter { !$0.items.isEmpty && now.timeIntervalSince($0.date) < Self.maxAge }
                .sorted { $0.date > $1.date }.prefix(Self.maxBatches))
    }

    /// The oldest runs are left out when the record would exceed `maxBytes`; their items stay in
    /// the Trash and can be put back from Finder (design §20).
    public func save(_ batches: [RestoreBatch]) throws {
        var batches = batches.sorted { $0.date > $1.date }
        var data = try JSONEncoder().encode(batches)
        while data.count > Self.maxBytes, !batches.isEmpty {
            batches.removeLast()
            data = try JSONEncoder().encode(batches)
        }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

public enum RestoreFailure: Error, Sendable, Equatable {
    case invalidPath
    case occupied(String)
    case missingFromTrash(String)
    case pathChanged(String)
    case moveFailed(String)

    public var message: String {
        switch self {
        case .invalidPath: String(localized: "The record does not describe a location inside the agent folder.", bundle: .module)
        case .occupied(let path): String(localized: "Something already exists at \(path). Nothing was overwritten.", bundle: .module)
        case .missingFromTrash(let path): String(localized: "\(path) is no longer in the Trash.", bundle: .module)
        case .pathChanged(let path): String(localized: "A folder on the way to \(path) is missing or is a link.", bundle: .module)
        case .moveFailed(let reason): String(localized: "The move back failed: \(reason) You can still put the items back from the Trash in Finder.", bundle: .module)
        }
    }
}

public enum RestoreAvailability: Sendable, Equatable {
    case available
    case partiallyAvailable
    case missing
    /// Includes sandbox denial and other errors; never misrepresented as deletion.
    case unavailable
}

public enum Restorer {
    public static func availability(of items: [TrashedItem]) -> RestoreAvailability {
        guard !items.isEmpty else { return .missing }
        var missing = false
        var found = false
        for item in items {
            var metadata = stat()
            if lstat(item.trashPath, &metadata) != 0 {
                guard errno == ENOENT || errno == ENOTDIR else { return .unavailable }
                missing = true
            } else {
                found = true
            }
        }
        if !found { return .missing }
        return missing ? .partiallyAvailable : .available
    }

    /// Puts one group's items back where they came from. Every item is checked before any moves, and
    /// nothing is overwritten. An item already back in place is left alone, so a retry is safe.
    public static func restore(_ items: [TrashedItem], root: AuthorizedRoot) -> RestoreFailure? {
        let fm = FileManager.default
        var moves: [(from: URL, to: URL)] = []
        for item in items {
            let components = item.relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard item.belongs(to: root), !components.isEmpty,
                components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
            else { return .invalidPath }
            var parent = root.url
            for component in components.dropLast() {
                parent.append(path: component)
                // A missing parent is recreated below; an existing one must be a real directory.
                if let existing = ArtifactFingerprint.read(path: parent.path), !existing.isDirectory {
                    return .pathChanged(item.relativePath)
                }
            }
            let destination = root.url.appending(path: item.relativePath)
            let source = ArtifactFingerprint.read(path: item.trashPath)
            if ArtifactFingerprint.read(path: destination.path) != nil {
                if source == nil { continue }
                return .occupied(item.relativePath)
            }
            guard let source, source.isRegularFile || source.isDirectory else {
                return .missingFromTrash(item.relativePath)
            }
            moves.append((URL(fileURLWithPath: item.trashPath), destination))
        }
        for move in moves {
            do {
                try fm.createDirectory(at: move.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: move.from, to: move.to)
            } catch {
                return .moveFailed(error.localizedDescription)
            }
        }
        return nil
    }
}
