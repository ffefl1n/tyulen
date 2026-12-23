import Foundation

/// One progress line printed by yt-dlp through:
///
///     --progress-template "download:__PROG__ %(progress.downloaded_bytes)s %(progress.total_bytes)s
///                          %(progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s"
///
/// Missing values are printed as `NA` (or `None`), so every field except `downloaded` is optional.
public struct TrackProgress: Sendable, Equatable {
    public let downloaded: Int64
    /// Exact total when the server sent Content-Length, otherwise the estimate.
    public let total: Int64?
    /// Bytes per second.
    public let speed: Double?
    /// Seconds remaining.
    public let eta: Int?

    public init(downloaded: Int64, total: Int64?, speed: Double?, eta: Int?) {
        self.downloaded = downloaded
        self.total = total
        self.speed = speed
        self.eta = eta
    }

    public static let linePrefix = "__PROG__ "

    public static func parse(_ line: String) -> TrackProgress? {
        // Progress lines can be preceded by other text on the same physical line in some
        // situations; only the part after the marker matters.
        guard let range = line.range(of: "__PROG__") else { return nil }
        let payload = line[range.upperBound...]
        let parts = payload.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard parts.count >= 4 else { return nil }

        func number(_ index: Int) -> Double? {
            guard index < parts.count else { return nil }
            let token = parts[index]
            guard token != "NA", token != "None", token != "N/A", token.lowercased() != "nan" else { return nil }
            guard let value = Double(token), value.isFinite else { return nil }
            return value
        }

        guard let downloaded = number(0), downloaded >= 0 else { return nil }
        let total = (number(1) ?? number(2)).flatMap { $0 > 0 ? Int64($0) : nil }
        let speed = number(3).flatMap { $0 > 0 ? $0 : nil }
        let eta = number(4).flatMap { $0 >= 0 && $0 < 86_400 ? Int($0.rounded()) : nil }
        return TrackProgress(downloaded: Int64(downloaded), total: total, speed: speed, eta: eta)
    }

    /// 0…1 when the total size is known.
    public var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, max(0, Double(downloaded) / Double(total)))
    }
}
