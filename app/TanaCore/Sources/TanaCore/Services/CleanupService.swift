import Foundation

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
    public let safety: SafetyLevel
    public let ruleID: String
    public let sizeBytes: Int64
    public let kind: CleanupUnitKind

    /// Latest file change, including every entry that moves with a directory unit.
    var latestFileModifiedAt: Date? {
        let fingerprints: [ArtifactFingerprint]
        switch kind {
        case .file(let file): fingerprints = [file]
        case .directory(let entries): fingerprints = Array(entries.values.filter(\.isRegularFile))
        }
        return fingerprints.map {
            Date(timeIntervalSince1970: Double($0.modifiedAt.seconds) + Double($0.modifiedAt.nanoseconds) / 1_000_000_000)
        }.max()
    }

    public var fileCount: Int {
        switch kind {
        case .file: 1
        case .directory(let entries): entries.values.filter(\.isRegularFile).count
        }
    }

    public var isDirectory: Bool {
        if case .directory = kind { true } else { false }
    }
}

/// What the user selects and what moves together: one Safe item, or a conversation transcript
/// followed by the directories dedicated to it (design §48 D3).
public struct CleanupGroup: Identifiable, Sendable, Hashable {
    public var id: String { units[0].id }
    public let units: [CleanupUnit]
    public let modifiedAt: Date?
    public let session: SessionInfo?

    public var isConversation: Bool { units[0].safety == .review }
    /// No rule says what this file is for. It moves only on the user's explicit decision.
    public var isUnverified: Bool { units[0].safety == .unknown }
    public var title: String { units[0].relativePath }
    public var sizeBytes: Int64 { units.reduce(0) { $0 + $1.sizeBytes } }
}

/// Valid only within the scan that produced it (design §17, §19).
public struct CleanupPlan: Sendable {
    public let scanID: Int
    public let groups: [CleanupGroup]
    /// Matching items left out because verification failed or the plan reached a resource limit.
    public let unplannableCount: Int
    let rootIdentities: [UUID: ArtifactFingerprint]

    public var units: [CleanupUnit] { groups.flatMap(\.units) }
}

public enum CleanupSkipReason: Sendable, Equatable {
    case rootChanged
    case pathChanged
    case itemChanged
    case ruleChanged
    case inUse
    case notConfirmed

    public var message: String {
        switch self {
        case .rootChanged: String(localized: "The agent folder was moved or replaced.", bundle: .module)
        case .pathChanged: String(localized: "A folder on the way to this item changed or became a link.", bundle: .module)
        case .itemChanged: String(localized: "The item changed after the scan.", bundle: .module)
        case .ruleChanged: String(localized: "The item no longer matches a removable rule.", bundle: .module)
        case .inUse: String(localized: "The agent may be using this item.", bundle: .module)
        case .notConfirmed: String(localized: "Unverified items move only after you confirm the risk.", bundle: .module)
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
    private struct Unplannable: Error {}

    /// Running totals against the plan-wide limits. A group is charged only if all of it fits.
    private struct Budget {
        var units = 0
        var entries = 0
        var bytes = 0

        mutating func charge(entries count: Int, bytes size: Int) throws {
            units += 1
            entries += count
            bytes += size
            guard units <= ResourceLimits.maxPlanItems, entries <= ResourceLimits.maxPlanEntries,
                bytes <= ResourceLimits.maxPlanBytes
            else { throw Unplannable() }
        }
    }

    /// Builds a bounded plan from Safe items and quiet conversations. Every unit has passed the same
    /// checks the move repeats, so the review lists only what can currently move.
    /// Unverified files are planned only with `includeUnverified`, for items the user picked one by one.
    /// Artifacts for which `plansLast` is true are charged after all others, so items listed only as
    /// unselected options cannot use up the budget before the ones the review starts with.
    public static func plan(
        artifacts: [Artifact], roots: [AuthorizedRoot], providers: [AgentID: any AgentProvider], scanID: Int,
        includeUnverified: Bool = false, plansLast: @Sendable (Artifact) -> Bool = { _ in false }
    ) -> CleanupPlan {
        let rootsByID = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $0) })
        var identities: [UUID: ArtifactFingerprint] = [:]
        var contexts: [UUID: ProviderContext] = [:]
        for root in roots {
            identities[root.id] = ArtifactFingerprint.read(path: root.url.path)
            contexts[root.id] = providers[root.agent]?.prepare(root: root)
        }

        var groups: [String: CleanupGroup] = [:]
        var budget = Budget()
        var unplannable = 0

        // Largest first, so many tiny Safe items cannot use up the plan before the conversations.
        let ordered = artifacts.map { (artifact: $0, last: plansLast($0)) }
            .sorted { $0.last != $1.last ? !$0.last : $0.artifact.sizeBytes > $1.artifact.sizeBytes }.map(\.artifact)
        for artifact in ordered {
            if Task.isCancelled { break }
            guard includeUnverified || artifact.effectiveSafety != .unknown else { continue }
            guard let root = rootsByID[artifact.rootID], let provider = providers[artifact.agent],
                let context = contexts[artifact.rootID], let fingerprint = artifact.fingerprint,
                fingerprint.isRegularFile, let target = target(of: artifact, provider: provider)
            else {
                if artifact.isSelectable { unplannable += 1 }
                continue
            }
            let (isConversation, components, directory, key) = target
            if groups[key] != nil { continue }

            var trial = budget
            do {
                var units: [CleanupUnit] = []
                if let directory {
                    guard
                        let unit = try directoryUnit(
                            directory, expecting: artifact, root: root, provider: provider, context: context,
                            budget: &trial)
                    else { throw Unplannable() }
                    units.append(unit)
                } else {
                    try trial.charge(
                        entries: 1, bytes: 768 + 2 * (artifact.relativePath.utf8.count + artifact.url.path.utf8.count))
                    units.append(
                        CleanupUnit(
                            agent: artifact.agent, rootID: root.id, url: artifact.url,
                            relativePath: artifact.relativePath, category: artifact.classification.category,
                            safety: artifact.classification.safety, ruleID: artifact.classification.ruleID,
                            sizeBytes: artifact.sizeBytes, kind: .file(fingerprint)))
                }
                if isConversation {
                    for related in provider.relatedDirectories(for: artifact.classification, components: components) {
                        if let unit = try directoryUnit(
                            related, expecting: nil, root: root, provider: provider, context: context, budget: &trial)
                        {
                            units.append(unit)
                        }
                    }
                }
                let rootIdentity = identities[root.id]
                guard
                    units.allSatisfy({ unit in
                        autoreleasepool {
                            CleanupPreflight.check(
                                unit, root: root, rootIdentity: rootIdentity, provider: provider, context: context)
                                == nil
                        }
                    })
                else { throw Unplannable() }
                groups[key] = CleanupGroup(
                    units: units, modifiedAt: units.compactMap(\.latestFileModifiedAt).max(), session: artifact.session)
                budget = trial
            } catch {
                unplannable += 1
            }
        }

        return CleanupPlan(
            scanID: scanID,
            groups: groups.values.sorted { ($0.sizeBytes, $1.title) > ($1.sizeBytes, $0.title) },
            unplannableCount: unplannable, rootIdentities: identities)
    }

    /// ID of the group this file would move in, which is also that group's `id` in a plan. Nil when
    /// the file cannot be selected on its own: it is not removable, or it is a conversation's related
    /// file and moves only with its transcript.
    public static func groupID(for artifact: Artifact, providers: [AgentID: any AgentProvider]) -> String? {
        providers[artifact.agent].flatMap { target(of: artifact, provider: $0) }?.id
    }

    private static func target(
        of artifact: Artifact, provider: any AgentProvider
    ) -> (isConversation: Bool, components: [String], directory: [String]?, id: String)? {
        let isConversation = artifact.isCleanableConversation
        guard artifact.isSelectable else { return nil }
        let components = artifact.relativePath.split(separator: "/").map(String.init)
        // Only a Safe rule can define a directory unit. Everything else moves as the single file.
        let directory = artifact.effectiveSafety == .safe
            ? provider.cleanupDirectory(for: artifact.classification, components: components) : nil
        let id = "\(artifact.rootID.uuidString)/\((directory ?? components).joined(separator: "/"))"
        return (isConversation, components, directory, id)
    }

    /// Snapshots a rule-defined directory as one unit. Returns nil when the directory does not exist
    /// or holds no files; throws when it exists but cannot be moved whole.
    private static func directoryUnit(
        _ directory: [String], expecting artifact: Artifact?, root: AuthorizedRoot, provider: any AgentProvider,
        context: ProviderContext, budget: inout Budget
    ) throws -> CleanupUnit? {
        let relativePath = directory.joined(separator: "/")
        let url = root.url.appending(path: relativePath, directoryHint: .isDirectory)
        guard ArtifactFingerprint.read(path: url.path) != nil else { return nil }
        let unitBytes = 512 + 2 * (relativePath.utf8.count + url.path.utf8.count)
        guard
            let entries = autoreleasepool(invoking: {
                DirectorySnapshot.read(
                    url, maxEntries: min(ResourceLimits.maxDirectoryItems, ResourceLimits.maxPlanEntries - budget.entries),
                    maxBytes: ResourceLimits.maxPlanBytes - budget.bytes - unitBytes)
            })
        else { throw Unplannable() }

        let classification: ArtifactClassification
        if let artifact {
            guard entries[String(artifact.relativePath.dropFirst(relativePath.count + 1))] == artifact.fingerprint
            else { throw Unplannable() }
            classification = artifact.classification
        } else {
            guard let file = entries.first(where: { $0.value.isRegularFile })?.key else { return nil }
            classification = provider.classify(
                components: directory + file.split(separator: "/").map(String.init), isSymbolicLink: false,
                context: context)
        }
        try budget.charge(
            entries: entries.count, bytes: unitBytes + entries.keys.reduce(0) { $0 + 256 + 2 * $1.utf8.count })
        return CleanupUnit(
            agent: root.agent, rootID: root.id, url: url, relativePath: relativePath,
            category: classification.category, safety: classification.safety, ruleID: classification.ruleID,
            sizeBytes: entries.values.filter(\.isRegularFile).reduce(0) { $0 + $1.sizeBytes },
            kind: .directory(entries))
    }
}

/// Moves planned groups one unit at a time (design §20, §21, §48). A group starts only if every unit
/// in it passes the checks, and each unit is checked again immediately before its move.
/// After a Trash failure or cancellation, no new move starts and the rest are reported as not attempted.
/// The caller owns security-scoped access and must keep it open until `.finished`.
public actor CleanupSession {
    /// Moves one item to the Trash and returns where it went, if known.
    public typealias Trash = @Sendable (URL) throws -> URL?

    /// Items moved so far, with their Trash locations, for the restore record (design §48 D5).
    public private(set) var trashed: [TrashedItem] = []

    private var pendingGroups: [CleanupGroup]
    private var queue: [(unit: CleanupUnit, groupID: String, preset: CleanupOutcome?)] = []
    private let roots: [UUID: AuthorizedRoot]
    private let rootIdentities: [UUID: ArtifactFingerprint]
    private let providers: [AgentID: any AgentProvider]
    private let trash: Trash
    private var contexts: [UUID: ProviderContext] = [:]
    private var stopped = false

    private let allowUnverified: Bool

    public init(
        plan: CleanupPlan, groupIDs: Set<CleanupGroup.ID>? = nil, roots: [AuthorizedRoot],
        providers: [AgentID: any AgentProvider], trash: @escaping Trash = TrashService.moveToTrash,
        allowUnverified: Bool = false
    ) {
        self.allowUnverified = allowUnverified
        pendingGroups = plan.groups.filter { groupIDs?.contains($0.id) ?? true }
        self.roots = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $0) })
        rootIdentities = plan.rootIdentities
        self.providers = providers
        self.trash = trash
    }

    public func next() -> CleanupStep {
        if queue.isEmpty {
            guard !pendingGroups.isEmpty else { return .finished }
            let group = pendingGroups.removeFirst()
            // One unit is checked right before its move anyway; a group must pass as a whole first.
            let refusal: CleanupSkipReason? = if group.isUnverified, !allowUnverified {
                .notConfirmed
            } else if stopped || Task.isCancelled || group.units.count == 1 {
                nil
            } else {
                group.units.lazy.compactMap { self.check($0) }.first
            }
            queue = group.units.map { ($0, group.id, refusal.map { .skipped($0) }) }
        }
        let (unit, groupID, preset) = queue.removeFirst()
        if stopped || Task.isCancelled {
            stopped = true
            return .result(unitID: unit.id, outcome: .notAttempted)
        }
        if let preset { return .result(unitID: unit.id, outcome: preset) }

        let outcome: CleanupOutcome = autoreleasepool {
            if let reason = check(unit) { return .skipped(reason) }
            do {
                let destination = try trash(unit.url)
                if let destination {
                    trashed.append(
                        TrashedItem(
                            groupID: groupID, rootID: unit.rootID, relativePath: unit.relativePath,
                            trashPath: destination.path, sizeBytes: unit.sizeBytes,
                            rootIdentity: rootIdentities[unit.rootID]))
                }
                return .moved
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        if case .failed = outcome { stopped = true }
        // A conversation must not lose its related files while its transcript stays (design §20).
        if case .skipped(let reason) = outcome {
            queue = queue.map { ($0.unit, $0.groupID, $0.preset ?? .skipped(reason)) }
        }
        return .result(unitID: unit.id, outcome: outcome)
    }

    public func cancel() {
        stopped = true
    }

    private func check(_ unit: CleanupUnit) -> CleanupSkipReason? {
        guard let root = roots[unit.rootID], let provider = providers[unit.agent] else { return .rootChanged }
        let context = contexts[root.id] ?? provider.prepare(root: root)
        contexts[root.id] = context
        return autoreleasepool {
            CleanupPreflight.check(
                unit, root: root, rootIdentity: rootIdentities[root.id], provider: provider, context: context)
        }
    }
}

public enum TrashService {
    /// The only caller of `trashItem`. Permanent deletion is never used (design §20).
    public static func moveToTrash(_ url: URL) throws -> URL? {
        var destination: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
        return destination as URL?
    }
}

enum CleanupPreflight {
    static func check(
        _ unit: CleanupUnit, root: AuthorizedRoot, rootIdentity: ArtifactFingerprint?, provider: any AgentProvider,
        context: ProviderContext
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
            // A hard link would leave the content reachable elsewhere and make the move misleading.
            guard expected.isRegularFile, expected.linkCount == 1 else { return .ruleChanged }
            guard ArtifactFingerprint.read(path: unit.url.path) == expected else { return .itemChanged }
            return checkRule(components, fingerprint: expected, unit: unit, provider: provider, context: context)
        case .directory(let expected):
            guard let entries = DirectorySnapshot.read(unit.url), entries == expected else { return .itemChanged }
            for (relative, fingerprint) in entries where !relative.isEmpty && !fingerprint.isDirectory {
                let path = components + relative.split(separator: "/").map(String.init)
                if fingerprint.isSymbolicLink, staysInside(link: unit.url.appending(path: relative), depth: path.count - components.count - 1) {
                    continue
                }
                guard fingerprint.isRegularFile else { return .ruleChanged }
                if let reason = checkRule(path, fingerprint: fingerprint, unit: unit, provider: provider, context: context) {
                    return reason
                }
            }
            return nil
        }
    }

    /// A link may move with its directory only if it is relative and cannot point outside that
    /// directory (design §14). `depth` is how many folders below the unit the link sits.
    private static func staysInside(link: URL, depth: Int) -> Bool {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path),
            !target.isEmpty, !target.hasPrefix("/")
        else { return false }
        var level = depth
        for component in target.split(separator: "/") where component != "." {
            level += component == ".." ? -1 : 1
            if level < 0 { return false }
        }
        return true
    }

    /// Gates 1 and 2 (design §48): the file still matches the unit's rule, and shows no sign of use.
    private static func checkRule(
        _ components: [String], fingerprint: ArtifactFingerprint, unit: CleanupUnit, provider: any AgentProvider,
        context: ProviderContext
    ) -> CleanupSkipReason? {
        let classification = provider.classify(components: components, isSymbolicLink: false, context: context)
        guard classification.ruleID == unit.ruleID, classification.category == unit.category,
            classification.safety == unit.safety, classification.quietPeriod != nil
        else { return .ruleChanged }
        return provider.activity(of: classification, fingerprint: fingerprint, context: context) == .active
            ? .inUse : nil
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
        while let child = autoreleasepool(invoking: { enumerator.nextObject() as? URL }) {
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
