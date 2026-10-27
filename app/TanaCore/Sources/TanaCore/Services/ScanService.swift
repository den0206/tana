import Foundation

public enum ScanStopReason: Sendable, Equatable {
    case itemLimit(Int)
    case unreadableEntries(Int)
    case enumerationFailed(rootID: UUID)
}

public enum ScanCompletion: Sendable, Equatable {
    case complete
    case incomplete([ScanStopReason])
    case cancelled
}

extension ScanCompletion {
    /// Summarizes all retained agent results, including earlier partial scans.
    public static func combined(_ completions: [ScanCompletion]) -> ScanCompletion {
        let reasons = completions.flatMap { completion -> [ScanStopReason] in
            if case .incomplete(let reasons) = completion { return reasons }
            return []
        }
        if !reasons.isEmpty { return .incomplete(reasons) }
        if completions.contains(.cancelled) { return .cancelled }
        return .complete
    }
}

public struct ScanBatch: Sendable {
    public let artifacts: [Artifact]
    /// Entries visited so far across all roots, including directories.
    public let scannedItems: Int
}

public enum ScanStep: Sendable {
    case batch(ScanBatch)
    case finished(ScanCompletion)
}

/// Owns enumerators for one scan. The consumer pulls the next bounded batch only after
/// it has processed the previous one, so nothing is produced ahead of demand (design §9).
/// The caller owns security-scoped access and must keep it open until `.finished`.
public actor ScanSession {
    private let providers: [AgentID: any AgentProvider]
    private let limits: ResourceLimits
    private var pendingRoots: [AuthorizedRoot]
    private var current: RootCursor?
    private var scannedItems = 0
    private var unreadableEntries = 0
    private var stopReasons: [ScanStopReason] = []
    private var finished = false

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]

    public init(roots: [AuthorizedRoot], providers: [AgentID: any AgentProvider], limits: ResourceLimits = .standard) {
        pendingRoots = roots
        self.providers = providers
        self.limits = limits
    }

    public func next() -> ScanStep {
        if finished { return .finished(.cancelled) }
        if Task.isCancelled { return finish(.cancelled) }

        var artifacts: [Artifact] = []
        artifacts.reserveCapacity(limits.maxBatchSize)

        while artifacts.count < limits.maxBatchSize {
            if current == nil {
                guard let root = pendingRoots.first else { break }
                pendingRoots.removeFirst()
                current = openCursor(root)
                continue
            }
            if scannedItems >= limits.maxScannedItems {
                stopReasons.append(.itemLimit(limits.maxScannedItems))
                pendingRoots.removeAll()
                current = nil
                break
            }
            let exhausted = fill(&artifacts)
            if exhausted { current = nil }
            if Task.isCancelled { return finish(.cancelled) }
        }

        if artifacts.isEmpty && current == nil && pendingRoots.isEmpty {
            if unreadableEntries > 0 { stopReasons.append(.unreadableEntries(unreadableEntries)) }
            return finish(stopReasons.isEmpty ? .complete : .incomplete(stopReasons))
        }
        return .batch(ScanBatch(artifacts: artifacts, scannedItems: scannedItems))
    }

    public func cancel() {
        _ = finish(.cancelled)
    }

    private func finish(_ completion: ScanCompletion) -> ScanStep {
        finished = true
        current = nil
        pendingRoots.removeAll()
        return .finished(completion)
    }

    private func openCursor(_ root: AuthorizedRoot) -> RootCursor? {
        guard let provider = providers[root.agent] else {
            stopReasons.append(.enumerationFailed(rootID: root.id))
            return nil
        }
        let errors = ErrorCounter()
        guard
            let enumerator = FileManager.default.enumerator(
                at: root.url, includingPropertiesForKeys: Array(Self.keys), options: [],
                errorHandler: { _, _ in
                    errors.count += 1
                    return true
                })
        else {
            stopReasons.append(.enumerationFailed(rootID: root.id))
            return nil
        }
        return RootCursor(
            root: root, provider: provider, context: provider.prepare(root: root), enumerator: enumerator,
            errors: errors, rootComponentCount: root.url.standardizedFileURL.pathComponents.count)
    }

    /// Returns true when the current root is exhausted.
    private func fill(_ artifacts: inout [Artifact]) -> Bool {
        guard let cursor = current else { return true }
        defer {
            unreadableEntries += cursor.errors.count
            cursor.errors.count = 0
        }
        while artifacts.count < limits.maxBatchSize, scannedItems < limits.maxScannedItems {
            // One pool per entry: enumerator URLs and resource values are autoreleased.
            let exhausted: Bool = autoreleasepool {
                guard let url = cursor.enumerator.nextObject() as? URL else { return true }
                scannedItems += 1
                if let artifact = makeArtifact(url, cursor: cursor) { artifacts.append(artifact) }
                return false
            }
            if exhausted { return true }
        }
        return false
    }

    private func makeArtifact(_ url: URL, cursor: RootCursor) -> Artifact? {
        guard let values = try? url.resourceValues(forKeys: Self.keys) else {
            unreadableEntries += 1
            return nil
        }
        let isSymlink = values.isSymbolicLink == true
        guard isSymlink || values.isRegularFile == true else { return nil }

        let components = Array(url.standardizedFileURL.pathComponents.dropFirst(cursor.rootComponentCount))
        guard !components.isEmpty else { return nil }

        let fingerprint = ArtifactFingerprint.read(path: url.path)
        guard let fingerprint, fingerprint.isRegularFile || fingerprint.isSymbolicLink else {
            unreadableEntries += 1
            return nil
        }
        let classification = cursor.provider.classify(
            components: components, isSymbolicLink: fingerprint.isSymbolicLink, context: cursor.context)
        let activity = cursor.provider.activity(of: classification, fingerprint: fingerprint, context: cursor.context)
        let mtime = fingerprint.modifiedAt
        return Artifact(
            agent: cursor.root.agent, rootID: cursor.root.id, url: url,
            relativePath: components.joined(separator: "/"), classification: classification, activity: activity,
            sizeBytes: fingerprint.isRegularFile ? fingerprint.sizeBytes : 0,
            modifiedAt: Date(
                timeIntervalSince1970: TimeInterval(mtime.seconds) + TimeInterval(mtime.nanoseconds) / 1e9),
            fingerprint: fingerprint,
            session: classification.isConversation ? cursor.provider.sessionInfo(components: components, url: url) : nil)
    }
}

private final class RootCursor {
    let root: AuthorizedRoot
    let provider: any AgentProvider
    let context: ProviderContext
    let enumerator: FileManager.DirectoryEnumerator
    let errors: ErrorCounter
    let rootComponentCount: Int

    init(
        root: AuthorizedRoot, provider: any AgentProvider, context: ProviderContext,
        enumerator: FileManager.DirectoryEnumerator, errors: ErrorCounter, rootComponentCount: Int
    ) {
        self.root = root
        self.provider = provider
        self.context = context
        self.enumerator = enumerator
        self.errors = errors
        self.rootComponentCount = rootComponentCount
    }
}

/// Mutated only from the enumerator's error handler, which runs synchronously inside `nextObject()`
/// on the owning actor.
private final class ErrorCounter {
    var count = 0
}
