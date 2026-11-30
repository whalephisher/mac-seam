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
    @Published private(set) var pausedUntil: Date?
    @Published private(set) var dockHost: DisplayInfo?
    /// Arrangement editor state. Lives here because this toolchain has no SwiftUI @State.
    @Published var selectedDisplayUUID: String?
    @Published var layoutDraft: LayoutDraft?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    let tap = PointerTap()
    private lazy var dock = DockController(tap: tap)
    private var pauseTimer: Timer?
    private var permissionTimer: Timer?
    private var reconfigureWork: DispatchWorkItem?

    // MARK: Lifecycle

    func start() {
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

    var isPaused: Bool { pausedUntil != nil }

    var isActive: Bool {
        accessibilityGranted && !tapFailed && !isPaused && (settings.dockLockEnabled || settings.boundariesEnabled)
    }

    /// Display the Dock should stay on, for the connected set of displays.
    var dockTarget: DisplayInfo? {
        let stored = settings.profiles[configKey]?.dockTargetUUID
        for uuid in [stored, settings.lastDockTargetUUID] {
            if let uuid, let d = displays.first(where: { $0.uuid == uuid }) { return d }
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

    func linkMapping(_ a: DisplayInfo, _ b: DisplayInfo) -> LinkMapping {
        settings.profiles[configKey]?.links?[linkKey(a, b)] ?? .aligned
    }

    func setLinkMapping(_ mapping: LinkMapping, _ a: DisplayInfo, _ b: DisplayInfo) {
        var s = settings
        let before = s.profiles[configKey, default: Profile()]
        var links = before.links ?? [:]
        if mapping == .aligned { links[linkKey(a, b)] = nil } else { links[linkKey(a, b)] = mapping }
        s.profiles[configKey, default: Profile()].links = links.isEmpty ? nil : links
        if s.profiles[configKey] != before { previousProfile[configKey] = before }
        if !links.isEmpty { s.boundariesEnabled = true }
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

    func pause(for interval: TimeInterval?) {
        pausedUntil = interval.map { Date().addingTimeInterval($0) } ?? .distantFuture
        pauseTimer?.invalidate()
        if let interval {
            pauseTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            }
        }
        apply()
    }

    func resume() {
        pauseTimer?.invalidate()
        pausedUntil = nil
        apply()
        summonDockIfNeeded()
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            openAccessibilitySettings()
        }
    }

    func openAccessibilitySettings() {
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

        guard accessibilityGranted, !isPaused, let config = makeTapConfig() else {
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

        // An invalid arrangement (overlapping or disconnected displays) falls back to the macOS arrangement.
        let ownCrossings = settings.boundariesEnabled && hasCustomLayout && layoutIsValid
        let geometries = displays.map { d in
            ownCrossings
                ? DisplayGeometry(id: d.id, frame: d.frame, virtualFrame: virtualFrame(for: d), virtualOffset: offset(for: d))
                : DisplayGeometry(id: d.id, frame: d.frame)
        }

        var dockGuard: DockGuardConfig?
        if settings.dockLockEnabled, let target = dockTarget, let index = displays.firstIndex(of: target) {
            dockGuard = DockGuardConfig(displayIndex: index, edge: DockController.edge())
        }

        var links: [LinkKey: LinkMapping] = [:]
        if ownCrossings {
            for i in displays.indices {
                for j in displays.indices where j > i {
                    let mapping = linkMapping(displays[i], displays[j])
                    if mapping != .aligned { links[LinkKey(i, j)] = mapping }
                }
            }
        }

        let engine = EngineConfig(displays: geometries, ownCrossings: ownCrossings, links: links, dock: dockGuard)
        return engine.isIdle ? nil : TapConfig(engine: engine)
    }

    private func summonDockIfNeeded() {
        guard settings.dockLockEnabled, accessibilityGranted, !isPaused, displays.count > 1, let target = dockTarget else {
            refreshDockHost()
            return
        }
        dock.summon(to: target, edge: DockController.edge(), displays: displays) { [weak self] in
            MainActor.assumeIsolated { self?.refreshDockHost() }
        }
    }
}
