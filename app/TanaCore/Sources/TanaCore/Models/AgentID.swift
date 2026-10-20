public enum AgentID: String, Sendable, Codable, CaseIterable, Identifiable {
    case claudeCode
    case codex
    case cursor

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .cursor: "Cursor"
        }
    }
}
