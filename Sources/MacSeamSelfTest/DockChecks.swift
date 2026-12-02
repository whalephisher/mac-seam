import AppKit
import ApplicationServices
import MacSeamCore

// Real-hardware Dock test: needs two or more displays, Accessibility for the terminal, and a hands-off mouse.
// It moves the Dock around and puts it back.

private func dockRect() -> CGRect? {
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
    let app = AXUIElementCreateApplication(dock.processIdentifier)
    var children: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success else { return nil }
    for child in (children as? [AXUIElement]) ?? [] {
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role)
        guard (role as? String) == kAXListRole as String else { continue }
        var pv: CFTypeRef?, sv: CFTypeRef?
        var p = CGPoint.zero, s = CGSize.zero
        AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &pv)
        AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sv)
        if let pv, let sv { AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &s) }
        return CGRect(origin: p, size: s)
    }
    return nil
}

private func host(_ frames: [CGRect]) -> Int? {
    guard let r = dockRect() else { return nil }
    return frames.firstIndex { $0.intersects(r) && $0.intersection(r).width * $0.intersection(r).height > r.width * r.height * 0.9 }
}

func runDockChecks() -> Bool {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &count)
    let frames = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    guard frames.count > 1 else { print("need 2+ displays"); return false }
    let hid = HIDPointer()
    guard let original = host(frames) else { print("cannot find the Dock (auto-hide on?)"); return false }
    print("displays: \(frames)")
    print("Dock is on display \(original): \(frames[original])")

    let saved = CGEvent(source: nil)!.location
    defer { CGWarpMouseCursorPosition(saved) }

    func push(on i: Int) -> CGFloat {
        let f = frames[i]
        // Pick a point on the bottom edge that no other display touches.
        let xs = stride(from: f.minX + 40, to: f.maxX - 40, by: 20).filter { x in
            !frames.contains { $0 != f && abs($0.minY - f.maxY) < 1 && x >= $0.minX && x <= $0.maxX }
        }
        let x = xs.isEmpty ? f.midX : xs[xs.count / 2]
        CGWarpMouseCursorPosition(CGPoint(x: x, y: f.maxY - 30))
        usleep(150_000)
        for _ in 0..<80 { hid.move(dx: 0, dy: 3); usleep(8_000) }
        let y = CGEvent(source: nil)!.location.y
        usleep(900_000)
        return y
    }

    var ok = true
    let tap = PointerTap()
    guard tap.start() else { print("cannot create event tap"); return false }
    let displays = frames.enumerated().map { DisplayGeometry(id: UInt32($0.offset), frame: $0.element) }
    tap.setConfig(TapConfig(engine: EngineConfig(displays: displays, dock: DockGuardConfig(displayIndex: original, edge: .bottom))))

    for i in frames.indices where i != original {
        let y = push(on: i)
        let now = host(frames)
        let held = now == original
        ok = ok && held
        print("  \(held ? "ok  " : "FAIL") guarded push on display \(i): pointer stopped at y=\(y) (edge \(frames[i].maxY)), Dock on \(now.map(String.init) ?? "?")")
    }

    tap.stop()
    if let other = frames.indices.first(where: { $0 != original }) {
        _ = push(on: other)
        let moved = host(frames) == other
        print("  \(moved ? "ok  " : "FAIL") unguarded HID push moves the Dock to display \(other) (this is how Mac Seam summons it)")
        ok = ok && moved
        _ = push(on: original)
        let back = host(frames) == original
        print("  \(back ? "ok  " : "FAIL") pushed it back to display \(original)")
        ok = ok && back
    }
    return ok
}
