import Foundation

/// The player's Quality pick, this device's own: 0 for
/// Auto, where Reeltinee picks the best version the device plays without
/// converting, or a picture height from a ticket's `qualities`, which the
/// server converts down to. Kept in UserDefaults, for the next plays too;
/// Save data (LowData) still caps a play under it.
enum QualitySetting {
    private static let key = "maxHeight"

    /// What Auto does, for the menu.
    static let autoHint = "Reeltinee picks the best version this device plays without converting, and converts only what it can't play"

    static var height: Int {
        get { max(UserDefaults.standard.integer(forKey: key), 0) }
        set { UserDefaults.standard.set(newValue > 0 ? newValue : nil, forKey: key) }
    }

    /// The `max_height` a play asks for: the pick, held to Save data's cap
    /// when it is on; nil for Auto without Save data.
    static func maxHeight(pick: Int, lowData: Bool) -> Int? {
        if lowData { return pick > 0 ? min(pick, LowDataCap.height) : LowDataCap.height }
        return pick > 0 ? pick : nil
    }
}
