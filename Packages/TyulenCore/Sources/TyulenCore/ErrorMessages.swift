import Foundation

/// Turns raw yt-dlp output into short Russian messages for the UI.
public enum ErrorMessages {
    public static func stripANSI(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]") else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    public static func friendly(_ raw: String) -> String {
        let clean = stripANSI(raw)
            .replacingOccurrences(of: "ERROR: ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = clean.lowercased()

        if lower.contains("drm") {
            return "Контент защищён DRM — такие видео не поддерживаются."
        }
        if lower.contains("unsupported url") {
            return "Этот сайт или ссылка не поддерживаются."
        }
        if lower.contains("sign in to confirm") || lower.contains("login required") || lower.contains("log in")
            || lower.contains("use --cookies") || lower.contains("authentication") {
            return "Сайт требует вход или подтверждение, что вы не робот. Попробуйте другую ссылку."
        }
        if lower.contains("private video") || lower.contains("this video is private") {
            return "Это приватное видео."
        }
        if lower.contains("available in your country") || lower.contains("geo restrict")
            || lower.contains("blocked it in your country") || lower.contains("not available in your region") {
            return "Видео недоступно в вашем регионе."
        }
        if lower.contains("age") && (lower.contains("confirm") || lower.contains("restrict")) {
            return "Видео с возрастным ограничением: сайт требует вход."
        }
        if lower.contains("video unavailable") || lower.contains("this video is unavailable")
            || lower.contains("content is not available") {
            return "Видео недоступно."
        }
        if lower.contains("requested format is not available") {
            return "Выбранный формат больше недоступен. Проанализируйте ссылку заново."
        }
        if lower.contains("timed out") || lower.contains("timeout") || lower.contains("connection")
            || lower.contains("network") || lower.contains("unable to download") || lower.contains("temporary failure") {
            return "Ошибка сети: \(shorten(clean))"
        }
        if lower.contains("no such file") || lower.contains("python") || lower.contains("failed to start") {
            return "Встроенный yt-dlp не смог запуститься: \(shorten(clean))"
        }
        return shorten(clean.isEmpty ? "Неизвестная ошибка yt-dlp." : clean)
    }

    private static func shorten(_ text: String, limit: Int = 260) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
