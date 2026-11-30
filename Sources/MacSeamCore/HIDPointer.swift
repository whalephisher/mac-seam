import CoreGraphics
import Foundation
import IOKit
import IOKit.hidsystem

/// Injects relative pointer motion the same way a physical mouse does. Used to push against a screen edge, which
/// is what makes macOS move the Dock, and by the self-test.
///
/// IOHIDPostEvent is deprecated but public and needs no extra permission beyond what the event tap already needs.
public final class HIDPointer {
    private var connection: io_connect_t = 0

    public init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connection) == KERN_SUCCESS else {
            return nil
        }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    @discardableResult
    public func move(dx: Int32, dy: Int32) -> Bool {
        var data = NXEventData()
        data.mouseMove.dx = dx
        data.mouseMove.dy = dy
        let result = IOHIDPostEvent(
            connection,
            UInt32(NX_MOUSEMOVED),
            IOGPoint(x: 0, y: 0),
            &data,
            UInt32(kNXEventDataVersion),
            0,
            UInt32(kIOHIDSetRelativeCursorPosition)
        )
        return result == KERN_SUCCESS
    }
}
