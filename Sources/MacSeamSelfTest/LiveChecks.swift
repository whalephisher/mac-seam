import CoreGraphics
import Foundation
import MacSeamCore

// Runs the real event tap against a fake layout carved out of the primary display, and injects HID motion
// the way a physical mouse would. Needs Accessibility access for the terminal running it, and a hands-off mouse.
//
//   M1 (0,0 700x300)   M2 (700,0 500x300)
//    MB real (100,300 400x300), virtual (0,300 1200x300)
//
// macOS does not know about this layout, so it never clamps at the fake edges. Everything that happens at the
// fake edges is Mac Seam's doing, which makes this a stricter test than real displays.

private func cursor() -> CGPoint { CGEvent(source: nil)!.location }

nonisolated(unsafe) private var failures = 0
nonisolated(unsafe) private var checks = 0

private func expect(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if !ok { failures += 1 }
    print("  \(ok ? "ok  " : "FAIL") \(what) \(ok ? "" : detail())")
}

private func near(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat = 4) -> Bool { abs(a - b) <= tol }

func runLiveChecks() -> Bool {
    guard let hid = HIDPointer() else { print("cannot open HID system"); return false }
    let tap = PointerTap()
    guard tap.start() else { print("cannot create event tap: grant Accessibility access to this terminal"); return false }
    defer { tap.stop() }

    let m1 = DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 700, height: 300))
    let m2 = DisplayGeometry(id: 2, frame: CGRect(x: 700, y: 0, width: 500, height: 300))
    let mb = DisplayGeometry(id: 3, frame: CGRect(x: 100, y: 300, width: 400, height: 300),
                             virtualFrame: CGRect(x: 0, y: 300, width: 1200, height: 300))
    let original = cursor()
    defer { CGWarpMouseCursorPosition(original) }

    func configure(dock: DockGuardConfig?) {
        tap.setConfig(TapConfig(engine: EngineConfig(displays: [m1, m2, mb], ownCrossings: true, dock: dock)))
    }

    func place(_ p: CGPoint) {
        CGWarpMouseCursorPosition(p)
        usleep(150_000)
        // One tiny nudge so the tap picks up the tracked position from a real event.
        hid.move(dx: 0, dy: 0)
        usleep(30_000)
    }

    func push(dx: Int32, dy: Int32, steps: Int) {
        for _ in 0..<steps {
            hid.move(dx: dx, dy: dy)
            usleep(7_000)
        }
        usleep(60_000)
    }

    configure(dock: nil)

    print("down from M1 at x=650 (outside the MacBook's real x range)")
    place(CGPoint(x: 650, y: 250))
    push(dx: 0, dy: 3, steps: 25)
    var c = cursor()
    expect(c.y > 300 && c.y < 600, "landed on MacBook", "at \(c)")
    expect(near(c.x, 500, 6), "slides to the MacBook's nearest real x (500)", "x=\(c.x)")

    print("keep pushing down: stops at the MacBook bottom edge")
    push(dx: 0, dy: 3, steps: 150)
    c = cursor()
    expect(near(c.y, 600, 2) || c.y < 600, "clamped at or above bottom edge", "y=\(c.y)")
    expect(c.y > 590, "stays on the MacBook, not escaping below", "y=\(c.y)")

    print("up from the MacBook returns to M1 at the same x")
    let xBefore = cursor().x
    push(dx: 0, dy: -3, steps: 120)
    c = cursor()
    expect(c.y < 300, "back on M1", "at \(c)")
    expect(near(c.x, xBefore, 8), "x round trips (≈ \(Int(xBefore)))", "x=\(c.x)")

    print("down from M2 at x=1000")
    place(CGPoint(x: 1000, y: 250))
    push(dx: 0, dy: 3, steps: 25)
    c = cursor()
    expect(c.y > 300, "landed on MacBook", "at \(c)")
    expect(near(c.x, 340, 6), "no real overlap: linear across the shared edge, x ≈ 340", "x=\(c.x)")

    print("up from the MacBook goes to M1 where they really overlap (M2 → MacBook is one way)")
    push(dx: 0, dy: -3, steps: 60)
    c = cursor()
    expect(c.y < 300 && c.x < 700, "on M1", "at \(c)")

    print("sideways: M1 → M2 crossing")
    place(CGPoint(x: 600, y: 100))
    push(dx: 4, dy: 0, steps: 60)
    c = cursor()
    expect(c.x > 700, "crossed into M2", "x=\(c.x)")

    print("fence: pushing left on M1 stops at x=0 and does not run away")
    place(CGPoint(x: 80, y: 100))
    push(dx: -5, dy: 0, steps: 100)
    c = cursor()
    expect(near(c.x, 0, 1.5), "clamped at left edge", "x=\(c.x)")
    push(dx: 5, dy: 0, steps: 10)
    c = cursor()
    expect(c.x > 20 && c.x < 70, "leaves the wall immediately and at the right speed (~50)", "x=\(c.x)")

    print("fast flick across the seam does not overshoot or loop")
    place(CGPoint(x: 650, y: 280))
    push(dx: 0, dy: 40, steps: 6)
    c = cursor()
    expect(c.y > 300 && c.y <= 600, "single fast flick lands on the MacBook", "at \(c)")

    print("dock lock on M1 bottom: other displays keep 3pt off their bottom edge")
    configure(dock: DockGuardConfig(displayIndex: 0, edge: .bottom))
    place(CGPoint(x: 300, y: 400))
    push(dx: 0, dy: 3, steps: 120)
    c = cursor()
    expect(near(c.y, 597, 1.5), "MacBook bottom guard at y=597", "y=\(c.y)")
    place(CGPoint(x: 1000, y: 250))
    push(dx: 0, dy: 3, steps: 30)
    c = cursor()
    expect(c.y > 300, "seam crossing M2 → MacBook still works with the guard on", "at \(c)")

    print("\nlive checks: \(checks - failures)/\(checks) passed")
    return failures == 0
}
