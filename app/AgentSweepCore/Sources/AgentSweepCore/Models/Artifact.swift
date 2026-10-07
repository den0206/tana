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

    public init(
        agent: AgentID, rootID: UUID, url: URL, relativePath: String, classification: ArtifactClassification,
        activity: AgentActivityStatus, sizeBytes: Int64, modifiedAt: Date?, fingerprint: ArtifactFingerprint?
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
    }

    public var displayName: String { url.lastPathComponent }

    /// Safety shown to the user: runtime activity overrides the rule result, and
    /// session data without verified idle evidence is Unknown (design §16, §21).
    /// Unknown only because idle state is unverified; the rule itself recognizes the item.
    public var isAwaitingActivityCheck: Bool {
        activity == .unverified && classification.safety != .unknown
    }

    public var effectiveSafety: SafetyLevel {
        switch activity {
        case .active: .inUse
        case .unverified: .unknown
        case .notApplicable: classification.safety
        }
    }
}
