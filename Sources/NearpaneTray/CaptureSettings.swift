import Foundation
import Darwin

enum CaptureSettingsFailure: Error {
    case damaged(Data)
    case unsupported
}

extension ScreenshotEntryPreferences {
    static func checked(in root: URL) throws -> Self {
        let url = root.appendingPathComponent("capture-entry-settings.json")
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return Self() }
            throw CocoaError(.fileReadNoPermission)
        }
        let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? reader.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_uid == getuid(), info.st_size <= 65_536
        else { throw CocoaError(.fileReadNoPermission) }
        let data = try reader.read(upToCount: 65_537) ?? Data()
        guard data.count == info.st_size else { throw CocoaError(.fileReadUnknown) }
        // A newer format is not authorization to replace it with v1.
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            guard let version = object["version"] else { throw CaptureSettingsFailure.damaged(data) }
            guard version as? Int == 1 else { throw CaptureSettingsFailure.unsupported }
        }
        guard let value = try? JSONDecoder().decode(Self.self, from: data) else {
            throw CaptureSettingsFailure.damaged(data)
        }
        guard value.version == 1 else { throw CaptureSettingsFailure.unsupported }
        return value
    }
}
