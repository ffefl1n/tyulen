import Foundation

/// Russian-locale formatting helpers shared by the UI.
enum Fmt {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        #if canImport(Darwin)
        // ByteCountFormatter on Apple platforms inherits `locale` from Formatter.
        formatter.locale = Locale(identifier: "ru_RU")
        #endif
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    static func bytes(_ count: Int64?) -> String {
        guard let count, count >= 0 else { return "" }
        return byteFormatter.string(fromByteCount: count).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    static func bytes(_ count: Int64) -> String {
        bytes(Optional(count))
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        let formatted = byteFormatter.string(fromByteCount: Int64(max(0, bytesPerSecond)))
            .replacingOccurrences(of: " ", with: "\u{00A0}")
        return formatted + "\u{00A0}/с"
    }

    /// "3:33" or "1:02:03".
    static func clock(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%ld:%02ld:%02ld", hours, minutes, secs) }
        return String(format: "%ld:%02ld", minutes, secs)
    }

    static func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func short(_ text: String, limit: Int = 42) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func siteName(_ extractor: String) -> String {
        switch extractor.lowercased() {
        case "youtube": return "YouTube"
        case "soundcloud": return "SoundCloud"
        case "tiktok": return "TikTok"
        case "twitter": return "X"
        case "instagram": return "Instagram"
        case "reddit": return "Reddit"
        case "vimeo": return "Vimeo"
        case "facebook": return "Facebook"
        case "twitch": return "Twitch"
        case "generic": return "Прямая ссылка"
        default: return extractor.isEmpty ? "Сайт" : extractor
        }
    }
}
