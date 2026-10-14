import AgentSweepCore
import SwiftUI

/// Per-agent look and wording. Exhaustive switches so a new agent fails to compile until it is styled.
extension AgentID {
    /// Asset name of the agent's icon. Icons by Icons8 (Assets.xcassets).
    var iconName: String {
        switch self {
        case .claudeCode: "AgentClaude"
        case .codex: "AgentCodex"
        }
    }

    var heatMapColor: Color {
        switch self {
        case .claudeCode: Color(hex: 0x8fbc48)
        case .codex: Color(hex: 0xc9dd9e)
        }
    }

    var tagColor: Color {
        switch self {
        case .claudeCode: Color(hex: 0xfbe3c2)
        case .codex: Color(hex: 0xe2f2b8)
        }
    }

    /// Whether transcripts live in one folder per project, so that folder can be shown.
    var keepsTranscriptsPerProject: Bool {
        switch self {
        case .claudeCode: true
        case .codex: false
        }
    }

    /// Introduction to the Safe tab.
    var safeExplanation: String {
        switch self {
        case .claudeCode:
            String(localized: "\(displayName) recreates these or no longer needs them, and they have been unchanged for 7+ days. Nothing is selected for you — tick what you want to move.")
        case .codex:
            String(localized: "Codex recreates these or no longer needs them. Old releases are picked by version; everything else has been unchanged for 7+ days. Nothing is selected for you — tick what you want to move.")
        }
    }

    /// What moving a conversation does to this agent, shown before cleanup.
    var conversationMoveNote: String {
        switch self {
        case .claudeCode:
            String(localized: "Each conversation moves together with the files that belong only to it. A moved conversation can no longer be resumed. It has been unchanged for 24 hours, but quitting the agent cannot be verified.")
        case .codex:
            String(localized: "Each Codex thread moves together with its generated images. A moved thread can no longer be resumed. Codex’s database is not updated: the thread list may keep an entry that no longer opens, and a copy of the text stays in thread_history_1.sqlite.")
        }
    }
}
