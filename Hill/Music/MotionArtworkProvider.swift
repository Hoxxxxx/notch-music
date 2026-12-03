import Foundation

struct MotionArtwork: Sendable {
    let videoURL: URL
}

struct MotionArtworkQuery: Sendable {
    let title: String
    let artist: String
    let album: String

    var searchTerm: String {
        if album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(artist) \(title)"
        }
        return "\(artist) \(album)"
    }

    var cacheKey: String {
        let albumKey = album.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if albumKey.isEmpty {
            return "\(artist.lowercased())|\(title.lowercased())"
        }
        return "\(artist.lowercased())|\(albumKey.lowercased())"
    }
}

actor MotionArtworkProvider {
    static let shared = MotionArtworkProvider()

    private struct CacheEntry {
        let artwork: MotionArtwork?
    }

    private var cache: [String: CacheEntry] = [:]
    private var inFlight: [String: Task<MotionArtwork?, Never>] = [:]

    func motionArtwork(for query: MotionArtworkQuery) async
        -> MotionArtwork? {
        let key = query.cacheKey
        if let cached = cache[key] {
            return cached.artwork
        }
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task { await self.resolve(query) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        cache[key] = CacheEntry(artwork: result)
        if cache.count > 32 {
            cache.removeAll(keepingCapacity: true)
        }
        return result
    }

    private func resolve(_ query: MotionArtworkQuery) async
        -> MotionArtwork? {
        for storefront in Self.storefronts {
            do {
                let searchURL = try Self.searchURL(
                    storefront: storefront,
                    term: query.searchTerm
                )
                let searchHTML = try await fetchHTML(searchURL)
                guard let searchJSON = Self.serializedServerData(
                    from: searchHTML
                ), let albumID = Self.albumID(
                    from: searchJSON,
                    query: query
                ) else {
                    continue
                }

                let albumHTML = try await fetchHTML(
                    Self.albumURL(
                        storefront: storefront,
                        albumID: albumID
                    )
                )
                guard let albumJSON = Self.serializedServerData(
                    from: albumHTML
                ) else {
                    continue
                }

                return Self.motionVideoURL(from: albumJSON).map {
                    MotionArtwork(videoURL: $0)
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private func fetchHTML(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(
            Self.userAgent,
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue(
            "zh-CN,zh;q=0.9,en;q=0.8",
            forHTTPHeaderField: "Accept-Language"
        )
        request.setValue(
            "text/html,application/xhtml+xml",
            forHTTPHeaderField: "Accept"
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              data.count > 512,
              let html = String(data: data, encoding: .utf8) else {
            throw URLError(.badServerResponse)
        }
        return html
    }

    private static var storefronts: [String] {
        var values: [String] = []
        if let region = Locale.current.region?.identifier.lowercased(),
           !region.isEmpty {
            values.append(region)
        }
        values.append("cn")
        values.append("us")

        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
        + "Version/18.0 Safari/605.1.15"

    private static func searchURL(
        storefront: String,
        term: String
    ) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "music.apple.com"
        components.path = "/\(storefront)/search"
        components.queryItems = [URLQueryItem(name: "term", value: term)]
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        return url
    }

    private static func albumURL(
        storefront: String,
        albumID: String
    ) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "music.apple.com"
        components.path = "/\(storefront)/album/\(albumID)"
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        return url
    }

    private static func serializedServerData(from html: String) -> Any? {
        let pattern =
            #"<script[^>]*id="serialized-server-data"[^>]*>([\s\S]*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let contentRange = Range(match.range(at: 1), in: html) else {
            return nil
        }

        let json = decodeHTMLEntities(String(html[contentRange]))
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func decodeHTMLEntities(_ value: String) -> String {
        let replacements: [(String, String)] = [
            ("&quot;", "\""),
            ("&#34;", "\""),
            ("&#x22;", "\""),
            ("&apos;", "'"),
            ("&#39;", "'"),
            ("&#x27;", "'"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&#x2F;", "/"),
            ("&#47;", "/"),
            ("&amp;", "&")
        ]
        var result = value
        for (entity, replacement) in replacements {
            result = result.replacingOccurrences(
                of: entity,
                with: replacement
            )
        }
        return result
    }

    private static func albumID(
        from json: Any,
        query: MotionArtworkQuery
    ) -> String? {
        var albums: [(id: String, title: String, subtitle: String)] = []
        var songs: [(title: String, subtitle: String, url: String)] = []

        forEachDictionary(in: json) { dictionary in
            guard let kind = dictionary["itemKind"] as? String else {
                return
            }
            let title = dictionary["title"] as? String ?? ""
            let subtitle = dictionary["subtitle"] as? String ?? ""

            switch kind {
            case "albums":
                guard let id = itemID(from: dictionary) else { return }
                albums.append((id, title, subtitle))
            case "songs":
                guard let url = contentURL(from: dictionary) else {
                    return
                }
                songs.append((title, subtitle, url))
            default:
                return
            }
        }

        let targetAlbum = normalized(query.album)
        let targetTitle = normalized(query.title)
        let targetArtist = normalized(query.artist)

        func artistMatches(_ subtitle: String) -> Bool {
            targetArtist.isEmpty
                || normalized(subtitle).contains(targetArtist)
        }

        if !targetAlbum.isEmpty {
            if let exact = albums.first(where: {
                normalized($0.title) == targetAlbum
                    && artistMatches($0.subtitle)
            }) {
                return exact.id
            }
            if let partial = albums.first(where: {
                let title = normalized($0.title)
                return (title.contains(targetAlbum)
                    || targetAlbum.contains(title))
                    && artistMatches($0.subtitle)
            }) {
                return partial.id
            }
        }

        if let song = songs.first(where: {
            normalized($0.title) == targetTitle
                && artistMatches($0.subtitle)
        }), let id = albumID(fromURL: song.url) {
            return id
        }

        if targetAlbum.isEmpty,
           let album = albums.first(where: {
               artistMatches($0.subtitle)
           }) {
            return album.id
        }
        return nil
    }

    private static func itemID(from dictionary: [String: Any]) -> String? {
        if let content = dictionary["contentDescriptor"]
            as? [String: Any],
           let identifiers = content["identifiers"]
            as? [String: Any],
           let id = identifiers["storeAdamID"] as? String {
            return id
        }
        if let id = dictionary["id"] as? String,
           let suffix = id.split(separator: "-").last,
           suffix.allSatisfy(\.isNumber) {
            return String(suffix)
        }
        return nil
    }

    private static func contentURL(
        from dictionary: [String: Any]
    ) -> String? {
        guard let content = dictionary["contentDescriptor"]
            as? [String: Any] else {
            return nil
        }
        return content["url"] as? String
    }

    private static let albumURLRegex = try? NSRegularExpression(
        pattern: #"/album/[^/]+/(\d+)"#
    )

    private static func albumID(fromURL value: String) -> String? {
        guard let regex = albumURLRegex else { return nil }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = regex.firstMatch(in: value, range: range),
              let contentRange = Range(match.range(at: 1), in: value) else {
            return nil
        }
        return String(value[contentRange])
    }

    private static func motionVideoURL(from json: Any) -> URL? {
        var result: URL?
        forEachDictionary(in: json) { dictionary in
            guard result == nil else { return }
            for key in ["motionDetailSquare", "motionSquareVideo1x1"] {
                guard let motion = dictionary[key] as? [String: Any],
                      let value = motion["video"] as? String,
                      let url = URL(string: value),
                      url.scheme == "https" else {
                    continue
                }
                result = url
                return
            }
        }
        return result
    }

    private static func forEachDictionary(
        in value: Any,
        _ body: ([String: Any]) -> Void
    ) {
        if let dictionary = value as? [String: Any] {
            body(dictionary)
            for child in dictionary.values {
                forEachDictionary(in: child, body)
            }
        } else if let array = value as? [Any] {
            for child in array {
                forEachDictionary(in: child, body)
            }
        }
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(
                options: [
                    .caseInsensitive,
                    .diacriticInsensitive,
                    .widthInsensitive
                ],
                locale: .current
            )
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{202f}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
