import Foundation

enum Display {
    static func bytes(_ value: Int64) -> String {
        if value == 0 { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "即将完成" }
        let n = Int(min(86_400 * 365, seconds.rounded(.up)))
        if n < 60 { return "约 \(n) 秒" }
        if n < 3600 { return "约 \(n / 60) 分 \(n % 60) 秒" }
        return "约 \(n / 3600) 小时 \(n % 3600 / 60) 分"
    }

    static func elapsed(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 1 else { return "不足 1 秒" }
        let value = Duration.seconds(seconds)
        return value.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    static func icon(for url: URL) -> String {
        if url.hasDirectoryPath { return "folder.fill" }
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "dng", "tif", "tiff", "gif", "webp": return "photo"
        case "mov", "mp4", "mkv", "avi", "m4v", "webm": return "film"
        case "mp3", "m4a", "aac", "ogg", "wav", "flac": return "waveform"
        case "zip", "7z", "tar", "gz", "rar": return "archivebox"
        case "dmg", "iso": return "opticaldiscdrive"
        default: return "doc"
        }
    }
}
