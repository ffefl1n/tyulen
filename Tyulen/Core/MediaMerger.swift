import Foundation
import AVFoundation
import CoreMedia

enum MediaMergerError: LocalizedError {
    case missingTrack
    case invalidMedia
    case exportUnavailable
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingTrack:
            return "В скачанном файле не нашлась нужная дорожка (видео или звук)."
        case .invalidMedia:
            return "Скачанный файл повреждён или не является медиафайлом."
        case .exportUnavailable:
            return "iOS не смог объединить видео и звук: формат не поддерживается."
        case .exportFailed(let message):
            return "Не удалось обработать медиафайл: \(message)"
        }
    }
}

/// On-device media finishing with AVFoundation, without ffmpeg:
/// * `merge` muxes a video-only MP4 and an audio-only M4A into one MP4 (passthrough, no re-encode);
/// * `normalizeAudio` rewrites a fragmented/DASH M4A (YouTube, SoundCloud HLS) into a regular M4A.
enum MediaMerger {
    static func merge(video: URL, audio: URL, to output: URL) async throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: output)

        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        let composition = AVMutableComposition()

        do {
            guard let sourceVideo = try await videoAsset.loadTracks(withMediaType: .video).first,
                  let sourceAudio = try await audioAsset.loadTracks(withMediaType: .audio).first,
                  let targetVideo = try composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                  ),
                  let targetAudio = try composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                  )
            else {
                throw MediaMergerError.missingTrack
            }

            let videoDuration = try await videoAsset.load(.duration)
            let audioDuration = try await audioAsset.load(.duration)
            guard videoDuration.isValid, audioDuration.isValid,
                  videoDuration.seconds.isFinite, audioDuration.seconds.isFinite,
                  videoDuration.seconds > 0, audioDuration.seconds > 0
            else {
                throw MediaMergerError.invalidMedia
            }

            try targetVideo.insertTimeRange(
                CMTimeRange(start: .zero, duration: videoDuration),
                of: sourceVideo,
                at: .zero
            )
            // Trim trailing audio beyond the end of the video, if any.
            let audioRange = CMTimeRange(start: .zero, duration: CMTimeMinimum(audioDuration, videoDuration))
            try targetAudio.insertTimeRange(audioRange, of: sourceAudio, at: .zero)
            targetVideo.preferredTransform = try await sourceVideo.load(.preferredTransform)
        } catch let error as MediaMergerError {
            throw error
        } catch {
            throw MediaMergerError.exportFailed(error.localizedDescription)
        }

        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw MediaMergerError.exportUnavailable
        }
        do {
            try await runExport(export, to: output, as: .mp4)
        } catch {
            try? fileManager.removeItem(at: output)
            throw error
        }

        let size = ((try? fileManager.attributesOfItem(atPath: output.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? fileManager.removeItem(at: output)
            throw MediaMergerError.exportFailed("получился пустой файл")
        }
    }

    /// Rewrites an audio-only download into a regular M4A. Returns `true` when `output` was
    /// written, `false` (leaving no partial file) when it could not be done — the caller then
    /// keeps the original download untouched.
    static func normalizeAudio(source: URL, to output: URL) async -> Bool {
        let fileManager = FileManager.default
        // Passthrough is instant and lossless; AppleM4A re-encodes to AAC and works for anything
        // AVFoundation can read, so it is the safety net.
        let presets = [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A]
        for preset in presets {
            guard let export = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: preset) else {
                continue
            }
            do {
                try await runExport(export, to: output, as: .m4a)
                let size = ((try? fileManager.attributesOfItem(atPath: output.path))?[.size] as? NSNumber)?.int64Value ?? 0
                if size > 0 { return true }
            } catch {
                // Try the next preset.
            }
            try? fileManager.removeItem(at: output)
        }
        return false
    }

    // MARK: - Export helper

    private static func runExport(_ export: AVAssetExportSession, to output: URL, as fileType: AVFileType) async throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: output)
        try fileManager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)

        if #available(iOS 18.0, *) {
            do {
                try await export.export(to: output, as: fileType)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw MediaMergerError.exportFailed(error.localizedDescription)
            }
        } else {
            export.outputURL = output
            export.outputFileType = fileType
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                export.exportAsynchronously {
                    switch export.status {
                    case .completed:
                        continuation.resume()
                    case .cancelled:
                        continuation.resume(throwing: CancellationError())
                    default:
                        let message = export.error?.localizedDescription ?? "код \(export.status.rawValue)"
                        continuation.resume(throwing: MediaMergerError.exportFailed(message))
                    }
                }
            }
        }
    }
}
