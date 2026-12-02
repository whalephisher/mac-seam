import CoreGraphics
import Foundation
import MacSeamCore

/// Screenshot file tags written by macOS as extended attributes (binary plists).
enum ScreenshotMetadata {
    private static let isCaptureXAttr = "com.apple.metadata:kMDItemIsScreenCapture"
    private static let globalRectXAttr = "com.apple.metadata:kMDItemScreenCaptureGlobalRect"

    static func isScreenCapture(_ url: URL) -> Bool {
        guard let data = xattrData(url, isCaptureXAttr) else { return false }
        if let flag = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? Bool {
            return flag
        }
        if let number = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? NSNumber {
            return number.boolValue
        }
        return false
    }

    /// Capture rectangle in Quartz global coordinates (origin top-left of the primary display, y down).
    /// Returns nil when the attribute is missing or not yet written.
    static func globalRect(of url: URL) -> CGRect? {
        guard let data = xattrData(url, globalRectXAttr) else { return nil }
        guard let values = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [Any],
              values.count == 4
        else { return nil }
        let numbers = values.compactMap { value -> Double? in
            if let d = value as? Double { return d }
            if let n = value as? NSNumber { return n.doubleValue }
            return nil
        }
        guard numbers.count == 4 else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    /// Picks the display that contained the capture. Falls back to largest intersection, then main/first.
    static func display(for captureRect: CGRect?, in displays: [DisplayInfo]) -> DisplayInfo? {
        guard !displays.isEmpty else { return nil }
        guard let captureRect, !captureRect.isNull, !captureRect.isInfinite else {
            return displays.first(where: { $0.id == CGMainDisplayID() }) ?? displays.first
        }
        let center = CGPoint(x: captureRect.midX, y: captureRect.midY)
        if let hit = displays.first(where: { $0.frame.contains(center) }) { return hit }
        return displays.max { a, b in
            area(a.frame.intersection(captureRect)) < area(b.frame.intersection(captureRect))
        } ?? displays.first(where: { $0.id == CGMainDisplayID() }) ?? displays.first
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        guard !rect.isNull else { return 0 }
        return max(0, rect.width) * max(0, rect.height)
    }

    private static func xattrData(_ url: URL, _ name: String) -> Data? {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return nil }
            let length = getxattr(path, name, nil, 0, 0, 0)
            guard length > 0 else { return nil }
            var data = Data(count: length)
            let read: ssize_t = data.withUnsafeMutableBytes { buffer in
                getxattr(path, name, buffer.baseAddress, length, 0, 0)
            }
            guard read > 0 else { return nil }
            if read < length { data.removeSubrange(Int(read)..<data.count) }
            return data
        }
    }
}
