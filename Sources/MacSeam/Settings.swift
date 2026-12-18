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

/// Where the floating screenshot thumbnail appears.
enum FloatingScreenshotThumbnailPlacement: String, Codable, CaseIterable, Identifiable {
    /// Bottom-right of the display that was captured (native behaviour).
    case captureDisplay
    /// Bottom-right of a display the user picks.
    case chosenDisplay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureDisplay: return "Same screen as the screenshot"
        case .chosenDisplay: return "A specific display"
        }
    }
}

struct Settings: Codable, Equatable {
    var dockLockEnabled = false
    var boundariesEnabled = false
    /// Replaces the native floating screenshot thumbnail (placement controlled separately).
    var floatingScreenshotFixEnabled = false
    /// How long the replacement thumbnail stays up when the pointer is not over it.
    /// Measured native idle lifetime is ~5.3–5.9 seconds on macOS 27.2.1.
    var floatingScreenshotDurationSeconds: Double = 5
    /// Capture display vs a fixed display chosen below.
    var floatingScreenshotThumbnailPlacement: FloatingScreenshotThumbnailPlacement = .captureDisplay
    /// Display UUID used when placement is `.chosenDisplay`.
    var floatingScreenshotThumbnailDisplayUUID: String?
    /// Used when a display setup has no saved choice yet.
    var lastDockTargetUUID: String?
    var profiles: [String: Profile] = [:]

    enum CodingKeys: String, CodingKey {
        case dockLockEnabled, boundariesEnabled
        case floatingScreenshotFixEnabled, floatingScreenshotDurationSeconds
        case floatingScreenshotThumbnailPlacement, floatingScreenshotThumbnailDisplayUUID
        case lastDockTargetUUID, profiles
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dockLockEnabled = try c.decodeIfPresent(Bool.self, forKey: .dockLockEnabled) ?? false
        boundariesEnabled = try c.decodeIfPresent(Bool.self, forKey: .boundariesEnabled) ?? false
        floatingScreenshotFixEnabled = try c.decodeIfPresent(Bool.self, forKey: .floatingScreenshotFixEnabled) ?? false
        floatingScreenshotDurationSeconds = try c.decodeIfPresent(Double.self, forKey: .floatingScreenshotDurationSeconds) ?? 5
        floatingScreenshotThumbnailPlacement = try c.decodeIfPresent(
            FloatingScreenshotThumbnailPlacement.self,
            forKey: .floatingScreenshotThumbnailPlacement
        ) ?? .captureDisplay
        floatingScreenshotThumbnailDisplayUUID = try c.decodeIfPresent(
            String.self,
            forKey: .floatingScreenshotThumbnailDisplayUUID
        )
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
