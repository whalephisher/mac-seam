import AppKit
import ApplicationServices
import MacSeamCore
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var displays: [DisplayInfo] = Displays.current()
    @Published var settings: Settings = SettingsStore.load() {
        didSet {
            guard oldValue != settings else { return }
            SettingsStore.save(settings)
            apply()
        }
    }
    @Published private(set) var accessibilityGranted = AXIsProcessTrusted()
    /// Accessibility looks granted but macOS refused to create the event tap. Happens when the app was rebuilt
    /// and its old permission entry no longer matches.
    @Published private(set) var tapFailed = false
    @Published private(set) var dockHost: DisplayInfo?
    /// Arrangement editor state. Lives here because this toolchain has no SwiftUI @State.
    @Published var selectedDisplayUUID: String?
    @Published var layoutDraft: LayoutDraft?
    @Published var showBoundaryMappingHelp = false
    @Published var settingsTab: SettingsTab = .general
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    let tap = PointerTap()
    private lazy var dock = DockController(tap: tap)
    private let floatingScreenshotFix = FloatingScreenshotFix()
    private var permissionTimer: Timer?
    private var reconfigureWork: DispatchWorkItem?

    // MARK: Lifecycle

    func start() {
        floatingScreenshotFix.start()
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleReconfigure() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleReconfigure(delay: 3) }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.dock.prefchanged"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPermission() }
        }
        apply()
        summonDockIfNeeded()
    }

    func stop() {
        floatingScreenshotFix.stop()
        tap.setConfig(nil)
        tap.stop()
    }

    private func pollPermission() {
        let granted = AXIsProcessTrusted()
        if granted != accessibilityGranted || (granted && tapFailed) {
            apply()
        }
    }

    private func scheduleReconfigure(delay: TimeInterval = 0.4) {
        reconfigureWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.displays = Displays.current()
                self.apply()
                self.summonDockIfNeeded()
            }
        }
        reconfigureWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Derived state

    var configKey: String { Displays.configurationKey(displays) }

    var isActive: Bool {
        let pointerActive = accessibilityGranted && !tapFailed && (settings.dockLockEnabled || settings.boundariesEnabled)
        return pointerActive || settings.floatingScreenshotFixEnabled
    }

    /// Display the Dock should stay on, for the connected set of displays.
    var dockTarget: DisplayInfo? {
        let stored = settings.profiles[configKey]?.dockTargetUUID
        for uuid in [stored, settings.lastDockTargetUUID] {
            if let uuid, let d = displays.first(where: { $0.uuid == uuid }) { return d }
        }
        return displays.first(where: { $0.id == CGMainDisplayID() }) ?? displays.first
    }

    /// Display used when floating screenshot thumbnails are pinned to a chosen screen.
    var screenshotThumbnailTarget: DisplayInfo? {
        if let uuid = settings.floatingScreenshotThumbnailDisplayUUID,
           let d = displays.first(where: { $0.uuid == uuid }) {
            return d
        }
        return displays.first(where: { $0.id == CGMainDisplayID() }) ?? displays.first
    }

    func insets(for display: DisplayInfo) -> Insets {
        settings.profiles[configKey]?.insets[display.uuid] ?? .zero
    }

    func offset(for display: DisplayInfo) -> CGVector {
        settings.profiles[configKey]?.offsets?[display.uuid]?.vector ?? .zero
    }

    /// The display's area in the virtual arrangement: moved by its offset, then extended by its insets.
    func virtualFrame(for display: DisplayInfo) -> CGRect {
        let o = offset(for: display)
        return insets(for: display).outset(display.frame.offsetBy(dx: o.dx, dy: o.dy))
    }

    var hasCustomLayout: Bool {
        displays.contains { !insets(for: $0).isZero || offset(for: $0) != .zero } || !(settings.profiles[configKey]?.links ?? [:]).isEmpty
    }

    private func linkKey(_ a: DisplayInfo, _ b: DisplayInfo) -> String {
        [a.uuid, b.uuid].sorted().joined(separator: "|")
    }

    /// Where the user put the display in the virtual arrangement, without boundary extensions.
    private func baseFrame(for display: DisplayInfo) -> CGRect {
        let o = offset(for: display)
        return display.frame.offsetBy(dx: o.dx, dy: o.dy)
    }

    /// The user's choice for the link, or the automatic one when they haven't picked.
    func linkMapping(_ a: DisplayInfo, _ b: DisplayInfo) -> LinkMapping {
        settings.profiles[configKey]?.links?[linkKey(a, b)]
            ?? BoundaryEditing.automaticMapping(baseFrame(for: a), baseFrame(for: b))
    }

    func linkIsAutomatic(_ a: DisplayInfo, _ b: DisplayInfo) -> Bool {
        settings.profiles[configKey]?.links?[linkKey(a, b)] == nil
    }

    func setLinkMapping(_ mapping: LinkMapping, _ a: DisplayInfo, _ b: DisplayInfo) {
        var s = settings
        let before = s.profiles[configKey, default: Profile()]
        var links = before.links ?? [:]
        let automatic = BoundaryEditing.automaticMapping(baseFrame(for: a), baseFrame(for: b))
        links[linkKey(a, b)] = mapping == automatic ? nil : mapping
        s.profiles[configKey, default: Profile()].links = links.isEmpty ? nil : links
        if s.profiles[configKey] != before { previousProfile[configKey] = before }
        s.boundariesEnabled = true
        settings = s
    }

    /// Puts one display back where macOS has it, with no extensions and automatic links.
    func resetDisplay(_ display: DisplayInfo) {
        var s = settings
        let before = s.profiles[configKey, default: Profile()]
        s.profiles[configKey, default: Profile()].insets[display.uuid] = nil
        s.profiles[configKey, default: Profile()].offsets?[display.uuid] = nil
        if s.profiles[configKey]?.offsets?.isEmpty == true { s.profiles[configKey]?.offsets = nil }
        let links = (before.links ?? [:]).filter { !$0.key.split(separator: "|").contains(Substring(display.uuid)) }
        s.profiles[configKey, default: Profile()].links = links.isEmpty ? nil : links
        if s.profiles[configKey] != before { previousProfile[configKey] = before }
        settings = s
    }

    var layoutIsValid: Bool {
        BoundaryEditing.isValid(displays.map { virtualFrame(for: $0) })
    }

    // MARK: Commands

    func setDockLock(_ on: Bool) {
        settings.dockLockEnabled = on
        if on { summonDockIfNeeded() }
    }

    func setDockTarget(_ display: DisplayInfo) {
        var s = settings
        s.profiles[configKey, default: Profile()].dockTargetUUID = display.uuid
        s.lastDockTargetUUID = display.uuid
        settings = s
        summonDockIfNeeded()
    }

    func setBoundaries(_ on: Bool) {
        settings.boundariesEnabled = on
    }

    func setFloatingScreenshotFix(_ on: Bool) {
        settings.floatingScreenshotFixEnabled = on
    }

    func setFloatingScreenshotDuration(_ seconds: Double) {
        settings.floatingScreenshotDurationSeconds = min(30, max(1, seconds.rounded()))
    }

    func setFloatingScreenshotThumbnailPlacement(_ placement: FloatingScreenshotThumbnailPlacement) {
        var s = settings
        s.floatingScreenshotThumbnailPlacement = placement
        if placement == .chosenDisplay, s.floatingScreenshotThumbnailDisplayUUID == nil {
            s.floatingScreenshotThumbnailDisplayUUID = screenshotThumbnailTarget?.uuid
        }
        settings = s
    }

    func setFloatingScreenshotThumbnailDisplay(_ display: DisplayInfo) {
        settings.floatingScreenshotThumbnailDisplayUUID = display.uuid
    }

    /// The layout before the last edit, so a slip of the mouse can be undone.
    @Published private var previousProfile: [String: Profile] = [:]
    var canUndoLayout: Bool { previousProfile[configKey] != nil }

    func undoLayout() {
        guard let before = previousProfile[configKey] else { return }
        var s = settings
        s.profiles[configKey, default: Profile()].insets = before.insets
        s.profiles[configKey, default: Profile()].offsets = before.offsets
        s.profiles[configKey, default: Profile()].links = before.links
        settings = s
        previousProfile[configKey] = nil
    }

    func resetLayout() {
        var s = settings
        let before = s.profiles[configKey, default: Profile()]
        s.profiles[configKey, default: Profile()].insets = [:]
        s.profiles[configKey, default: Profile()].offsets = nil
        s.profiles[configKey, default: Profile()].links = nil
        if s.profiles[configKey] != before { previousProfile[configKey] = before }
        settings = s
    }

    func setLayout(insets: [String: Insets], offsets: [String: CGVector]) {
        var s = settings
        let before = s.profiles[configKey, default: Profile()]
        s.profiles[configKey, default: Profile()].insets = insets.filter { !$0.value.isZero }
        let moved = offsets.filter { $0.value != .zero }.mapValues { Offset(dx: $0.dx, dy: $0.dy) }
        s.profiles[configKey, default: Profile()].offsets = moved.isEmpty ? nil : moved
        if s.profiles[configKey] != before { previousProfile[configKey] = before }
        settings = s
    }

    func requestAccessibility() {
        // Drop the floating Settings window so the system prompt isn't covered.
        for window in NSApp.windows where window.level == .floating {
            window.level = .normal
            window.orderBack(nil)
        }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            openAccessibilitySettings()
        }
    }

    func openAccessibilitySettings() {
        // Settings sits at .floating and would cover System Settings. Drop it behind first.
        for window in NSApp.windows where window.level == .floating {
            window.level = .normal
            window.orderBack(nil)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("MacSeam: launch at login change failed: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if on, SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    func moveDockNow() {
        summonDockIfNeeded()
    }

    func refreshDockHost() {
        guard accessibilityGranted else { return }
        dockHost = DockController.hostDisplay(in: displays)
    }

    // MARK: Applying settings to the event tap

    private func apply() {
        accessibilityGranted = AXIsProcessTrusted()
        launchAtLogin = SMAppService.mainApp.status == .enabled

        floatingScreenshotFix.update(
            enabled: settings.floatingScreenshotFixEnabled,
            duration: settings.floatingScreenshotDurationSeconds,
            placement: settings.floatingScreenshotThumbnailPlacement,
            preferredDisplayUUID: settings.floatingScreenshotThumbnailDisplayUUID,
            displays: displays
        )

        guard accessibilityGranted, let config = makeTapConfig() else {
            tap.setConfig(nil)
            tap.stop()
            tapFailed = false
            return
        }
        if !tap.isRunning {
            tapFailed = !tap.start()
        } else {
            tapFailed = false
        }
        tap.setConfig(tapFailed ? nil : config)
    }

    private func makeTapConfig() -> TapConfig? {
        guard displays.count > 1 else { return nil }

        var links: [LinkKey: LinkMapping] = [:]
        for i in displays.indices {
            for j in displays.indices where j > i {
                let mapping = linkMapping(displays[i], displays[j])
                if mapping != .aligned { links[LinkKey(i, j)] = mapping }
            }
        }

        // An invalid arrangement (overlapping or disconnected displays) falls back to the macOS arrangement.
        // Without a custom layout or a proportional link, macOS already crosses edges exactly as Aligned would.
        let ownCrossings = settings.boundariesEnabled && layoutIsValid && (hasCustomLayout || !links.isEmpty)
        let geometries = displays.map { d in
            ownCrossings
                ? DisplayGeometry(id: d.id, frame: d.frame, virtualFrame: virtualFrame(for: d), virtualOffset: offset(for: d))
                : DisplayGeometry(id: d.id, frame: d.frame)
        }

        var dockGuard: DockGuardConfig?
        if settings.dockLockEnabled, let target = dockTarget, let index = displays.firstIndex(of: target) {
            dockGuard = DockGuardConfig(displayIndex: index, edge: DockController.edge())
        }

        let engine = EngineConfig(displays: geometries, ownCrossings: ownCrossings, links: ownCrossings ? links : [:], dock: dockGuard)
        return engine.isIdle ? nil : TapConfig(engine: engine)
    }

    private func summonDockIfNeeded() {
        guard settings.dockLockEnabled, accessibilityGranted, displays.count > 1, let target = dockTarget else {
            refreshDockHost()
            return
        }
        dock.summon(to: target, edge: DockController.edge(), displays: displays) { [weak self] in
            MainActor.assumeIsolated { self?.refreshDockHost() }
        }
    }
}
