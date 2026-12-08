import Foundation

/// Brand & target-isolation identity for《裂隙对决》inside ShiftReminder vs
/// the standalone iOS App Target《裂隙武录》(`BladeRift`, `com.kriswu.bladerift`).
enum DuelBrandIdentity {
    #if BLADERIFT_STANDALONE
    static let isStandaloneGame = true
    static let displayTitle = "裂隙武录"
    static let englishTitle = "BLADE RIFT"
    static let bundleIdentifier = "com.kriswu.bladerift"
    static let showsDismissButton = false
    #else
    static let isStandaloneGame = false
    static let displayTitle = "是兄弟就来啃我"
    static let englishTitle = "RIFT DUEL"
    static let bundleIdentifier = "com.kriswu.shiftreminder"
    static let showsDismissButton = true
    #endif
}
