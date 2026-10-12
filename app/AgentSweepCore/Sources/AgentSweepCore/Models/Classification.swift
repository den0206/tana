import Foundation

public enum ArtifactCategory: String, Sendable, CaseIterable {
    case session
    case sessionRelated
    case history
    case memory
    case configuration
    case credential
    case extensions
    case database
    case agentPackage
    case runtimeState
    case cache
    case temporary
    case log
    case symbolicLink
    case other

    public var displayName: String {
        switch self {
        case .session: "Session"
        case .sessionRelated: "Session-related"
        case .history: "History"
        case .memory: "Memory"
        case .configuration: "Configuration"
        case .credential: "Credential"
        case .extensions: "Plugins / Skills"
        case .database: "Database"
        case .agentPackage: "Agent package"
        case .runtimeState: "Runtime state"
        case .cache: "Cache"
        case .temporary: "Temporary"
        case .log: "Log"
        case .symbolicLink: "Symbolic link"
        case .other: "Other"
        }
    }
}

public enum SafetyLevel: String, Sendable, CaseIterable {
    case safe
    case review
    case protected
    case unknown
    case inUse

    public var displayName: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review Required"
        case .protected: "Protected"
        case .unknown: "Unknown"
        case .inUse: "In Use"
        }
    }
}

public enum AgentActivityStatus: String, Sendable {
    /// Evidence of use: a held or unreadable lock, or a change within the quiet period (design §48).
    case active
    /// No evidence of use, or the item is never cleaned so no check applies. Not proof the agent exited.
    case notApplicable
}

public struct ArtifactClassification: Sendable, Hashable {
    public let category: ArtifactCategory
    public let safety: SafetyLevel
    public let ruleID: String
    /// Session ID, release version, etc. Used for grouping; never content-derived.
    public let groupKey: String?
    public let reason: String

    public init(
        category: ArtifactCategory, safety: SafetyLevel, ruleID: String, groupKey: String? = nil, reason: String
    ) {
        self.category = category
        self.safety = safety
        self.ruleID = ruleID
        self.groupKey = groupKey
        self.reason = reason
    }

    /// A conversation transcript: the first item of a conversation cleanup unit (design §48).
    public var isConversation: Bool {
        category == .session && safety == .review && groupKey.map(PathRules.isUUID) == true
            && ["claude.session.v1", "codex.rollout.v1"].contains(ruleID)
    }

    /// How long an item must stay unchanged before it can move: 24 hours for conversations and for
    /// unverified items the user chooses to move, 7 days for Safe items (design §48 D2).
    /// Nil for items that are never cleaned.
    public var quietPeriod: TimeInterval? {
        switch safety {
        // An old agent release is identified by its version, not its age (design §21, §48 D6).
        case .safe: category == .agentPackage ? 0 : 7 * 86_400
        case .review, .unknown: 86_400
        case .protected, .inUse: nil
        }
    }

    public static func unknown(_ ruleID: String, category: ArtifactCategory = .other) -> Self {
        .init(category: category, safety: .unknown, ruleID: ruleID, reason: "No supported rule describes this item.")
    }
}
