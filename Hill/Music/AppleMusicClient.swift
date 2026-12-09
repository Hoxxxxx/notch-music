import AppKit
import Foundation

struct MusicReadResult: Sendable {
    let trackID: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let position: TimeInterval
    let isPlaying: Bool
    let volume: Double
    let isShuffleEnabled: Bool
    let artworkData: Data?
}

private struct ITunesSearchResponse: Decodable {
    let results: [ITunesTrack]
}

private struct ITunesTrack: Decodable {
    let trackName: String?
    let artistName: String?
    let collectionName: String?
    let trackTimeMillis: Double?
    let artworkUrl100: String?
}

private func normalizedCatalogText(
    _ value: String,
    isTitle: Bool = false
) -> String {
    var text = value.folding(
        options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
        locale: nil
    )
    if isTitle {
        text = text.replacingOccurrences(
            of: #"\([^)]*\)|\[[^\]]*\]"#,
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"\s-\s(?:\d{4}\s)?(?:remaster(?:ed)?|live|edit|mix|version|mono|stereo).*$"#,
            with: " ",
            options: .regularExpression
        )
    }
    let words = text.components(
        separatedBy: CharacterSet.alphanumerics.inverted
    )
    return words.filter { !$0.isEmpty }.joined(separator: " ")
}

private func bestCatalogMatch(
    in results: [ITunesTrack],
    title: String,
    artist: String,
    album: String,
    duration: Double
) -> ITunesTrack? {
    let wantedTitle = normalizedCatalogText(title, isTitle: true)
    let wantedArtist = normalizedCatalogText(artist)
    guard !wantedTitle.isEmpty, !wantedArtist.isEmpty else { return nil }
    let wantedAlbum = normalizedCatalogText(album, isTitle: true)

    func artistMatches(_ candidate: String) -> Bool {
        guard !candidate.isEmpty else { return false }
        if candidate == wantedArtist { return true }
        let paddedCandidate = " \(candidate) "
        let paddedWanted = " \(wantedArtist) "
        return paddedCandidate.contains(paddedWanted)
            || paddedWanted.contains(paddedCandidate)
    }

    let matches = results.filter { track in
        !(track.artworkUrl100 ?? "").isEmpty
            && normalizedCatalogText(
                track.trackName ?? "",
                isTitle: true
            ) == wantedTitle
            && artistMatches(
                normalizedCatalogText(track.artistName ?? "")
            )
    }

    func rank(_ track: ITunesTrack) -> (Int, Double) {
        let albumRank = !wantedAlbum.isEmpty
            && normalizedCatalogText(
                track.collectionName ?? "",
                isTitle: true
            ) == wantedAlbum ? 0 : 1
        guard duration > 0,
              let millis = track.trackTimeMillis,
              millis > 0 else {
            return (albumRank, .infinity)
        }
        return (albumRank, abs(millis / 1000 - duration))
    }

    return matches.min { rank($0) < rank($1) }
}

private func makeCatalogSearchURL(query: String) -> URL? {
    guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
        return nil
    }
    var components = URLComponents()
    components.scheme = "https"
    components.host = "itunes.apple.com"
    components.path = "/search"
    components.queryItems = [
        URLQueryItem(name: "term", value: query),
        URLQueryItem(name: "media", value: "music"),
        URLQueryItem(name: "entity", value: "song"),
        URLQueryItem(name: "limit", value: "10")
    ]
    return components.url
}

actor AppleMusicCatalogArtworkProvider {
    private let session: URLSession
    private var lastLookupKey: String?
    private var cachedArtwork: Data?
    private var hasCachedLookup = false

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.httpAdditionalHeaders = ["User-Agent": "Hill/1.0"]
        session = URLSession(configuration: configuration)
    }

    func artwork(
        title: String,
        artist: String,
        album: String,
        duration: Double
    ) async -> Data? {
        let key = "\(title)|\(artist)|\(album)"
        if hasCachedLookup, key == lastLookupKey {
            return cachedArtwork
        }

        guard let url = makeCatalogSearchURL(
            query: "\(title) \(artist)"
        ) else {
            return nil
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }
            let results = try JSONDecoder()
                .decode(ITunesSearchResponse.self, from: data)
                .results
            guard let match = bestCatalogMatch(
                in: results,
                title: title,
                artist: artist,
                album: album,
                duration: duration
            ), let artworkURLString = match.artworkUrl100 else {
                lastLookupKey = key
                cachedArtwork = nil
                hasCachedLookup = true
                return nil
            }

            let highResURL = artworkURLString.replacingOccurrences(
                of: "100x100",
                with: "600x600"
            )
            guard let imageURL = URL(string: highResURL) else {
                return nil
            }
            let (imageData, imageResponse) = try await session.data(
                from: imageURL
            )
            guard let imageHTTP = imageResponse as? HTTPURLResponse,
                  (200..<300).contains(imageHTTP.statusCode),
                  !imageData.isEmpty else {
                return nil
            }

            lastLookupKey = key
            cachedArtwork = imageData
            hasCachedLookup = true
            return imageData
        } catch {
            return nil
        }
    }
}

enum AppleMusicClientError: Error, Sendable {
    case permissionDenied
    case scriptError(String)
}

enum AppleMusicCommand: Sendable {
    case previousTrack
    case toggleShuffle
    case togglePlayPause
    case nextTrack
    case seek(to: TimeInterval)
    case setVolume(Double)

    fileprivate var script: String {
        switch self {
        case .previousTrack:
            return """
            tell application "Music"
                set previousTrackID to ""
                try
                    set previousTrackID to persistent ID of current track
                end try
                previous track
                repeat 20 times
                    delay 0.05
                    try
                        if (persistent ID of current track) is not previousTrackID then exit repeat
                    end try
                end repeat
            end tell
            """
        case .toggleShuffle:
            return """
            tell application "Music"
                if shuffle enabled then
                    set shuffle enabled to false
                else
                    set shuffle enabled to true
                end if
            end tell
            """
        case .togglePlayPause:
            return """
            tell application "Music"
                playpause
            end tell
            """
        case .nextTrack:
            return """
            tell application "Music"
                set previousTrackID to ""
                try
                    set previousTrackID to persistent ID of current track
                end try
                next track
                repeat 20 times
                    delay 0.05
                    try
                        if (persistent ID of current track) is not previousTrackID then exit repeat
                    end try
                end repeat
            end tell
            """
        case .seek(let position):
            let value = String(
                format: "%.3f",
                locale: Locale(identifier: "en_US_POSIX"),
                position
            )
            return """
            tell application "Music"
                set player position to \(value)
            end tell
            """
        case .setVolume(let volume):
            let percentage = Int((min(max(volume, 0), 1) * 100).rounded())
            return """
            tell application "Music"
                set sound volume to \(percentage)
            end tell
            """
        }
    }
}

final class AppleMusicClient: @unchecked Sendable {
    private let readQueue = DispatchQueue(
        label: "NotchMusic.AppleMusicClient.read",
        qos: .utility
    )
    private let commandQueue = DispatchQueue(
        label: "NotchMusic.AppleMusicClient.command",
        qos: .userInitiated
    )
    private let artworkCacheLimit = 24
    private var artworkCache: [String: Data] = [:]
    private var artworkMisses: Set<String> = []
    private var lastEmbeddedArtwork: Data?
    private var lastEmbeddedArtworkAlbum: String?
    private var readScripts: [String: NSAppleScript] = [:]

    func read() async -> Result<MusicReadResult?, AppleMusicClientError> {
        await withCheckedContinuation { continuation in
            readQueue.async {
                continuation.resume(returning: self.readSynchronously())
            }
        }
    }

    func readAfterTrackChange() async -> Result<MusicReadResult?, AppleMusicClientError> {
        await withCheckedContinuation { continuation in
            readQueue.async {
                continuation.resume(returning: self.readAfterTrackChangeSynchronously())
            }
        }
    }

    func send(_ command: AppleMusicCommand) async -> Result<Void, AppleMusicClientError> {
        await withCheckedContinuation { continuation in
            commandQueue.async {
                continuation.resume(
                    returning: self.run(command.script).map { _ in () }
                )
            }
        }
    }

    private func readSynchronously() -> Result<MusicReadResult?, AppleMusicClientError> {
        let result = runRead(Self.metadataScript)
        guard case .success(let descriptor) = result else {
            return result.map { _ in nil }
        }

        let state = string(at: 1, from: descriptor)
        let title = string(at: 3, from: descriptor)
        guard !title.isEmpty else { return .success(nil) }

        let persistentID = string(at: 2, from: descriptor)
        let artist = string(at: 4, from: descriptor)
        let album = string(at: 5, from: descriptor)
        let trackID = persistentID.isEmpty
            ? "\(title)|\(artist)|\(album)"
            : persistentID

        return .success(
            makeReadResult(
                from: descriptor,
                trackID: trackID,
                state: state,
                artworkData: artworkData(for: trackID, album: album)
            )
        )
    }

    private func readAfterTrackChangeSynchronously()
        -> Result<MusicReadResult?, AppleMusicClientError> {
        let result = runRead(Self.trackChangeMetadataScript)
        guard case .success(let descriptor) = result else {
            return result.map { _ in nil }
        }

        let state = string(at: 1, from: descriptor)
        let title = string(at: 3, from: descriptor)
        guard !title.isEmpty else { return .success(nil) }

        let persistentID = string(at: 2, from: descriptor)
        let artist = string(at: 4, from: descriptor)
        let album = string(at: 5, from: descriptor)
        let trackID = persistentID.isEmpty
            ? "\(title)|\(artist)|\(album)"
            : persistentID
        let resolvedArtwork: Data?

        if let embeddedArtwork = descriptor.atIndex(10)?.data,
           !embeddedArtwork.isEmpty,
           let accepted = acceptedArtwork(
               embeddedArtwork,
               album: album
           ) {
            cacheArtwork(accepted, for: trackID)
            resolvedArtwork = accepted
        } else {
            resolvedArtwork = artworkData(for: trackID, album: album)
        }

        return .success(
            makeReadResult(
                from: descriptor,
                trackID: trackID,
                state: state,
                artworkData: resolvedArtwork
            )
        )
    }

    private func makeReadResult(
        from descriptor: NSAppleEventDescriptor,
        trackID: String,
        state: String,
        artworkData: Data?
    ) -> MusicReadResult? {
        let title = string(at: 3, from: descriptor)
        guard !title.isEmpty else { return nil }

        return MusicReadResult(
            trackID: trackID,
            title: title,
            artist: string(at: 4, from: descriptor),
            album: string(at: 5, from: descriptor),
            duration: double(at: 6, from: descriptor),
            position: double(at: 7, from: descriptor),
            isPlaying: state.caseInsensitiveCompare("playing") == .orderedSame,
            volume: min(max(double(at: 8, from: descriptor) / 100, 0), 1),
            isShuffleEnabled: descriptor.atIndex(9)?.booleanValue ?? false,
            artworkData: artworkData
        )
    }

    private func artworkData(for trackID: String, album: String) -> Data? {
        if let cached = artworkCache[trackID] {
            return cached
        }
        guard !artworkMisses.contains(trackID) else { return nil }

        guard case .success(let descriptor) = runRead(Self.artworkScript) else {
            artworkMisses.insert(trackID)
            return nil
        }

        let data = descriptor.data
        guard !data.isEmpty else {
            artworkMisses.insert(trackID)
            return nil
        }
        guard let accepted = acceptedArtwork(data, album: album) else {
            return nil
        }

        cacheArtwork(accepted, for: trackID)
        return accepted
    }

    private func acceptedArtwork(_ data: Data?, album: String) -> Data? {
        guard let data, data.count > 16 else { return nil }
        if let lastEmbeddedArtworkAlbum,
           lastEmbeddedArtworkAlbum != album,
           data == lastEmbeddedArtwork {
            return nil
        }
        lastEmbeddedArtwork = data
        lastEmbeddedArtworkAlbum = album
        return data
    }

    private func cacheArtwork(_ data: Data, for trackID: String) {
        if artworkCache.count >= artworkCacheLimit,
           let oldestKey = artworkCache.keys.first {
            artworkCache.removeValue(forKey: oldestKey)
        }
        artworkMisses.remove(trackID)
        artworkCache[trackID] = data
    }

    private func runRead(
        _ source: String
    ) -> Result<NSAppleEventDescriptor, AppleMusicClientError> {
        if let script = readScripts[source] {
            return execute(script)
        }
        guard let script = NSAppleScript(source: source) else {
            return .failure(.scriptError("无法创建 Apple Music 脚本"))
        }
        readScripts[source] = script
        return execute(script)
    }

    private func run(_ source: String) -> Result<NSAppleEventDescriptor, AppleMusicClientError> {
        guard let script = NSAppleScript(source: source) else {
            return .failure(.scriptError("无法创建 Apple Music 脚本"))
        }
        return execute(script)
    }

    private func execute(
        _ script: NSAppleScript
    ) -> Result<NSAppleEventDescriptor, AppleMusicClientError> {
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)

        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if code == -1743 || code == -1744 {
                return .failure(.permissionDenied)
            }
            let message = errorInfo[NSAppleScript.errorMessage] as? String
                ?? "无法读取 Apple Music"
            return .failure(.scriptError(message))
        }

        return .success(descriptor)
    }

    private func string(at index: Int, from descriptor: NSAppleEventDescriptor) -> String {
        descriptor.atIndex(index)?.stringValue ?? ""
    }

    private func double(at index: Int, from descriptor: NSAppleEventDescriptor) -> Double {
        descriptor.atIndex(index)?.doubleValue ?? 0
    }

    private static let metadataScript = """
    tell application "Music"
        set stateText to player state as text
        try
            set t to current track
            set trackID to persistent ID of t
            set trackName to name of t
            set trackArtist to artist of t
            set trackAlbum to album of t
            set trackDuration to duration of t
            set trackPosition to player position
            set trackVolume to sound volume
            set shuffleEnabled to shuffle enabled
            return {stateText, trackID, trackName, trackArtist, trackAlbum, trackDuration, trackPosition, trackVolume, shuffleEnabled}
        on error
            return {stateText, "", "", "", "", 0, 0, 0, false}
        end try
    end tell
    """

    private static let artworkScript = """
    tell application "Music"
        try
            set t to current track
            if (count of artworks of t) is 0 then return missing value
            return raw data of artwork 1 of t
        on error
            return missing value
        end try
    end tell
    """

    private static let trackChangeMetadataScript = """
    tell application "Music"
        set stateText to player state as text
        try
            set t to current track
            set trackID to persistent ID of t
            set trackName to name of t
            set trackArtist to artist of t
            set trackAlbum to album of t
            set trackDuration to duration of t
            set trackPosition to player position
            set trackVolume to sound volume
            set shuffleEnabled to shuffle enabled
            set artworkData to missing value
            if (count of artworks of t) > 0 then set artworkData to raw data of artwork 1 of t
            return {stateText, trackID, trackName, trackArtist, trackAlbum, trackDuration, trackPosition, trackVolume, shuffleEnabled, artworkData}
        on error
            return {stateText, "", "", "", "", 0, 0, 0, false, missing value}
        end try
    end tell
    """
}
