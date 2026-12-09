import AppKit
import Combine
import Foundation

enum TrackTransitionDirection {
    case forward
    case backward
}

@MainActor
final class MusicMonitor: ObservableObject {
    @Published private(set) var snapshot: MusicSnapshot?
    @Published private(set) var trackTransitionDirection:
        TrackTransitionDirection = .forward
    @Published private(set) var isConnected = false
    @Published private(set) var isMusicRunning = false
    @Published private(set) var needsPermission = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var isSendingCommand = false

    private let client = AppleMusicClient()
    private let catalogArtwork = AppleMusicCatalogArtworkProvider()
    private let artworkImages = NSCache<NSString, NSImage>()
    private let connectionKey = "NotchMusic.didConnectAppleMusic"
    private var pollTask: Task<Void, Never>?
    private var musicNotificationTask: Task<Void, Never>?
    private var followUpRefreshTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var volumeTask: Task<Void, Never>?
    private var pendingVolume: Double?
    private var stateRevision = 0
    private var pendingPlaybackState: Bool?
    private var pendingPlaybackStateDeadline: Date?
    private var pendingShuffleState: Bool?
    private var pendingShuffleStateDeadline: Date?
    private var pendingTrackTransitionDirection: TrackTransitionDirection?
    private var pendingTrackTransitionDeadline: Date?
    private var trackChangedAt: Date?
    private var artworkRequestID = UUID()
    private var artworkRequestTrackID: String?

    private static let artworkHandoffDelay: TimeInterval = 0.16

    init() {
        artworkImages.countLimit = 12
        isConnected = UserDefaults.standard.bool(forKey: connectionKey)
        if isConnected {
            startPolling()
        }
    }

    func connect() {
        guard !isConnected else {
            refreshNow()
            return
        }

        isConnected = true
        UserDefaults.standard.set(true, forKey: connectionKey)
        startPolling()
    }

    func disconnect() {
        pollTask?.cancel()
        pollTask = nil
        musicNotificationTask?.cancel()
        musicNotificationTask = nil
        followUpRefreshTask?.cancel()
        followUpRefreshTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        volumeTask?.cancel()
        volumeTask = nil
        pendingVolume = nil
        pendingPlaybackState = nil
        pendingPlaybackStateDeadline = nil
        pendingShuffleState = nil
        pendingShuffleStateDeadline = nil
        pendingTrackTransitionDirection = nil
        pendingTrackTransitionDeadline = nil
        trackChangedAt = nil
        artworkRequestID = UUID()
        artworkRequestTrackID = nil
        isConnected = false
        UserDefaults.standard.set(false, forKey: connectionKey)
        snapshot = nil
        needsPermission = false
        errorMessage = nil
    }

    func refreshNow() {
        Task {
            await refresh()
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        musicNotificationTask?.cancel()
        musicNotificationTask = nil
        followUpRefreshTask?.cancel()
        followUpRefreshTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        volumeTask?.cancel()
        volumeTask = nil
        pendingVolume = nil
        trackChangedAt = nil
        artworkRequestTrackID = nil
    }

    func openAppleMusic() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") else {
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    func openAutomationSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func previousTrack() {
        guard isConnected, isMusicRunning, !isSendingCommand else { return }
        pendingTrackTransitionDirection = .backward
        pendingTrackTransitionDeadline = Date().addingTimeInterval(2)
        perform(.previousTrack)
    }

    func toggleShuffle() {
        guard isConnected,
              isMusicRunning,
              !isSendingCommand,
              let snapshot else {
            perform(.toggleShuffle)
            return
        }

        let targetState = !snapshot.isShuffleEnabled
        pendingShuffleState = targetState
        pendingShuffleStateDeadline = Date().addingTimeInterval(1)
        self.snapshot = snapshot.updating(isShuffleEnabled: targetState)
        perform(.toggleShuffle, rollbackSnapshot: snapshot)
    }

    func togglePlayPause() {
        guard isConnected,
              isMusicRunning,
              !isSendingCommand,
              let snapshot else {
            perform(.togglePlayPause)
            return
        }

        let targetState = !snapshot.isPlaying
        pendingPlaybackState = targetState
        pendingPlaybackStateDeadline = Date().addingTimeInterval(1)
        let currentPosition = snapshot.elapsed(at: Date())
        self.snapshot = snapshot.updating(
            position: currentPosition,
            isPlaying: targetState
        )
        perform(.togglePlayPause, rollbackSnapshot: snapshot)
    }

    func nextTrack() {
        guard isConnected, isMusicRunning, !isSendingCommand else { return }
        pendingTrackTransitionDirection = .forward
        pendingTrackTransitionDeadline = Date().addingTimeInterval(2)
        perform(.nextTrack)
    }

    func seek(to position: TimeInterval) {
        guard let snapshot, snapshot.duration > 0 else { return }
        let clamped = min(max(position, 0), snapshot.duration)
        self.snapshot = snapshot.updating(position: clamped)
        perform(.seek(to: clamped))
    }

    func setVolume(_ volume: Double) {
        guard isConnected, isMusicRunning, let snapshot else { return }
        let clamped = min(max(volume, 0), 1)
        stateRevision &+= 1
        self.snapshot = snapshot.updating(volume: clamped)
        pendingVolume = clamped

        guard volumeTask == nil else { return }
        volumeTask = Task {
            await flushVolumeCommands()
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refresh()
                let delay: UInt64 = self.needsPermission ? 8 : 2
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            }
        }
        startMusicNotifications()
    }

    private func startMusicNotifications() {
        musicNotificationTask?.cancel()
        musicNotificationTask = Task { [weak self] in
            let notifications =
                DistributedNotificationCenter.default().notifications(
                    named: NSNotification.Name("com.apple.Music.playerInfo")
                )
            for await _ in notifications {
                guard !Task.isCancelled, let self else { return }
                await self.refresh()
                self.scheduleFollowUpRefresh()
            }
        }
    }

    private func scheduleFollowUpRefresh() {
        followUpRefreshTask?.cancel()
        followUpRefreshTask = Task { [weak self] in
            guard let self else { return }
            for delay in [250, 800] {
                try? await Task.sleep(
                    nanoseconds: UInt64(delay) * 1_000_000
                )
                guard !Task.isCancelled else { return }
                await self.refresh()
            }
        }
    }

    private func refresh(afterTrackChange: Bool = false) async {
        guard isConnected, !isSendingCommand else { return }
        let revision = stateRevision

        let running = Self.appleMusicIsRunning
        isMusicRunning = running
        guard running else {
            snapshot = nil
            needsPermission = false
            errorMessage = nil
            cancelArtworkRequest()
            trackChangedAt = nil
            return
        }

        let result = afterTrackChange
            ? await client.readAfterTrackChange()
            : await client.read()
        guard !Task.isCancelled,
              !isSendingCommand,
              revision == stateRevision else { return }

        switch result {
        case .success(let value):
            needsPermission = false
            errorMessage = nil
            if let value {
                let isSameTrack = snapshot?.trackID == value.trackID
                let resolvedPlaybackState = resolvedPlaybackState(
                    actual: value.isPlaying
                )
                let resolvedShuffleState = resolvedShuffleState(
                    actual: value.isShuffleEnabled
                )
                if let currentTrackID = snapshot?.trackID,
                   currentTrackID != value.trackID {
                    let deadline = pendingTrackTransitionDeadline
                    let hasPendingDirection =
                        deadline.map { $0 >= Date() } == true
                    trackTransitionDirection = hasPendingDirection
                        ? pendingTrackTransitionDirection ?? .forward
                        : .forward
                    pendingTrackTransitionDirection = nil
                    pendingTrackTransitionDeadline = nil
                    trackChangedAt = Date()
                    cancelArtworkRequest()
                }
                let artwork = artworkImage(for: value)
                    ?? (isSameTrack ? snapshot?.artwork : nil)
                let nextSnapshot = MusicSnapshot(
                    trackID: value.trackID,
                    title: value.title,
                    artist: value.artist,
                    album: value.album,
                    duration: value.duration,
                    position: value.position,
                    isPlaying: resolvedPlaybackState,
                    volume: value.volume,
                    isShuffleEnabled: resolvedShuffleState,
                    artwork: artwork,
                    sampledAt: Date()
                )
                if !isSameSnapshot(nextSnapshot) {
                    snapshot = nextSnapshot
                }
                if artwork == nil {
                    requestCatalogArtwork(for: nextSnapshot)
                } else if isSameTrack,
                          artworkRequestTrackID == value.trackID {
                    cancelArtworkRequest()
                }
            } else {
                snapshot = nil
                cancelArtworkRequest()
                trackChangedAt = nil
            }
        case .failure(let error):
            snapshot = nil
            cancelArtworkRequest()
            trackChangedAt = nil
            switch error {
            case .permissionDenied:
                needsPermission = true
                errorMessage = nil
            case .scriptError(let message):
                needsPermission = false
                errorMessage = message
            }
        }
    }

    private func perform(
        _ command: AppleMusicCommand,
        rollbackSnapshot: MusicSnapshot? = nil
    ) {
        guard isConnected, isMusicRunning, !isSendingCommand else { return }
        stateRevision &+= 1
        isSendingCommand = true

        Task {
            let result = await client.send(command)
            isSendingCommand = false
            guard !Task.isCancelled else { return }

            switch result {
            case .success:
                switch command {
                case .previousTrack, .nextTrack:
                    await refresh(afterTrackChange: true)
                    scheduleFollowUpRefresh()
                default:
                    await refresh()
                }
            case .failure(let error):
                pendingTrackTransitionDirection = nil
                pendingTrackTransitionDeadline = nil
                if let rollbackSnapshot {
                    snapshot = rollbackSnapshot
                    pendingPlaybackState = nil
                    pendingPlaybackStateDeadline = nil
                    pendingShuffleState = nil
                    pendingShuffleStateDeadline = nil
                }
                handleCommandFailure(error)
            }
        }
    }

    private func flushVolumeCommands() async {
        while !Task.isCancelled, let volume = pendingVolume {
            pendingVolume = nil
            let result = await client.send(.setVolume(volume))
            guard !Task.isCancelled else { return }

            if case .failure(let error) = result {
                handleCommandFailure(error)
                break
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        volumeTask = nil
    }

    private func handleCommandFailure(_ error: AppleMusicClientError) {
        switch error {
        case .permissionDenied:
            needsPermission = true
            errorMessage = nil
        case .scriptError(let message):
            errorMessage = message
        }
    }

    private func artworkImage(for value: MusicReadResult) -> NSImage? {
        guard let data = value.artworkData else { return nil }
        let key = value.trackID as NSString
        if let cached = artworkImages.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(data: data) else { return nil }
        artworkImages.setObject(image, forKey: key)
        return image
    }

    private func cancelArtworkRequest() {
        artworkTask?.cancel()
        artworkTask = nil
        artworkRequestID = UUID()
        artworkRequestTrackID = nil
    }

    private func requestCatalogArtwork(for snapshot: MusicSnapshot) {
        guard snapshot.artwork == nil else { return }
        let trackID = snapshot.trackID
        guard artworkRequestTrackID != trackID else { return }
        artworkRequestTrackID = trackID

        let requestID = UUID()
        artworkRequestID = requestID
        let title = snapshot.title
        let artist = snapshot.artist
        let album = snapshot.album
        let duration = snapshot.duration
        let trackChangedAt = trackChangedAt

        artworkTask = Task { [weak self] in
            guard let self else { return }
            guard let data = await self.catalogArtwork.artwork(
                title: title,
                artist: artist,
                album: album,
                duration: duration
            ) else {
                if self.artworkRequestID == requestID {
                    self.artworkRequestTrackID = nil
                    self.artworkTask = nil
                }
                return
            }

            if let trackChangedAt {
                let elapsed = Date().timeIntervalSince(trackChangedAt)
                let remaining = Self.artworkHandoffDelay - elapsed
                if remaining > 0 {
                    try? await Task.sleep(
                        nanoseconds: UInt64(
                            remaining * 1_000_000_000
                        )
                    )
                }
            }

            guard !Task.isCancelled,
                  self.artworkRequestID == requestID,
                  let current = self.snapshot,
                  current.trackID == trackID,
                  current.artwork == nil,
                  let image = NSImage(data: data) else {
                if self.artworkRequestID == requestID {
                    self.artworkRequestTrackID = nil
                    self.artworkTask = nil
                }
                return
            }

            ArtworkPalette.invalidate(trackID: trackID)
            self.artworkImages.setObject(
                image,
                forKey: trackID as NSString
            )
            self.artworkRequestTrackID = nil
            self.artworkTask = nil
            self.snapshot = MusicSnapshot(
                trackID: current.trackID,
                title: current.title,
                artist: current.artist,
                album: current.album,
                duration: current.duration,
                position: current.elapsed(at: Date()),
                isPlaying: current.isPlaying,
                volume: current.volume,
                isShuffleEnabled: current.isShuffleEnabled,
                artwork: image,
                sampledAt: Date()
            )
        }
    }

    private func isSameSnapshot(_ next: MusicSnapshot) -> Bool {
        guard let current = snapshot else { return false }
        return current.trackID == next.trackID
            && current.title == next.title
            && current.artist == next.artist
            && current.album == next.album
            && current.duration == next.duration
            && current.position == next.position
            && current.isPlaying == next.isPlaying
            && current.volume == next.volume
            && current.isShuffleEnabled == next.isShuffleEnabled
            && current.artwork === next.artwork
    }

    private func resolvedPlaybackState(actual: Bool) -> Bool {
        guard let pendingPlaybackState else { return actual }

        let expired = Date() >= (pendingPlaybackStateDeadline ?? .distantPast)
        if actual == pendingPlaybackState || expired {
            self.pendingPlaybackState = nil
            pendingPlaybackStateDeadline = nil
            return actual
        }

        return pendingPlaybackState
    }

    private func resolvedShuffleState(actual: Bool) -> Bool {
        guard let pendingShuffleState else { return actual }

        let expired = Date() >= (pendingShuffleStateDeadline ?? .distantPast)
        if actual == pendingShuffleState || expired {
            self.pendingShuffleState = nil
            pendingShuffleStateDeadline = nil
            return actual
        }

        return pendingShuffleState
    }

    private static var appleMusicIsRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.apple.Music"
        }
    }
}
