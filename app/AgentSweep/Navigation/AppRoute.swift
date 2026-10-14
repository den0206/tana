import AgentSweepCore

enum AppRoute: Hashable {
    case recentlyMoved
    case heatMap
    case overview
    case agent(AgentID)
}
