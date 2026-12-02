import AppKit
import Foundation

/// Screenshots stay here until the floating thumbnail keeps or discards them, matching native macOS
/// (the final save folder only gets the file when the thumbnail is kept).
enum PendingScreenshotStore {
    static var directory: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = root.appendingPathComponent("MacSeam/PendingScreenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Pull a just-written capture out of the user's save folder so it is not "saved" yet.
    static func stage(_ url: URL) throws -> URL {
        let dest = directory.appendingPathComponent(url.lastPathComponent)
        let finalDest = uniqueURL(dest)
        if FileManager.default.fileExists(atPath: finalDest.path) {
            try FileManager.default.removeItem(at: finalDest)
        }
        try FileManager.default.moveItem(at: url, to: finalDest)
        return finalDest
    }

    static func commit(_ pending: URL, toDirectory directory: URL, preferredName: String? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = preferredName ?? pending.lastPathComponent
        let dest = uniqueURL(directory.appendingPathComponent(name))
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.moveItem(at: pending, to: dest)
        return dest
    }

    static func discard(_ pending: URL) {
        NSWorkspace.shared.recycle([pending], completionHandler: nil)
    }

    /// Crash leftovers: commit anything still pending so captures are not lost.
    static func recoverAll(toDirectory directory: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil) else { return }
        for url in files where !url.lastPathComponent.hasPrefix(".") {
            _ = try? commit(url, toDirectory: directory)
        }
    }

    private static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        for i in 2...99 {
            let candidate = dir.appendingPathComponent("\(base) \(i).\(ext)")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return dir.appendingPathComponent("\(base) \(UUID().uuidString).\(ext)")
    }
}
