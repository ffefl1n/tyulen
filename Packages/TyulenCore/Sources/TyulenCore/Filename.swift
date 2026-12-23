import Foundation

public enum FilenameBuilder {
    /// Makes a string safe to use as a single file name on iOS (and in the Files app).
    public static func sanitized(_ raw: String, maxLength: Int = 90) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\0")
        var value = raw.components(separatedBy: forbidden).joined(separator: " ")
        value = String(value.map { character -> Character in
            character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } ? " " : character
        })
        value = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        if value.count > maxLength {
            value = String(value.prefix(maxLength)).trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        }
        return value
    }

    /// "Title [1080p]" for video, "Title" for audio. No extension yet.
    public static func baseName(title: String, option: DownloadOption) -> String {
        let fallback = option.kind == .video ? "Видео" : "Аудио"
        let cleaned = sanitized(title, maxLength: 80)
        let name = cleaned.isEmpty ? fallback : cleaned
        switch option.kind {
        case .video:
            return "\(name) [\(sanitized(option.title, maxLength: 24))]"
        case .audio:
            return name
        }
    }

    /// Returns a file name that does not exist yet according to `exists`, e.g. "Clip (2).mp4".
    public static func uniqueName(base: String, ext: String, exists: (String) -> Bool) -> String {
        let cleanExt = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let cleanedBase = sanitized(base, maxLength: 100)
        let name = cleanedBase.isEmpty ? "Файл" : cleanedBase
        func candidate(_ index: Int) -> String {
            let stem = index <= 1 ? name : "\(name) (\(index))"
            return cleanExt.isEmpty ? stem : "\(stem).\(cleanExt)"
        }
        var index = 1
        while exists(candidate(index)) {
            index += 1
            if index > 9_999 { break }
        }
        return candidate(index)
    }
}
