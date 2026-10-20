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
        case .session: String(localized: "Session", bundle: .module)
        case .sessionRelated: String(localized: "Session-related", bundle: .module)
        case .history: String(localized: "History", bundle: .module)
        case .memory: String(localized: "Memory", bundle: .module)
        case .configuration: String(localized: "Configuration", bundle: .module)
        case .credential: String(localized: "Credential", bundle: .module)
        case .extensions: String(localized: "Plugins / Skills", bundle: .module)
        case .database: String(localized: "Database", bundle: .module)
        case .agentPackage: String(localized: "Agent package", bundle: .module)
        case .runtimeState: String(localized: "Runtime state", bundle: .module)
        case .cache: String(localized: "Cache", bundle: .module)
        case .temporary: String(localized: "Temporary", bundle: .module)
        case .log: String(localized: "Log", bundle: .module)
        case .symbolicLink: String(localized: "Symbolic link", bundle: .module)
        case .other: String(localized: "Other", bundle: .module)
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
        case .safe: String(localized: "Safe", bundle: .module)
        case .review: String(localized: "Review Required", bundle: .module)
        case .protected: String(localized: "Protected", bundle: .module)
        case .unknown: String(localized: "Unknown", bundle: .module)
        case .inUse: String(localized: "In Use", bundle: .module)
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
            && ["claude.session.v1", "codex.rollout.v1", "cursor.transcript.v1"].contains(ruleID)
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
        .init(category: category, safety: .unknown, ruleID: ruleID, reason: String(localized: "No supported rule describes this item.", bundle: .module))
    }
}
