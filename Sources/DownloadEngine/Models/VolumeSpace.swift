import Foundation

/// Free space on the volume that holds a folder.
enum VolumeSpace {

    /// Bytes that can be written into `folder`, or `nil` when it isn't there
    /// or macOS gives no figure. For a folder still to be created, ask about
    /// its `existingAncestor`.
    static func availableBytes(at folder: URL) -> Int64? {
        // A symlink would answer for the volume it sits on, not the one it
        // points to, and a URL keeps the figures it read last.
        var target = folder.resolvingSymlinksInPath()
        target.removeAllCachedResourceValues()
        // A link to an unplugged drive is still there to be read; its target isn't.
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        let values = try? target.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
        ])
        return availableBytes(
            important: values?.volumeAvailableCapacityForImportantUsage,
            free: values?.volumeAvailableCapacity.map(Int64.init)
        )
    }

    /// The bigger of macOS's two figures. "Important" adds the space macOS can
    /// clear on request, but reads 0 on volumes it isn't worked out for (exFAT,
    /// for one), so a 0 with no free-space figure beside it means unknown.
    static func availableBytes(important: Int64?, free: Int64?) -> Int64? {
        guard let free, free >= 0 else { return important.flatMap { $0 > 0 ? $0 : nil } }
        return max(free, important ?? 0)
    }

    /// Walks up to the nearest existing ancestor, following symlinks, so volume
    /// queries work even before the folder has been created.
    static func existingAncestor(of url: URL) -> URL {
        var current = url
        let fm = FileManager.default
        while !fm.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return current.resolvingSymlinksInPath()
    }
}
