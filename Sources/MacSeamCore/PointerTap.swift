import CoreGraphics
import Darwin
import Foundation
import os

public struct TapConfig: Sendable {
    public var engine: EngineConfig
    /// While all of these modifiers are held, Mac Seam stays out of the way.
    public var bypassFlags: CGEventFlags

    public init(engine: EngineConfig, bypassFlags: CGEventFlags = [.maskControl, .maskAlternate]) {
        self.engine = engine
        self.bypassFlags = bypassFlags
    }
}

/// Session event tap that rewrites pointer positions according to `PointerEngine`.
///
/// Findings this is built around (measured on macOS 26/27, see the self-test):
///  - `CGWarpMouseCursorPosition` adds the warp distance to the delta of the next mouse event. We subtract it.
///  - After a warp, macOS ignores hardware motion for 0.25 s unless the event source's local suppression interval
///    is 0. That setting is per process, so nothing leaks out of Mac Seam.
///  - Event locations can be stale right after a warp, so we track the position ourselves and only trust the
///    event location while the cursor is well inside a display.
///  - We never call CGAssociateMouseAndMouseCursorPosition(false), so the cursor cannot be left frozen.
public final class PointerTap: @unchecked Sendable {
    private let configLock = OSAllocatedUnfairLock<TapConfig?>(initialState: nil)
    private let suspendedLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    private var thread: Thread?
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private let source = CGEventSource(stateID: .combinedSessionState)

    // Tap-thread state.
    private var pos: CGPoint?
    private var pendingWarp: (timestamp: UInt64, displacement: CGVector)?

    public private(set) var isRunning = false

    public init() {
        source?.localEventsSuppressionInterval = 0
    }

    /// nil (or an idle config) makes the tap pass everything through untouched.
    public func setConfig(_ config: TapConfig?) {
        configLock.withLock { $0 = config }
    }

    /// Temporarily stop acting on events, e.g. while Mac Seam itself synthesises pointer motion.
    public func setSuspended(_ suspended: Bool) {
        suspendedLock.withLock { $0 = suspended }
    }

    /// Returns false when the tap could not be created, which means Accessibility access is missing.
    @discardableResult
    public func start() -> Bool {
        if isRunning { return true }
        let semaphore = DispatchSemaphore(value: 0)
        var ok = false
        let t = Thread { [self] in
            let mask: CGEventMask = Self.eventTypes.reduce(0) { $0 | (1 << $1.rawValue) }
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: pointerTapCallback,
                userInfo: refcon
            ) else {
                semaphore.signal()
                return
            }
            tap = port
            let rls = CFMachPortCreateRunLoopSource(nil, port, 0)
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, rls, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ok = true
            semaphore.signal()
            CFRunLoopRun()
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        t.name = "MacSeam.PointerTap"
        t.qualityOfService = .userInteractive
        t.start()
        semaphore.wait()
        if ok {
            thread = t
            isRunning = true
        }
        return ok
    }

    public func stop() {
        guard isRunning else { return }
        if let runLoop { CFRunLoopStop(runLoop) }
        thread = nil
        tap = nil
        runLoop = nil
        pos = nil
        pendingWarp = nil
        isRunning = false
    }

    static let eventTypes: [CGEventType] = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
    ]

    // MARK: Event handling (tap thread)

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            pos = nil
            return Unmanaged.passUnretained(event)
        }

        let passthrough = Unmanaged.passUnretained(event)
        guard let config = configLock.withLock({ $0 }), !config.engine.isIdle, !suspendedLock.withLock({ $0 }) else {
            pos = nil
            pendingWarp = nil
            return passthrough
        }
        if !config.bypassFlags.isEmpty, event.flags.contains(config.bypassFlags) {
            pos = nil
            pendingWarp = nil
            return passthrough
        }

        let location = event.location

        // Buttons only resync the tracked position.
        if type != .mouseMoved, type != .leftMouseDragged, type != .rightMouseDragged, type != .otherMouseDragged {
            if pendingWarp == nil || event.timestamp >= pendingWarp!.timestamp { pos = location }
            return passthrough
        }

        var delta = CGVector(
            dx: event.getDoubleValueField(.mouseEventDeltaX),
            dy: event.getDoubleValueField(.mouseEventDeltaY)
        )

        if let warp = pendingWarp {
            if event.timestamp < warp.timestamp {
                // Queued before our warp: its location is stale. Pin it to where the cursor really is.
                if let pos { event.location = pos }
                return passthrough
            }
            delta.dx -= warp.displacement.dx
            delta.dy -= warp.displacement.dy
            pendingWarp = nil
            event.setDoubleValueField(.mouseEventDeltaX, value: delta.dx)
            event.setDoubleValueField(.mouseEventDeltaY, value: delta.dy)
        }

        let engine = PointerEngine(config: config.engine)

        guard let start = pos, let index = engine.displayIndex(containing: start) ?? engine.nearestDisplayIndex(to: start) else {
            pos = location
            return passthrough
        }

        let proposed = CGPoint(x: start.x + delta.dx, y: start.y + delta.dy)
        let magnitude = (delta.dx * delta.dx + delta.dy * delta.dy).squareRoot()

        // If the native location disagrees with where our own tracking says the user moved to, something else moved
        // the cursor (another app, a tablet, a screenshot tool). Adopt it instead of fighting it.
        let drift = hypot(location.x - proposed.x, location.y - proposed.y)
        // A single event moving the pointer hundreds of points is another app warping it (the warp shows up as delta).
        if drift > magnitude + 3 || magnitude > Self.maxPlausibleDelta {
            pos = location
            return passthrough
        }

        switch engine.resolve(from: index, proposed: proposed) {
        case .native:
            pos = location
        case let .place(_, point):
            if hypot(point.x - location.x, point.y - location.y) < 0.25 {
                pos = point
            } else {
                warp(to: point, from: location, event: event)
            }
        }
        return passthrough
    }

    private static let maxPlausibleDelta: CGFloat = 800

    private func warp(to point: CGPoint, from native: CGPoint, event: CGEvent) {
        event.location = point
        CGWarpMouseCursorPosition(point)
        pendingWarp = (
            timestamp: clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
            displacement: CGVector(dx: point.x - native.x, dy: point.y - native.y)
        )
        pos = point
    }
}

private func pointerTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<PointerTap>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
}
