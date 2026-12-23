import Foundation

/// Turns whatever the user pasted (a bare link, a link without a scheme, or shared text
/// containing a link) into a clean http(s) URL.
public enum URLNormalizer {
    public static func normalize(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var candidate: String
        if let embedded = firstHTTPURL(in: trimmed) {
            candidate = embedded
        } else {
            // No "https://" in the text: use the first word that looks like a host/path,
            // so "youtu.be/abc" and "Look: youtu.be/abc" both work.
            guard let token = trimmed.split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .first(where: { $0.contains(".") })
            else { return nil }
            // Reject other schemes such as ftp://, magnet:, javascript:.
            guard !token.contains("://"), !token.lowercased().hasPrefix("magnet:"),
                  !token.lowercased().hasPrefix("javascript:"), !token.lowercased().hasPrefix("data:")
            else { return nil }
            candidate = "https://" + token
        }

        candidate = trimDecoration(candidate)
        guard !candidate.isEmpty, !candidate.contains(where: { $0.isWhitespace }) else { return nil }
        // URLComponents keeps the scheme's case as written ("HTTPS://..."), so lowercase it here.
        if let separator = candidate.range(of: "://") {
            candidate = candidate[..<separator.lowerBound].lowercased() + candidate[separator.lowerBound...]
        }

        guard let components = URLComponents(string: candidate) else { return nil }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        // Require a dotted host ("example.com", "192.168.1.1", "[::1]") so stray words and
        // "localhost" don't turn into bogus https URLs.
        guard let host = components.host, host.contains(".") || host.contains(":") else { return nil }
        return components.url
    }

    /// Finds the first http(s) URL inside free-form text and returns it up to whitespace.
    private static func firstHTTPURL(in text: String) -> String? {
        let lower = text.lowercased()
        var starts: [String.Index] = []
        if let range = lower.range(of: "https://") { starts.append(range.lowerBound) }
        if let range = lower.range(of: "http://") { starts.append(range.lowerBound) }
        guard let start = starts.min() else { return nil }
        var candidate = String(text[start...])
        if let whitespace = candidate.firstIndex(where: { $0.isWhitespace }) {
            candidate = String(candidate[..<whitespace])
        }
        return candidate
    }

    /// Strips surrounding quotes/brackets and trailing sentence punctuation.
    private static func trimDecoration(_ text: String) -> String {
        var value = text
        let leading = CharacterSet(charactersIn: " \t\r\n\"'<>«»()[]{}")
        let trailing = CharacterSet(charactersIn: " \t\r\n\"'<>«».,;:!?)]}")
        while let first = value.unicodeScalars.first, leading.contains(first) { value.removeFirst() }
        while let last = value.unicodeScalars.last, trailing.contains(last) { value.removeLast() }
        return value
    }
}
