import TanaCore
import Foundation

struct StoredRoot: Codable, Identifiable {
    let id: UUID
    let agent: AgentID
    let bookmark: Data
}

enum BookmarkError: Error {
    case stale
    case unresolvable
    case accessDenied
    case saveFailed
    case invalid(RootValidationError)
    case notAgentFolder(expected: AgentID, looksLike: AgentID?)

    var message: String {
        switch self {
        case .notAgentFolder(let expected, let looksLike): Self.notAgentFolderMessage(expected, looksLike)
        case .stale: String(localized: "The folder moved or changed. Select it again.")
        case .unresolvable: String(localized: "The folder can no longer be found. Select it again.")
        case .accessDenied: String(localized: "Access was denied. Select the folder again.")
        case .saveFailed: String(localized: "Access could not be saved. Check that the disk has free space.")
        case .invalid(.overlapsExistingRoot): String(localized: "This folder is the same as, inside, or contains a folder already added.")
        case .invalid(.tooManyRoots): String(localized: "Too many folders are registered.")
        case .invalid(.symbolicLink): String(localized: "Select the real folder, not a symbolic link.")
        case .invalid(.notLocalInternalVolume): String(localized: "Only folders on the internal disk are supported.")
        case .invalid(.cloudManaged): String(localized: "Cloud-synced folders are not supported.")
        case .invalid(.notADirectory): String(localized: "Select a folder.")
        case .invalid(.unreadable): String(localized: "The folder could not be read.")
        }
    }

    private static func notAgentFolderMessage(_ expected: AgentID, _ looksLike: AgentID?) -> String {
        let hint = looksLike.map { String(localized: " It looks like the \($0.displayName) folder.") } ?? ""
        let folder = AgentFolders.suggested(for: expected).map { String(localized: " Select \($0) instead.") } ?? ""
        return String(localized: "This is not a \(expected.displayName) data folder.\(hint)\(folder)")
    }
}

/// Security-scoped bookmarks are the source of truth for granted roots (design §23).
/// Stored in the app container only; no separate path database.
struct BookmarkStore {
    private let fileURL = URL.applicationSupportDirectory.appending(path: "Roots/roots.json")

    func load() -> [StoredRoot] {
        guard let data = try? Data(contentsOf: fileURL),
            let roots = try? JSONDecoder().decode([StoredRoot].self, from: data)
        else { return [] }
        return Array(roots.prefix(ResourceLimits.maxAuthorizedRoots))
    }

    func resolve(_ root: StoredRoot) -> Result<URL, BookmarkError> {
        var stale = false
        guard
            let url = try? URL(
                resolvingBookmarkData: root.bookmark, options: .withSecurityScope, relativeTo: nil,
                bookmarkDataIsStale: &stale)
        else { return .failure(.unresolvable) }
        if stale, !refresh(root, url: url) { return .failure(.stale) }
        return .success(url)
    }

    /// A stale bookmark still resolves; it is recreated while access is open, after the folder
    /// passes the same checks as when it was added. Returns false when the user must select it again.
    private func refresh(_ root: StoredRoot, url: URL) -> Bool {
        let access = ScopedAccess(urls: [url])
        defer { access.stop() }
        guard access.isAccessing(url), AuthorizedRootValidator.validate(url) == nil,
            AgentProviders.all[root.agent]?.detect(rootURL: url) == true,
            let bookmark = try? url.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return false }
        let roots = load().map { $0.id == root.id ? StoredRoot(id: root.id, agent: root.agent, bookmark: bookmark) : $0 }
        return (try? save(roots)) != nil
    }

    /// `existing` are resolved URLs of the roots already granted; they are compared by file identity.
    /// Rejects folders that the agent's provider does not recognize, so a wrong folder is never stored.
    func add(url: URL, agent: AgentID, existing: [URL], replacing id: UUID? = nil) throws(BookmarkError) {
        var roots = load()
        guard id != nil || roots.count < ResourceLimits.maxAuthorizedRoots else { throw .invalid(.tooManyRoots) }

        let access = ScopedAccess(urls: existing + [url])
        defer { access.stop() }
        guard access.isAccessing(url) else { throw .accessDenied }
        if let error = AuthorizedRootValidator.validate(url) { throw .invalid(error) }
        guard AgentProviders.all[agent]?.detect(rootURL: url) == true else {
            let other = AgentID.allCases.first { $0 != agent && AgentProviders.all[$0]?.detect(rootURL: url) == true }
            throw .notAgentFolder(expected: agent, looksLike: other)
        }
        if AuthorizedRootValidator.overlaps(url, existing: existing) { throw .invalid(.overlapsExistingRoot) }

        guard
            let bookmark = try? url.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        else { throw .unresolvable }
        if let id { roots.removeAll { $0.id == id } }
        roots.append(StoredRoot(id: id ?? UUID(), agent: agent, bookmark: bookmark))
        try save(roots)
    }

    func remove(id: UUID) throws(BookmarkError) {
        try save(load().filter { $0.id != id })
    }

    private func save(_ roots: [StoredRoot]) throws(BookmarkError) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(roots).write(to: fileURL, options: .atomic)
        } catch {
            throw .saveFailed
        }
    }
}

/// Pairs every successful `startAccessingSecurityScopedResource()` with exactly one stop (design §3.7).
nonisolated final class ScopedAccess {
    private var started: [URL] = []

    init(urls: [URL]) {
        for url in urls where url.startAccessingSecurityScopedResource() {
            started.append(url)
        }
    }

    func isAccessing(_ url: URL) -> Bool { started.contains(url) }

    func stop() {
        for url in started { url.stopAccessingSecurityScopedResource() }
        started.removeAll()
    }

    deinit { stop() }
}
