import Foundation

/// Reads and temporarily overrides `com.apple.screencapture` preferences. Values are accessed through
/// CFPreferences so `cfprefsd`'s cache is respected (parsing the plist file directly goes stale).
enum ScreenshotPrefs {
    private static let domain = "com.apple.screencapture" as CFString
    private static let savedKey = "floatingScreenshotFix.savedShowThumbnail"

    /// Folder where macOS writes screenshot files. Falls back to Desktop when unset.
    static func screenshotDirectory() -> URL {
        synchronize()
        // macOS 27 split location into per-kind keys; older systems still use `location`.
        let path =
            stringValue("location-screenshot")
            ?? stringValue("location")
            ?? NSString("~/Desktop").expandingTildeInPath
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Native floating thumbnail preference. `nil` means the key is unset (macOS default: on).
    static func showThumbnail() -> Bool? {
        synchronize()
        guard let value = CFPreferencesCopyAppValue("show-thumbnail" as CFString, domain) else { return nil }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    /// Turns the native thumbnail off so Mac Seam can show its own without duplicates. Remembers the
    /// previous value once so disabling the feature can put it back exactly.
    static func takeOverNativeThumbnail() {
        if UserDefaults.standard.object(forKey: savedKey) == nil {
            // "unset" means the key was absent (macOS default: on). "1"/"0" are explicit values.
            switch showThumbnail() {
            case true?: UserDefaults.standard.set("1", forKey: savedKey)
            case false?: UserDefaults.standard.set("0", forKey: savedKey)
            case nil: UserDefaults.standard.set("unset", forKey: savedKey)
            }
        }
        setShowThumbnail(false)
    }

    /// Restores the user's previous native thumbnail preference, if we overrode it.
    static func restoreNativeThumbnail() {
        guard let saved = UserDefaults.standard.string(forKey: savedKey) else { return }
        switch saved {
        case "1": setShowThumbnail(true)
        case "0": setShowThumbnail(false)
        default: setShowThumbnail(nil)
        }
        UserDefaults.standard.removeObject(forKey: savedKey)
    }

    /// True while a saved override is on disk (feature was enabled at some point and not restored).
    static var hasSavedNativeThumbnail: Bool {
        UserDefaults.standard.object(forKey: savedKey) != nil
    }

    private static func setShowThumbnail(_ value: Bool?) {
        if let value {
            CFPreferencesSetAppValue(
                "show-thumbnail" as CFString,
                value ? kCFBooleanTrue : kCFBooleanFalse,
                domain
            )
        } else {
            CFPreferencesSetAppValue("show-thumbnail" as CFString, nil, domain)
        }
        synchronize()
    }

    private static func stringValue(_ key: String) -> String? {
        CFPreferencesCopyAppValue(key as CFString, domain) as? String
    }

    private static func synchronize() {
        CFPreferencesAppSynchronize(domain)
    }
}
