import AppKit
import QuartzCore

/// One floating screenshot thumbnail. Stages the file until keep/discard so behaviour matches native macOS.
///
/// Visual constants and menu order are from measured native Screenshot UI on macOS 27.2.1
/// (see `.local/screenshot-native-reference/`).
@MainActor
final class FloatingThumbnailController: NSObject, NSWindowDelegate {
    /// Outer envelope including the opaque white border (measured native landscape card).
    static let maxOuterWidth: CGFloat = 200
    static let maxOuterHeight: CGFloat = 116
    /// Opaque white frame around the preview (measured ~4pt all sides).
    static let borderWidth: CGFloat = 4
    /// Outer corner radius of the card (contour fit ~3–4pt).
    static let cornerRadius: CGFloat = 4
    /// Distance from display edges (measured 12pt on 1080p @1x).
    static let rightPad: CGFloat = 12
    static let bottomPad: CGFloat = 12

    private let pendingURL: URL
    private let originalName: String
    private let saveDirectory: URL
    private let duration: TimeInterval
    private let onCommitPath: (String) -> Void
    private let onFinished: (FloatingThumbnailController) -> Void

    private var panel: NSPanel?
    private var content: ThumbnailContentView?
    private var dismissWork: DispatchWorkItem?
    private var paused = false
    private var pointerInside = false
    private var closing = false
    private var resolved = false

    init(
        pendingURL: URL,
        originalName: String,
        saveDirectory: URL,
        duration: TimeInterval,
        onCommitPath: @escaping (String) -> Void,
        onFinished: @escaping (FloatingThumbnailController) -> Void
    ) {
        self.pendingURL = pendingURL
        self.originalName = originalName
        self.saveDirectory = saveDirectory
        self.duration = max(1, duration)
        self.onCommitPath = onCommitPath
        self.onFinished = onFinished
        super.init()
    }

    func show(on display: DisplayInfo, stackIndex: Int = 0) {
        guard let image = NSImage(contentsOf: pendingURL) else {
            PendingScreenshotStore.discard(pendingURL)
            finish()
            return
        }

        let thumbSize = Self.thumbnailSize(for: image)
        let content = ThumbnailContentView(
            image: image,
            size: thumbSize,
            onHover: { [weak self] hovering in self?.setHovering(hovering) },
            onClick: { [weak self] in self?.openMarkup() },
            onDragBegan: { [weak self] in self?.pauseDismissal() },
            onDragEnded: { [weak self] op in self?.handleDragEnded(op) },
            onSwipeSave: { [weak self] in self?.keepAndDismiss(animateRight: true) },
            onContextMenu: { [weak self] view, event in self?.showContextMenu(from: view, event: event) },
            fileURL: pendingURL
        )
        self.content = content

        let panel = ThumbnailPanel(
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
        panel.animationBehavior = .none
        panel.delegate = self
        panel.ignoresMouseEvents = false
        self.panel = panel

        let target = Self.targetFrame(size: thumbSize, display: display, stackIndex: stackIndex)
        // Native does not fly from the capture rect. It eases into the corner from nearby.
        let start = Self.easeInStartFrame(for: target)

        content.frame = NSRect(origin: .zero, size: start.size)
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 1
            panel.setFrame(target, display: true)
            content.frame = NSRect(origin: .zero, size: target.size)
            scheduleDismissal()
            return
        }

        // ~0.4s ease-out matches the system thumbnail’s quick settle into the corner.
        animatePanel(panel, content: content, to: target, duration: 0.38, fadeIn: true) { [weak self] in
            MainActor.assumeIsolated { self?.scheduleDismissal() }
        }
    }

    /// Commit the pending file to the save folder without animation (used when the feature is turned off).
    func forceKeep() {
        if !resolved { _ = commitToSaveDirectory() }
        dismissPanel(animated: false, slideRight: false, completion: nil)
    }

    // MARK: Keep / discard

    private enum FollowUp {
        case none
        case open
        case reveal
        case openApp(bundleID: String)
    }

    private func keepAndDismiss(animateRight: Bool, animated: Bool = true, then followUp: FollowUp = .none) {
        guard !closing else { return }
        let kept = commitToSaveDirectory()
        dismissPanel(animated: animated, slideRight: animateRight) {
            guard let kept else { return }
            switch followUp {
            case .none: break
            case .open: NSWorkspace.shared.open(kept)
            case .reveal: NSWorkspace.shared.activateFileViewerSelecting([kept])
            case .openApp(let bundleID):
                Self.open(kept, bundleID: bundleID)
            }
        }
    }

    private func discardAndDismiss() {
        guard !closing else { return }
        resolved = true
        PendingScreenshotStore.discard(pendingURL)
        dismissPanel(animated: true, slideRight: false, completion: nil)
    }

    private func commitToSaveDirectory() -> URL? {
        guard !resolved else { return nil }
        resolved = true
        do {
            let dest = try PendingScreenshotStore.commit(
                pendingURL,
                toDirectory: saveDirectory,
                preferredName: originalName
            )
            onCommitPath(dest.path)
            return dest
        } catch {
            NSLog("MacSeam: could not save screenshot: \(error)")
            return nil
        }
    }

    private func commitToDirectory(_ directory: URL) -> URL? {
        guard !resolved else { return nil }
        resolved = true
        do {
            let dest = try PendingScreenshotStore.commit(
                pendingURL,
                toDirectory: directory,
                preferredName: originalName
            )
            onCommitPath(dest.path)
            return dest
        } catch {
            NSLog("MacSeam: could not save screenshot: \(error)")
            return nil
        }
    }

    private func copyToClipboardAndDiscard() {
        guard !resolved else { return }
        if let image = NSImage(contentsOf: pendingURL) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([image])
        }
        resolved = true
        PendingScreenshotStore.discard(pendingURL)
        dismissPanel(animated: true, slideRight: false, completion: nil)
    }

    private func openMarkup() {
        // Native opens Screenshot’s Markup UI. Closest public stand-in: keep + open (Preview/default).
        keepAndDismiss(animateRight: false, then: .open)
    }

    private func handleDragEnded(_ operation: NSDragOperation) {
        if operation.contains(.delete) {
            guard !resolved else { return }
            resolved = true
            // Finder/Dock already took the trash request; remove our pending copy if it remains.
            if FileManager.default.fileExists(atPath: pendingURL.path) {
                PendingScreenshotStore.discard(pendingURL)
            }
            dismissPanel(animated: true, slideRight: false, completion: nil)
            return
        }
        if operation.contains(.move) {
            // Dropped into a folder: the file left pending; do not also write to the save location.
            guard !resolved else { return }
            resolved = true
            dismissPanel(animated: true, slideRight: false, completion: nil)
            return
        }
        if operation != [] {
            // Copy into an app: native dismisses and does not write a save-folder file.
            guard !resolved else { return }
            resolved = true
            if FileManager.default.fileExists(atPath: pendingURL.path) {
                PendingScreenshotStore.discard(pendingURL)
            }
            dismissPanel(animated: true, slideRight: false, completion: nil)
            return
        }
        // Drag cancelled.
        resumeDismissalIfNeeded()
    }

    // MARK: Context menu (measured native order on macOS 27.2.1)

    private func showContextMenu(from view: NSView, event: NSEvent) {
        pauseDismissal()
        let menu = NSMenu()

        menu.addItem(menuItem("Save to Desktop", #selector(menuSaveDesktop)))
        menu.addItem(menuItem("Save to Documents", #selector(menuSaveDocuments)))
        menu.addItem(menuItem("Save to Clipboard", #selector(menuSaveClipboard)))
        menu.addItem(.separator())

        menu.addItem(menuItem("Open in Mail", #selector(menuOpenMail)))
        menu.addItem(menuItem("Open in Preview", #selector(menuOpenPreview)))
        menu.addItem(menuItem("Open in Photos", #selector(menuOpenPhotos)))
        menu.addItem(.separator())

        menu.addItem(menuItem("Show in Finder", #selector(menuShowInFinder)))
        menu.addItem(menuItem("Delete", #selector(menuDelete)))
        menu.addItem(.separator())

        menu.addItem(menuItem("Markup", #selector(menuMarkup)))
        menu.addItem(menuItem("Close", #selector(menuClose)))

        NSMenu.popUpContextMenu(menu, with: event, for: view)
        resumeDismissalIfNeeded()
    }

    private func menuItem(_ title: String, _ sel: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func menuMarkup() { openMarkup() }
    @objc private func menuDelete() { discardAndDismiss() }
    @objc private func menuSaveClipboard() { copyToClipboardAndDiscard() }
    @objc private func menuShowInFinder() { keepAndDismiss(animateRight: false, then: .reveal) }
    @objc private func menuClose() { keepAndDismiss(animateRight: false) }

    @objc private func menuSaveDesktop() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first ?? saveDirectory
        _ = commitToDirectory(desktop)
        dismissPanel(animated: true, slideRight: false, completion: nil)
    }

    @objc private func menuSaveDocuments() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? saveDirectory
        _ = commitToDirectory(docs)
        dismissPanel(animated: true, slideRight: false, completion: nil)
    }

    @objc private func menuOpenPreview() {
        keepAndDismiss(animateRight: false, then: .openApp(bundleID: "com.apple.Preview"))
    }

    @objc private func menuOpenMail() {
        keepAndDismiss(animateRight: false, then: .openApp(bundleID: "com.apple.mail"))
    }

    @objc private func menuOpenPhotos() {
        keepAndDismiss(animateRight: false, then: .openApp(bundleID: "com.apple.Photos"))
    }

    private static func open(_ url: URL, bundleID: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            NSWorkspace.shared.open(url)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config, completionHandler: nil)
    }

    // MARK: Panel lifecycle

    private func dismissPanel(animated: Bool, slideRight: Bool, completion: (() -> Void)?) {
        closing = true
        dismissWork?.cancel()
        dismissWork = nil
        guard let panel else {
            completion?()
            finish()
            return
        }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated, !reduce else {
            panel.orderOut(nil)
            completion?()
            finish()
            return
        }
        let end: NSRect
        if slideRight {
            end = panel.frame.offsetBy(dx: panel.frame.width + 40, dy: 0)
        } else {
            end = panel.frame.insetBy(dx: panel.frame.width * 0.12, dy: panel.frame.height * 0.12)
                .offsetBy(dx: 18, dy: -18)
        }
        let content = panel.contentView
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = slideRight ? 0.22 : 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(end, display: true)
            content?.animator().frame = NSRect(origin: .zero, size: end.size)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                completion?()
                self?.finish()
            }
        })
    }

    func windowWillClose(_ notification: Notification) {
        if !resolved {
            _ = commitToSaveDirectory()
        }
        finish()
    }

    private func setHovering(_ hovering: Bool) {
        pointerInside = hovering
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
        // Native stays paused while the pointer is still on the card (e.g. after menu dismiss).
        if pointerInside {
            paused = true
            dismissWork?.cancel()
            dismissWork = nil
            return
        }
        paused = false
        scheduleDismissal()
    }

    private func scheduleDismissal() {
        guard !closing, !paused else { return }
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.keepAndDismiss(animateRight: false) }
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func finish() {
        dismissWork?.cancel()
        dismissWork = nil
        panel?.delegate = nil
        panel = nil
        content = nil
        onFinished(self)
    }

    private func animatePanel(
        _ panel: NSPanel,
        content: NSView,
        to target: NSRect,
        duration: CFTimeInterval,
        fadeIn: Bool = false,
        completion: @escaping () -> Void
    ) {
        let start = panel.frame
        let startAlpha = panel.alphaValue
        let endAlpha: CGFloat = 1
        let startTime = CACurrentMediaTime()

        func progress(_ t: CGFloat) -> CGFloat {
            let clamped = max(0, min(1, t))
            let inv = 1 - clamped
            return 1 - inv * inv * inv
        }
        func lerp(_ a: CGFloat, _ b: CGFloat, _ p: CGFloat) -> CGFloat { a + (b - a) * p }

        func step() {
            let t = CGFloat((CACurrentMediaTime() - startTime) / duration)
            let p = progress(t)
            let frame = NSRect(
                x: lerp(start.origin.x, target.origin.x, p),
                y: lerp(start.origin.y, target.origin.y, p),
                width: lerp(start.width, target.width, p),
                height: lerp(start.height, target.height, p)
            )
            panel.setFrame(frame, display: true)
            content.frame = NSRect(origin: .zero, size: frame.size)
            if fadeIn { panel.alphaValue = lerp(startAlpha, endAlpha, p) }
            if t < 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { step() }
            } else {
                panel.setFrame(target, display: true)
                content.frame = NSRect(origin: .zero, size: target.size)
                panel.alphaValue = 1
                completion()
            }
        }
        step()
    }

    // MARK: Geometry

    /// Aspect-fit into the measured native outer envelope (200×116), including the white border.
    static func thumbnailSize(for image: NSImage) -> NSSize {
        let maxWidth = maxOuterWidth
        let maxHeight = maxOuterHeight
        let size = image.size
        guard size.width > 0, size.height > 0 else { return NSSize(width: maxWidth, height: maxHeight) }
        let scale = min(maxWidth / size.width, maxHeight / size.height, 1)
        return NSSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )
    }

    /// Resting spot for the system thumbnail: true bottom-right of the display frame.
    /// Native sits in that corner (and can overlap the Dock). `visibleFrame` excludes the Dock,
    /// which pushed us up by the full Dock height and looked wrong whenever the Dock was showing.
    static func targetFrame(size: NSSize, display: DisplayInfo, stackIndex: Int = 0) -> NSRect {
        let screen = screen(for: display) ?? NSScreen.main
        let bounds = screen?.frame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let stackGap: CGFloat = 8
        return NSRect(
            x: bounds.maxX - size.width - rightPad,
            y: bounds.minY + bottomPad + CGFloat(stackIndex) * (size.height + stackGap),
            width: size.width,
            height: size.height
        )
    }

    /// Start just outside the final corner and scale up slightly into place.
    static func easeInStartFrame(for target: NSRect) -> NSRect {
        let scaled = NSSize(width: target.width * 0.92, height: target.height * 0.92)
        return NSRect(
            x: target.maxX - scaled.width + 18,
            y: target.minY - 16,
            width: scaled.width,
            height: scaled.height
        )
    }

    static func screen(for display: DisplayInfo) -> NSScreen? {
        NSScreen.screens.first { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return number?.uint32Value == display.id
        }
    }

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

// MARK: - Panel

/// Borderless panel that may sit over the Dock. Default `constrainFrameRect` can lift windows
/// into `visibleFrame` on some system configurations, which recreates the “too high” bug.
private final class ThumbnailPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

// MARK: - Content view

private final class ThumbnailContentView: NSView, NSDraggingSource {
    private let imageView = NSImageView()
    private let onHover: (Bool) -> Void
    private let onClick: () -> Void
    private let onDragBegan: () -> Void
    private let onDragEnded: (NSDragOperation) -> Void
    private let onSwipeSave: () -> Void
    private let onContextMenu: (NSView, NSEvent) -> Void
    private let fileURL: URL
    private var tracking: NSTrackingArea?
    private var mouseDownPoint: NSPoint?
    private var dragging = false
    private var swiping = false

    init(
        image: NSImage,
        size: NSSize,
        onHover: @escaping (Bool) -> Void,
        onClick: @escaping () -> Void,
        onDragBegan: @escaping () -> Void,
        onDragEnded: @escaping (NSDragOperation) -> Void,
        onSwipeSave: @escaping () -> Void,
        onContextMenu: @escaping (NSView, NSEvent) -> Void,
        fileURL: URL
    ) {
        self.onHover = onHover
        self.onClick = onClick
        self.onDragBegan = onDragBegan
        self.onDragEnded = onDragEnded
        self.onSwipeSave = onSwipeSave
        self.onContextMenu = onContextMenu
        self.fileURL = fileURL
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let border = FloatingThumbnailController.borderWidth
        let radius = FloatingThumbnailController.cornerRadius
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        layer?.borderWidth = border
        layer?.borderColor = NSColor.white.cgColor
        layer?.backgroundColor = NSColor.black.cgColor

        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.frame = bounds.insetBy(dx: border, dy: border)
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let border = FloatingThumbnailController.borderWidth
        imageView.frame = bounds.insetBy(dx: border, dy: border)
    }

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
    override func mouseExited(with event: NSEvent) {
        if !swiping { onHover(false) }
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenu(self, event)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        dragging = false
        swiping = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        let dx = point.x - start.x
        let dy = point.y - start.y

        // Native: swipe right to save and dismiss. Prefer that over drag when mostly horizontal.
        if !dragging, !swiping, dx > 12, abs(dx) > abs(dy) * 1.4 {
            swiping = true
            onHover(true)
        }
        if swiping {
            let offset = max(0, dx)
            frameOriginHint(offset)
            layer?.opacity = Float(max(0.25, 1 - offset / 160))
            if dx > 90 {
                mouseDownPoint = nil
                onSwipeSave()
            }
            return
        }

        let distance = hypot(dx, dy)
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
            layer?.opacity = 1
            dragging = false
            swiping = false
        }
        if swiping {
            // Released before the save threshold: snap back.
            layer?.opacity = 1
            layer?.transform = CATransform3DIdentity
            onHover(false)
            return
        }
        guard !dragging else { return }
        onClick()
    }

    private func frameOriginHint(_ dx: CGFloat) {
        // Soft rubber-band feedback while swiping; window motion is applied on commit.
        layer?.transform = CATransform3DMakeTranslation(dx * 0.35, 0, 0)
        if dx == 0 { layer?.transform = CATransform3DIdentity }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .delete] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnded(operation)
    }
}
