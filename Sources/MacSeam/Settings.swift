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
    /// Replaces the native floating screenshot thumbnail so it appears on the capture display.
    var floatingScreenshotFixEnabled = false
    /// How long the replacement thumbnail stays up when the pointer is not over it.
    /// Measured native idle lifetime is ~5.3–5.9 seconds on macOS 27.2.1.
    var floatingScreenshotDurationSeconds: Double = 5
    /// Used when a display setup has no saved choice yet.
    var lastDockTargetUUID: String?
    var profiles: [String: Profile] = [:]

    enum CodingKeys: String, CodingKey {
        case dockLockEnabled, boundariesEnabled
        case floatingScreenshotFixEnabled, floatingScreenshotDurationSeconds
        case lastDockTargetUUID, profiles
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dockLockEnabled = try c.decodeIfPresent(Bool.self, forKey: .dockLockEnabled) ?? false
        boundariesEnabled = try c.decodeIfPresent(Bool.self, forKey: .boundariesEnabled) ?? false
        floatingScreenshotFixEnabled = try c.decodeIfPresent(Bool.self, forKey: .floatingScreenshotFixEnabled) ?? false
        floatingScreenshotDurationSeconds = try c.decodeIfPresent(Double.self, forKey: .floatingScreenshotDurationSeconds) ?? 5
        lastDockTargetUUID = try c.decodeIfPresent(String.self, forKey: .lastDockTargetUUID)
        profiles = try c.decodeIfPresent([String: Profile].self, forKey: .profiles) ?? [:]
    }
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
