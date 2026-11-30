import AppKit
import ApplicationServices
import MacSeamCore

/// Everything Mac Seam needs to know about, or do to, the native Dock. It never touches the Dock process itself.
final class DockController {
    private let tap: PointerTap
    private let hid = HIDPointer()
    private let queue = DispatchQueue(label: "MacSeam.DockMover", qos: .userInitiated)
    private var summoning = false

    init(tap: PointerTap) {
        self.tap = tap
    }

    // MARK: State

    static func edge() -> Edge {
        switch UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") {
        case "left": return .left
        case "right": return .right
        default: return .bottom
        }
    }

    /// "Displays have separate Spaces" (the macOS default). Mac Seam only reads this, it never changes it.
    static var displaysHaveSeparateSpaces: Bool {
        !(UserDefaults(suiteName: "com.apple.spaces")?.bool(forKey: "spans-displays") ?? false)
    }

    /// The display currently showing the Dock, or nil when that cannot be determined (for example when the
    /// Dock is hidden off the edge of the screen by auto-hide).
    static func hostDisplay(in displays: [DisplayInfo]) -> DisplayInfo? {
        guard let rect = dockRect(), rect.width > 0, rect.height > 0 else { return nil }
        let hosts = displays.filter { d in
            let overlap = d.frame.intersection(rect)
            return !overlap.isNull && overlap.width * overlap.height >= rect.width * rect.height * 0.9
        }
        return hosts.count == 1 ? hosts[0] : nil
    }

    private static func dockRect() -> CGRect? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let list = (children as? [AXUIElement])?.first(where: { role(of: $0) == kAXListRole as String }),
              let position = point(list, kAXPositionAttribute), let size = size(list, kAXSizeAttribute)
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        var p = CGPoint.zero
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, AXValueGetValue(value as! AXValue, .cgPoint, &p) else { return nil }
        return p
    }

    private static func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var value: CFTypeRef?
        var s = CGSize.zero
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, AXValueGetValue(value as! AXValue, .cgSize, &s) else { return nil }
        return s
    }

    // MARK: Moving the Dock

    /// Makes the Dock move to `target` by pushing the pointer against the Dock edge of that display, which is the
    /// same gesture that moves it by hand. Waits until the user has stopped using the mouse, restores the pointer
    /// afterwards, and does nothing when the Dock is already there.
    func summon(to target: DisplayInfo, edge: Edge, displays: [DisplayInfo], completion: @escaping @Sendable () -> Void) {
        guard !summoning, hid != nil else { return }
        summoning = true
        queue.async { [self] in
            defer {
                DispatchQueue.main.async {
                    self.summoning = false
                    completion()
                }
            }
            guard waitUntilMouseIsIdle() else { return }
            if let host = DockController.hostDisplay(in: displays), host.id == target.id { return }

            let saved = CGEvent(source: nil)?.location ?? .zero
            tap.setSuspended(true)
            defer {
                CGWarpMouseCursorPosition(saved)
                tap.setSuspended(false)
            }

            let f = target.frame
            let (start, dx, dy): (CGPoint, Int32, Int32)
            switch edge {
            case .left: (start, dx, dy) = (CGPoint(x: f.minX + 20, y: f.midY), -3, 0)
            case .right: (start, dx, dy) = (CGPoint(x: f.maxX - 20, y: f.midY), 3, 0)
            default: (start, dx, dy) = (CGPoint(x: f.midX, y: f.maxY - 20), 0, 3)
            }

            for steps in [60, 120] {
                CGWarpMouseCursorPosition(start)
                usleep(120_000)
                for _ in 0..<steps {
                    hid?.move(dx: dx, dy: dy)
                    usleep(8_000)
                }
                usleep(500_000)
                if let host = DockController.hostDisplay(in: displays), host.id == target.id { return }
            }
        }
    }

    private func waitUntilMouseIsIdle() -> Bool {
        for _ in 0..<30 {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
            if NSEvent.pressedMouseButtons == 0, idle > 0.6 { return true }
            usleep(300_000)
        }
        return false
    }
}
