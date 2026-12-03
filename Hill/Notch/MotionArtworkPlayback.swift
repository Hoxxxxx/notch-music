import AppKit
import AVFoundation
import SwiftUI

@MainActor
final class MotionArtworkPlaybackModel: ObservableObject {
    @Published private(set) var hasArtwork = false
    @Published private(set) var isReady = false

    let player = AVPlayer()

    private var loadedAlbumKey = ""
    private var loadedURL: URL?
    private var loadGeneration = 0
    private var shouldPlay = false
    private var itemObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?

    init() {
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                guard let self,
                      let item = notification.object as? AVPlayerItem,
                      item === self.player.currentItem else {
                    return
                }
                self.player.seek(to: .zero)
                if self.shouldPlay {
                    self.player.play()
                }
            }
        }
    }

    deinit {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    func load(
        query: MotionArtworkQuery,
        albumKey: String,
        enabled: Bool
    ) async {
        guard enabled else {
            unload()
            return
        }

        if albumKey != loadedAlbumKey {
            reset()
            loadedAlbumKey = albumKey
        }

        guard loadedURL == nil else { return }

        let generation = loadGeneration
        guard let artwork = await MotionArtworkProvider.shared.motionArtwork(
            for: query
        ) else {
            return
        }
        guard !Task.isCancelled,
              generation == loadGeneration,
              albumKey == loadedAlbumKey else {
            return
        }

        loadedURL = artwork.videoURL
        let item = AVPlayerItem(url: artwork.videoURL)
        itemObservation = item.observe(\.status, options: [.initial, .new]) {
            [weak self] item, _ in
            Task { @MainActor in
                guard let self, item === self.player.currentItem else {
                    return
                }
                switch item.status {
                case .readyToPlay:
                    self.isReady = true
                    if self.shouldPlay {
                        self.player.play()
                    }
                case .failed:
                    self.isReady = false
                    self.hasArtwork = false
                default:
                    break
                }
            }
        }
        hasArtwork = true
        isReady = false
        player.replaceCurrentItem(with: item)
    }

    func setPlaying(_ playing: Bool) {
        shouldPlay = playing
        guard playing, isReady else {
            player.pause()
            return
        }
        player.play()
    }

    func unload() {
        guard hasArtwork || loadedURL != nil || !loadedAlbumKey.isEmpty else {
            return
        }
        reset()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func reset() {
        loadGeneration += 1
        loadedAlbumKey = ""
        loadedURL = nil
        hasArtwork = false
        isReady = false
        itemObservation = nil
    }
}

struct MotionArtworkVideoLayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> MotionArtworkVideoLayerView {
        MotionArtworkVideoLayerView(player: player)
    }

    func updateNSView(
        _ nsView: MotionArtworkVideoLayerView,
        context: Context
    ) {
        nsView.playerLayer?.player = player
    }
}

final class MotionArtworkVideoLayerView: NSView {
    init(player: AVPlayer) {
        super.init(frame: .zero)
        wantsLayer = true
        playerLayer?.player = player
        playerLayer?.videoGravity = .resizeAspectFill
        playerLayer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        AVPlayerLayer()
    }

    var playerLayer: AVPlayerLayer? {
        layer as? AVPlayerLayer
    }
}
