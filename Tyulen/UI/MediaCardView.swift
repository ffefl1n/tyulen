import Foundation
import SwiftUI
import TyulenCore

/// Poster + title + a few facts about the analyzed media.
@MainActor struct MediaCardView: View {
    let info: MediaInfo
    var kind: MediaKind = .video

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ThumbnailView(url: info.thumbnailURL, kind: kind)
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(info.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                if let uploader = info.uploader, !uploader.isEmpty {
                    Text(uploader)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(Fmt.siteName(info.extractor))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    let clock = Fmt.clock(info.duration)
                    if !clock.isEmpty {
                        Text(clock)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }
}

/// AsyncImage with a colored placeholder that stays visible until the poster loads.
@MainActor struct ThumbnailView: View {
    let url: URL?
    let kind: MediaKind

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.38), Color.accentColor.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: kind == .audio ? "music.note" : "film")
                .font(.title3)
                .foregroundStyle(Color.accentColor.opacity(0.8))
            if let url {
                AsyncImage(url: url, transaction: Transaction(animation: .easeIn(duration: 0.2))) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    } else {
                        Color.clear
                    }
                }
            }
        }
        .clipped()
    }
}

/// One selectable quality row with a radio-style checkmark.
@MainActor struct OptionRow: View {
    let option: DownloadOption
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(.tertiaryLabel))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var details: String {
        var parts: [String] = []
        if option.kind == .video {
            if let video = option.videoCodec {
                var line = video
                if let audio = option.audioCodec {
                    line += " + \(audio)"
                    if let kbps = option.audioBitrateKbps {
                        line += " \(kbps) кбит/с"
                    }
                }
                parts.append(line)
            } else {
                parts.append("Видео \(option.container.uppercased())")
            }
        } else {
            if let audio = option.audioCodec {
                parts.append(audio)
            }
            if let kbps = option.audioBitrateKbps {
                parts.append("\(kbps) кбит/с")
            }
            if parts.isEmpty {
                parts.append("Аудио")
            }
        }
        parts.append(option.container.uppercased())
        if let bytes = option.expectedBytes, bytes > 0 {
            parts.append("≈ \(Fmt.bytes(bytes))")
        }
        return parts.joined(separator: " · ")
    }
}

/// Inline error message with an icon.
@MainActor struct ErrorBanner: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(
            Color.orange.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}
