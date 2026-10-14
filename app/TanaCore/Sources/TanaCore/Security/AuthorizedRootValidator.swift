import Foundation

public enum RootValidationError: Error, Sendable, Equatable {
    case notADirectory
    case symbolicLink
    case notLocalInternalVolume
    case cloudManaged
    case overlapsExistingRoot
    case tooManyRoots
    case unreadable
}

public enum AuthorizedRootValidator {
    /// Validates a user-selected folder. Must run inside the folder's security-scoped access.
    public static func validate(_ url: URL) -> RootValidationError? {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isSymbolicLinkKey, .volumeIsLocalKey, .volumeIsInternalKey, .isUbiquitousItemKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return .unreadable }
        if values.isSymbolicLink == true { return .symbolicLink }
        guard values.isDirectory == true else { return .notADirectory }
        guard values.volumeIsLocal == true, values.volumeIsInternal == true else { return .notLocalInternalVolume }
        if values.isUbiquitousItem == true { return .cloudManaged }
        return nil
    }

    /// True when `candidate` is the same as, inside, or contains any of `existing`.
    /// Compares file identity of the candidate and its ancestors instead of path prefixes (design §13).
    public static func overlaps(_ candidate: URL, existing: [URL]) -> Bool {
        let candidateChain = identityChain(of: candidate)
        for other in existing {
            let otherChain = identityChain(of: other)
            guard let candidateID = candidateChain.first, let otherID = otherChain.first else { return true }
            if candidateChain.contains(where: { $0 == otherID }) { return true }
            if otherChain.contains(where: { $0 == candidateID }) { return true }
        }
        return false
    }

    /// Identities of the directory and each ancestor, starting with the directory itself.
    private static func identityChain(of url: URL) -> [FileIdentity] {
        var components = url.standardizedFileURL.pathComponents
        var chain: [FileIdentity] = []
        while !components.isEmpty {
            if let identity = FileIdentity(path: NSString.path(withComponents: components)) { chain.append(identity) }
            components.removeLast()
        }
        return chain
    }
}

struct FileIdentity: Equatable {
    let device: UInt64
    let inode: UInt64

    init?(path: String) {
        guard let fingerprint = ArtifactFingerprint.read(path: path) else { return nil }
        device = fingerprint.deviceID
        inode = fingerprint.inode
    }
}
