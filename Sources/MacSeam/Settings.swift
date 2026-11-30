import Foundation
import MacSeamCore

/// What is remembered per set of connected displays.
struct Profile: Codable, Equatable {
    var dockTargetUUID: String?
    /// Virtual boundary extensions keyed by display UUID.
    var insets: [String: Insets] = [:]
    /// How far each display was moved in the virtual arrangement, keyed by display UUID.
    var offsets: [String: Offset]?
    /// Non-default link mappings, keyed by "uuid|uuid" (sorted).
    var links: [String: LinkMapping]?
}

struct Offset: Codable, Equatable {
    var dx: Double
    var dy: Double

    var vector: CGVector { CGVector(dx: dx, dy: dy) }
}

struct Settings: Codable, Equatable {
    var dockLockEnabled = false
    var boundariesEnabled = false
    /// Used when a display setup has no saved choice yet.
    var lastDockTargetUUID: String?
    var profiles: [String: Profile] = [:]
}

enum SettingsStore {
    private static let key = "settings.v1"

    static func load() -> Settings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return settings
    }

    static func save(_ settings: Settings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
