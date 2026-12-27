import Foundation

/// When to ask for a rating: after the third size result, once per app version. Apple
/// decides whether its sheet is actually shown.
enum ReviewPrompt {
    static let resultsBeforeAsking = 3

    /// Counts a size result the user is looking at; true when it's time to ask.
    static func countResult(version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                            defaults: UserDefaults = .standard) -> Bool {
        // UI tests and store screenshots must not meet a system sheet.
        if defaults.bool(forKey: "WQUITest") { return false }
        #if DEBUG
        if DemoMode.isActive { return false }
        #endif
        let count = defaults.integer(forKey: "reviewResultCount") + 1
        defaults.set(count, forKey: "reviewResultCount")
        guard count >= resultsBeforeAsking, defaults.string(forKey: "reviewAskedVersion") != version else { return false }
        defaults.set(version, forKey: "reviewAskedVersion")
        return true
    }
}
