/// Fixed-size, display-only session breakdown. Unknown dedicated output remains visible as Other.
public enum SessionPartKind: String, CaseIterable, Sendable {
    case transcript, subagents, toolResults, fileHistory, sessionEnvironment, rollout, generatedImages, other

    public var displayName: String {
        switch self {
        case .transcript: "Conversation"
        case .subagents: "Subagents"
        case .toolResults: "Tool results"
        case .fileHistory: "File history"
        case .sessionEnvironment: "Session env"
        case .rollout: "Rollout"
        case .generatedImages: "Generated images"
        case .other: "Other dedicated files"
        }
    }
}
