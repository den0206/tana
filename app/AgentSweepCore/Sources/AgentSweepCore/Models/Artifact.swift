import Foundation

public struct AuthorizedRoot: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let agent: AgentID
    public let url: URL

    public init(id: UUID, agent: AgentID, url: URL) {
        self.id = id
        self.agent = agent
        self.url = url
    }
}

public struct Artifact: Identifiable, Sendable, Hashable {
    public var id: String { "\(rootID.uuidString)/\(relativePath)" }

    public let agent: AgentID
    public let rootID: UUID
    public let url: URL
    public let relativePath: String
    public let classification: ArtifactClassification
    public let activity: AgentActivityStatus
    public let sizeBytes: Int64
    public let modifiedAt: Date?
    public let fingerprint: ArtifactFingerprint?
    /// Set only for conversation transcripts.
    public let session: SessionInfo?

    public init(
        agent: AgentID, rootID: UUID, url: URL, relativePath: String, classification: ArtifactClassification,
        activity: AgentActivityStatus, sizeBytes: Int64, modifiedAt: Date?, fingerprint: ArtifactFingerprint?,
        session: SessionInfo? = nil
    ) {
        self.agent = agent
        self.rootID = rootID
        self.url = url
        self.relativePath = relativePath
        self.classification = classification
        self.activity = activity
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.fingerprint = fingerprint
        self.session = session
    }

    public var displayName: String { url.lastPathComponent }

    var isCleanableConversation: Bool {
        effectiveSafety == .review && classification.isConversation
    }

    /// Whether the file can be ticked for cleanup: a Safe item, a quiet conversation's transcript, or
    /// an unverified file the user may move at their own risk.
    var isSelectable: Bool {
        effectiveSafety == .safe || effectiveSafety == .unknown || isCleanableConversation
    }

    /// Safety shown to the user: evidence of use overrides the rule result (design §16, §48).
    public var effectiveSafety: SafetyLevel {
        activity == .active ? .inUse : classification.safety
    }
}
