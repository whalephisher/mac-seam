import AppKit
import Foundation

/// Owns the replacement floating screenshot thumbnail: watches the save folder, stages each capture until
/// the thumbnail is kept or discarded (native behaviour), and suppresses macOS's own thumbnail.
@MainActor
final class FloatingScreenshotFix {
    private let watcher = ScreenshotWatcher()
    private var thumbnails: [FloatingThumbnailController] = []
    private var enabled = false
    /// Native idle lifetime measures ~5.3–5.9s; settings default is 5.
    private var duration: TimeInterval = 5
    private var placement: FloatingScreenshotThumbnailPlacement = .captureDisplay
    private var preferredDisplayUUID: String?
    private var displays: [DisplayInfo] = []
    private var signalSources: [DispatchSourceSignal] = []
    /// Paths we just committed, so the folder watcher does not open a second thumbnail for them.
    private var ignorePaths: Set<String> = []

    func start() {
        installSignalRestore()
    }

    func stop() {
        setEnabled(false, duration: duration)
        if ScreenshotPrefs.hasSavedNativeThumbnail {
            ScreenshotPrefs.restoreNativeThumbnail()
        }
    }

    func update(
        enabled: Bool,
        duration: TimeInterval,
        placement: FloatingScreenshotThumbnailPlacement,
        preferredDisplayUUID: String?,
        displays: [DisplayInfo]
    ) {
        self.duration = duration
        self.placement = placement
        self.preferredDisplayUUID = preferredDisplayUUID
        self.displays = displays
        setEnabled(enabled, duration: duration)
    }

    private func setEnabled(_ on: Bool, duration: TimeInterval) {
        self.duration = duration
        if on {
            ScreenshotPrefs.takeOverNativeThumbnail()
            let directory = ScreenshotPrefs.screenshotDirectory()
            PendingScreenshotStore.recoverAll(toDirectory: directory)
            if !enabled {
                enabled = true
                watcher.start(directory: directory) { [weak self] url in
                    MainActor.assumeIsolated { self?.handleScreenshot(url) }
                }
            } else {
                watcher.updateDirectory(directory)
            }
        } else {
            if enabled {
                enabled = false
                watcher.stop()
                // Keep any still-open captures rather than deleting them on disable.
                let directory = ScreenshotPrefs.screenshotDirectory()
                for thumb in thumbnails {
                    thumb.forceKeep()
                }
                thumbnails.removeAll()
                PendingScreenshotStore.recoverAll(toDirectory: directory)
            }
            if ScreenshotPrefs.hasSavedNativeThumbnail {
                ScreenshotPrefs.restoreNativeThumbnail()
            }
        }
    }

    private func handleScreenshot(_ url: URL) {
        guard enabled else { return }
        if ignorePaths.contains(url.path) {
            ignorePaths.remove(url.path)
            return
        }
        ScreenshotPrefs.takeOverNativeThumbnail()
        present(url, attemptsLeft: 8)
    }

    private func present(_ url: URL, attemptsLeft: Int) {
        guard enabled else { return }
        let captureRect = ScreenshotMetadata.globalRect(of: url)
        if captureRect == nil, attemptsLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.present(url, attemptsLeft: attemptsLeft - 1)
            }
            return
        }

        let saveDirectory = ScreenshotPrefs.screenshotDirectory()
        let originalName = url.lastPathComponent
        let pending: URL
        do {
            pending = try PendingScreenshotStore.stage(url)
        } catch {
            NSLog("MacSeam: could not stage screenshot: \(error)")
            return
        }

        let captureDisplay = ScreenshotMetadata.display(for: captureRect, in: displays)
            ?? displays.first(where: { $0.id == CGMainDisplayID() })
            ?? displays.first
        let display = thumbnailDisplay(captureDisplay: captureDisplay)
        guard let display else {
            _ = try? PendingScreenshotStore.commit(pending, toDirectory: saveDirectory, preferredName: originalName)
            return
        }

        // Native shows a single floating card; a new capture replaces the previous one.
        for thumb in thumbnails {
            thumb.forceKeep()
        }
        thumbnails.removeAll()

        let controller = FloatingThumbnailController(
            pendingURL: pending,
            originalName: originalName,
            saveDirectory: saveDirectory,
            duration: duration,
            onCommitPath: { [weak self] path in self?.ignorePaths.insert(path) },
            onFinished: { [weak self] finished in
                self?.thumbnails.removeAll { $0 === finished }
            }
        )
        thumbnails.append(controller)
        controller.show(on: display, stackIndex: 0)
    }

    /// Capture display by default; otherwise the user’s chosen display, falling back to primary / capture.
    private func thumbnailDisplay(captureDisplay: DisplayInfo?) -> DisplayInfo? {
        switch placement {
        case .captureDisplay:
            return captureDisplay
        case .chosenDisplay:
            if let uuid = preferredDisplayUUID,
               let chosen = displays.first(where: { $0.uuid == uuid }) {
                return chosen
            }
            return displays.first(where: { $0.id == CGMainDisplayID() })
                ?? captureDisplay
                ?? displays.first
        }
    }

    private func installSignalRestore() {
        guard signalSources.isEmpty else { return }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                // Prefer keeping captures over deleting them if we are killed mid-preview.
                PendingScreenshotStore.recoverAll(toDirectory: ScreenshotPrefs.screenshotDirectory())
                if ScreenshotPrefs.hasSavedNativeThumbnail {
                    ScreenshotPrefs.restoreNativeThumbnail()
                }
                signal(sig, SIG_DFL)
                raise(sig)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
