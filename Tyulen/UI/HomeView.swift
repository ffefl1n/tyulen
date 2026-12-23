import Foundation
import SwiftUI
import UIKit
import TyulenCore

/// State of the "Скачать" tab: the link field, the analysis request and the chosen quality.
@MainActor
final class HomeModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case analyzing
        case ready
    }

    @Published var link = ""
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var info: MediaInfo?
    /// The normalized URL that produced `info` (fallback when the extractor gives no webpage URL).
    @Published private(set) var analyzedURL: URL?
    @Published private(set) var selection: FormatSelection?
    @Published var kind: MediaKind = .video
    @Published var selectedOptionID: String?
    @Published var errorMessage: String?

    private var analysisTask: Task<Void, Never>?
    private var analysisRunID: String?

    var isAnalyzing: Bool { phase == .analyzing }
    var hasResult: Bool { info != nil && selection != nil }

    var options: [DownloadOption] {
        guard let selection else { return [] }
        return selection.options(for: kind)
    }

    var selectedOption: DownloadOption? {
        guard let selection, let id = selectedOptionID else { return nil }
        return selection.option(id: id)
    }

    /// True when the analyzed page offers both video and audio choices.
    var hasBothKinds: Bool {
        guard let selection else { return false }
        return !selection.videoOptions.isEmpty && !selection.audioOptions.isEmpty
    }

    // MARK: - Actions

    func analyze() {
        guard let url = URLNormalizer.normalize(link) else {
            reset()
            errorMessage = "Не похоже на ссылку. Вставьте адрес страницы с видео или аудио."
            return
        }
        startAnalysis(url: url)
    }

    func paste(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Буфер обмена пуст."
            return
        }
        link = trimmed
        analyze()
    }

    private func cancelAnalysis() {
        analysisTask?.cancel()
        if let runID = analysisRunID {
            YTDLPService.shared.cancel(id: runID)
        }
        analysisTask = nil
        analysisRunID = nil
    }

    /// User-initiated cancel: stops the request and returns to the idle state.
    func stopAnalysis() {
        cancelAnalysis()
        phase = .idle
    }

    func clearLink() {
        link = ""
        reset()
    }

    /// Drops the current result (and stops an analysis in flight).
    func reset() {
        cancelAnalysis()
        phase = .idle
        info = nil
        analyzedURL = nil
        selection = nil
        selectedOptionID = nil
        errorMessage = nil
    }

    /// Keeps the selected quality inside the currently shown kind.
    func ensureSelection() {
        if let current = selectedOption, current.kind == kind { return }
        selectedOptionID = options.first?.id
    }

    func select(option: DownloadOption) {
        selectedOptionID = option.id
    }

    // MARK: - Analysis

    private func startAnalysis(url: URL) {
        cancelAnalysis()
        info = nil
        analyzedURL = nil
        selection = nil
        selectedOptionID = nil
        errorMessage = nil
        phase = .analyzing

        let runID = "extract-\(UUID().uuidString)"
        analysisRunID = runID
        analysisTask = Task { [weak self] in
            do {
                let media = try await YTDLPService.shared.extract(url: url, id: runID)
                guard !Task.isCancelled, let self, self.analysisRunID == runID else { return }
                let formats = FormatSelector.options(for: media)
                guard !formats.isEmpty else {
                    self.phase = .idle
                    self.analysisRunID = nil
                    self.errorMessage = "Для этой ссылки нет форматов, которые можно скачать без ffmpeg. Чаще всего так бывает с DRM-защищёнными видео и с роликами только в VP9/AV1."
                    return
                }
                self.info = media
                self.analyzedURL = url
                self.selection = formats
                let defaultKind = formats.defaultKind ?? .video
                self.kind = defaultKind
                self.selectedOptionID = formats.options(for: defaultKind).first?.id
                self.phase = .ready
                self.analysisRunID = nil
            } catch is CancellationError {
                // Either the user pressed "Отменить" or a newer analysis replaced this one.
            } catch {
                guard let self, self.analysisRunID == runID else { return }
                self.phase = .idle
                self.analysisRunID = nil
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

@MainActor struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var downloads: DownloadManager
    @StateObject private var model = HomeModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    linkSection
                    if let error = model.errorMessage {
                        ErrorBanner(text: error)
                    }
                    if let info = model.info, let selection = model.selection {
                        MediaCardView(info: info, kind: model.kind)
                        optionsSection(selection: selection)
                    } else if !model.isAnalyzing {
                        hintsSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Тюлень")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let info = model.info, let option = model.selectedOption {
                    downloadBar(info: info, option: option)
                }
            }
        }
        .onChange(of: model.kind) { _, _ in
            model.ensureSelection()
        }
        .task(id: app.pendingLink) {
            await MainActor.run {
                guard let pending = app.pendingLink else { return }
                app.pendingLink = nil
                model.link = pending
                model.analyze()
            }
        }
    }

    // MARK: - Link

    private var linkSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ссылка на видео или аудио")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if model.hasResult {
                    Button("Сбросить") { model.clearLink() }
                        .font(.subheadline)
                        .disabled(model.isAnalyzing)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                TextField("https://…", text: $model.link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { model.analyze() }
                    .disabled(model.isAnalyzing)
                    .accessibilityLabel("Ссылка")
                if !model.link.isEmpty && !model.isAnalyzing {
                    Button {
                        model.clearLink()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Очистить ссылку")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 50)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.45), lineWidth: 1)
            )

            HStack(spacing: 10) {
                Button {
                    if let string = UIPasteboard.general.string {
                        model.paste(string)
                    } else {
                        app.showToast("Буфер обмена пуст")
                    }
                } label: {
                    Label("Вставить", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(model.isAnalyzing)

                if model.isAnalyzing {
                    Button(role: .cancel) {
                        model.stopAnalysis()
                    } label: {
                        Label("Отменить", systemImage: "xmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                } else {
                    Button {
                        model.analyze()
                    } label: {
                        Label("Анализировать", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if model.isAnalyzing {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Получаем информацию о видео…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
        }
    }

    // MARK: - Options

    @ViewBuilder
    private func optionsSection(selection: FormatSelection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.hasBothKinds {
                Picker("Что скачать", selection: $model.kind) {
                    Text("Видео").tag(MediaKind.video)
                    Text("Аудио").tag(MediaKind.audio)
                }
                .pickerStyle(.segmented)
            } else {
                Text(model.kind == .audio ? "Аудио" : "Видео")
                    .font(.headline)
                    .padding(.top, 4)
            }

            let options = model.options
            if options.isEmpty {
                Text("Для этого типа не нашлось подходящих форматов.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(options.indices, id: \.self) { index in
                        let option = options[index]
                        if index > 0 {
                            Divider()
                                .padding(.leading, 14)
                        }
                        OptionRow(
                            option: option,
                            isSelected: option.id == model.selectedOptionID
                        ) {
                            model.select(option: option)
                        }
                    }
                }
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }

            if let selected = model.selectedOption {
                Text(footnote(for: selected))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func footnote(for option: DownloadOption) -> String {
        if option.needsMerge {
            return "Видео и звук скачиваются отдельно и объединяются на устройстве — без потери качества."
        }
        if option.kind == .audio && option.container == "m4a" {
            return "Файл сохранится в «Файлы» → «Тюлень» → Downloads. При необходимости M4A перепаковывается для совместимости с плеерами."
        }
        return "Файл сохранится в «Файлы» → «Тюлень» → Downloads."
    }

    // MARK: - Hints

    private var hintsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            hintRow(
                icon: "play.rectangle.on.rectangle",
                title: "Много сайтов",
                text: "YouTube, SoundCloud, TikTok, Vimeo, Reddit, X и тысячи других сайтов, которые поддерживает yt-dlp."
            )
            hintRow(
                icon: "lock.shield",
                title: "Только свободный контент",
                text: "Видео с DRM-защитой не скачиваются и не обходятся. Скачивайте только то, что вправе сохранить."
            )
            hintRow(
                icon: "folder",
                title: "Всё на устройстве",
                text: "Никаких серверов: ссылка обрабатывается прямо на iPhone. Готовые файлы лежат в «Файлах», видео можно сразу сохранять в «Фото»."
            )
        }
        .padding(.top, 4)
    }

    private func hintRow(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    // MARK: - Download bar

    private func downloadBar(info: MediaInfo, option: DownloadOption) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(summaryTitle(option))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let details = summaryDetails(option) {
                        Text(details)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    guard let source = info.webpageURL ?? model.analyzedURL else { return }
                    downloads.enqueue(info: info, option: option, sourceURL: source)
                    app.selectedTab = .downloads
                    app.showToast("Добавлено в очередь загрузок")
                } label: {
                    Label("Скачать", systemImage: "arrow.down.to.line")
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private func summaryTitle(_ option: DownloadOption) -> String {
        let kind = option.kind == .video ? "Видео" : "Аудио"
        return "\(kind) · \(option.title)"
    }

    private func summaryDetails(_ option: DownloadOption) -> String? {
        var parts: [String] = []
        if let video = option.videoCodec, let audio = option.audioCodec {
            parts.append("\(video) + \(audio)")
        } else if let video = option.videoCodec {
            parts.append(video)
        } else if let audio = option.audioCodec {
            parts.append(audio)
        }
        if let bytes = option.expectedBytes, bytes > 0 {
            parts.append("≈ \(Fmt.bytes(bytes))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
