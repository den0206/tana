/// Provisional values from docs/FEASIBILITY.md §4. Re-measure on a signed Sandbox build.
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

    public static let maxAuthorizedRoots = 16

    /// Entries a rule-defined directory may contain and still be moved as one unit (design §14).
    public static let maxDirectoryItems = 10_000
}
