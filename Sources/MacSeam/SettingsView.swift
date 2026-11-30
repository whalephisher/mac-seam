import MacSeamCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            if !model.accessibilityGranted || model.tapFailed {
                permissionSection
            }
            if model.isPaused {
                Section {
                    HStack {
                        Label("Mac Seam is paused", systemImage: "pause.circle.fill")
                        Spacer()
                        Button("Resume") { model.resume() }
                    }
                }
            }
            dockSection
            boundariesSection
            generalSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 560, minHeight: 640)
        .onAppear { model.refreshDockHost() }
    }

    // MARK: Permission

    private var permissionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    model.tapFailed ? "macOS did not accept the Accessibility permission" : "Accessibility access is required",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
                Text(model.tapFailed
                    ? "Mac Seam is switched on in the list, but macOS rejected it. This usually happens after the app was rebuilt or moved. Remove Mac Seam from the Accessibility list with the minus button, then add it again."
                    : "Mac Seam watches pointer movement to lock the Dock and to link display edges. It does not read the keyboard or the screen, and nothing leaves this Mac.\n\nIf Mac Seam already looks switched on in the list, the entry belongs to an older build. Remove it with the minus button, then add Mac Seam again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Grant Access…") { model.requestAccessibility() }
                    Button("Open System Settings") { model.openAccessibilitySettings() }
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Dock

    private var dockSection: some View {
        Section("Dock Locking") {
            Toggle("Keep the Dock on one display", isOn: Binding(
                get: { model.settings.dockLockEnabled },
                set: { model.setDockLock($0) }
            ))
            Picker("Lock Dock to", selection: Binding(
                get: { model.dockTarget?.uuid ?? "" },
                set: { uuid in
                    if let d = model.displays.first(where: { $0.uuid == uuid }) { model.setDockTarget(d) }
                }
            )) {
                ForEach(model.displays) { display in
                    Text(display.name).tag(display.uuid)
                }
            }
            .disabled(model.displays.count < 2)

            if model.settings.dockLockEnabled {
                HStack {
                    Text(dockStatus)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let host = model.dockHost, host.uuid != model.dockTarget?.uuid {
                        Button("Move Dock Now") { model.moveDockNow() }
                    }
                }
            }
            if !DockController.displaysHaveSeparateSpaces {
                Text("\"Displays have separate Spaces\" is off in System Settings. macOS already keeps the Dock on the primary display in that mode, so locking isn't needed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if model.displays.count < 2 {
                Text("Connect a second display to use Dock locking.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var dockStatus: String {
        guard let host = model.dockHost else { return "Where the Dock is can't be detected right now (auto-hide hides it)." }
        return host.uuid == model.dockTarget?.uuid ? "The Dock is on \(host.name)." : "The Dock is on \(host.name), not the chosen display."
    }

    // MARK: Boundaries

    private var boundariesSection: some View {
        Section("Virtual Display Boundaries") {
            Toggle("Link display edges that don't line up", isOn: Binding(
                get: { model.settings.boundariesEnabled },
                set: { model.setBoundaries($0) }
            ))
            Text("Each link between two displays is either Aligned (keeps your position, slides to the nearest point where a boundary was stretched) or Proportional (the whole edge maps onto the whole edge, centre to centre). A laptop next to a bigger monitor is Proportional automatically, displays with equal edges are Aligned. Click the label in the editor to change it.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if model.displays.count < 2 {
                Text("Connect a second display to edit boundaries.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ArrangementEditor(model: model)
                    .padding(.top, 4)
            }
        }
    }

    // MARK: General

    private var generalSection: some View {
        Section("General") {
            Toggle("Launch at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            HStack {
                Text("Pause Mac Seam")
                Spacer()
                Menu("Pause") {
                    Button("For 15 Minutes") { model.pause(for: 900) }
                    Button("For 1 Hour") { model.pause(for: 3600) }
                    Button("Until I Resume") { model.pause(for: nil) }
                }
                .fixedSize()
                .disabled(model.isPaused)
            }
            Text("Hold ⌃⌥ (Control and Option) to bypass Mac Seam for as long as you hold the keys.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
