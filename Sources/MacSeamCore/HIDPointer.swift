import CoreGraphics

/// Injects relative pointer motion the same way a physical mouse does. Used to push against a screen edge, which
/// is what makes macOS move the Dock, and by the self-test.
///
/// Posted at the HID tap with absolute position plus deltas. Replaces the deprecated `IOHIDPostEvent` path.
public final class HIDPointer {
    public init() {}

    @discardableResult
    public func move(dx: Int32, dy: Int32) -> Bool {
        let current = CGEvent(source: nil)?.location ?? .zero
        let target = CGPoint(x: current.x + CGFloat(dx), y: current.y + CGFloat(dy))
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: .mouseMoved,
            mouseCursorPosition: target,
            mouseButton: .left
        ) else { return false }
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        event.post(tap: .cghidEventTap)
        return true
    }
}
