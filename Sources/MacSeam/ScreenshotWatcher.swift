import Foundation

/// Watches the macOS screenshot save folder for newly written captures.
final class ScreenshotWatcher {
    private let queue = DispatchQueue(label: "MacSeam.ScreenshotWatcher", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var directoryFD: Int32 = -1
    private var debounceWork: DispatchWorkItem?
    private var knownPaths: Set<String> = []
    private var onScreenshot: ((URL) -> Void)?
    private var watchedDirectory: URL?

    func start(directory: URL, onScreenshot: @escaping (URL) -> Void) {
        stop()
        self.onScreenshot = onScreenshot
        self.watchedDirectory = directory

        // Opening Desktop (or a folder under it) can block on the TCC prompt. Do it off the main thread
        // so launch is not stuck behind the dialog.
        queue.async { [weak self] in
            self?.openAndWatch(directory)
        }
    }

    func stop() {
        debounceWork?.cancel()
        debounceWork = nil
        source?.cancel()
        source = nil
        if directoryFD >= 0 {
            close(directoryFD)
            directoryFD = -1
        }
        knownPaths = []
        onScreenshot = nil
        watchedDirectory = nil
    }

    func updateDirectory(_ directory: URL) {
        guard directory != watchedDirectory else { return }
        guard let callback = onScreenshot else { return }
        start(directory: directory, onScreenshot: callback)
    }

    private func openAndWatch(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = directory.path.withCString { open($0, O_EVTONLY) }
        guard fd >= 0 else {
            NSLog("MacSeam: could not watch screenshot folder \(directory.path)")
            return
        }
        directoryFD = fd
        knownPaths = snapshot(directory)

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .attrib],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.scheduleScan()
        }
        source.setCancelHandler { [weak self] in
            if let self, self.directoryFD >= 0 {
                close(self.directoryFD)
                self.directoryFD = -1
            }
        }
        self.source = source
        source.resume()
    }

    private func scheduleScan() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        debounceWork = work
        // screencaptureui writes a temp file then renames it; brief settle time avoids half-written files.
        queue.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func scan() {
        guard let directory = watchedDirectory else { return }
        let urls = screenshotURLs(in: directory)
        let paths = Set(urls.map(\.path))
        let newcomers = urls.filter { !knownPaths.contains($0.path) }
        knownPaths = paths
        for url in newcomers {
            waitUntilReady(url, attemptsLeft: 10)
        }
    }

    private func waitUntilReady(_ url: URL, attemptsLeft: Int) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // Metadata can lag the rename by a few dozen milliseconds.
        if ScreenshotMetadata.isScreenCapture(url) {
            let callback = onScreenshot
            DispatchQueue.main.async { callback?(url) }
            return
        }
        guard attemptsLeft > 0 else { return }
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.waitUntilReady(url, attemptsLeft: attemptsLeft - 1)
        }
    }

    private func snapshot(_ directory: URL) -> Set<String> {
        Set(screenshotURLs(in: directory).map(\.path))
    }

    private func screenshotURLs(in directory: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else { return [] }

        return contents.filter { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true, values?.isHidden != true else { return false }
            // Cheap prefilter before xattr; names vary by language, so this only drops obvious non-images.
            let ext = url.pathExtension.lowercased()
            return ["png", "jpg", "jpeg", "tiff", "tif", "heic"].contains(ext)
        }
    }
}
