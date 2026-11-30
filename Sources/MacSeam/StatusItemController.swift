import AppKit
import Combine

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let showSettings: () -> Void
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var cancellable: AnyCancellable?

    init(model: AppModel, showSettings: @escaping () -> Void) {
        self.model = model
        self.showSettings = showSettings
        super.init()

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateIcon()

        cancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }
    }

    private func updateIcon() {
        let name: String
        let description: String
        if !model.accessibilityGranted || model.tapFailed {
            name = "exclamationmark.triangle"
            description = "Mac Seam needs permission"
        } else if model.isPaused {
            name = "pause.circle"
            description = "Mac Seam paused"
        } else {
            name = "display.2"
            description = "Mac Seam"
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: description)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = !model.isActive && model.accessibilityGranted && !model.isPaused
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refreshDockHost()
        menu.removeAllItems()

        let status = NSMenuItem(title: statusText(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        if !model.accessibilityGranted || model.tapFailed {
            menu.addItem(item("Grant Accessibility Access…", #selector(grantAccess)))
        }
        menu.addItem(.separator())

        let dockLock = item("Dock Locking", #selector(toggleDockLock))
        dockLock.state = model.settings.dockLockEnabled ? .on : .off
        menu.addItem(dockLock)

        let target = NSMenuItem(title: "Lock Dock To", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for display in model.displays {
            let entry = item(display.name, #selector(chooseDockTarget(_:)))
            entry.representedObject = display.uuid
            entry.state = display.uuid == model.dockTarget?.uuid ? .on : .off
            submenu.addItem(entry)
        }
        target.submenu = submenu
        target.isEnabled = model.displays.count > 1
        menu.addItem(target)

        menu.addItem(.separator())

        let boundaries = item("Virtual Display Boundaries", #selector(toggleBoundaries))
        boundaries.state = model.settings.boundariesEnabled ? .on : .off
        menu.addItem(boundaries)

        menu.addItem(.separator())

        if model.isPaused {
            menu.addItem(item("Resume Mac Seam", #selector(resume)))
        } else {
            let pause = NSMenuItem(title: "Pause Mac Seam", action: nil, keyEquivalent: "")
            let options = NSMenu()
            for (title, seconds) in [("For 15 Minutes", 900.0), ("For 1 Hour", 3600.0), ("Until I Resume", 0.0)] {
                let entry = item(title, #selector(pauseFor(_:)))
                entry.tag = Int(seconds)
                options.addItem(entry)
            }
            pause.submenu = options
            menu.addItem(pause)
        }

        menu.addItem(.separator())
        let settings = item("Settings…", #selector(openSettings), key: ",")
        menu.addItem(settings)

        let login = item("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = model.launchAtLogin ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(item("Quit Mac Seam", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    private func statusText() -> String {
        if !model.accessibilityGranted { return "Needs Accessibility access" }
        if model.tapFailed { return "Accessibility access not accepted" }
        if model.isPaused { return "Paused" }
        if !model.settings.dockLockEnabled && !model.settings.boundariesEnabled { return "Everything is off" }
        if model.displays.count < 2 { return "Waiting for a second display" }
        var parts: [String] = []
        if model.settings.dockLockEnabled { parts.append("Dock locked to \(model.dockTarget?.name ?? "?")") }
        if model.settings.boundariesEnabled {
            if !model.hasCustomLayout {
                parts.append("Boundaries: none set")
            } else {
                parts.append(model.layoutIsValid ? "Boundaries on" : "Boundaries: layout not connected")
            }
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Actions

    @objc private func grantAccess() { model.requestAccessibility() }
    @objc private func toggleDockLock() { model.setDockLock(!model.settings.dockLockEnabled) }
    @objc private func toggleBoundaries() { model.setBoundaries(!model.settings.boundariesEnabled) }
    @objc private func toggleLaunchAtLogin() { model.setLaunchAtLogin(!model.launchAtLogin) }
    @objc private func resume() { model.resume() }
    @objc private func openSettings() { showSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func chooseDockTarget(_ sender: NSMenuItem) {
        guard let uuid = sender.representedObject as? String,
              let display = model.displays.first(where: { $0.uuid == uuid }) else { return }
        model.setDockTarget(display)
    }

    @objc private func pauseFor(_ sender: NSMenuItem) {
        model.pause(for: sender.tag == 0 ? nil : TimeInterval(sender.tag))
    }
}
