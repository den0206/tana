/// Measured on a Sandbox build with `Tana --scan-probe` (docs/FEASIBILITY.md §4, 2026-10-18).
public struct ResourceLimits: Sendable {
    public var maxScannedItems: Int
    public var maxBatchSize: Int
    /// Listed items retained per agent and safety level. Totals still count every item.
    public var maxResultItemsPerGroup: Int

    public init(maxScannedItems: Int, maxBatchSize: Int, maxResultItemsPerGroup: Int) {
        self.maxScannedItems = maxScannedItems
        self.maxBatchSize = maxBatchSize
        self.maxResultItemsPerGroup = maxResultItemsPerGroup
    }

    public static let standard = ResourceLimits(
        maxScannedItems: 500_000, maxBatchSize: 1_000, maxResultItemsPerGroup: 500)

    /// Calendar years retained for the modification-day heat map.
    public static let heatMapYears = 10

    public static let maxAuthorizedRoots = 16
    /// Conversations summarized for the Sessions view, per agent. Each holds one transcript artifact.
    public static let maxSessions = 10_000

    /// Entries a rule-defined directory may contain and still be moved as one unit (design §14).
    public static let maxDirectoryItems = 10_000
    public static let maxPlanItems = 500
    public static let maxPlanEntries = 10_000
    /// Conservative accounting for paths, fingerprints, and collection overhead; not a measured RSS cap.
    public static let maxPlanBytes = 4 * 1024 * 1024
}
