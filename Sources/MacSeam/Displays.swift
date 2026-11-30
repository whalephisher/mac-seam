import AppKit
import CoreGraphics

struct DisplayInfo: Identifiable, Equatable {
    /// Stable across reconnects, unlike the CGDirectDisplayID.
    let uuid: String
    let id: CGDirectDisplayID
    let name: String
    /// Quartz global coordinates (origin top-left of the primary display, y down).
    let frame: CGRect
    let isBuiltIn: Bool
}

enum Displays {
    static func current() -> [DisplayInfo] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }

        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                names[number.uint32Value] = screen.localizedName
            }
        }

        return ids.prefix(Int(count)).compactMap { id in
            guard let uuid = uuid(for: id) else { return nil }
            return DisplayInfo(
                uuid: uuid,
                id: id,
                name: names[id] ?? "Display \(id)",
                frame: CGDisplayBounds(id),
                isBuiltIn: CGDisplayIsBuiltin(id) != 0
            )
        }
        .sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    }

    private static func uuid(for id: CGDirectDisplayID) -> String? {
        guard let cf = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, cf) as String?
    }

    /// Identifies a set of connected displays, so each setup gets its own saved arrangement.
    static func configurationKey(_ displays: [DisplayInfo]) -> String {
        displays.map(\.uuid).sorted().joined(separator: "|")
    }
}
