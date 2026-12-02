import AppKit
import QuartzCore

/// One floating screenshot thumbnail, styled and positioned like the native macOS preview.
@MainActor
final class FloatingThumbnailController: NSObject, NSWindowDelegate {
    private let url: URL
    private let duration: TimeInterval
    private let onFinished: (FloatingThumbnailController) -> Void
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private var paused = false
    private var closing = false

    init(url: URL, duration: TimeInterval, onFinished: @escaping (FloatingThumbnailController) -> Void) {
        self.url = url
        self.duration = max(1, duration)
        self.onFinished = onFinished
        super.init()
    }

    func show(on display: DisplayInfo, captureRect: CGRect?, stackIndex: Int = 0) {
        guard let image = NSImage(contentsOf: url) else {
            finish()
            return
        }

        let thumbSize = Self.thumbnailSize(for: image)
        let content = ThumbnailContentView(
            image: image,
            size: thumbSize,
            onHover: { [weak self] hovering in self?.setHovering(hovering) },
            onClick: { [weak self] in self?.openAndDismiss() },
            onDragBegan: { [weak self] in self?.pauseDismissal() },
            onDragEnded: { [weak self] in self?.resumeDismissalIfNeeded() },
            fileURL: url
        )

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: thumbSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        panel.ignoresMouseEvents = false
        self.panel = panel

        let target = Self.targetFrame(size: thumbSize, display: display, stackIndex: stackIndex)
        let start: NSRect
        if let captureRect, let startFrame = Self.startFrame(captureRect: captureRect, size: thumbSize) {
            start = startFrame
        } else {
            start = target.offsetBy(dx: 40, dy: -40)
        }

        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.scheduleDismissal() }
        }
    }

    func dismiss(animated: Bool = true) {
        guard !closing else { return }
        closing = true
        dismissWork?.cancel()
        dismissWork = nil
        guard let panel else {
            finish()
            return
        }
        guard animated else {
            panel.orderOut(nil)
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(panel.frame.offsetBy(dx: 24, dy: -24), display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                self?.finish()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        finish()
    }

    // MARK: Interaction

    private func setHovering(_ hovering: Bool) {
        if hovering {
            pauseDismissal()
        } else {
            resumeDismissalIfNeeded()
        }
    }

    private func pauseDismissal() {
        paused = true
        dismissWork?.cancel()
        dismissWork = nil
    }

    private func resumeDismissalIfNeeded() {
        paused = false
        scheduleDismissal()
    }

    private func scheduleDismissal() {
        guard !closing, !paused else { return }
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.dismiss(animated: true) }
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func openAndDismiss() {
        NSWorkspace.shared.open(url)
        dismiss(animated: true)
    }

    private func finish() {
        dismissWork?.cancel()
        dismissWork = nil
        panel?.delegate = nil
        panel = nil
        onFinished(self)
    }

    // MARK: Geometry

    /// Native-ish size: longest side capped around 240pt, matching the system floating preview.
    static func thumbnailSize(for image: NSImage) -> NSSize {
        let maxSide: CGFloat = 240
        let size = image.size
        guard size.width > 0, size.height > 0 else { return NSSize(width: 180, height: 120) }
        let scale = min(maxSide / size.width, maxSide / size.height, 1)
        return NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    static func targetFrame(size: NSSize, display: DisplayInfo, stackIndex: Int = 0) -> NSRect {
        let screen = screen(for: display) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let margin: CGFloat = 14
        let stackGap: CGFloat = 10
        return NSRect(
            x: visible.maxX - size.width - margin,
            y: visible.minY + margin + CGFloat(stackIndex) * (size.height + stackGap),
            width: size.width,
            height: size.height
        )
    }

    /// Starts near the capture area (AppKit coords) so the thumbnail can fly to the corner.
    static func startFrame(captureRect: CGRect, size: NSSize) -> NSRect? {
        let appKit = appKitRect(fromQuartz: captureRect)
        guard !appKit.isNull else { return nil }
        let centered = NSRect(
            x: appKit.midX - size.width / 2,
            y: appKit.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        return centered
    }

    static func screen(for display: DisplayInfo) -> NSScreen? {
        NSScreen.screens.first { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return number?.uint32Value == display.id
        }
    }

    /// Quartz global (top-left origin, y down) → AppKit global (bottom-left origin, y up).
    static func appKitRect(fromQuartz rect: CGRect) -> CGRect {
        let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
        return CGRect(
            x: rect.origin.x,
            y: mainHeight - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }
}

// MARK: - Content view

private final class ThumbnailContentView: NSView, NSDraggingSource {
    private let imageView = NSImageView()
    private let onHover: (Bool) -> Void
    private let onClick: () -> Void
    private let onDragBegan: () -> Void
    private let onDragEnded: () -> Void
    private let fileURL: URL
    private var tracking: NSTrackingArea?
    private var mouseDownPoint: NSPoint?
    private var dragging = false

    init(
        image: NSImage,
        size: NSSize,
        onHover: @escaping (Bool) -> Void,
        onClick: @escaping () -> Void,
        onDragBegan: @escaping () -> Void,
        onDragEnded: @escaping () -> Void,
        fileURL: URL
    ) {
        self.onHover = onHover
        self.onClick = onClick
        self.onDragBegan = onDragBegan
        self.onDragEnded = onDragEnded
        self.fileURL = fileURL
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.12).cgColor

        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let point = event.locationInWindow
        let distance = hypot(point.x - start.x, point.y - start.y)
        guard distance >= 4, !dragging else { return }
        dragging = true
        onDragBegan()
        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        item.setDraggingFrame(bounds, contents: imageView.image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPoint = nil
            dragging = false
        }
        guard !dragging else { return }
        onClick()
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .delete] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation.contains(.delete) {
            NSWorkspace.shared.recycle([fileURL]) { _, _ in }
        }
        onDragEnded()
    }
}
