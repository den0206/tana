import Foundation

public enum CleanupMode: Sendable, Equatable {
    case safeItems
    /// User accepts unverified activity and possible stale agent indexes; never treated as Safe.
    case conversationHistory

    public func accepts(_ artifact: Artifact) -> Bool {
        switch self {
        case .safeItems: artifact.effectiveSafety == .safe
        case .conversationHistory: artifact.classification.isConversationTranscript && artifact.activity != .active
        }
    }
}

public enum CleanupUnitKind: Sendable, Hashable {
    case file(ArtifactFingerprint)
    /// Every entry below a rule-defined directory keyed by its path relative to that directory.
    /// The directory itself is stored under "".
    case directory([String: ArtifactFingerprint])
}

/// One item moved by a single `trashItem` call: a file, or a rule-defined directory (design §14).
public struct CleanupUnit: Identifiable, Sendable, Hashable {
    public var id: String { "\(rootID.uuidString)/\(relativePath)" }

    public let agent: AgentID
    public let rootID: UUID
    public let url: URL
    public let relativePath: String
    public let category: ArtifactCategory
    public let ruleID: String
    public let sizeBytes: Int64
    public let kind: CleanupUnitKind

    public var isDirectory: Bool {
        if case .directory = kind { true } else { false }
    }
}

/// Valid only within the scan that produced it (design §17, §19).
public struct CleanupPlan: Sendable {
    public let scanID: Int
    public let mode: CleanupMode
    public let units: [CleanupUnit]
    /// Matching items left out because verification failed or the plan reached a resource limit.
    public let unplannableCount: Int
    let rootIdentities: [UUID: ArtifactFingerprint]

    public var totalBytes: Int64 { units.reduce(0) { $0 + $1.sizeBytes } }
}

public enum CleanupSkipReason: Sendable, Equatable {
    case rootChanged
    case pathChanged
    case itemChanged
    case ruleChanged
    case inUse
    case confirmationRequired

    public var message: String {
        switch self {
        case .rootChanged: "The agent folder was moved or replaced."
        case .pathChanged: "A folder on the way to this item changed or became a link."
        case .itemChanged: "The item changed after the scan."
        case .ruleChanged: "The item no longer matches a removable rule."
        case .inUse: "The agent may be using this item."
        case .confirmationRequired: "Confirm agent shutdown and history loss before moving conversation files."
        }
    }
}

public enum CleanupOutcome: Sendable, Equatable {
    case moved
    case failed(String)
    case skipped(CleanupSkipReason)
    case notAttempted
}

public enum CleanupStep: Sendable, Equatable {
    case result(unitID: String, outcome: CleanupOutcome)
    case finished
}

public enum CleanupPlanner {
    /// Builds a bounded plan. History mode requires explicit confirmation at execution.
    public static func plan(
        artifacts: [Artifact], roots: [AuthorizedRoot], providers: [AgentID: any AgentProvider], scanID: Int,
        mode: CleanupMode = .safeItems
    ) -> CleanupPlan {
        let rootsByID = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $0) })
        var units: [String: CleanupUnit] = [:]
        var plannedEntries = 0
        var plannedBytes = 0
        var unplannable = 0

        for artifact in artifacts where mode.accepts(artifact) {
            guard let root = rootsByID[artifact.rootID], let provider = providers[artifact.agent],
                let fingerprint = artifact.fingerprint, fingerprint.isRegularFile
            else {
                unplannable += 1
                continue
            }
            guard units.count < ResourceLimits.maxPlanItems else {
                unplannable += 1
                continue
            }
            let directory = mode == .safeItems ? provider.cleanupDirectory(for: artifact.classification) : nil
            guard let directory else {
                if units[artifact.id] != nil { continue }
                let bytes = 768 + 2 * (artifact.relativePath.utf8.count + artifact.url.path.utf8.count)
                guard plannedEntries < ResourceLimits.maxPlanEntries,
                    bytes <= ResourceLimits.maxPlanBytes - plannedBytes
                else {
                    unplannable += 1
                    continue
                }
                plannedEntries += 1
                plannedBytes += bytes
                units[artifact.id] = CleanupUnit(
                    agent: artifact.agent, rootID: root.id, url: artifact.url, relativePath: artifact.relativePath,
                    category: artifact.classification.category, ruleID: artifact.classification.ruleID,
                    sizeBytes: artifact.sizeBytes, kind: .file(fingerprint))
                continue
            }

            let relativePath = directory.joined(separator: "/")
            let key = "\(root.id.uuidString)/\(relativePath)"
            if units[key] != nil { continue }
            let url = root.url.appending(path: relativePath, directoryHint: .isDirectory)
            let inner = artifact.relativePath.dropFirst(relativePath.count + 1)
            let unitBytes = 512 + 2 * (relativePath.utf8.count + url.path.utf8.count)
            guard let entries = autoreleasepool(invoking: {
                DirectorySnapshot.read(
                    url, maxEntries: min(ResourceLimits.maxDirectoryItems, ResourceLimits.maxPlanEntries - plannedEntries),
                    maxBytes: ResourceLimits.maxPlanBytes - plannedBytes - unitBytes)
            }),
                entries[String(inner)] == fingerprint
            else {
                unplannable += 1
                continue
            }
            plannedEntries += entries.count
            plannedBytes += unitBytes + entries.keys.reduce(0) { $0 + 256 + 2 * $1.utf8.count }
            units[key] = CleanupUnit(
                agent: artifact.agent, rootID: root.id, url: url, relativePath: relativePath,
                category: artifact.classification.category, ruleID: artifact.classification.ruleID,
                sizeBytes: entries.values.filter(\.isRegularFile).reduce(0) { $0 + $1.sizeBytes },
                kind: .directory(entries))
        }

        var identities: [UUID: ArtifactFingerprint] = [:]
        var contexts: [UUID: ProviderContext] = [:]
        for root in roots {
            identities[root.id] = ArtifactFingerprint.read(path: root.url.path)
            contexts[root.id] = providers[root.agent]?.prepare(root: root)
        }
        // Run the same checks the move will repeat, so the review lists only items that can pass them.
        let verified = units.values.filter { unit in
            guard let root = rootsByID[unit.rootID], let provider = providers[unit.agent],
                let context = contexts[unit.rootID]
            else { return false }
            return autoreleasepool {
                CleanupPreflight.check(
                    unit, root: root, rootIdentity: identities[unit.rootID], provider: provider, context: context, mode: mode)
                    == nil
            }
        }
        return CleanupPlan(
            scanID: scanID, mode: mode, units: verified.sorted { ($0.sizeBytes, $1.relativePath) > ($1.sizeBytes, $0.relativePath) },
            unplannableCount: unplannable + units.count - verified.count, rootIdentities: identities)
    }
}

/// Moves planned units one at a time, re-verifying each immediately before its move (design §20, §21).
/// After a Trash failure or cancellation, no new move starts and the rest are reported as not attempted.
/// The caller owns security-scoped access and must keep it open until `.finished`.
public actor CleanupSession {
    public typealias Trash = @Sendable (URL) throws -> Void

    private var pending: [CleanupUnit]
    private let roots: [UUID: AuthorizedRoot]
    private let rootIdentities: [UUID: ArtifactFingerprint]
    private let providers: [AgentID: any AgentProvider]
    private let trash: Trash
    private let mode: CleanupMode
    private let historyConfirmed: Bool
    private var contexts: [UUID: ProviderContext] = [:]
    private var stopped = false

    public init(
        plan: CleanupPlan, units: [CleanupUnit]? = nil, roots: [AuthorizedRoot],
        providers: [AgentID: any AgentProvider], trash: @escaping Trash = TrashService.moveToTrash,
        historyConfirmed: Bool = false
    ) {
        mode = plan.mode
        self.historyConfirmed = historyConfirmed
        pending = units ?? plan.units
        self.roots = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $0) })
        rootIdentities = plan.rootIdentities
        self.providers = providers
        self.trash = trash
    }

    public func next() -> CleanupStep {
        guard !pending.isEmpty else { return .finished }
        let unit = pending.removeFirst()
        if stopped || Task.isCancelled {
            stopped = true
            return .result(unitID: unit.id, outcome: .notAttempted)
        }
        guard mode != .conversationHistory || historyConfirmed else {
            stopped = true
            return .result(unitID: unit.id, outcome: .skipped(.confirmationRequired))
        }
        guard let root = roots[unit.rootID], let provider = providers[unit.agent] else {
            return .result(unitID: unit.id, outcome: .skipped(.rootChanged))
        }
        let context = contexts[root.id] ?? provider.prepare(root: root)
        contexts[root.id] = context

        let outcome: CleanupOutcome = autoreleasepool {
            if let reason = CleanupPreflight.check(
                unit, root: root, rootIdentity: rootIdentities[root.id], provider: provider, context: context, mode: mode)
            {
                return .skipped(reason)
            }
            do {
                try trash(unit.url)
                return .moved
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        if case .failed = outcome { stopped = true }
        return .result(unitID: unit.id, outcome: outcome)
    }

    public func cancel() {
        stopped = true
    }
}

public enum TrashService {
    /// The only caller of `trashItem`. Permanent deletion is never used (design §20).
    public static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}

enum CleanupPreflight {
    static func check(
        _ unit: CleanupUnit, root: AuthorizedRoot, rootIdentity: ArtifactFingerprint?, provider: any AgentProvider,
        context: ProviderContext, mode: CleanupMode
    ) -> CleanupSkipReason? {
        guard let rootIdentity, let current = ArtifactFingerprint.read(path: root.url.path), current.isDirectory,
            current.deviceID == rootIdentity.deviceID, current.inode == rootIdentity.inode
        else { return .rootChanged }

        let components = unit.relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
            unit.url.standardizedFileURL == root.url.appending(path: unit.relativePath).standardizedFileURL
        else { return .pathChanged }
        var parent = root.url
        for component in components.dropLast() {
            parent.append(path: component)
            guard ArtifactFingerprint.read(path: parent.path)?.isDirectory == true else { return .pathChanged }
        }

        switch unit.kind {
        case .file(let expected):
            guard expected.isRegularFile, mode != .conversationHistory || expected.linkCount == 1 else { return .ruleChanged }
            guard ArtifactFingerprint.read(path: unit.url.path) == expected else { return .itemChanged }
            return checkRule(components, unit: unit, provider: provider, context: context, mode: mode)
        case .directory(let expected):
            guard mode == .safeItems else { return .ruleChanged }
            guard let entries = DirectorySnapshot.read(unit.url), entries == expected else { return .itemChanged }
            for (relative, fingerprint) in entries where !relative.isEmpty && !fingerprint.isDirectory {
                guard fingerprint.isRegularFile else { return .ruleChanged }
                let path = components + relative.split(separator: "/").map(String.init)
                if let reason = checkRule(path, unit: unit, provider: provider, context: context, mode: mode) { return reason }
            }
            return nil
        }
    }

    private static func checkRule(
        _ components: [String], unit: CleanupUnit, provider: any AgentProvider, context: ProviderContext,
        mode: CleanupMode
    ) -> CleanupSkipReason? {
        let classification = provider.classify(components: components, isSymbolicLink: false, context: context)
        guard classification.ruleID == unit.ruleID, classification.category == unit.category else { return .ruleChanged }
        let activity = provider.activityStatus(for: classification, context: context)
        switch mode {
        case .safeItems:
            guard classification.safety == .safe else { return .ruleChanged }
            return activity == .notApplicable ? nil : .inUse
        case .conversationHistory:
            guard classification.isConversationTranscript else { return .ruleChanged }
            return activity == .active ? .inUse : nil
        }
    }
}

enum DirectorySnapshot {
    /// Lists every entry without following links. Returns nil when the listing is incomplete or exceeds
    /// `ResourceLimits.maxDirectoryItems`, so the directory is never moved on partial knowledge.
    static func read(
        _ url: URL, maxEntries: Int = ResourceLimits.maxDirectoryItems,
        maxBytes: Int = ResourceLimits.maxPlanBytes
    ) -> [String: ArtifactFingerprint]? {
        guard maxEntries > 0, maxBytes >= 256,
            let top = ArtifactFingerprint.read(path: url.path), top.isDirectory
        else { return nil }
        let failure = FailureFlag()
        guard
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: nil, options: [],
                errorHandler: { _, _ in
                    failure.failed = true
                    return false
                })
        else { return nil }

        var entries = ["": top]
        var bytes = 256
        let base = url.standardizedFileURL.pathComponents.count
        while let child = enumerator.nextObject() as? URL {
            let relative = child.standardizedFileURL.pathComponents.dropFirst(base).joined(separator: "/")
            let entryBytes = 256 + 2 * relative.utf8.count
            guard entries.count < maxEntries, entryBytes <= maxBytes - bytes,
                let fingerprint = ArtifactFingerprint.read(path: child.path)
            else { return nil }
            entries[relative] = fingerprint
            bytes += entryBytes
        }
        return failure.failed ? nil : entries
    }
}

/// Mutated only from the enumerator's error handler, which runs synchronously inside `nextObject()`.
private final class FailureFlag {
    var failed = false
}
