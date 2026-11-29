import Foundation

/// Whether a ticket's context folder contains photo/video attachments.
public struct MediaInfo: Equatable {
    public var photos: Int
    public var videos: Int

    public init(photos: Int, videos: Int) {
        self.photos = photos
        self.videos = videos
    }

    public var hasPhotos: Bool { photos > 0 }
    public var hasVideos: Bool { videos > 0 }
    public var isEmpty: Bool { !hasPhotos && !hasVideos }
}

/// Scans the central ticket-context directory for media attachments.
public enum MediaScanner {
    private static let photoExts: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp"]
    private static let videoExts: Set<String> = ["mp4", "mov", "webm", "m4v"]

    /// Maps each ticket key (a subdirectory of `contextDir`) to its media counts.
    /// Only directories that look like ticket keys are considered; stray files
    /// (summary.md, *.type, *.branch) are ignored.
    public static func scan(contextDir: String) -> [String: MediaInfo] {
        let fm = FileManager.default
        var result: [String: MediaInfo] = [:]
        guard let entries = try? fm.contentsOfDirectory(atPath: contextDir) else { return [:] }

        for entry in entries {
            let path = (contextDir as NSString).appendingPathComponent(entry)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }

            let media = mediaCounts(in: path)
            if !media.isEmpty {
                result[entry] = media
            }
        }
        return result
    }

    private static func mediaCounts(in dir: String) -> MediaInfo {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir) else { return .init(photos: 0, videos: 0) }
        var photos = 0
        var videos = 0
        for file in files {
            let ext = (file as NSString).pathExtension.lowercased()
            if photoExts.contains(ext) { photos += 1 }
            else if videoExts.contains(ext) { videos += 1 }
        }
        return .init(photos: photos, videos: videos)
    }
}
