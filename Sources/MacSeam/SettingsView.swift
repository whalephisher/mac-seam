import AppKit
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

    private var needsPermissionBanner: Bool {
        !model.accessibilityGranted || model.tapFailed
    }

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
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)
            // Keep the control above page content so Form never steals its clicks.
            .zIndex(1)

            Divider()

            if needsPermissionBanner, model.settingsTab == .general {
                permissionBanner
                Divider()
            }

            Group {
                switch model.settingsTab {
                case .general:
                    generalPage
                case .boundaries:
                    boundariesPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 560, height: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.refreshDockHost() }
    }

    // MARK: Permission

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                model.tapFailed ? "Accessibility permission wasn’t accepted" : "Accessibility access required",
                systemImage: "exclamationmark.triangle.fill"
            )
            .foregroundStyle(.orange)
            .font(.body.weight(.medium))

            Text(model.tapFailed
                ? "Mac Seam is listed as on, but macOS rejected it. Remove it from Privacy & Security → Accessibility, then add this build again."
                : "Needed for Dock locking and display boundaries. Nothing is read from the keyboard or screen.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("Grant Access…") { model.requestAccessibility() }
                Button("Open System Settings") { model.openAccessibilitySettings() }
                    .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.06))
    }

    // MARK: General

    private var generalPage: some View {
        Form {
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
                    LabeledContent("Thumbnail duration") {
                        HStack(spacing: 6) {
                            Text("\(Int(model.settings.floatingScreenshotDurationSeconds.rounded()))s")
                                .monospacedDigit()
                                .frame(minWidth: 28, alignment: .trailing)
                            Stepper(
                                "Thumbnail duration",
                                value: Binding(
                                    get: { Int(model.settings.floatingScreenshotDurationSeconds.rounded()) },
                                    set: { model.setFloatingScreenshotDuration(Double($0)) }
                                ),
                                in: 1...30
                            )
                            .labelsHidden()
                        }
                    }

                    Picker(selection: Binding(
                        get: { model.settings.floatingScreenshotThumbnailPlacement },
                        set: { model.setFloatingScreenshotThumbnailPlacement($0) }
                    )) {
                        ForEach(FloatingScreenshotThumbnailPlacement.allCases) { placement in
                            Text(placement.title).tag(placement)
                        }
                    } label: {
                        Text("Thumbnail appears on")
                    }

                    Picker(selection: Binding(
                        get: { model.screenshotThumbnailTarget?.uuid ?? "" },
                        set: { uuid in
                            if let d = model.displays.first(where: { $0.uuid == uuid }) {
                                model.setFloatingScreenshotThumbnailDisplay(d)
                            }
                        }
                    )) {
                        ForEach(model.displays) { display in
                            Text(display.name).tag(display.uuid)
                        }
                    } label: {
                        Text("Display")
                    }
                    .disabled(
                        model.settings.floatingScreenshotThumbnailPlacement != .chosenDisplay
                            || model.displays.count < 2
                    )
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
                        .fixedSize(horizontal: false, vertical: true)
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
        // Pull content up under the segmented control without overlapping it
        // (Form lives in its own frame below the divider).
        .padding(.top, -6)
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
        let placement: String
        switch model.settings.floatingScreenshotThumbnailPlacement {
        case .captureDisplay:
            placement = "The floating preview shows up on whichever screen you took the screenshot of."
        case .chosenDisplay:
            if model.displays.count < 2 {
                placement = "Pick a display once a second screen is connected; every thumbnail will appear there."
            } else if let name = model.screenshotThumbnailTarget?.name {
                placement = "Every thumbnail appears on \(name), no matter which screen you captured."
            } else {
                placement = "Every thumbnail appears on the display you pick below, no matter which screen you captured."
            }
        }
        return "\(placement) File saves when kept (timeout, swipe right, click, Markup, Close, or Save); Delete and Save to Clipboard discard it. Turns off macOS’s own thumbnail while enabled."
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
                        .fixedSize(horizontal: false, vertical: true)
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
        .padding(.top, -6)
    }

    private var boundariesFooter: String {
        if model.displays.count < 2 {
            return "Changes where the pointer can cross. Resolution and the real arrangement stay the same."
        }
        return "Drag a display to rearrange it. Drag a selected edge to extend the virtual boundary. Click Aligned or Proportional on a seam to change pointer mapping."
    }

    private func leadingFooter(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
