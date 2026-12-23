import Foundation

public enum MediaInfoError: Error, LocalizedError, Equatable {
    case invalidJSON
    case notMedia
    case playlistEmpty
    case drmProtected

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "Не удалось разобрать ответ yt-dlp."
        case .notMedia:
            return "Ссылка не ведёт на видео или аудио."
        case .playlistEmpty:
            return "В плейлисте не нашлось ни одного элемента."
        case .drmProtected:
            return "Контент защищён DRM — такие видео не поддерживаются."
        }
    }
}

/// One downloadable format as reported by `yt-dlp -J`.
public struct MediaFormat: Sendable, Equatable, Hashable {
    public let id: String
    public let ext: String
    public let vcodec: String
    public let acodec: String
    public let height: Int?
    public let width: Int?
    public let fps: Double?
    public let tbr: Double?
    public let abr: Double?
    public let size: Int64?
    public let proto: String
    public let note: String?
    public let hasDRM: Bool

    public init(
        id: String,
        ext: String,
        vcodec: String = "none",
        acodec: String = "none",
        height: Int? = nil,
        width: Int? = nil,
        fps: Double? = nil,
        tbr: Double? = nil,
        abr: Double? = nil,
        size: Int64? = nil,
        proto: String = "https",
        note: String? = nil,
        hasDRM: Bool = false
    ) {
        self.id = id
        self.ext = ext.lowercased()
        self.vcodec = vcodec.lowercased()
        self.acodec = acodec.lowercased()
        self.height = height
        self.width = width
        self.fps = fps
        self.tbr = tbr
        self.abr = abr
        self.size = size
        self.proto = proto.lowercased()
        self.note = note
        self.hasDRM = hasDRM
    }

    public var hasVideo: Bool { !vcodec.isEmpty && vcodec != "none" }
    public var hasAudio: Bool { !acodec.isEmpty && acodec != "none" }
    public var isHLS: Bool { proto.hasPrefix("m3u8") }
    public var isDirect: Bool { proto == "https" || proto == "http" }
    public var isHTTPProtocol: Bool { isDirect || isHLS }

    /// Storyboard / image-only pseudo formats are not media.
    public var isStoryboard: Bool {
        !hasVideo && !hasAudio
    }

    public var isAVC: Bool {
        vcodec.hasPrefix("avc") || vcodec.hasPrefix("h264") || vcodec == "h.264"
    }

    public var isAAC: Bool {
        acodec.hasPrefix("mp4a") || acodec.hasPrefix("aac")
    }

    public var isMP4Container: Bool {
        ext == "mp4" || ext == "m4v" || ext == "mov"
    }

    public var isM4AAudio: Bool {
        ext == "m4a" && isAAC
    }

    /// YouTube ships duplicate "drc" (dynamic range compressed) formats; the regular ones are better.
    public var isDRC: Bool {
        id.lowercased().contains("-drc") || id.lowercased().hasPrefix("drc")
    }
}

public struct PlaylistEntry: Sendable, Equatable, Hashable {
    public let title: String?
    public let url: URL?

    public init(title: String?, url: URL?) {
        self.title = title
        self.url = url
    }
}

/// Everything Tyulen needs from a `yt-dlp -J` result.
public struct MediaInfo: Sendable, Equatable {
    public let id: String
    public let title: String
    public let uploader: String?
    public let duration: Double?
    public let thumbnailURL: URL?
    /// Canonical page URL of the media (or of the first playlist entry after resolution).
    public let webpageURL: URL?
    public let extractor: String
    public let formats: [MediaFormat]
    public let hasDRM: Bool
    public let isPlaylist: Bool
    public let entries: [PlaylistEntry]

    public init(
        id: String,
        title: String,
        uploader: String? = nil,
        duration: Double? = nil,
        thumbnailURL: URL? = nil,
        webpageURL: URL? = nil,
        extractor: String = "",
        formats: [MediaFormat] = [],
        hasDRM: Bool = false,
        isPlaylist: Bool = false,
        entries: [PlaylistEntry] = []
    ) {
        self.id = id
        self.title = title
        self.uploader = uploader
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.webpageURL = webpageURL
        self.extractor = extractor
        self.formats = formats
        self.hasDRM = hasDRM
        self.isPlaylist = isPlaylist
        self.entries = entries
    }

    public init(jsonData: Data) throws {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: jsonData, options: [.fragmentsAllowed])
        } catch {
            throw MediaInfoError.invalidJSON
        }
        guard let dictionary = object as? [String: Any] else { throw MediaInfoError.invalidJSON }
        try self.init(dictionary: dictionary)
    }

    public init(dictionary: [String: Any]) throws {
        let type = stringValue(dictionary["_type"])?.lowercased()
        let playlist = type == "playlist" || type == "multi_video"

        let rawFormats = dictionary["formats"] as? [[String: Any]] ?? []
        let formats = rawFormats.compactMap(MediaFormat.init(dictionary:))
        let rawEntries = dictionary["entries"] as? [[String: Any]] ?? []
        let entries = rawEntries.compactMap(PlaylistEntry.init(dictionary:))

        let id = stringValue(dictionary["id"]) ?? ""
        let rawTitle = stringValue(dictionary["title"]) ?? stringValue(dictionary["fulltitle"])
        let webpage = httpURL(stringValue(dictionary["webpage_url"]))
        let extractor = stringValue(dictionary["extractor_key"])
            ?? stringValue(dictionary["extractor"])
            ?? webpage?.host
            ?? ""

        guard playlist || rawTitle != nil || !formats.isEmpty || webpage != nil else {
            throw MediaInfoError.notMedia
        }

        let thumbnail = Self.bestThumbnail(in: dictionary)
        let uploader = stringValue(dictionary["uploader"])
            ?? stringValue(dictionary["channel"])
            ?? stringValue(dictionary["artist"])
            ?? stringValue(dictionary["creator"])
        let drm = boolValue(dictionary["_has_drm"])

        self.init(
            id: id,
            title: rawTitle ?? "Без названия",
            uploader: uploader,
            duration: doubleValue(dictionary["duration"]),
            thumbnailURL: thumbnail,
            webpageURL: webpage,
            extractor: extractor,
            formats: formats,
            hasDRM: drm,
            isPlaylist: playlist,
            entries: entries
        )
    }

    private static func bestThumbnail(in dictionary: [String: Any]) -> URL? {
        if let direct = httpURL(stringValue(dictionary["thumbnail"])) { return direct }
        let thumbnails = dictionary["thumbnails"] as? [[String: Any]] ?? []
        // yt-dlp generally lists thumbnails from smallest to largest; take the last usable one.
        for thumb in thumbnails.reversed() {
            if let url = httpURL(stringValue(thumb["url"])) { return url }
        }
        return nil
    }
}

// MARK: - Lossy field parsing

extension MediaFormat {
    init?(dictionary: [String: Any]) {
        guard let id = stringValue(dictionary["format_id"]), !id.isEmpty else { return nil }
        let rawProtocol = stringValue(dictionary["protocol"])
            ?? stringValue(dictionary["url"]).map { $0.lowercased().contains(".m3u8") ? "m3u8_native" : "https" }
            ?? "https"
        let ext = stringValue(dictionary["ext"]) ?? ""
        let size = int64Value(dictionary["filesize"]) ?? int64Value(dictionary["filesize_approx"])
        let drm = boolValue(dictionary["has_drm"])
        self.init(
            id: id,
            ext: ext,
            vcodec: stringValue(dictionary["vcodec"]) ?? "none",
            acodec: stringValue(dictionary["acodec"]) ?? "none",
            height: intValue(dictionary["height"]),
            width: intValue(dictionary["width"]),
            fps: doubleValue(dictionary["fps"]),
            tbr: doubleValue(dictionary["tbr"]),
            abr: doubleValue(dictionary["abr"]),
            size: size,
            proto: rawProtocol,
            note: stringValue(dictionary["format_note"]),
            hasDRM: drm
        )
    }
}

extension PlaylistEntry {
    init?(dictionary: [String: Any]) {
        let title = stringValue(dictionary["title"])
        var url = httpURL(stringValue(dictionary["webpage_url"])) ?? httpURL(stringValue(dictionary["url"]))
        // Flat YouTube playlist entries sometimes only carry an id.
        if url == nil, let id = stringValue(dictionary["id"]),
           (stringValue(dictionary["ie_key"]) ?? "").lowercased() == "youtube" {
            url = httpURL("https://www.youtube.com/watch?v=\(id)")
        }
        guard url != nil else { return nil }
        self.init(title: title, url: url)
    }
}

private func httpURL(_ string: String?) -> URL? {
    guard let string, let url = URL(string: string) else { return nil }
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
    return url
}

private func stringValue(_ any: Any?) -> String? {
    if let string = any as? String { return string.isEmpty ? nil : string }
    if let number = any as? NSNumber { return number.stringValue }
    if let int = any as? Int { return String(int) }
    if let double = any as? Double { return String(double) }
    return nil
}

private func doubleValue(_ any: Any?) -> Double? {
    if let double = any as? Double { return double }
    if let int = any as? Int { return Double(int) }
    if let number = any as? NSNumber { return number.doubleValue }
    if let string = any as? String { return Double(string) }
    return nil
}

private func intValue(_ any: Any?) -> Int? {
    if let int = any as? Int { return int }
    if let double = any as? Double { return Int(double) }
    if let number = any as? NSNumber { return number.intValue }
    if let string = any as? String { return Int(string) }
    return nil
}

private func int64Value(_ any: Any?) -> Int64? {
    if let int = any as? Int64 { return int }
    if let int = any as? Int { return Int64(int) }
    if let double = any as? Double { return Int64(double) }
    if let number = any as? NSNumber { return number.int64Value }
    if let string = any as? String { return Int64(string) }
    return nil
}

private func boolValue(_ any: Any?) -> Bool {
    if let bool = any as? Bool { return bool }
    if let number = any as? NSNumber { return number.boolValue }
    if let string = any as? String { return ["true", "1", "yes"].contains(string.lowercased()) }
    return false
}
