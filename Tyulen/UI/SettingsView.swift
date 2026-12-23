import Foundation
import SwiftUI
import UIKit
import TyulenCore

@MainActor struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var library: LibraryStore

    @AppStorage(SettingsKeys.autoSaveVideoToPhotos) private var autoSaveToPhotos = false
    @State private var versions: [String: String] = [:]
    @State private var loadingVersions = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $autoSaveToPhotos) {
                        Label("Сохранять видео в «Фото»", systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text("Сохранение")
                } footer: {
                    Text("После скачивания видео автоматически добавляется в медиатеку «Фото». При первом сохранении iOS запросит разрешение. Аудио в «Фото» не сохраняется.")
                }

                Section {
                    Button {
                        openFilesApp()
                    } label: {
                        Label("Открыть папку «Загрузки»", systemImage: "folder")
                    }

                    Button {
                        downloads.clearTemporaryFiles()
                        YTDLPService.shared.clearCache()
                        app.showToast("Временные файлы и кэш очищены")
                    } label: {
                        Label("Очистить временные файлы и кэш", systemImage: "sparkles")
                    }
                    .disabled(downloads.activeCount > 0)
                } header: {
                    Text("Файлы")
                } footer: {
                    Text(storageSummary + " Готовые файлы видны в приложении «Файлы» → «Тюлень» → Downloads.")
                }

                Section {
                    if loadingVersions {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Запуск встроенного yt-dlp…")
                                .foregroundStyle(.secondary)
                        }
                    } else if versions.isEmpty {
                        Text("Не удалось получить версии компонентов.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(orderedVersionKeys, id: \.self) { key in
                            HStack {
                                Text(versionLabel(key))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(versions[key] ?? "")
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                } header: {
                    Text("Встроенный загрузчик")
                } footer: {
                    Text("Тюлень работает на yt-dlp, встроенном прямо в приложение. Чтобы приложение понимало новые изменения сайтов, обновите пакет ytdlp-apple в проекте и пересоберите приложение.")
                }

                Section {
                    Text("Тюлень не обходит DRM-защиту и не скачивает защищённый контент. Скачивайте только те видео и музыку, которые вы вправе сохранить, и уважайте авторские права и правила сайтов.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Link(destination: URL(string: "https://github.com/yt-dlp/yt-dlp")!) {
                        Label("yt-dlp на GitHub", systemImage: "arrow.up.right.square")
                    }
                    Link(destination: URL(string: "https://github.com/Catlyn-Lab/ytdlp-apple")!) {
                        Label("ytdlp-apple на GitHub", systemImage: "arrow.up.right.square")
                    }
                } header: {
                    Text("О приложении")
                } footer: {
                    Text("Тюлень \(appVersion) · Только для личного использования.")
                }
            }
            .navigationTitle("Настройки")
            .task {
                let result = await YTDLPService.shared.versions()
                await MainActor.run {
                    versions = result
                    loadingVersions = false
                }
            }
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var storageSummary: String {
        let count = library.items.count
        guard count > 0 else { return "Скачанных файлов пока нет." }
        let total = library.items.reduce(Int64(0)) { $0 + $1.fileSize }
        let word: String
        let mod10 = count % 10
        let mod100 = count % 100
        if mod10 == 1 && mod100 != 11 {
            word = "файл"
        } else if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            word = "файла"
        } else {
            word = "файлов"
        }
        return "В «Загрузках» \(count) \(word) на \(Fmt.bytes(total))."
    }

    private var orderedVersionKeys: [String] {
        let order = ["yt_dlp", "python", "ytdlp_apple"]
        let known = order.filter { versions[$0] != nil }
        let rest = versions.keys.filter { !order.contains($0) }.sorted()
        return known + rest
    }

    private func versionLabel(_ key: String) -> String {
        switch key {
        case "yt_dlp": return "yt-dlp"
        case "python": return "Python"
        case "ytdlp_apple": return "ytdlp-apple"
        default: return key
        }
    }

    private func openFilesApp() {
        guard let downloadsDirectory = try? LibraryStore.downloadsDirectory() else { return }
        let encoded = downloadsDirectory.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? downloadsDirectory.path
        guard let url = URL(string: "shareddocuments://\(encoded)") else { return }
        UIApplication.shared.open(url, options: [:]) { success in
            guard !success else { return }
            Task { @MainActor in
                app.showToast("Откройте вручную: «Файлы» → «Тюлень» → Downloads")
            }
        }
    }
}
