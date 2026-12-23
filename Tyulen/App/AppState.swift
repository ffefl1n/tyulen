import Foundation
import SwiftUI

enum SettingsKeys {
    static let autoSaveVideoToPhotos = "autoSaveVideoToPhotos"
}

/// App-wide UI state that outlives individual screens: selected tab, toast messages and links
/// handed to us from outside (for example a Shortcuts automation opening tyulen://download?url=…).
@MainActor
final class AppState: ObservableObject {
    enum Tab: Hashable {
        case home
        case downloads
        case settings
    }

    struct Toast: Equatable {
        let id = UUID()
        let text: String
    }

    @Published var selectedTab: Tab = .home
    @Published var toast: Toast?
    @Published var pendingLink: String?

    let library: LibraryStore
    let downloads: DownloadManager

    private var toastTask: Task<Void, Never>?

    init() {
        let library = LibraryStore()
        let downloads = DownloadManager(library: library)
        self.library = library
        self.downloads = downloads
        downloads.onToast = { [weak self] text in
            self?.showToast(text)
        }
    }

    func showToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            toast = Toast(text: text)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self?.toast = nil
            }
        }
    }

    /// Handles `tyulen://download?url=<percent-encoded link>`.
    func handleIncoming(_ url: URL) {
        guard url.scheme?.lowercased() == "tyulen" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let link = components?.queryItems?.first(where: { $0.name == "url" })?.value, !link.isEmpty else {
            return
        }
        selectedTab = .home
        pendingLink = link
    }
}
