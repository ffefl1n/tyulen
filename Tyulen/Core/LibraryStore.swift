import Foundation
import Combine
import TyulenCore

/// A finished download. The media file lives in Documents/Downloads (visible in the Files app);
/// this record is stored in Application Support so it survives relaunches.
struct LibraryItem: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var uploader: String?
    var kind: MediaKind
    var qualityTitle: String
    var container: String
    var fileName: String
    var fileSize: Int64
    var duration: Double?
    var sourceURL: URL?
    var thumbnailURL: URL?
    var addedAt: Date
    var savedToPhotos: Bool
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []

    private let fileManager = FileManager.default
    private let indexURL: URL

    static func downloadsDirectory() throws -> URL {
        let fileManager = FileManager.default
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let directory = documents.appendingPathComponent("Downloads", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    init() {
        let support = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory
        let folder = support.appendingPathComponent("Tyulen", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        indexURL = folder.appendingPathComponent("library.json")
        load()
    }

    func fileURL(for item: LibraryItem) -> URL {
        let base = (try? Self.downloadsDirectory()) ?? fileManager.temporaryDirectory
        return base.appendingPathComponent(item.fileName)
    }

    func add(_ item: LibraryItem) {
        items.insert(item, at: 0)
        save()
    }

    func delete(_ item: LibraryItem) {
        try? fileManager.removeItem(at: fileURL(for: item))
        items.removeAll { $0.id == item.id }
        save()
    }

    func setSavedToPhotos(_ saved: Bool, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var copy = items
        copy[index].savedToPhotos = saved
        items = copy
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([LibraryItem].self, from: data)
        else { return }
        let base = (try? Self.downloadsDirectory()) ?? fileManager.temporaryDirectory
        // Drop records whose file was removed outside the app (Files app, storage cleanup).
        items = decoded.filter { fileManager.fileExists(atPath: base.appendingPathComponent($0.fileName).path) }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }
}
