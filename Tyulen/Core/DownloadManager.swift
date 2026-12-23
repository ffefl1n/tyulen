import Foundation
import Combine
import TyulenCore

struct DownloadRequest: Equatable {
    let sourceURL: URL
    let title: String
    let uploader: String?
    let thumbnailURL: URL?
    let duration: Double?
    let option: DownloadOption

    var kind: MediaKind { option.kind }
}

enum JobPhase: Equatable {
    case queued
    case downloading
    case merging
    case savingToPhotos
    case failed
    case cancelled
}

struct DownloadJob: Identifiable, Equatable {
    let id: UUID
    let request: DownloadRequest
    var phase: JobPhase = .queued
    /// 0…1, or nil while the total size is unknown.
    var progress: Double?
    /// Short status line, e.g. "Видео · 1,2 МБ/с · осталось 0:42".
    var note: String?
    var errorMessage: String?
    var createdAt = Date()

    var isActive: Bool {
        switch phase {
        case .queued, .downloading, .merging, .savingToPhotos: return true
        case .failed, .cancelled: return false
        }
    }
}

/// Serial download queue: resolve once (in HomeView), then each job downloads its track(s),
/// muxes them on-device if needed and moves the finished file into Documents/Downloads.
@MainActor
final class DownloadManager: ObservableObject {
    @Published private(set) var jobs: [DownloadJob] = []

    /// Called when something worth a toast happens (finished, failed, saved to Photos, …).
    var onToast: ((String) -> Void)?

    private let library: LibraryStore
    private let fileManager = FileManager.default
    private let workRoot: URL

    private var queue: [UUID] = []
    private var cancelRequested = Set<UUID>()
    private var runnerTask: Task<Void, Never>?

    init(library: LibraryStore) {
        self.library = library
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TyulenWork", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        workRoot = root
        cleanupWorkDirectory()
    }

    var activeCount: Int {
        jobs.filter(\.isActive).count
    }

    // MARK: - Public API

    func enqueue(info: MediaInfo, option: DownloadOption, sourceURL: URL) {
        let request = DownloadRequest(
            sourceURL: sourceURL,
            title: info.title,
            uploader: info.uploader,
            thumbnailURL: info.thumbnailURL,
            duration: info.duration,
            option: option
        )
        let job = DownloadJob(id: UUID(), request: request)
        jobs.append(job)
        queue.append(job.id)
        pump()
    }

    func cancel(_ id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        switch jobs[index].phase {
        case .queued:
            queue.removeAll { $0 == id }
            jobs.remove(at: index)
        case .downloading:
            cancelRequested.insert(id)
            YTDLPService.shared.cancel(jobID: id)
            // The running pipeline notices, cleans up and removes the job itself.
        case .merging, .savingToPhotos:
            // These steps finish very quickly and cannot be interrupted safely; ignore.
            break
        case .failed, .cancelled:
            jobs.remove(at: index)
        }
    }

    func retry(_ id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), !jobs[index].isActive else { return }
        cancelRequested.remove(id)
        updateJob(id) { job in
            job.phase = .queued
            job.progress = nil
            job.note = nil
            job.errorMessage = nil
        }
        if !queue.contains(id) { queue.append(id) }
        pump()
    }

    func dismiss(_ id: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), !jobs[index].isActive else { return }
        jobs.remove(at: index)
    }

    func clearTemporaryFiles() {
        guard activeCount == 0 else { return }
        cleanupWorkDirectory()
    }

    // MARK: - Queue

    private func pump() {
        guard runnerTask == nil else { return }
        while !queue.isEmpty {
            let id = queue.removeFirst()
            guard let job = jobs.first(where: { $0.id == id }), job.phase == .queued else { continue }
            updateJob(id) { job in
                job.phase = .downloading
                job.note = "Подготовка…"
            }
            runnerTask = Task { [weak self] in
                guard let self else { return }
                await self.execute(jobID: id)
                self.runnerTask = nil
                self.pump()
            }
            return
        }
    }

    // MARK: - Pipeline

    private func execute(jobID: UUID) async {
        guard let job = jobs.first(where: { $0.id == jobID }) else { return }
        let request = job.request
        let option = request.option
        let workDirectory = workRoot.appendingPathComponent(jobID.uuidString, isDirectory: true)
        try? fileManager.removeItem(at: workDirectory)

        defer {
            try? fileManager.removeItem(at: workDirectory)
            cancelRequested.remove(jobID)
        }

        do {
            let weights = trackWeights(option)
            var completedWeight = 0.0
            var files: [URL] = []

            for (index, track) in option.tracks.enumerated() {
                if cancelRequested.contains(jobID) { throw CancellationError() }
                let trackDirectory = workDirectory.appendingPathComponent("track\(index)", isDirectory: true)
                let base = completedWeight
                let weight = weights[index]

                updateJob(jobID) { job in
                    job.phase = .downloading
                    job.note = self.downloadNote(option: option, trackIndex: index)
                }

                let file = try await YTDLPService.shared.downloadTrack(
                    url: request.sourceURL,
                    formatID: track.formatID,
                    into: trackDirectory,
                    jobID: jobID,
                    trackIndex: index,
                    onProgress: { [weak self] progress in
                        Task { @MainActor [weak self] in
                            self?.applyProgress(
                                jobID: jobID,
                                progress: progress,
                                base: base,
                                weight: weight,
                                trackExpected: track.expectedBytes,
                                option: option,
                                trackIndex: index
                            )
                        }
                    }
                )
                files.append(file)
                completedWeight += weight
            }

            if cancelRequested.contains(jobID) { throw CancellationError() }
            // From here on the job is finishing (merge + save + Photos); cancel is no longer offered.
            cancelRequested.remove(jobID)

            var item = try await finalize(jobID: jobID, request: request, files: files)

            if request.kind == .video,
               UserDefaults.standard.bool(forKey: SettingsKeys.autoSaveVideoToPhotos) {
                updateJob(jobID) { job in
                    job.phase = .savingToPhotos
                    job.progress = 1
                    job.note = "Сохранение в Фото…"
                }
                do {
                    try await PhotoSaver.saveVideo(at: library.fileURL(for: item))
                    item.savedToPhotos = true
                } catch {
                    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    onToast?("Видео скачано, но не сохранено в Фото. \(message)")
                }
            }

            library.add(item)
            jobs.removeAll { $0.id == jobID }
            onToast?("Готово: \(Fmt.short(request.title, limit: 32))")
        } catch is CancellationError {
            jobs.removeAll { $0.id == jobID }
            onToast?("Загрузка отменена")
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            updateJob(jobID) { job in
                job.phase = .failed
                job.note = nil
                job.progress = nil
                job.errorMessage = message
            }
            onToast?("Не удалось скачать")
        }
    }

    private func finalize(jobID: UUID, request: DownloadRequest, files: [URL]) async throws -> LibraryItem {
        let option = request.option
        let downloads = try LibraryStore.downloadsDirectory()
        let existingNames = Set((try? fileManager.contentsOfDirectory(atPath: downloads.path)) ?? [])
        let baseName = FilenameBuilder.baseName(title: request.title, option: option)

        func nameExists(_ name: String) -> Bool {
            existingNames.contains(name) || fileManager.fileExists(atPath: downloads.appendingPathComponent(name).path)
        }

        let finalURL: URL
        let container: String

        if option.needsMerge {
            guard files.count == 2 else { throw MediaMergerError.missingTrack }
            updateJob(jobID) { job in
                job.phase = .merging
                job.progress = 1
                job.note = "Объединение видео и звука…"
            }
            container = "mp4"
            let name = FilenameBuilder.uniqueName(base: baseName, ext: container, exists: nameExists)
            let output = downloads.appendingPathComponent(name)
            try await MediaMerger.merge(video: files[0], audio: files[1], to: output)
            finalURL = output
        } else {
            guard let source = files.first else { throw MediaError.noFile }
            let ext = option.container.lowercased()
            container = ext
            let name = FilenameBuilder.uniqueName(base: baseName, ext: ext, exists: nameExists)
            let output = downloads.appendingPathComponent(name)

            if option.kind == .audio && ext == "m4a" {
                // yt-dlp writes DASH/fragmented M4A (YouTube, SoundCloud HLS) that only some
                // players accept. Re-wrap it into a regular M4A when AVFoundation can.
                updateJob(jobID) { job in
                    job.phase = .merging
                    job.progress = 1
                    job.note = "Подготовка M4A…"
                }
                if await MediaMerger.normalizeAudio(source: source, to: output) {
                    finalURL = output
                } else {
                    try? fileManager.removeItem(at: output)
                    try moveOrCopy(from: source, to: output)
                    finalURL = output
                }
            } else {
                try moveOrCopy(from: source, to: output)
                finalURL = output
            }
        }

        let size = ((try? fileManager.attributesOfItem(atPath: finalURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? fileManager.removeItem(at: finalURL)
            throw MediaMergerError.exportFailed("получился пустой файл")
        }

        return LibraryItem(
            id: UUID(),
            title: request.title,
            uploader: request.uploader,
            kind: request.kind,
            qualityTitle: option.title,
            container: container,
            fileName: finalURL.lastPathComponent,
            fileSize: size,
            duration: request.duration,
            sourceURL: request.sourceURL,
            thumbnailURL: request.thumbnailURL,
            addedAt: Date(),
            savedToPhotos: false
        )
    }

    // MARK: - Progress

    private func downloadNote(option: DownloadOption, trackIndex: Int) -> String {
        if option.tracks.count > 1 {
            return "\(option.title) · \(trackIndex == 0 ? "видео" : "звук")"
        }
        return option.kind == .audio ? "Аудио" : "Видео \(option.title)"
    }

    private func applyProgress(
        jobID: UUID,
        progress: TrackProgress,
        base: Double,
        weight: Double,
        trackExpected: Int64?,
        option: DownloadOption,
        trackIndex: Int
    ) {
        let denominator = progress.total ?? trackExpected
        let fraction: Double?
        if let denominator, denominator > 0 {
            fraction = min(1, max(0, Double(progress.downloaded) / Double(denominator)))
        } else {
            fraction = nil
        }

        var parts: [String] = []
        if option.tracks.count > 1 {
            parts.append("\(option.title) · \(trackIndex == 0 ? "видео" : "звук")")
        } else {
            parts.append(option.kind == .audio ? "Аудио" : "Видео \(option.title)")
        }
        if let speed = progress.speed, speed > 0 {
            parts.append(Fmt.speed(speed))
        }
        if let eta = progress.eta, eta >= 0 {
            parts.append("осталось \(Fmt.clock(Double(eta)))")
        } else if fraction == nil, progress.downloaded > 0 {
            parts.append(Fmt.bytes(progress.downloaded))
        }

        updateJob(jobID) { job in
            if let fraction {
                job.progress = min(1, max(0, base + weight * fraction))
            }
            job.note = parts.joined(separator: " · ")
        }
    }

    private func trackWeights(_ option: DownloadOption) -> [Double] {
        let count = option.tracks.count
        guard count > 1 else { return [1] }
        let sizes = option.tracks.map { Double($0.expectedBytes ?? 0) }
        let total = sizes.reduce(0, +)
        if total > 0 {
            let weights = sizes.map { $0 > 0 ? $0 / total : 0 }
            let sum = weights.reduce(0, +)
            if sum > 0 { return weights.map { $0 / sum } }
        }
        return Array(repeating: 1.0 / Double(count), count: count)
    }

    // MARK: - Helpers

    private func updateJob(_ id: UUID, _ mutate: (inout DownloadJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        var copy = jobs
        mutate(&copy[index])
        jobs = copy
    }

    private func moveOrCopy(from source: URL, to destination: URL) throws {
        do {
            try fileManager.moveItem(at: source, to: destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            try fileManager.copyItem(at: source, to: destination)
            try? fileManager.removeItem(at: source)
        }
    }

    private func cleanupWorkDirectory() {
        guard let contents = try? fileManager.contentsOfDirectory(at: workRoot, includingPropertiesForKeys: nil) else {
            return
        }
        for item in contents {
            try? fileManager.removeItem(at: item)
        }
    }
}
