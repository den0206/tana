import Foundation

/// Per-root facts a provider reads once before enumeration.
public struct ProviderContext: Sendable {
    public let root: AuthorizedRoot
    public let values: [String: String]
    /// IDs of every conversation transcript in the root, or nil when they could not all be listed.
    /// Related files are orphans only when this is known and lacks their ID.
    public let conversationIDs: Set<String>?

    public init(root: AuthorizedRoot, values: [String: String] = [:], conversationIDs: Set<String>? = nil) {
        self.root = root
        self.values = values
        self.conversationIDs = conversationIDs
    }
}

public protocol AgentProvider: Sendable {
    var id: AgentID { get }

    /// Standard storage candidates. Access is not granted yet, so existence is not checked.
    func defaultRootCandidates(homeDirectory: URL) -> [URL]

    /// Whether a granted root looks like this agent's storage. Must be called inside scoped access.
    func detect(rootURL: URL) -> Bool

    func prepare(root: AuthorizedRoot) -> ProviderContext

    /// Classifies by path only. `components` are relative to the root.
    func classify(components: [String], isSymbolicLink: Bool, context: ProviderContext) -> ArtifactClassification

    /// Lock evidence only. `.active` when a lock is held or cannot be queried.
    func activityStatus(for classification: ArtifactClassification, context: ProviderContext) -> AgentActivityStatus

    /// Root-relative directory that a rule defines as one cleanup unit (design §14), or nil to move
    /// the file alone. `components` is the path of a file the rule matched.
    func cleanupDirectory(for classification: ArtifactClassification, components: [String]) -> [String]?

    /// Root-relative directories dedicated to one conversation, given its transcript. They move
    /// together with the transcript as one unit (design §48 D3).
    func relatedDirectories(for classification: ArtifactClassification, components: [String]) -> [[String]]

    /// Display-only breakdown of dedicated session files; never a cleanup rule.
    func sessionPart(components: [String]) -> SessionPartKind

    /// Project and first message of a conversation, from a bounded read of the start of its transcript.
    func sessionInfo(components: [String], url: URL) -> SessionInfo?

    /// What one transcript record says, for the transcript view. Unknown records return nothing;
    /// they are never guessed at (design §12).
    func transcriptEntries(from record: [String: Any]) -> [TranscriptEntry]
}

extension AgentProvider {
    public func activityStatus(for classification: ArtifactClassification, context: ProviderContext)
        -> AgentActivityStatus
    { .notApplicable }

    public func cleanupDirectory(for classification: ArtifactClassification, components: [String]) -> [String]? {
        nil
    }

    public func relatedDirectories(for classification: ArtifactClassification, components: [String]) -> [[String]] {
        []
    }

    public func sessionPart(components: [String]) -> SessionPartKind { .other }

    public func sessionInfo(components: [String], url: URL) -> SessionInfo? { nil }

    public func transcriptEntries(from record: [String: Any]) -> [TranscriptEntry] { [] }

    /// The quiescence gate (design §48): unchanged for the rule's quiet period, and no lock evidence.
    public func activity(
        of classification: ArtifactClassification, fingerprint: ArtifactFingerprint, context: ProviderContext,
        now: Date = Date()
    ) -> AgentActivityStatus {
        guard let quiet = classification.quietPeriod else { return .notApplicable }
        if TimeInterval(fingerprint.modifiedAt.seconds) > now.timeIntervalSince1970 - quiet { return .active }
        return activityStatus(for: classification, context: context)
    }
}

public enum AgentProviders {
    public static let all: [AgentID: any AgentProvider] = [
        .claudeCode: ClaudeCodeProvider(),
        .codex: CodexProvider(),
        .cursor: CursorProvider(),
    ]
}

enum PathRules {
    static func isUUID(_ value: some StringProtocol) -> Bool {
        value.count == 36 && UUID(uuidString: String(value)) != nil
    }

    /// A file in a directory dedicated to one conversation. It is an orphan, and Safe, only when
    /// every transcript was listed and none has this ID.
    static func related(
        _ id: String, agent: String, ruleID: String, reason: String, context: ProviderContext
    ) -> ArtifactClassification {
        if context.conversationIDs?.contains(id) == false {
            return .init(
                category: .sessionRelated, safety: .safe, ruleID: "\(agent).orphan-related.v1", groupKey: id,
                reason: String(localized: "Left over from a conversation whose transcript no longer exists.", bundle: .module))
        }
        return .init(category: .sessionRelated, safety: .review, ruleID: ruleID, groupKey: id, reason: reason)
    }

    static let symlink = ArtifactClassification(
        category: .symbolicLink, safety: .protected, ruleID: "common.symlink.v2",
        reason: String(localized: "Symbolic links are never followed, and never cleaned on their own.", bundle: .module))
}
