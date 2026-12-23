import Foundation

public enum MediaKind: String, Sendable, Codable, Hashable, CaseIterable {
    case video
    case audio
}

/// One file to download. Merged options have two tracks (video-only + audio-only).
public struct TrackChoice: Sendable, Equatable, Hashable, Codable {
    public let formatID: String
    public let ext: String
    public let expectedBytes: Int64?

    public init(formatID: String, ext: String, expectedBytes: Int64?) {
        self.formatID = formatID
        self.ext = ext
        self.expectedBytes = expectedBytes
    }
}

/// A user-selectable quality. Everything here is derived from `yt-dlp -J` output and is
/// constrained to what the app can finish on-device without ffmpeg:
/// * progressive MP4 (H.264/H.265 + AAC) files,
/// * H.264 video-only MP4 + AAC audio (muxed afterwards with AVFoundation),
/// * audio-only M4A/MP3/AAC/FLAC/WAV (including HLS-based ones such as SoundCloud's).
public struct DownloadOption: Sendable, Equatable, Hashable, Identifiable, Codable {
    public let id: String
    public let kind: MediaKind
    public let title: String
    public let container: String
    public let videoCodec: String?
    public let audioCodec: String?
    public let audioBitrateKbps: Int?
    public let tracks: [TrackChoice]
    public let expectedBytes: Int64?
    public let needsMerge: Bool
    public let height: Int?

    public init(
        id: String,
        kind: MediaKind,
        title: String,
        container: String,
        videoCodec: String? = nil,
        audioCodec: String? = nil,
        audioBitrateKbps: Int? = nil,
        tracks: [TrackChoice],
        expectedBytes: Int64? = nil,
        needsMerge: Bool = false,
        height: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.container = container
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.audioBitrateKbps = audioBitrateKbps
        self.tracks = tracks
        self.expectedBytes = expectedBytes
        self.needsMerge = needsMerge
        self.height = height
    }
}

public struct FormatSelection: Sendable, Equatable, Codable {
    public let videoOptions: [DownloadOption]
    public let audioOptions: [DownloadOption]

    public init(videoOptions: [DownloadOption], audioOptions: [DownloadOption]) {
        self.videoOptions = videoOptions
        self.audioOptions = audioOptions
    }

    public var isEmpty: Bool { videoOptions.isEmpty && audioOptions.isEmpty }
    public var defaultKind: MediaKind? {
        if !videoOptions.isEmpty { return .video }
        return audioOptions.isEmpty ? nil : .audio
    }
    public var defaultOption: DownloadOption? { videoOptions.first ?? audioOptions.first }

    public func options(for kind: MediaKind) -> [DownloadOption] {
        kind == .video ? videoOptions : audioOptions
    }

    public func option(id: String?) -> DownloadOption? {
        guard let id else { return nil }
        return (videoOptions + audioOptions).first { $0.id == id }
    }
}

public enum FormatSelector {
    public static let maxVideoHeight = 1080
    private static let audioExtOrder = ["m4a", "mp3", "aac", "flac", "wav"]
    private static let plainFileExts = ["mp4", "m4v", "mov", "m4a", "mp3", "aac", "flac", "wav"]

    public static func options(for info: MediaInfo) -> FormatSelection {
        guard !info.hasDRM else { return FormatSelection(videoOptions: [], audioOptions: []) }
        return options(formats: info.formats)
    }

    public static func options(formats: [MediaFormat]) -> FormatSelection {
        let usable = formats.filter { format in
            !format.hasDRM && !format.isDRC && format.isHTTPProtocol && !isJunk(format)
        }
        let coded = usable.filter { $0.hasVideo || $0.hasAudio }
        let audioOnly = coded.filter { $0.hasAudio && !$0.hasVideo }
        let pairingAudio = bestAudioForMerging(from: audioOnly)

        var videoOptions: [DownloadOption] = []
        var coveredHeights = Set<Int>()

        // 1) Progressive files: video + audio already together in an MP4 with AAC sound.
        let progressive = coded.filter {
            $0.hasVideo && $0.hasAudio && $0.isMP4Container && $0.isAAC && $0.height != nil
        }
        let progressiveByHeight = Dictionary(grouping: progressive, by: { $0.height! })
        for (height, group) in progressiveByHeight.sorted(by: { $0.key > $1.key }) where height <= maxVideoHeight {
            guard let best = group.sorted(by: progressiveOrder).first else { continue }
            coveredHeights.insert(height)
            videoOptions.append(makeProgressiveOption(best))
        }
        // Nothing fit under the cap? Still offer the best progressive file above it.
        if videoOptions.isEmpty, let best = progressive.sorted(by: progressiveOrder).first, let height = best.height {
            coveredHeights.insert(height)
            videoOptions.append(makeProgressiveOption(best))
        }

        // 2) Adaptive: H.264 video-only MP4 + AAC audio, muxed on-device.
        if let audio = pairingAudio {
            let adaptive = coded.filter { format in
                format.hasVideo && !format.hasAudio
                    && format.isAVC && format.isMP4Container && format.isDirect
                    && format.height != nil
                    && format.height! <= maxVideoHeight
                    && !coveredHeights.contains(format.height!)
            }
            let adaptiveByHeight = Dictionary(grouping: adaptive, by: { $0.height! })
            for (_, group) in adaptiveByHeight {
                guard let best = group.sorted(by: adaptiveOrder).first else { continue }
                videoOptions.append(makeAdaptiveOption(video: best, audio: audio))
            }
        }

        // 3) Direct file links (the generic extractor reports no codecs at all).
        let plainFiles = formats.filter { format in
            !format.hasVideo && !format.hasAudio && format.isDirect && !format.hasDRM
                && plainFileExts.contains(format.ext)
        }
        for ext in ["mp4", "m4v", "mov"] {
            guard let file = plainFiles.first(where: { $0.ext == ext }) else { continue }
            videoOptions.append(makePlainVideoOption(file))
        }

        videoOptions.sort { lhs, rhs in
            let lh = lhs.height ?? 0
            let rh = rhs.height ?? 0
            if lh != rh { return lh > rh }
            return (lhs.expectedBytes ?? 0) > (rhs.expectedBytes ?? 0)
        }

        // Audio-only options: the best file per container, M4A first.
        var audioOptions: [DownloadOption] = []
        for ext in audioExtOrder {
            let pool: [MediaFormat]
            if ext == "m4a" {
                pool = audioOnly.filter { $0.isM4AAudio }
            } else {
                pool = audioOnly.filter { $0.ext == ext }
            }
            guard let best = pool.sorted(by: audioOrder).first else { continue }
            audioOptions.append(makeAudioOption(best))
        }
        for ext in ["m4a", "mp3", "aac", "flac", "wav"] {
            guard let file = plainFiles.first(where: { $0.ext == ext }),
                  !audioOptionsContain(audioOptions, ext: ext)
            else { continue }
            audioOptions.append(makePlainAudioOption(file))
        }

        return FormatSelection(videoOptions: videoOptions, audioOptions: audioOptions)
    }

    // MARK: - Filtering helpers

    private static func isJunk(_ format: MediaFormat) -> Bool {
        // Storyboards ("sb0"/mhtml) and formats without audio or video.
        if format.isStoryboard { return true }
        if format.ext == "mhtml" || format.ext == "json" { return true }
        if format.id.hasPrefix("sb") { return true }
        return false
    }

    private static func audioOptionsContain(_ options: [DownloadOption], ext: String) -> Bool {
        options.contains { $0.kind == .audio && $0.container == ext }
    }

    private static func bestAudioForMerging(from audioOnly: [MediaFormat]) -> MediaFormat? {
        let m4a = audioOnly.filter { $0.isM4AAudio }
        let direct = m4a.filter { $0.isDirect }.sorted { bitrate($0) > bitrate($1) }
        if let best = direct.first { return best }
        return m4a.filter { $0.isHLS }.sorted { bitrate($0) > bitrate($1) }.first
    }

    // MARK: - Ordering

    private static func bitrate(_ format: MediaFormat) -> Double {
        format.abr ?? format.tbr ?? 0
    }

    private static func progressiveOrder(_ a: MediaFormat, _ b: MediaFormat) -> Bool {
        if a.isAVC != b.isAVC { return a.isAVC }
        if a.isDirect != b.isDirect { return a.isDirect }
        if (a.tbr ?? 0) != (b.tbr ?? 0) { return (a.tbr ?? 0) > (b.tbr ?? 0) }
        return (a.size ?? 0) > (b.size ?? 0)
    }

    private static func adaptiveOrder(_ a: MediaFormat, _ b: MediaFormat) -> Bool {
        if (a.tbr ?? 0) != (b.tbr ?? 0) { return (a.tbr ?? 0) > (b.tbr ?? 0) }
        return (a.size ?? 0) > (b.size ?? 0)
    }

    private static func audioOrder(_ a: MediaFormat, _ b: MediaFormat) -> Bool {
        if a.isDirect != b.isDirect { return a.isDirect }
        if bitrate(a) != bitrate(b) { return bitrate(a) > bitrate(b) }
        return (a.size ?? 0) > (b.size ?? 0)
    }

    // MARK: - Option builders

    private static func makeProgressiveOption(_ format: MediaFormat) -> DownloadOption {
        let height = format.height ?? 0
        return DownloadOption(
            id: "video:\(format.id):\(format.ext)",
            kind: .video,
            title: height > 0 ? "\(height)p" : "Видео",
            container: format.ext,
            videoCodec: videoCodecLabel(format.vcodec),
            audioCodec: audioCodecLabel(format.acodec),
            audioBitrateKbps: kbps(format.abr),
            tracks: [TrackChoice(formatID: format.id, ext: format.ext, expectedBytes: format.size)],
            expectedBytes: format.size,
            needsMerge: false,
            height: format.height
        )
    }

    private static func makeAdaptiveOption(video: MediaFormat, audio: MediaFormat) -> DownloadOption {
        let total: Int64?
        if video.size != nil || audio.size != nil {
            total = (video.size ?? 0) + (audio.size ?? 0)
        } else {
            total = nil
        }
        let height = video.height ?? 0
        return DownloadOption(
            id: "video:\(video.id)+\(audio.id):mp4",
            kind: .video,
            title: "\(height)p",
            container: "mp4",
            videoCodec: videoCodecLabel(video.vcodec),
            audioCodec: audioCodecLabel(audio.acodec),
            audioBitrateKbps: kbps(audio.abr),
            tracks: [
                TrackChoice(formatID: video.id, ext: video.ext, expectedBytes: video.size),
                TrackChoice(formatID: audio.id, ext: audio.ext, expectedBytes: audio.size),
            ],
            expectedBytes: total,
            needsMerge: true,
            height: video.height
        )
    }

    private static func makeAudioOption(_ format: MediaFormat) -> DownloadOption {
        DownloadOption(
            id: "audio:\(format.id):\(format.ext)",
            kind: .audio,
            title: format.ext.uppercased(),
            container: format.ext,
            videoCodec: nil,
            audioCodec: audioCodecLabel(format.acodec),
            audioBitrateKbps: kbps(format.abr) ?? kbps(format.tbr),
            tracks: [TrackChoice(formatID: format.id, ext: format.ext, expectedBytes: format.size)],
            expectedBytes: format.size,
            needsMerge: false,
            height: nil
        )
    }

    private static func makePlainVideoOption(_ format: MediaFormat) -> DownloadOption {
        DownloadOption(
            id: "file:\(format.id):\(format.ext)",
            kind: .video,
            title: format.ext.uppercased(),
            container: format.ext,
            videoCodec: nil,
            audioCodec: nil,
            audioBitrateKbps: nil,
            tracks: [TrackChoice(formatID: format.id, ext: format.ext, expectedBytes: format.size)],
            expectedBytes: format.size,
            needsMerge: false,
            height: nil
        )
    }

    private static func makePlainAudioOption(_ format: MediaFormat) -> DownloadOption {
        DownloadOption(
            id: "file:\(format.id):\(format.ext)",
            kind: .audio,
            title: format.ext.uppercased(),
            container: format.ext,
            videoCodec: nil,
            audioCodec: audioCodecLabel(format.ext == "m4a" ? "aac" : format.ext),
            audioBitrateKbps: nil,
            tracks: [TrackChoice(formatID: format.id, ext: format.ext, expectedBytes: format.size)],
            expectedBytes: format.size,
            needsMerge: false,
            height: nil
        )
    }

    // MARK: - Labels

    private static func kbps(_ value: Double?) -> Int? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return Int(value.rounded())
    }

    public static func videoCodecLabel(_ codec: String) -> String? {
        let value = codec.lowercased()
        if value.isEmpty || value == "none" { return nil }
        if value.hasPrefix("avc") || value.hasPrefix("h264") { return "H.264" }
        if value.hasPrefix("hev") || value.hasPrefix("hvc") || value.hasPrefix("h265") { return "HEVC" }
        if value.hasPrefix("vp9") || value.hasPrefix("vp09") || value.hasPrefix("vp8") { return "VP9" }
        if value.hasPrefix("av01") || value.hasPrefix("av1") { return "AV1" }
        return value.uppercased()
    }

    public static func audioCodecLabel(_ codec: String) -> String? {
        let value = codec.lowercased()
        if value.isEmpty || value == "none" { return nil }
        if value.hasPrefix("mp4a") || value.hasPrefix("aac") { return "AAC" }
        if value.hasPrefix("mp3") { return "MP3" }
        if value.hasPrefix("opus") { return "Opus" }
        if value.hasPrefix("vorbis") { return "Vorbis" }
        if value.hasPrefix("flac") { return "FLAC" }
        if value.hasPrefix("alac") { return "ALAC" }
        if value.hasPrefix("pcm") || value.hasPrefix("wav") { return "PCM" }
        return value.uppercased()
    }
}
