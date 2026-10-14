import AgentSweepCore

enum AppRoute: Hashable {
    case recentlyMoved
    case history
    case heatMap
    case overview
    case agent(AgentID)
}
