import Foundation
import Photos

enum PhotoSaverError: LocalizedError {
    case denied
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .denied:
            return "Нет доступа к «Фото». Разрешите добавление в Настройках приложения."
        case .failed(let message):
            return "Не удалось сохранить в «Фото»: \(message)"
        }
    }
}

enum PhotoSaver {
    /// Adds a downloaded video to the Photos library (requires NSPhotoLibraryAddUsageDescription).
    static func saveVideo(at url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoSaverError.denied
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: url, options: options)
            }
        } catch {
            throw PhotoSaverError.failed(error.localizedDescription)
        }
    }
}
