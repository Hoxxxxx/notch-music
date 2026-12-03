import Combine
import Foundation
import MelismaKit

struct LyricLine: Identifiable, Equatable, Sendable, Codable {
    let id: Int
    let start: TimeInterval
    let end: TimeInterval
    let text: String
    let words: [LyricWord]?
    var agent: String? = nil
}

struct LyricWord: Equatable, Sendable, Codable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
}

struct SyncedLyrics: Equatable, Sendable, Codable {
    let lines: [LyricLine]

    func activeIndex(at position: TimeInterval) -> Int? {
        guard let first = lines.first else { return nil }
        guard position >= first.start else { return nil }

        var low = 0
        var high = lines.count - 1
        var result = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].start <= position {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    func progress(for index: Int, at position: TimeInterval) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        let line = lines[index]
        guard line.end > line.start else { return 1 }
        return min(
            max((position - line.start) / (line.end - line.start), 0),
            1
        )
    }

    func fillProgress(for index: Int, at position: TimeInterval) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        let line = lines[index]
        guard let words = line.words, !words.isEmpty else {
            return progress(for: index, at: position)
        }

        let counts = words.map {
            Double(max($0.text.count, 1))
        }
        let total = counts.reduce(0, +)
        guard total > 0 else {
            return progress(for: index, at: position)
        }

        var filled = 0.0
        for (word, count) in zip(words, counts) {
            if position >= word.end {
                filled += count
            } else if position > word.start {
                let duration = word.end - word.start
                if duration > 0 {
                    filled += count * (position - word.start) / duration
                }
                break
            } else {
                break
            }
        }

        return min(max(filled / total, 0), 1)
    }
}

enum LyricsPayload: Sendable, Codable {
    case synced(SyncedLyrics)
    case plain(String)
    case instrumental
    case empty
}

struct LyricsQuery: Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
}

struct LRCLIBTrack: Decodable, Sendable {
    let id: Int
    let trackName: String
    let artistName: String
    let albumName: String?
    let duration: TimeInterval
    let instrumental: Bool
    let plainLyrics: String?
    let syncedLyrics: String?
    let lyricsfile: String?
}

enum LyricsError: Error, Sendable {
    case network
    case rateLimited
    case server
    case invalidResponse
}

enum LyricsMatch {
    static func simplified(_ value: String) -> String {
        value.applyingTransform(
            StringTransform(rawValue: "Traditional-Simplified"),
            reverse: false
        ) ?? value
    }

    static func normalized(_ value: String) -> String {
        let folded = simplified(value).folding(
            options: [
                .caseInsensitive,
                .diacriticInsensitive,
                .widthInsensitive
            ],
            locale: .current
        )
        var scalars = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars
        where CharacterSet.alphanumerics.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    static func baseTitle(_ value: String) -> String {
        var text = value
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "【", with: "[")
            .replacingOccurrences(of: "】", with: "]")
        text = text.replacingOccurrences(
            of: #"\([^)]*\)|\[[^\]]*\]"#,
            with: "",
            options: .regularExpression
        )
        for marker in [" feat. ", " ft. ", " featuring "] {
            if let range = text.range(
                of: marker,
                options: .caseInsensitive
            ) {
                text = String(text[..<range.lowerBound])
            }
        }
        if let range = text.range(
            of: #"\s+[-–—－]\s+.*$"#,
            options: .regularExpression
        ) {
            text = String(text[..<range.lowerBound])
        }
        return normalized(text)
    }

    static func artistAliases(_ value: String) -> [String] {
        let separators = CharacterSet(
            charactersIn: ",&/;、，／"
        )
        let tokens = value.lowercased()
            .components(separatedBy: separators)
            .flatMap { $0.components(separatedBy: " feat. ") }
            .flatMap { $0.components(separatedBy: " ft. ") }
            .flatMap { $0.components(separatedBy: " featuring ") }
            .flatMap { $0.components(separatedBy: " with ") }
            .map(normalized)
            .filter { !$0.isEmpty }

        var aliases = Set(tokens)
        for token in tokens {
            let latin = token.applyingTransform(
                .mandarinToLatin,
                reverse: false
            ) ?? token
            let normalizedLatin = normalized(latin)
            if !normalizedLatin.isEmpty {
                aliases.insert(normalizedLatin)
            }
        }
        return Array(aliases)
    }

    static func artistMatches(
        _ query: String,
        _ candidate: String
    ) -> Bool {
        let wanted = artistAliases(query)
        guard !wanted.isEmpty else { return false }
        let available = artistAliases(candidate)
        return wanted.contains { lhs in
            available.contains { rhs in
                if lhs == rhs { return true }
                guard min(lhs.count, rhs.count) >= 3 else {
                    return false
                }
                return lhs.contains(rhs) || rhs.contains(lhs)
            }
        }
    }

    static func versionTokens(_ value: String) -> Set<String> {
        var fragments: [String] = []
        let text = value as NSString
        let patterns = [
            #"[\(\[]([^\)\]]*)[\)\]]"#,
            #"\s+[-–—－]\s+(.+)$"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(
                pattern: pattern
            ) else {
                continue
            }
            let range = NSRange(
                location: 0,
                length: text.length
            )
            for match in regex.matches(in: value, range: range) {
                let captured = match.range(at: 1)
                guard captured.location != NSNotFound else {
                    continue
                }
                fragments.append(text.substring(with: captured))
            }
        }

        var tokens = Set<String>()
        for fragment in fragments {
            let folded = fragment.folding(
                options: [
                    .caseInsensitive,
                    .diacriticInsensitive,
                    .widthInsensitive
                ],
                locale: .current
            )
            for raw in folded.components(
                separatedBy: CharacterSet.alphanumerics.inverted
            ) {
                let token = normalized(raw)
                guard !token.isEmpty,
                      !["feat", "ft", "with", "the", "from", "a", "an"]
                        .contains(token)
                else {
                    continue
                }
                tokens.insert(token)
            }
        }
        return tokens
    }

    static func containsCJK(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF,
                 0x4E00...0x9FFF,
                 0xF900...0xFAFF:
                return true
            default:
                return false
            }
        }
    }

    static func containsKana(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x309F,
                 0x30A0...0x30FF:
                return true
            default:
                return false
            }
        }
    }
}

struct LyricsProvider: Sendable {
    private static let userAgent: String = {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "unknown"
        return "Hill/\(version) (https://github.com/Hoxxxxx/notch-music)"
    }()
    private static let requestTimeout: TimeInterval = 30
    private static let maxAttempts = 3
    private static let maxRetryDelay: TimeInterval = 10
    private let amll = AMLLTTMLProvider()

    func fetch(_ query: LyricsQuery) async throws -> LyricsPayload {
        if let lyrics = await amll.fetch(query) {
            return .synced(lyrics)
        }
        let (tracks, reachedServer) = await candidates(for: query)
        guard reachedServer else { throw LyricsError.network }
        guard let track = bestMatch(
            in: tracks,
            query: query
        ) else {
            return .empty
        }
        return payload(for: track, query: query)
    }

    private func candidates(
        for query: LyricsQuery
    ) async -> ([LRCLIBTrack], Bool) {
        var tracks: [LRCLIBTrack] = []
        var reachedServer = false

        await withTaskGroup(of: [LRCLIBTrack]?.self) { group in
            group.addTask {
                try? await exactMatch(query)
            }
            group.addTask {
                try? await search(query)
            }

            for await result in group {
                guard let result else { continue }
                reachedServer = true
                guard !result.isEmpty else { continue }
                tracks = result
                group.cancelAll()
                break
            }
        }
        return (tracks, reachedServer)
    }

    private func payload(
        for track: LRCLIBTrack,
        query: LyricsQuery
    ) -> LyricsPayload {
        if track.instrumental {
            return .instrumental
        }

        if let lyricsfile = track.lyricsfile,
           let lyrics = LyricsParser.parse(
               lyricsfile: lyricsfile,
               duration: query.duration
           ) {
            return .synced(simplifiedChinese(lyrics))
        }

        if let synced = track.syncedLyrics,
           let lyrics = LyricsParser.parse(
               lrc: synced,
               duration: query.duration
           ) {
            return .synced(simplifiedChinese(lyrics))
        }

        if let plain = track.plainLyrics,
           !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .plain(simplifiedChinese(plain))
        }

        return .empty
    }

    private func simplifiedChinese(_ text: String) -> String {
        LyricsMatch.simplified(text)
    }

    private func simplifiedChinese(_ lyrics: SyncedLyrics) -> SyncedLyrics {
        SyncedLyrics(
            lines: lyrics.lines.map { line in
                LyricLine(
                    id: line.id,
                    start: line.start,
                    end: line.end,
                    text: simplifiedChinese(line.text),
                    words: line.words?.map {
                        LyricWord(
                            text: simplifiedChinese($0.text),
                            start: $0.start,
                            end: $0.end
                        )
                    },
                    agent: line.agent
                )
            }
        )
    }

    private func exactMatch(
        _ query: LyricsQuery
    ) async throws -> [LRCLIBTrack] {
        guard !query.artist.isEmpty,
              (1...3600).contains(query.duration) else {
            return []
        }

        var items = [
            URLQueryItem(name: "track_name", value: query.title),
            URLQueryItem(name: "artist_name", value: query.artist)
        ]
        if !query.album.isEmpty {
            items.append(
                URLQueryItem(name: "album_name", value: query.album)
            )
        }
        items.append(
            URLQueryItem(
                name: "duration",
                value: String(Int(query.duration.rounded()))
            )
        )

        var components = URLComponents(
            string: "https://lrclib.net/api/get"
        )
        components?.queryItems = items
        guard let url = components?.url else { return [] }

        let (data, status) = try await fetchData(url: url)
        guard status == 200 else { return [] }
        return [try JSONDecoder().decode(LRCLIBTrack.self, from: data)]
    }

    private func search(
        _ query: LyricsQuery
    ) async throws -> [LRCLIBTrack] {
        var items = [
            URLQueryItem(name: "track_name", value: query.title)
        ]
        if !query.artist.isEmpty {
            items.append(
                URLQueryItem(name: "artist_name", value: query.artist)
            )
        }
        let requestItems = items

        guard LyricsMatch.containsCJK(query.title) else {
            let tracks = try await search(requestItems)
            guard tracks.isEmpty, !query.artist.isEmpty else {
                return tracks
            }
            return try await search([
                URLQueryItem(name: "track_name", value: query.title)
            ], timeout: Self.requestTimeout * 0.6)
        }

        async let structured = try? search(requestItems)
        async let keyword = try? search([
            URLQueryItem(name: "q", value: query.title)
        ])
        let (structuredTracks, keywordTracks) = await (structured, keyword)

        switch (structuredTracks, keywordTracks) {
        case let (structured?, keyword?):
            var seen = Set<Int>()
            return (structured + keyword).filter {
                seen.insert($0.id).inserted
            }
        case let (structured?, nil):
            return structured
        case let (nil, keyword?):
            return keyword
        case (nil, nil):
            throw LyricsError.network
        }
    }

    private func search(
        _ items: [URLQueryItem],
        timeout: TimeInterval = requestTimeout
    ) async throws -> [LRCLIBTrack] {
        var components = URLComponents(
            string: "https://lrclib.net/api/search"
        )
        components?.queryItems = items
        guard let url = components?.url else { return [] }

        let (data, status) = try await fetchData(url: url, timeout: timeout)
        guard status == 200 else { return [] }
        return try JSONDecoder().decode([LRCLIBTrack].self, from: data)
    }

    private func fetchData(
        url: URL,
        timeout: TimeInterval = requestTimeout
    ) async throws -> (Data, Int) {
        var attempt = 0

        while true {
            attempt += 1
            var request = URLRequest(url: url)
            request.timeoutInterval = timeout
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(
                Self.userAgent,
                forHTTPHeaderField: "User-Agent"
            )

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(
                    for: request
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError {
                if error.code == .cancelled {
                    throw CancellationError()
                }
                if error.code != .timedOut, attempt < 2 {
                    try await Task.sleep(for: .seconds(0.6))
                    continue
                }
                throw LyricsError.network
            }

            guard let http = response as? HTTPURLResponse else {
                throw LyricsError.invalidResponse
            }

            switch http.statusCode {
            case 200..<300:
                return (data, http.statusCode)
            case 429, 500, 502, 503, 504:
                let delay = Self.retryDelay(for: http, attempt: attempt)
                guard attempt < Self.maxAttempts,
                      delay <= Self.maxRetryDelay else {
                    throw http.statusCode == 429
                        ? LyricsError.rateLimited
                        : LyricsError.server
                }
                try await Task.sleep(for: .seconds(delay))
            default:
                return (data, http.statusCode)
            }
        }
    }

    private static func retryDelay(
        for response: HTTPURLResponse,
        attempt: Int
    ) -> TimeInterval {
        let base: TimeInterval
        if let raw = response.value(forHTTPHeaderField: "Retry-After"),
           let seconds = Double(raw),
           seconds >= 0 {
            base = seconds
        } else {
            base = min(4, pow(2, Double(attempt - 1)))
        }
        return base + Double.random(in: 0...(base * 0.3))
    }

    private func bestMatch(
        in tracks: [LRCLIBTrack],
        query: LyricsQuery
    ) -> LRCLIBTrack? {
        let title = LyricsMatch.baseTitle(query.title)
        let expectsCJK = LyricsMatch.containsCJK(query.title)
        let expectsKana = LyricsMatch.containsKana(query.title)
        let queryVersions = LyricsMatch.versionTokens(query.title)

        let scored = tracks.map { track in
            let artistMatch = LyricsMatch.artistMatches(
                query.artist,
                track.artistName
            )
            let titleMatch = !title.isEmpty
                && LyricsMatch.baseTitle(track.trackName) == title
            let trackVersions = LyricsMatch.versionTokens(track.trackName)

            var value = abs(track.duration - query.duration)
            if value > 6 {
                value += 10
            }
            if !titleMatch {
                value += 6
            }
            if !query.artist.isEmpty, !artistMatch {
                value += 8
            }
            if !queryVersions.isEmpty,
               !trackVersions.isEmpty,
               queryVersions.isDisjoint(with: trackVersions) {
                value += 12
            }

            if track.instrumental {
                value += 20
            }

            let lyricText = [track.syncedLyrics, track.plainLyrics]
                .compactMap { $0 }
                .joined()
            if expectsCJK, !LyricsMatch.containsCJK(lyricText) {
                value += 8
            }
            if !expectsKana, LyricsMatch.containsKana(lyricText) {
                value += 8
            }

            if track.syncedLyrics?.isEmpty == false
                || track.lyricsfile?.isEmpty == false {
                value -= 2
            }
            return (
                track: track,
                score: value,
                artistMatch: artistMatch,
                titleMatch: titleMatch
            )
        }

        let artistMatched = scored.filter(\.artistMatch)
        var pool = artistMatched.isEmpty ? scored : artistMatched
        let titleMatched = pool.filter(\.titleMatch)
        if !titleMatched.isEmpty {
            pool = titleMatched
        }
        return pool.min { $0.score < $1.score }?.track
    }
}

enum LyricsParser {
    private struct WordBuilder {
        var text: String
        var start: TimeInterval?
        var end: TimeInterval?
    }

    private struct LineBuilder {
        var text: String
        var start: TimeInterval?
        var end: TimeInterval?
        var words: [WordBuilder] = []
        var agent: String?
    }

    static func parse(
        lyricsfile: String,
        duration: TimeInterval
    ) -> SyncedLyrics? {
        var builders: [LineBuilder] = []
        var current: LineBuilder?
        var inWords = false
        var inLines = false
        var pendingAgent: String?

        func flush() {
            guard let builder = current,
                  builder.start != nil,
                  !builder.text.isEmpty else {
                current = nil
                return
            }
            builders.append(builder)
            current = nil
        }

        for rawLine in lyricsfile.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            let isIndented = rawLine.first == " "
                || rawLine.first == "\t"

            if trimmed.hasPrefix("- text:") {
                let text = unquote(
                    String(trimmed.dropFirst("- text:".count))
                        .trimmingCharacters(in: .whitespaces)
                )
                if inWords, isIndented {
                    current?.words.append(WordBuilder(text: text))
                    continue
                }
                flush()
                current = LineBuilder(text: text, agent: pendingAgent)
                pendingAgent = nil
                inWords = false
            } else if inLines, trimmed.hasPrefix("- agent:") {
                pendingAgent = unquote(
                    String(trimmed.dropFirst("- agent:".count))
                        .trimmingCharacters(in: .whitespaces)
                )
            } else if inLines, trimmed.hasPrefix("agent:") {
                let value = unquote(
                    String(trimmed.dropFirst("agent:".count))
                        .trimmingCharacters(in: .whitespaces)
                )
                if !inWords, current != nil {
                    current?.agent = value
                } else {
                    pendingAgent = value
                }
            } else if trimmed == "lines:" {
                inLines = true
            } else if trimmed == "words:" {
                inWords = true
            } else if trimmed.hasPrefix("start_ms:") {
                let value = milliseconds(after: "start_ms:", in: trimmed)
                if inWords {
                    if let index = current?.words.indices.last {
                        current?.words[index].start = value
                    }
                } else {
                    current?.start = value
                }
            } else if trimmed.hasPrefix("end_ms:") {
                let value = milliseconds(after: "end_ms:", in: trimmed)
                if inWords {
                    if let index = current?.words.indices.last {
                        current?.words[index].end = value
                    }
                } else {
                    current?.end = value
                }
            }
        }
        flush()

        return buildLines(from: builders, duration: duration)
    }

    static func parse(
        lrc: String,
        duration: TimeInterval
    ) -> SyncedLyrics? {
        let expression = try? NSRegularExpression(
            pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#
        )
        guard let expression else { return nil }

        var entries: [(start: TimeInterval, text: String)] = []

        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine as NSString
            let matches = expression.matches(
                in: rawLine,
                range: NSRange(location: 0, length: line.length)
            )
            guard !matches.isEmpty else { continue }

            var text = expression.stringByReplacingMatches(
                in: rawLine,
                range: NSRange(location: 0, length: line.length),
                withTemplate: ""
            )
            text = text.replacingOccurrences(
                of: #"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#,
                with: "",
                options: .regularExpression
            )
            text = text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }

            for match in matches {
                let minutes = Int(line.substring(
                    with: match.range(at: 1)
                )) ?? 0
                let seconds = Int(line.substring(
                    with: match.range(at: 2)
                )) ?? 0
                var fraction: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let raw = line.substring(with: match.range(at: 3))
                    fraction = (Double(raw) ?? 0)
                        / pow(10, Double(raw.count))
                }
                entries.append((
                    TimeInterval(minutes * 60 + seconds) + fraction,
                    text
                ))
            }
        }

        guard !entries.isEmpty else { return nil }
        entries.sort { $0.start < $1.start }

        var lines: [LyricLine] = []
        for (index, entry) in entries.enumerated() {
            let next = entries.dropFirst(index + 1).first?.start
            let end = estimatedEnd(
                start: entry.start,
                next: next,
                text: entry.text,
                duration: duration
            )
            lines.append(
                LyricLine(
                    id: index,
                    start: entry.start,
                    end: end,
                    text: entry.text,
                    words: nil,
                    agent: nil
                )
            )
        }
        return SyncedLyrics(lines: lines)
    }

    private static func buildLines(
        from builders: [LineBuilder],
        duration: TimeInterval
    ) -> SyncedLyrics? {
        let timed = builders.filter { $0.start != nil }
        guard !timed.isEmpty else { return nil }

        var lines: [LyricLine] = []
        for (index, builder) in timed.enumerated() {
            guard let start = builder.start else { continue }
            let next = timed.dropFirst(index + 1).first?.start
            var end = builder.end ?? next
                ?? estimatedEnd(
                    start: start,
                    next: nil,
                    text: builder.text,
                    duration: duration
                )
            if let next, next > start {
                end = min(end, next)
            }
            end = max(end, start + 0.4)
            if duration > start {
                end = min(end, duration)
            }
            lines.append(
                LyricLine(
                    id: index,
                    start: start,
                    end: end,
                    text: builder.text,
                    words: makeWords(
                        builder.words,
                        lineStart: start,
                        lineEnd: end
                    ),
                    agent: builder.agent
                )
            )
        }
        return lines.isEmpty ? nil : SyncedLyrics(lines: lines)
    }

    private static func makeWords(
        _ builders: [WordBuilder],
        lineStart: TimeInterval,
        lineEnd: TimeInterval
    ) -> [LyricWord]? {
        let timed = builders.compactMap { builder -> (WordBuilder, TimeInterval)? in
            guard let start = builder.start,
                  !builder.text.isEmpty else {
                return nil
            }
            return (builder, start)
        }
        guard !timed.isEmpty else { return nil }

        return timed.enumerated().map { index, item in
            let start = min(max(item.1, lineStart), lineEnd)
            let nextStart = timed.indices.contains(index + 1)
                ? timed[index + 1].1
                : nil
            var end = item.0.end ?? nextStart ?? lineEnd
            end = min(max(end, start), lineEnd)
            return LyricWord(
                text: item.0.text,
                start: start,
                end: end
            )
        }
    }

    private static func estimatedEnd(
        start: TimeInterval,
        next: TimeInterval?,
        text: String,
        duration: TimeInterval
    ) -> TimeInterval {
        let estimate = start + max(
            2.5,
            min(8, Double(text.count) * 0.35)
        )
        let limit = next.map { min($0, estimate) } ?? min(estimate, duration)
        return max(limit, start + 0.4)
    }

    private static func milliseconds(
        after prefix: String,
        in line: String
    ) -> TimeInterval? {
        let value = line.dropFirst(prefix.count)
            .trimmingCharacters(in: .whitespaces)
        guard let milliseconds = Double(value) else { return nil }
        return milliseconds / 1000
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2,
              let first = value.first,
              let last = value.last,
              (first == "\"" && last == "\"")
                || (first == "'" && last == "'") else {
            return value
        }
        return String(value.dropFirst().dropLast())
    }
}

// MARK: - AMLL TTML DB

/// Reads the community-maintained AMLL TTML DB directly from GitHub.
/// The repository publishes a JSONL index and AMLL-compatible TTML files.
/// TTML is decoded with MelismaKit, then reduced to the app's line/word model.
struct AMLLTTMLProvider: Sendable {
    func fetch(_ query: LyricsQuery) async -> SyncedLyrics? {
        guard !query.title.isEmpty, query.duration > 0 else { return nil }
        guard let entries = try? await AMLLTTMLIndex.shared.load() else {
            return nil
        }
        let candidates = Self.candidates(in: entries, query: query)
        guard !candidates.isEmpty else { return nil }

        let tolerance = max(
            4,
            min(10, query.duration * 0.03)
        )
        var best: (lyrics: SyncedLyrics, delta: TimeInterval)?

        for entry in candidates.prefix(5) {
            if Task.isCancelled { return nil }
            guard let data = await Self.downloadTTML(entry.rawLyricFile),
                  let document = try? MelismaKit.TTMLDecoder().decode(data)
            else {
                continue
            }

            let maximum = document.groups.map {
                max($0.main.range.end, $0.background?.range.end ?? 0)
            }.max() ?? 0
            let duration = max(document.duration, maximum)
            let delta = abs(duration - query.duration)
            guard delta <= tolerance else { continue }

            let lyrics = Self.syncedLyrics(from: document)
            guard !lyrics.lines.isEmpty else { continue }

            if best == nil || delta < best!.delta {
                best = (lyrics, delta)
            }
            if delta <= 5 { break }
        }

        return best?.lyrics
    }

    private static func candidates(
        in entries: [AMLLTTMLIndexEntry],
        query: LyricsQuery
    ) -> [AMLLTTMLIndexEntry] {
        let title = LyricsMatch.baseTitle(query.title)
        guard !title.isEmpty else { return [] }
        let queryVersions = LyricsMatch.versionTokens(query.title)
        let album = LyricsMatch.normalized(query.album)
        var scored: [(entry: AMLLTTMLIndexEntry, score: Double)] = []

        for entry in entries {
            guard entry.musicNames
                .map(LyricsMatch.baseTitle)
                .contains(title) else {
                continue
            }

            let entryVersions = Set(
                entry.musicNames.flatMap(LyricsMatch.versionTokens)
            )
            if !queryVersions.isEmpty,
               !entryVersions.isEmpty,
               queryVersions.isDisjoint(with: entryVersions) {
                continue
            }

            let artistMatch = entry.artists.contains {
                LyricsMatch.artistMatches(query.artist, $0)
            }

            let entryAlbums = entry.albums.map(LyricsMatch.normalized)
            let albumMatch = !album.isEmpty && entryAlbums.contains { candidate in
                if candidate == album { return true }
                guard min(candidate.count, album.count) >= 2 else {
                    return false
                }
                return candidate.contains(album) || album.contains(candidate)
            }

            if !query.artist.isEmpty, !artistMatch, !albumMatch {
                continue
            }

            var score = artistMatch ? 0.0 : 5.0
            if !query.album.isEmpty, !albumMatch { score += 1 }
            if entry.appleMusicID != nil { score -= 0.1 }
            scored.append((entry, score))
        }

        return scored
            .sorted { $0.score < $1.score }
            .map(\.entry)
    }

    private static func syncedLyrics(
        from document: MelismaKit.LyricsDocument
    ) -> SyncedLyrics {
        var agentTypes: [String: String] = [:]
        for (key, values) in document.metadata {
            let prefix = "agent."
            let suffix = ".type"
            guard key.hasPrefix(prefix),
                  key.hasSuffix(suffix),
                  let type = values.last?.lowercased()
            else {
                continue
            }
            let id = String(
                key.dropFirst(prefix.count).dropLast(suffix.count)
            )
            agentTypes[id] = type
        }
        let hasAgentMetadata = !agentTypes.isEmpty
        var lines: [LyricLine] = []

        for group in document.groups {
            let line = group.main
            guard !line.isBackground else { continue }

            let start = line.range.start
            let end = line.range.end
            guard start.isFinite, end.isFinite else { continue }

            let text = LyricsMatch.simplified(line.text)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            var words: [LyricWord]?
            if line.hasEffectiveWordTiming {
                let mapped = line.words.compactMap { word -> LyricWord? in
                    guard !word.text.isEmpty,
                          word.range.start.isFinite,
                          word.range.end.isFinite else {
                        return nil
                    }
                    let wordStart = max(0, word.range.start)
                    return LyricWord(
                        text: LyricsMatch.simplified(word.text),
                        start: wordStart,
                        end: max(word.range.end, wordStart)
                    )
                }
                if !mapped.isEmpty {
                    words = mapped
                }
            }

            let clampedStart = max(0, start)
            let agent: String?
            if line.agent.isEmpty {
                agent = nil
            } else if hasAgentMetadata {
                agent = agentTypes[line.agent] == "person"
                    ? line.agent
                    : nil
            } else {
                agent = line.agent
            }
            lines.append(
                LyricLine(
                    id: lines.count,
                    start: clampedStart,
                    end: max(end, clampedStart + 0.01),
                    text: text,
                    words: words,
                    agent: agent
                )
            )
        }

        return SyncedLyrics(lines: lines)
    }

    fileprivate static func fetchData(
        _ url: URL,
        timeout: TimeInterval = 8
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(
            "Hill (https://github.com/Hoxxxxx/notch-music)",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw LyricsError.invalidResponse
        }
        return data
    }

    private static func downloadTTML(_ file: String) async -> Data? {
        let path = file.hasPrefix("raw-lyrics/")
            ? file
            : "raw-lyrics/\(file)"
        let encoded = path
            .split(separator: "/", omittingEmptySubsequences: false)
            .map {
                String($0).addingPercentEncoding(
                    withAllowedCharacters: .urlPathAllowed
                ) ?? String($0)
            }
            .joined(separator: "/")
        let bases = [
            "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/",
            "https://cdn.jsdelivr.net/gh/amll-dev/amll-ttml-db@main/"
        ]
        for base in bases {
            if Task.isCancelled { return nil }
            guard let url = URL(string: base + encoded) else { continue }
            if let data = try? await fetchData(url) {
                return data
            }
        }
        return nil
    }
}

struct AMLLTTMLIndexEntry: Sendable {
    let musicNames: [String]
    let artists: [String]
    let albums: [String]
    let appleMusicID: String?
    let rawLyricFile: String
}

actor AMLLTTMLIndex {
    static let shared = AMLLTTMLIndex()

    private var entries: [AMLLTTMLIndexEntry]?
    private var loadedAt: Date?
    private var refresh: Task<[AMLLTTMLIndexEntry], Error>?
    private var retryAfter: Date?
    private let cacheURL: URL?

    private static let ttl: TimeInterval = 7 * 24 * 60 * 60
    private static let retryDelay: TimeInterval = 10 * 60

    init() {
        cacheURL = Self.makeCacheURL()
    }

    func load() async throws -> [AMLLTTMLIndexEntry] {
        if entries == nil, let cached = Self.readCache(cacheURL) {
            entries = cached.entries
            loadedAt = cached.savedAt
        }
        if let entries,
           let loadedAt,
           Date().timeIntervalSince(loadedAt) < Self.ttl {
            return entries
        }
        if let retryAfter, Date() < retryAfter {
            if let entries { return entries }
            throw LyricsError.network
        }
        if let refresh {
            return try await refresh.value
        }

        let task = Task {
            try await Self.loadFromNetwork(cacheURL: cacheURL)
        }
        refresh = task
        do {
            let loaded = try await task.value
            entries = loaded
            loadedAt = Date()
            retryAfter = nil
            refresh = nil
            return loaded
        } catch {
            refresh = nil
            retryAfter = Date().addingTimeInterval(Self.retryDelay)
            if let entries { return entries }
            throw error
        }
    }

    private static func loadFromNetwork(
        cacheURL: URL?
    ) async throws -> [AMLLTTMLIndexEntry] {
        let urls = [
            "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/metadata/raw-lyrics-index.jsonl",
            "https://cdn.jsdelivr.net/gh/amll-dev/amll-ttml-db@main/metadata/raw-lyrics-index.jsonl"
        ].compactMap(URL.init(string:))

        var lastError: Error?
        for url in urls {
            do {
                let data = try await AMLLTTMLProvider.fetchData(
                    url,
                    timeout: 10
                )
                let parsed = parse(data)
                guard !parsed.isEmpty else {
                    throw LyricsError.invalidResponse
                }
                if let cacheURL {
                    try? data.write(to: cacheURL, options: .atomic)
                }
                return parsed
            } catch {
                lastError = error
            }
        }
        throw lastError ?? LyricsError.network
    }

    private static func parse(_ data: Data) -> [AMLLTTMLIndexEntry] {
        let decoder = JSONDecoder()
        var entries: [AMLLTTMLIndexEntry] = []
        entries.reserveCapacity(4_000)

        for line in data.split(separator: 0x0A) {
            guard !line.isEmpty,
                  let raw = try? decoder.decode(
                      AMLLTTMLRawEntry.self,
                      from: Data(line)
                  ) else {
                continue
            }
            var metadata: [String: [String]] = [:]
            for pair in raw.metadata {
                metadata[pair.key, default: []].append(
                    contentsOf: pair.values
                )
            }
            let names = values("musicName", in: metadata)
            let artists = values("artists", in: metadata)
            let albums = values("album", in: metadata)
            let file = raw.rawLyricFile.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !names.isEmpty, !file.isEmpty else { continue }
            entries.append(
                AMLLTTMLIndexEntry(
                    musicNames: names,
                    artists: artists,
                    albums: albums,
                    appleMusicID: values(
                        "appleMusicId",
                        in: metadata
                    ).first,
                    rawLyricFile: file
                )
            )
        }
        return entries
    }

    private static func values(
        _ key: String,
        in metadata: [String: [String]]
    ) -> [String] {
        (metadata[key] ?? []).filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func readCache(
        _ url: URL?
    ) -> (entries: [AMLLTTMLIndexEntry], savedAt: Date)? {
        guard let url,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let entries = parse(data)
        guard !entries.isEmpty else { return nil }
        let attributes = try? FileManager.default.attributesOfItem(
            atPath: url.path
        )
        let savedAt = attributes?[.modificationDate] as? Date
        return (entries, savedAt ?? .distantPast)
    }

    private static func makeCacheURL() -> URL? {
        guard let base = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        ).first else {
            return nil
        }
        let directory = base
            .appendingPathComponent(
                Bundle.main.bundleIdentifier ?? "Hill",
                isDirectory: true
            )
            .appendingPathComponent("Lyrics", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
        } catch {
            return nil
        }
        return directory.appendingPathComponent("amll-ttml-index.jsonl")
    }
}

private struct AMLLTTMLRawEntry: Decodable {
    let metadata: [AMLLTTMLMetadataPair]
    let rawLyricFile: String
}

private struct AMLLTTMLMetadataPair: Decodable {
    let key: String
    let values: [String]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        key = try container.decode(String.self)
        switch try container.decode(AMLLTTMLMetadataValue.self) {
        case .string(let text):
            values = [text]
        case .strings(let texts):
            values = texts
        }
    }
}

private enum AMLLTTMLMetadataValue: Decodable {
    case string(String)
    case strings([String])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            self = .string(text)
        } else {
            self = .strings(try container.decode([String].self))
        }
    }
}

@MainActor
final class LyricsController: ObservableObject {
    enum State {
        case idle
        case loading(trackID: String)
        case synced(trackID: String, lyrics: SyncedLyrics)
        case plain(trackID: String, text: String)
        case instrumental(trackID: String)
        case unavailable(trackID: String)
        case failed(trackID: String)
    }

    @Published private(set) var state: State = .idle

    private let provider = LyricsProvider()
    private var cache: [String: LyricsPayload] = [:]
    private var task: Task<Void, Never>?
    private var currentTrackID: String?

    func load(for snapshot: MusicSnapshot) {
        guard currentTrackID != snapshot.trackID else { return }
        fetch(snapshot)
    }

    func retry(for snapshot: MusicSnapshot) {
        fetch(snapshot)
    }

    private func fetch(_ snapshot: MusicSnapshot) {
        currentTrackID = snapshot.trackID
        task?.cancel()

        if let cached = cache[snapshot.trackID] {
            state = state(for: cached, trackID: snapshot.trackID)
            return
        }

        let trackID = snapshot.trackID
        let title = snapshot.title
        let artist = snapshot.artist
        let album = snapshot.album
        let duration = snapshot.duration
        state = .loading(trackID: trackID)

        task = Task { [weak self] in
            guard let self else { return }
            if let cached = await LyricsDiskCache.shared.payload(
                for: trackID
            ) {
                guard !Task.isCancelled,
                      self.currentTrackID == trackID else {
                    return
                }
                self.cache[trackID] = cached
                self.state = self.state(for: cached, trackID: trackID)
                return
            }
            do {
                let payload = try await self.provider.fetch(
                    LyricsQuery(
                        title: title,
                        artist: artist,
                        album: album,
                        duration: duration
                    )
                )
                guard !Task.isCancelled,
                      self.currentTrackID == trackID else {
                    return
                }
                if case .empty = payload {
                    self.cache.removeValue(forKey: trackID)
                } else {
                    self.cache[trackID] = payload
                    await LyricsDiskCache.shared.store(
                        payload,
                        for: trackID
                    )
                }
                self.state = self.state(for: payload, trackID: trackID)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      self.currentTrackID == trackID else {
                    return
                }
                self.state = .failed(trackID: trackID)
            }
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        currentTrackID = nil
        state = .idle
    }

    private func state(
        for payload: LyricsPayload,
        trackID: String
    ) -> State {
        switch payload {
        case .synced(let lyrics):
            return .synced(trackID: trackID, lyrics: lyrics)
        case .plain(let text):
            return .plain(trackID: trackID, text: text)
        case .instrumental:
            return .instrumental(trackID: trackID)
        case .empty:
            return .unavailable(trackID: trackID)
        }
    }
}
