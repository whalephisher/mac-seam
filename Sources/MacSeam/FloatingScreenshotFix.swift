import AppKit
import Foundation

/// Owns the replacement floating screenshot thumbnail: watches the save folder, places a preview on the
/// capture display, and temporarily disables the native thumbnail so the two never stack.
@MainActor
final class FloatingScreenshotFix {
    private let watcher = ScreenshotWatcher()
    private var thumbnails: [FloatingThumbnailController] = []
    private var enabled = false
    private var duration: TimeInterval = 8
    private var displays: [DisplayInfo] = []
    private var signalSources: [DispatchSourceSignal] = []

    func start() {
        installSignalRestore()
    }

    func stop() {
        setEnabled(false, duration: duration)
        // Always restore if we still hold a saved preference (e.g. crash leftover while setting was on).
        if ScreenshotPrefs.hasSavedNativeThumbnail {
            ScreenshotPrefs.restoreNativeThumbnail()
        }
    }

    func update(enabled: Bool, duration: TimeInterval, displays: [DisplayInfo]) {
        self.duration = duration
        self.displays = displays
        setEnabled(enabled, duration: duration)
    }

    private func setEnabled(_ on: Bool, duration: TimeInterval) {
        self.duration = duration
        if on {
            // Re-assert each apply so Screenshot Options can't leave the native thumbnail on beside ours.
            ScreenshotPrefs.takeOverNativeThumbnail()
            let directory = ScreenshotPrefs.screenshotDirectory()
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
                for thumb in thumbnails { thumb.dismiss(animated: false) }
                thumbnails.removeAll()
            }
            // Also clears a leftover override after a crash while the feature was on.
            if ScreenshotPrefs.hasSavedNativeThumbnail {
                ScreenshotPrefs.restoreNativeThumbnail()
            }
        }
    }

    private func handleScreenshot(_ url: URL) {
        guard enabled else { return }
        ScreenshotPrefs.takeOverNativeThumbnail()
        present(url, attemptsLeft: 8)
    }

    /// GlobalRect can lag the file rename; retry without blocking the main thread.
    private func present(_ url: URL, attemptsLeft: Int) {
        guard enabled else { return }
        let captureRect = ScreenshotMetadata.globalRect(of: url)
        if captureRect == nil, attemptsLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.present(url, attemptsLeft: attemptsLeft - 1)
            }
            return
        }

        let display = ScreenshotMetadata.display(for: captureRect, in: displays)
            ?? displays.first(where: { $0.id == CGMainDisplayID() })
            ?? displays.first
        guard let display else { return }

        let stackIndex = thumbnails.count
        let controller = FloatingThumbnailController(url: url, duration: duration) { [weak self] finished in
            self?.thumbnails.removeAll { $0 === finished }
        }
        thumbnails.append(controller)
        controller.show(on: display, captureRect: captureRect, stackIndex: stackIndex)
    }

    /// Quit via `kill` skips `applicationWillTerminate`. Restore the native preference on common signals.
    private func installSignalRestore() {
        guard signalSources.isEmpty else { return }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                if ScreenshotPrefs.hasSavedNativeThumbnail {
                    ScreenshotPrefs.restoreNativeThumbnail()
                }
                // Re-raise with default behaviour so the process actually exits.
                signal(sig, SIG_DFL)
                raise(sig)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
