import UIKit

/// A still picture taken from a camera's live stream, and when it was taken. The Security screen
/// shows it on the camera's tile for as long as it is recent.
struct CameraStill {
    let image: UIImage
    let date: Date

    /// How old a still may be and still stand for the camera: an hour.
    static let maxAge: TimeInterval = 60 * 60

    /// True when a still taken at `date` is recent enough to show. One dated in the future (the
    /// clock was changed) is not trusted.
    static func isRecent(_ date: Date, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= -60 && age < maxAge
    }

    /// How long ago a still was taken, for the corner of the tile: "Just now", "12 min ago".
    static func ageText(_ date: Date, now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        return minutes < 1 ? "Just now" : "\(minutes) min ago"
    }
}

/// The stills on disk, one JPEG per camera in the app's caches folder, so a recent picture is there
/// when the app is next opened. The file's date is when the still was taken.
enum CameraStillFiles {
    private static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CameraStills", isDirectory: true)
    }

    private static func file(for entityId: String) -> URL? {
        // Entity ids are letters, digits, dots and underscores, which are safe in a file name.
        let name = entityId.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }
        return name.isEmpty ? nil : folder?.appendingPathComponent(name + ".jpg")
    }

    static func load(_ entityId: String) -> CameraStill? {
        guard let url = file(for: entityId),
              let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        return CameraStill(image: image, date: date)
    }

    static func save(_ still: CameraStill, for entityId: String) {
        guard let folder, let url = file(for: entityId), let data = still.image.jpegData(compressionQuality: 0.8) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try? FileManager.default.setAttributes([.modificationDate: still.date], ofItemAtPath: url.path)
    }

    static func deleteAll() {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
