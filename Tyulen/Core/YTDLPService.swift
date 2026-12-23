import Foundation
import YTDLP
import TyulenCore

enum MediaError: LocalizedError {
    /// The message is already prepared for the user.
    case friendly(String)
    case noFile

    var errorDescription: String? {
        switch self {
        case .friendly(let message):
            return message
        case .noFile:
            return "После скачивания не нашёлся готовый файл."
        }
    }
}

/// Thin async wrapper around the in-process yt-dlp (`YTDLP.shared`). Every call blocks a
/// background thread; Python starts lazily on the first call (about a second).
final class YTDLPService: @unchecked Sendable {
    static let shared = YTDLPService()

    private init() {}

    // MARK: - Extraction

    /// Resolves a page URL into media metadata. For playlists, the first entry is resolved.
    /// `id` lets the caller stop the run through `cancel(id:)` (the run then ends with code 130).
    func extract(url: URL, id: String? = nil) async throws -> MediaInfo {
        var current = url
        for _ in 0..<2 {
            let output = try await run(["-J", "--no-playlist", "--no-warnings", "-I", "1", current.absoluteString], id: id)
            if output.code == 130 { throw CancellationError() }
            guard output.code == 0 else { throw failure(from: output) }

            let info: MediaInfo
            do {
                info = try MediaInfo(jsonData: Data(output.stdout.utf8))
            } catch let error as MediaInfoError {
                throw error
            } catch {
                throw MediaInfoError.invalidJSON
            }
            if info.hasDRM { throw MediaInfoError.drmProtected }
            if info.isPlaylist {
                guard let next = info.entries.first?.url else { throw MediaInfoError.playlistEmpty }
                current = next
                continue
            }
            guard !info.formats.isEmpty else {
                throw MediaError.friendly("Для этой ссылки не нашлось доступных форматов.")
            }
            return info
        }
        throw MediaInfoError.playlistEmpty
    }

    // MARK: - Downloading

    /// Downloads a single format (`-f formatID`) into `directory` and returns the saved file.
    /// yt-dlp itself does the transfer, so its retries, throttling workarounds, HLS handling and
    /// fragment reassembly apply. FFmpeg is never required because every format is a single
    /// file; muxing of separate tracks happens afterwards in `MediaMerger`.
    func downloadTrack(
        url: URL,
        formatID: String,
        into directory: URL,
        jobID: UUID,
        trackIndex: Int,
        onProgress: @escaping (TrackProgress) -> Void
    ) async throws -> URL {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let runID = "\(jobID.uuidString)-\(trackIndex)"
        let outputTemplate = directory.appendingPathComponent("media.%(ext)s").path
        let arguments = [
            "--newline", "--no-colors", "--no-playlist", "--no-warnings", "-I", "1",
            "--progress-template",
            "download:\(TrackProgress.linePrefix)%(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s",
            "-f", formatID,
            "-o", outputTemplate,
            url.absoluteString,
        ]

        let output = try await run(arguments, id: runID) { line, isError in
            guard !isError, let progress = TrackProgress.parse(line) else { return }
            onProgress(progress)
        }
        if output.code == 130 { throw CancellationError() }
        guard output.code == 0 else { throw failure(from: output) }

        let files = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let candidates = files.filter { file in
            let name = file.lastPathComponent
            guard name.hasPrefix("media.") else { return false }
            let ext = file.pathExtension.lowercased()
            guard !["part", "ytdl", "temp", "tmp", "json"].contains(ext) else { return false }
            return fileSize(file) > 0
        }
        guard let file = candidates.max(by: { fileSize($0) < fileSize($1) }) else {
            throw MediaError.noFile
        }
        return file
    }

    /// Stops the yt-dlp run(s) with the given id. The runs return with exit code 130.
    func cancel(id: String) {
        YTDLP.shared.cancel(id: id)
    }

    /// Stops the yt-dlp process(es) belonging to a job. The runs return with exit code 130.
    func cancel(jobID: UUID) {
        YTDLP.shared.cancel(id: "\(jobID.uuidString)-0")
        YTDLP.shared.cancel(id: "\(jobID.uuidString)-1")
    }

    // MARK: - Maintenance

    func versions() async -> [String: String] {
        do {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: String], Error>) in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        continuation.resume(returning: try YTDLP.shared.versions())
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch {
            return [:]
        }
    }

    /// Removes yt-dlp's cache (downloaded player scripts, solved challenges, etc.).
    func clearCache() {
        let fileManager = FileManager.default
        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? fileManager.removeItem(at: caches.appendingPathComponent("yt-dlp-apple", isDirectory: true))
    }

    // MARK: - Plumbing

    private func run(
        _ arguments: [String],
        id: String? = nil,
        onLine: ((String, Bool) -> Void)? = nil
    ) async throws -> YTDLP.Output {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<YTDLP.Output, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let output = try YTDLP.shared.run(arguments, id: id, onLine: onLine)
                    continuation.resume(returning: output)
                } catch {
                    continuation.resume(throwing: MediaError.friendly(ErrorMessages.friendly("\(error)")))
                }
            }
        }
    }

    private func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    private func failure(from output: YTDLP.Output) -> Error {
        let raw: String
        if let message = output.errorMessage, !message.isEmpty {
            raw = message
        } else if !output.stderr.isEmpty {
            raw = output.stderr
        } else {
            raw = "yt-dlp завершился с кодом \(output.code)"
        }
        return MediaError.friendly(ErrorMessages.friendly(raw))
    }
}
