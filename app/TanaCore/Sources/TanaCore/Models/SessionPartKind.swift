import Foundation

/// Fixed-size, display-only session breakdown. Unknown dedicated output remains visible as Other.
public enum SessionPartKind: String, CaseIterable, Sendable {
    case transcript, subagents, toolResults, fileHistory, sessionEnvironment, rollout, generatedImages, other

    public var displayName: String {
        switch self {
        case .transcript: String(localized: "Conversation", bundle: .module)
        case .subagents: String(localized: "Subagents", bundle: .module)
        case .toolResults: String(localized: "Tool results", bundle: .module)
        case .fileHistory: String(localized: "File history", bundle: .module)
        case .sessionEnvironment: String(localized: "Session env", bundle: .module)
        case .rollout: String(localized: "Rollout", bundle: .module)
        case .generatedImages: String(localized: "Generated images", bundle: .module)
        case .other: String(localized: "Other dedicated files", bundle: .module)
        }
    }
}
