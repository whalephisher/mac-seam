import MacSeamCore
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case boundaries

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .boundaries: return "Boundaries"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: Binding(
                get: { model.settingsTab },
                set: { model.settingsTab = $0 }
            )) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Divider()

            Group {
                switch model.settingsTab {
                case .general: generalPage
                case .boundaries: boundariesPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 560, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.refreshDockHost() }
    }

    // MARK: General (login + dock)

    private var generalPage: some View {
        Form {
            if !model.accessibilityGranted || model.tapFailed {
                permissionSection
            }

            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
            } footer: {
                leadingFooter("Hold ⌃⌥ to temporarily bypass Mac Seam.")
            }

            Section {
                Toggle("Floating Screenshot Fix", isOn: Binding(
                    get: { model.settings.floatingScreenshotFixEnabled },
                    set: { model.setFloatingScreenshotFix($0) }
                ))

                if model.settings.floatingScreenshotFixEnabled {
                    Stepper(value: Binding(
                        get: { Int(model.settings.floatingScreenshotDurationSeconds.rounded()) },
                        set: { model.setFloatingScreenshotDuration(Double($0)) }
                    ), in: 1...30) {
                        Text("Thumbnail duration: \(Int(model.settings.floatingScreenshotDurationSeconds.rounded()))s")
                    }
                }
            } header: {
                Text("Screenshots")
            } footer: {
                leadingFooter(screenshotFooter)
            }

            Section {
                Toggle("Keep the Dock on one display", isOn: Binding(
                    get: { model.settings.dockLockEnabled },
                    set: { model.setDockLock($0) }
                ))

                if model.settings.dockLockEnabled {
                    Picker(selection: Binding(
                        get: { model.dockTarget?.uuid ?? "" },
                        set: { uuid in
                            if let d = model.displays.first(where: { $0.uuid == uuid }) { model.setDockTarget(d) }
                        }
                    )) {
                        ForEach(model.displays) { display in
                            Text(display.name).tag(display.uuid)
                        }
                    } label: {
                        Text("Display")
                    }
                    .disabled(model.displays.count < 2)

                    Text(dockStatus)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let host = model.dockHost, host.uuid != model.dockTarget?.uuid {
                        Button("Move Dock Now") { model.moveDockNow() }
                    }
                }
            } header: {
                Text("Dock")
            } footer: {
                leadingFooter(dockFooter)
            }
        }
        .formStyle(.grouped)
        // Grouped Form’s default top inset leaves a large empty band under the tab bar.
        .padding(.top, -10)
    }

    private var permissionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    model.tapFailed ? "Accessibility permission wasn’t accepted" : "Accessibility access required",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
                Text(model.tapFailed
                    ? "Mac Seam is listed as on, but macOS rejected it. Remove it from Privacy & Security → Accessibility, then add this build again."
                    : "Needed so Mac Seam can adjust pointer movement across displays. Nothing is read from the keyboard or screen, and nothing leaves this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Button("Grant Access…") { model.requestAccessibility() }
                    Button("Open System Settings") { model.openAccessibilitySettings() }
                        .buttonStyle(.link)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var dockStatus: String {
        guard let host = model.dockHost else { return "Dock location can’t be detected while auto-hide is on." }
        return host.uuid == model.dockTarget?.uuid
            ? "Dock is on \(host.name)."
            : "Dock is on \(host.name), not the chosen display."
    }

    private var dockFooter: String {
        if model.displays.count < 2 {
            return "Connect a second display to use Dock locking."
        }
        if !DockController.displaysHaveSeparateSpaces {
            return "“Displays have separate Spaces” is off, so macOS already keeps the Dock on the primary display."
        }
        return "macOS moves the Dock when the pointer hits another display’s Dock edge. Mac Seam keeps it on the display you choose."
    }

    private var screenshotFooter: String {
        "Matches the native floating thumbnail on the display where you captured. The file is only saved when the thumbnail is kept (timeout, swipe right, click, or Save). Delete or Save to Clipboard discards the file. While this is on, macOS’s own thumbnail is turned off so you don’t get two."
    }

    // MARK: Boundaries

    private var boundariesPage: some View {
        Form {
            Section {
                Toggle("Link edges that don’t line up", isOn: Binding(
                    get: { model.settings.boundariesEnabled },
                    set: { model.setBoundaries($0) }
                ))

                if model.displays.count < 2 {
                    Text("Connect a second display to edit boundaries.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ArrangementEditor(model: model)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
            } footer: {
                leadingFooter(boundariesFooter)
            }
        }
        .formStyle(.grouped)
        .padding(.top, -10)
    }

    private var boundariesFooter: String {
        if model.displays.count < 2 {
            return "Changes where the pointer can cross. Resolution and the real arrangement stay the same."
        }
        return "Drag a display to rearrange it. Drag a selected edge to extend the virtual boundary. Click Aligned or Proportional on a seam to change pointer mapping."
    }

    private func leadingFooter(_ text: String) -> some View {
        Text(text)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
