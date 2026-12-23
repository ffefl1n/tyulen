import Foundation
import SwiftUI
import TyulenCore

@MainActor struct DownloadsView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var library: LibraryStore

    @State private var previewItem: LibraryItem?
    @State private var pendingDelete: LibraryItem?

    private var activeJobs: [DownloadJob] {
        downloads.jobs.filter(\.isActive)
    }

    private var failedJobs: [DownloadJob] {
        downloads.jobs.filter { !$0.isActive }
    }

    var body: some View {
        NavigationStack {
            Group {
                if activeJobs.isEmpty && failedJobs.isEmpty && library.items.isEmpty {
                    emptyState
                } else {
                    contentList
                }
            }
            .navigationTitle("Загрузки")
            .sheet(item: $previewItem) { item in
                QuickLookPreview(url: library.fileURL(for: item))
                    .ignoresSafeArea()
            }
            .confirmationDialog(
                "Удалить файл?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { item in
                Button("Удалить", role: .destructive) {
                    library.delete(item)
                    pendingDelete = nil
                    app.showToast("Файл удалён")
                }
                Button("Отмена", role: .cancel) {
                    pendingDelete = nil
                }
            } message: { item in
                Text("«\(item.title)» будет удалён из папки «Загрузки».")
            }
        }
    }

    // MARK: - Content

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Пока ничего нет", systemImage: "tray")
        } description: {
            Text("Вставьте ссылку на вкладке «Скачать» — готовые файлы появятся здесь и в приложении «Файлы» → «Тюлень» → Downloads.")
        }
        .background(Color(.systemGroupedBackground))
    }

    private var contentList: some View {
        List {
            if !activeJobs.isEmpty {
                Section("Скачивается") {
                    ForEach(activeJobs) { job in
                        ActiveJobRow(job: job) {
                            downloads.cancel(job.id)
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 10, trailing: 14))
                    }
                }
            }

            if !failedJobs.isEmpty {
                Section("Не удалось скачать") {
                    ForEach(failedJobs) { job in
                        FailedJobRow(
                            job: job,
                            onRetry: { downloads.retry(job.id) },
                            onDismiss: { downloads.dismiss(job.id) }
                        )
                        .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    }
                }
            }

            Section {
                if library.items.isEmpty {
                    Text("Готовые файлы появятся здесь.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(library.items) { item in
                        Button {
                            previewItem = item
                        } label: {
                            LibraryRow(item: item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                previewItem = item
                            } label: {
                                Label("Открыть", systemImage: "eye")
                            }
                            if item.kind == .video {
                                Button {
                                    saveToPhotos(item)
                                } label: {
                                    Label(item.savedToPhotos ? "Сохранить в «Фото» ещё раз" : "Сохранить в «Фото»",
                                          systemImage: "square.and.arrow.down")
                                }
                            }
                            ShareLink(item: library.fileURL(for: item)) {
                                Label("Поделиться", systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive) {
                                pendingDelete = item
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = item
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                            if item.kind == .video {
                                Button {
                                    saveToPhotos(item)
                                } label: {
                                    Label("В Фото", systemImage: "photo")
                                }
                                .tint(.green)
                            }
                        }
                    }
                }
            } header: {
                Text(library.items.isEmpty ? "Файлы" : "Файлы · \(library.items.count)")
            } footer: {
                Text("Файлы лежат в приложении «Файлы» → «Тюлень» → Downloads. Нажмите на строку, чтобы открыть предпросмотр. Удаление здесь удаляет и сам файл.")
            }
        }
        .listStyle(.insetGrouped)
    }

    private func saveToPhotos(_ item: LibraryItem) {
        let url = library.fileURL(for: item)
        Task {
            do {
                try await PhotoSaver.saveVideo(at: url)
                library.setSavedToPhotos(true, for: item.id)
                app.showToast("Сохранено в «Фото»")
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                app.showToast(message)
            }
        }
    }
}

// MARK: - Rows

@MainActor private struct ActiveJobRow: View {
    let job: DownloadJob
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                ThumbnailView(url: job.request.thumbnailURL, kind: job.request.kind)
                    .frame(width: 66, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(job.request.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!canCancel)
                .opacity(canCancel ? 1 : 0.3)
                .accessibilityLabel("Отменить загрузку")
            }

            if job.phase == .downloading, let progress = job.progress {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
            }

            if let note = job.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private var canCancel: Bool {
        job.phase == .queued || job.phase == .downloading
    }

    private var subtitle: String {
        let option = job.request.option
        let kind = option.kind == .video ? "Видео" : "Аудио"
        var line = "\(kind) · \(option.title)"
        if option.needsMerge {
            line += " · видео + звук"
        }
        return line
    }
}

@MainActor private struct FailedJobRow: View {
    let job: DownloadJob
    let onRetry: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                ThumbnailView(url: job.request.thumbnailURL, kind: job.request.kind)
                    .frame(width: 66, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .opacity(0.75)

                VStack(alignment: .leading, spacing: 2) {
                    Text(job.request.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text("\(job.request.kind == .video ? "Видео" : "Аудио") · \(job.request.option.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Text(job.errorMessage ?? (job.phase == .cancelled ? "Загрузка отменена." : "Неизвестная ошибка."))
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    onRetry()
                } label: {
                    Label("Повторить", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(role: .destructive) {
                    onDismiss()
                } label: {
                    Label("Убрать", systemImage: "trash")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }
        }
        .padding(.vertical, 2)
    }
}

@MainActor private struct LibraryRow: View {
    let item: LibraryItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ThumbnailView(url: item.thumbnailURL, kind: item.kind)
                .frame(width: 84, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.3), lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let uploader = item.uploader, !uploader.isEmpty {
                    Text(uploader)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                if item.savedToPhotos && item.kind == .video {
                    HStack(spacing: 4) {
                        Image(systemName: "photo.fill")
                        Text("Сохранено в «Фото»")
                    }
                    .font(.caption2)
                    .foregroundStyle(.green)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 6)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private var details: String {
        var parts: [String] = []
        if item.kind == .video {
            parts.append(item.qualityTitle)
            parts.append(item.container.uppercased())
        } else {
            parts.append(item.qualityTitle)
        }
        if item.fileSize > 0 {
            parts.append(Fmt.bytes(item.fileSize))
        }
        parts.append(Fmt.day(item.addedAt))
        return parts.joined(separator: " · ")
    }
}
