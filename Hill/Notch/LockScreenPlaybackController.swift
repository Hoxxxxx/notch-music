import AppKit
import Combine
import SwiftUI

enum LockScreenPlaybackSettings {
    static let isEnabledKey = "NotchMusic.lockScreenPlaybackEnabled"
    static let backgroundStyleKey =
        "NotchMusic.lockScreenPlaybackBackgroundStyle"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: isEnabledKey) as? Bool ?? true
    }
}

enum LockScreenBackgroundStyle: String, CaseIterable, Identifiable {
    case liquidGlass
    case tintedGlass
    case cinematic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liquidGlass:
            return "液态玻璃"
        case .tintedGlass:
            return "深色玻璃"
        case .cinematic:
            return "胶片海报"
        }
    }

    var cardBaseWidth: CGFloat {
        self == .cinematic ? 366 : 350
    }

    var cardAspectRatio: CGFloat {
        154 / cardBaseWidth
    }
}

@MainActor
final class LockScreenPlaybackModel: ObservableObject {
    @Published var showsLyrics: Bool
    @Published var isPresented = false

    init() {
        showsLyrics = false
#if DEBUG
        if ProcessInfo.processInfo.environment[
            "NOTCHMUSIC_LOCKSCREEN_LYRICS"
        ] == "1" {
            showsLyrics = true
        }
#endif
    }
}

final class LockScreenPlaybackPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class LockScreenPlaybackHostingView<Content: View>:
    NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
final class LockScreenPlaybackController {
    private let musicMonitor: MusicMonitor
    private let systemActivityMonitor: SystemActivityMonitor
    private let appVolumeMixer: AppVolumeMixer
    private let audioSpectrumMonitor: AudioSpectrumMonitor
    private let model = LockScreenPlaybackModel()
    private let panel: LockScreenPlaybackPanel
    private let lockScreenIsland = LockScreenIslandController()
    private var cancellables: Set<AnyCancellable> = []
    private var defaultsObserver: DefaultsKeyObserver?
    private var pendingPresentationTask: Task<Void, Never>?
    private var screenLockBeganAt: Date?
    private var isPresented = false

    init(
        musicMonitor: MusicMonitor,
        systemActivityMonitor: SystemActivityMonitor,
        appVolumeMixer: AppVolumeMixer,
        audioSpectrumMonitor: AudioSpectrumMonitor
    ) {
        self.musicMonitor = musicMonitor
        self.systemActivityMonitor = systemActivityMonitor
        self.appVolumeMixer = appVolumeMixer
        self.audioSpectrumMonitor = audioSpectrumMonitor

        let panel = LockScreenPlaybackPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.panel = panel

        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true

        panel.contentView = LockScreenPlaybackHostingView(
            rootView: LockScreenPlaybackView(
                musicMonitor: musicMonitor,
                model: model
            )
            .environmentObject(audioSpectrumMonitor)
        )
        panel.contentView?.wantsLayer = true
        panel.contentView?.autoresizingMask = [.width, .height]
        panel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
    }

    func start() {
#if DEBUG
        if ProcessInfo.processInfo.environment[
            "NOTCHMUSIC_LOCKSCREEN_PREVIEW"
        ] == "1" {
            appVolumeMixer.start(refreshImmediately: true)
            updateWindowFrame()
            panel.orderFrontRegardless()
            isPresented = true
            model.isPresented = true
            return
        }
#endif
        systemActivityMonitor.$isScreenLocked
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isLocked in
                Task { @MainActor in
                    self?.screenLockBeganAt = isLocked ? Date() : nil
                    self?.refreshVisibility()
                }
            }
            .store(in: &cancellables)

        musicMonitor.$snapshot
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshVisibility()
                }
            }
            .store(in: &cancellables)

        defaultsObserver = DefaultsKeyObserver(
            keys: [LockScreenPlaybackSettings.isEnabledKey]
        ) { [weak self] in
            self?.refreshVisibility()
        }

        refreshVisibility()
    }

    func screenParametersDidChange() {
        guard isPresented else { return }
        updateWindowFrame()
    }

    func stop() {
        pendingPresentationTask?.cancel()
        pendingPresentationTask = nil
        model.isPresented = false
        guard isPresented else { return }
        isPresented = false
        lockScreenIsland.leave(panel: panel, orderFront: false)
        panel.orderOut(nil)
    }

    private func refreshVisibility() {
        let shouldShow = LockScreenPlaybackSettings.isEnabled
            && systemActivityMonitor.isScreenLocked
            && musicMonitor.snapshot != nil
        guard shouldShow else {
            pendingPresentationTask?.cancel()
            pendingPresentationTask = nil
            model.isPresented = false
            guard isPresented else { return }
            isPresented = false
            model.showsLyrics = false
            lockScreenIsland.leave(panel: panel, orderFront: false)
            panel.orderOut(nil)
            return
        }

        if isPresented {
            model.isPresented = true
            appVolumeMixer.start(refreshImmediately: true)
            updateWindowFrame()
            panel.orderFrontRegardless()
            return
        }

        let lockScreenElapsed = Date().timeIntervalSince(
            screenLockBeganAt ?? .distantPast
        )
        let remainingDelay = max(0, 0.10 - lockScreenElapsed)
        guard remainingDelay > 0 else {
            presentLockScreen()
            return
        }

        guard pendingPresentationTask == nil else { return }
        let delay = UInt64(remainingDelay * 1_000_000_000)
        pendingPresentationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            self.pendingPresentationTask = nil
            self.presentLockScreen()
        }
    }

    private func presentLockScreen() {
        guard LockScreenPlaybackSettings.isEnabled,
              systemActivityMonitor.isScreenLocked,
              musicMonitor.snapshot != nil,
              !isPresented else {
            return
        }

        appVolumeMixer.start(refreshImmediately: true)
        updateWindowFrame()
        isPresented = lockScreenIsland.enter(
            panel: panel,
            interactive: true
        )
        model.isPresented = isPresented
        if !isPresented {
            panel.orderOut(nil)
        }
    }

    private func updateWindowFrame(animated: Bool = false) {
        guard let screen = lockScreenScreen() else { return }

        let style = LockScreenBackgroundStyle(
            rawValue: UserDefaults.standard.string(
                forKey: LockScreenPlaybackSettings.backgroundStyleKey
            ) ?? ""
        ) ?? .tintedGlass
        let cardWidth = min(
            screen.frame.width * 0.21,
            style.cardBaseWidth
        )
        let cardHeight = cardWidth * style.cardAspectRatio
        let margin: CGFloat = 18
        let size = CGSize(
            width: cardWidth + margin * 2,
            height: cardHeight + margin * 2
        )
        // Keep the card just above the lock-screen credential stack.
        let centerY = screen.frame.midY - screen.frame.height * 0.11
        let frame = NSRect(
            x: screen.frame.midX - size.width / 2,
            y: centerY - size.height / 2,
            width: size.width,
            height: size.height
        )

        if animated, isPresented {
            panel.setFrame(frame, display: true, animate: true)
            return
        }

        panel.setFrame(frame, display: true)
        panel.contentView?.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private func lockScreenScreen() -> NSScreen? {
        NotchGeometry.activeScreen() ?? NSScreen.screens.first
    }
}

struct LockScreenPlaybackView: View {
    @ObservedObject var musicMonitor: MusicMonitor
    @ObservedObject var model: LockScreenPlaybackModel
    var snapshotOverride: MusicSnapshot? = nil
    var allowsInteraction = true
    @StateObject private var lyricsController = LyricsController()
    @ObservedObject private var lyricsStyle =
        LyricsStyleSettingsStore.lockScreen
    @StateObject private var motionPlayback = MotionArtworkPlaybackModel()
    @EnvironmentObject private var audioSpectrumMonitor:
        AudioSpectrumMonitor
    @Environment(\.settingsPreviewsActive) private var previewsActive
    @AppStorage(LockScreenPlaybackSettings.backgroundStyleKey)
    private var backgroundStyleRaw =
        LockScreenBackgroundStyle.tintedGlass.rawValue

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let shadowMargin: CGFloat = 18

    private var currentSnapshot: MusicSnapshot? {
        snapshotOverride ?? musicMonitor.snapshot
    }

    private var motionAlbumKey: String {
        guard let snapshot = currentSnapshot else { return "" }
        let album = snapshot.album.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if album.isEmpty {
            return "\(snapshot.artist.lowercased())|"
                + snapshot.title.lowercased()
        }
        return "\(snapshot.artist.lowercased())|\(album.lowercased())"
    }

    private var motionEnabled: Bool {
        backgroundStyle == .cinematic
            && allowsInteraction
            && !reduceMotion
            && model.isPresented
    }

    private var motionTaskKey: String {
        "\(backgroundStyle.rawValue)|\(motionAlbumKey)|\(motionEnabled)"
    }

    private var motionShouldPlay: Bool {
        motionEnabled && (currentSnapshot?.isPlaying ?? false)
    }

    var body: some View {
        GeometryReader { proxy in
            let cardWidth = max(
                0,
                proxy.size.width - shadowMargin * 2
            )
            let cardHeight = cardWidth * backgroundStyle.cardAspectRatio

            if let snapshot = snapshotOverride ?? musicMonitor.snapshot,
               cardWidth > 0 {
                let scale = cardWidth / backgroundStyle.cardBaseWidth
                let shape = RoundedRectangle(
                    cornerRadius: 20 * scale,
                    style: .continuous
                )

                card(
                    snapshot: snapshot,
                    scale: scale,
                    shape: shape
                )
                    .frame(width: cardWidth, height: cardHeight)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(
                                        backgroundStyle == .liquidGlass
                                            ? 0.14
                                            : backgroundStyle == .cinematic
                                                ? 0.10
                                            : 0.20
                                    ),
                                    Color.white.opacity(
                                        backgroundStyle == .liquidGlass
                                            ? 0.02
                                            : backgroundStyle == .cinematic
                                                ? 0.01
                                            : 0.03
                                    )
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: backgroundStyle == .liquidGlass
                                ? 0.5
                                : 0.6
                        )
                    }
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity
                    )
            }
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(allowsInteraction)
        .onChange(of: model.showsLyrics) { _, showsLyrics in
            guard showsLyrics, let snapshot = musicMonitor.snapshot else {
                return
            }
            lyricsController.load(for: snapshot)
        }
        .onChange(of: musicMonitor.snapshot?.trackID) { _, _ in
            guard model.showsLyrics, let snapshot = musicMonitor.snapshot else {
                return
            }
            lyricsController.load(for: snapshot)
        }
        .task(id: model.showsLyrics) {
            guard model.showsLyrics,
                  let snapshot = musicMonitor.snapshot else {
                return
            }
            lyricsController.load(for: snapshot)
        }
        .task(id: motionTaskKey) {
            guard motionEnabled, let snapshot = currentSnapshot else {
                motionPlayback.unload()
                return
            }
            await motionPlayback.load(
                query: MotionArtworkQuery(
                    title: snapshot.title,
                    artist: snapshot.artist,
                    album: snapshot.album
                ),
                albumKey: motionAlbumKey,
                enabled: motionEnabled
            )
            motionPlayback.setPlaying(motionShouldPlay)
        }
        .onChange(of: motionShouldPlay) { _, shouldPlay in
            motionPlayback.setPlaying(shouldPlay)
        }
        .onChange(of: motionPlayback.isReady) { _, isReady in
            guard isReady else { return }
            motionPlayback.setPlaying(motionShouldPlay)
        }
    }

    private func card(
        snapshot: MusicSnapshot,
        scale: CGFloat,
        shape: RoundedRectangle
    ) -> some View {
        return ZStack {
            if backgroundStyle == .cinematic {
                cinematicBackdrop(snapshot: snapshot, scale: scale)

                cinematicContent(snapshot: snapshot, scale: scale)
                    .frame(
                        width:
                            (LockScreenBackgroundStyle.cinematic.cardBaseWidth
                                - 32) * scale,
                        height: 136 * scale,
                        alignment: .topLeading
                    )
                    .padding(.horizontal, 16 * scale)
                    .padding(.top, 10 * scale)
                    .padding(.bottom, 8 * scale)
            } else {
                cardBackground(
                    shape: shape,
                    cornerRadius: 20 * scale
                )

                glassLayout(snapshot: snapshot, scale: scale)
            }
        }
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.12)
                : .spring(response: 0.34, dampingFraction: 0.86),
            value: model.showsLyrics
        )
    }

    @ViewBuilder
    private func cardBackground(
        shape: RoundedRectangle,
        cornerRadius: CGFloat
    ) -> some View {
        switch backgroundStyle {
        case .liquidGlass:
            LockScreenLiquidGlassBackdrop(
                cornerRadius: cornerRadius
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        case .tintedGlass:
            shape
                .fill(.ultraThinMaterial)
                .overlay {
                    shape.fill(Color.black.opacity(0.36))
                }
                .overlay {
                    shape.fill(Color.white.opacity(0.02))
                }
        case .cinematic:
            Color.clear
        }
    }

    private var backgroundStyle: LockScreenBackgroundStyle {
        LockScreenBackgroundStyle(rawValue: backgroundStyleRaw)
            ?? .tintedGlass
    }

    private func glassLayout(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        GeometryReader { proxy in
            let contentWidth = max(0, proxy.size.width - 32 * scale)
            let progressHeight = 18 * scale
            let controlsHeight = 32 * scale
            let bottomPadding = 8 * scale
            let lyricsTopPadding = 3 * scale
            let lyricsHeight = max(
                0,
                proxy.size.height
                    - bottomPadding
                    - controlsHeight
                    - 3 * scale
                    - progressHeight
                    + 3.75 * scale
                    - lyricsTopPadding
            )
            let progressGap = (model.showsLyrics ? 3 : 15) * scale

            ZStack(alignment: .topLeading) {
                Group {
                    if model.showsLyrics {
                        HillLyricsView(
                            snapshot: snapshot,
                            state: lyricsController.state,
                            width: contentWidth,
                            height: lyricsHeight,
                            showsBackButton: false,
                            fillsHeight: true,
                            animation: lyricsStyle.configuration(
                                base: .compact
                            ),
                            animates: previewsActive,
                            onBack: {
                                model.showsLyrics = false
                            },
                            onRetry: {
                                lyricsController.retry(for: snapshot)
                            }
                        )
                        .padding(.top, lyricsTopPadding)
                    } else {
                        nowPlayingHeader(
                            snapshot: snapshot,
                            scale: scale
                        )
                        .frame(height: 50 * scale)
                        .padding(.top, 16 * scale)
                    }
                }
                .padding(.horizontal, 16 * scale)
                .transition(
                    .opacity.combined(with: .scale(scale: 0.985))
                )

                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    progress(snapshot: snapshot, scale: scale)

                    controls(snapshot: snapshot, scale: scale)
                        .padding(.top, progressGap)
                }
                .padding(.horizontal, 16 * scale)
                .padding(.bottom, bottomPadding)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cinematicBackdrop(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        return ZStack {
            ZStack {
                cinematicBlurredArtwork(snapshot: snapshot, scale: scale)

                if motionPlayback.hasArtwork {
                    MotionArtworkVideoLayer(player: motionPlayback.player)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity
                        )
                        .scaleEffect(1.12)
                        .blur(radius: 6 * scale)
                        .saturation(1.22)
                        .opacity(motionPlayback.isReady ? 1 : 0)
                        .animation(
                            .easeOut(duration: 0.4),
                            value: motionPlayback.isReady
                        )
                }
            }
            .clipped()
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.20), location: 0),
                        .init(color: .black.opacity(0.16), location: 0.62),
                        .init(color: .black.opacity(0.08), location: 0.88),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }

            cinematicFullArtwork(snapshot: snapshot, scale: scale)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func cinematicBlurredArtwork(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        Group {
            if let artwork = snapshot.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .scaleEffect(1.12)
                    .blur(radius: 6 * scale)
                    .saturation(1.22)
            } else {
                LinearGradient(
                    colors: [Color(white: 0.30), Color(white: 0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .modifier(ArtworkFade(artwork: snapshot.artwork))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func cinematicFullArtwork(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        let side = 130 * scale
        let shape = RoundedRectangle(
            cornerRadius: 14 * scale,
            style: .continuous
        )

        return ZStack {
            Group {
                if let artwork = snapshot.artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    ArtworkPlaceholderNote(size: side)
                }
            }
            .modifier(ArtworkFade(artwork: snapshot.artwork))

            if motionPlayback.hasArtwork {
                MotionArtworkVideoLayer(player: motionPlayback.player)
                    .opacity(motionPlayback.isReady ? 1 : 0)
                    .animation(
                        .easeOut(duration: 0.4),
                        value: motionPlayback.isReady
                    )
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .shadow(
            color: .black.opacity(0.32),
            radius: 9 * scale,
            y: 4 * scale
        )
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: .trailing
        )
        .padding(.trailing, 12 * scale)
    }

    private func cinematicContent(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        Group {
            if model.showsLyrics {
                cinematicLyricsArea(snapshot: snapshot, scale: scale)
                    .frame(
                        width: 208 * scale,
                        height: 130 * scale,
                        alignment: .topLeading
                    )
                    .padding(.top, 2 * scale)
            } else {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    cinematicInfoSlot(snapshot: snapshot, scale: scale)
                        .frame(width: 192 * scale, height: 46 * scale)

                    Spacer(minLength: 0)

                    progress(
                        snapshot: snapshot,
                        scale: scale,
                        showsTimeLabels: false
                    )
                    .frame(width: 192 * scale)

                    Spacer(minLength: 0)

                    cinematicControls(snapshot: snapshot, scale: scale)

                    Spacer(minLength: 0)
                }
                .frame(width: 192 * scale, height: 136 * scale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func cinematicLyricsArea(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        let width = 208 * scale
        let height = 130 * scale
        var animation = lyricsStyle.configuration(base: .compact)
        animation.balancedWrapping = false

        return HillLyricsView(
            snapshot: snapshot,
            state: lyricsController.state,
            width: width,
            height: height,
            showsBackButton: true,
            usesGlassBackButton: true,
            fillsHeight: true,
            animation: animation,
            animates: previewsActive,
            onBack: {
                model.showsLyrics = false
            },
            onRetry: {
                lyricsController.retry(for: snapshot)
            }
        )
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.14),
                    .init(color: .black, location: 0.86),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private func cinematicInfoSlot(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        VStack(alignment: .center, spacing: 1 * scale) {
            Text(snapshot.title)
                .font(
                    .system(
                        size: 25.5 * scale,
                        weight: .regular,
                        design: .serif
                    )
                )
                .tracking(-0.2 * scale)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.54)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

            Text(snapshot.artist)
                .font(
                    .system(
                        size: 11.5 * scale,
                        weight: .regular,
                        design: .serif
                    )
                )
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadow(
            color: .black.opacity(0.48),
            radius: 6 * scale,
            y: 2 * scale
        )
    }

    private func cinematicControls(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        HStack(spacing: 12 * scale) {
            LockScreenControlButton(
                systemName: model.showsLyrics
                    ? "quote.bubble.fill"
                    : "quote.bubble",
                label: model.showsLyrics ? "返回播放界面" : "歌词",
                size: 11 * scale,
                frameSize: 24 * scale,
                isActive: model.showsLyrics
            ) {
                model.showsLyrics.toggle()
            }

            LockScreenControlButton(
                systemName: "backward.fill",
                label: "上一首",
                size: 11 * scale,
                frameSize: 24 * scale,
                direction: -1,
                action: musicMonitor.previousTrack
            )

            LockScreenControlButton(
                systemName: snapshot.isPlaying ? "pause.fill" : "play.fill",
                label: snapshot.isPlaying ? "暂停" : "播放",
                size: 18 * scale,
                frameSize: 32 * scale,
                action: musicMonitor.togglePlayPause
            )

            LockScreenControlButton(
                systemName: "forward.fill",
                label: "下一首",
                size: 11 * scale,
                frameSize: 24 * scale,
                direction: 1,
                action: musicMonitor.nextTrack
            )

            LockScreenControlButton(
                systemName: "shuffle",
                label: snapshot.isShuffleEnabled
                    ? "关闭随机播放"
                    : "开启随机播放",
                size: 10.5 * scale,
                frameSize: 24 * scale,
                isActive: snapshot.isShuffleEnabled,
                activeColor: .red,
                action: musicMonitor.toggleShuffle
            )
        }
        .frame(width: 192 * scale, height: 30 * scale)
    }

    private func nowPlayingHeader(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        HStack(alignment: .center, spacing: 11 * scale) {
            artwork(snapshot: snapshot, scale: scale)

            VStack(alignment: .leading, spacing: 3 * scale) {
                OverflowMarqueeText(
                    text: snapshot.title,
                    font: .system(
                        size: 16.5 * scale,
                        weight: .semibold
                    ),
                    color: .white,
                    speed: 10 * scale,
                    gap: 14 * scale
                )
                .frame(height: 20 * scale)

                Text(snapshot.artist)
                    .font(
                        .system(
                            size: 12.5 * scale,
                            weight: .regular
                        )
                    )
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            LockScreenSpectrumBars(
                spectrumMonitor: audioSpectrumMonitor,
                isPlaying: snapshot.isPlaying && previewsActive
            )
        }
    }

    @ViewBuilder
    private func artwork(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        let size = 50 * scale
        let shape = RoundedRectangle(
            cornerRadius: 6 * scale,
            style: .continuous
        )

        Group {
            if let image = snapshot.artwork {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                ArtworkPlaceholderNote(size: size)
            }
        }
        .modifier(ArtworkFade(artwork: snapshot.artwork))
        .frame(width: size, height: size)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.28), radius: 3 * scale, y: 1.5 * scale)
    }

    private func progress(
        snapshot: MusicSnapshot,
        scale: CGFloat,
        showsTimeLabels: Bool = true
    ) -> some View {
        LockScreenProgressBar(
            musicMonitor: musicMonitor,
            snapshot: snapshot,
            scale: scale,
            showsTimeLabels: showsTimeLabels,
            isActive: previewsActive
        )
    }

    private func controls(
        snapshot: MusicSnapshot,
        scale: CGFloat
    ) -> some View {
        ZStack {
            HStack(spacing: 18 * scale) {
                LockScreenControlButton(
                    systemName: "backward.fill",
                    label: "上一首",
                    size: 13 * scale,
                    frameSize: 26 * scale,
                    direction: -1,
                    action: musicMonitor.previousTrack
                )

                LockScreenControlButton(
                    systemName: snapshot.isPlaying ? "pause.fill" : "play.fill",
                    label: snapshot.isPlaying ? "暂停" : "播放",
                    size: 18 * scale,
                    frameSize: 32 * scale,
                    action: musicMonitor.togglePlayPause
                )

                LockScreenControlButton(
                    systemName: "forward.fill",
                    label: "下一首",
                    size: 13 * scale,
                    frameSize: 26 * scale,
                    direction: 1,
                    action: musicMonitor.nextTrack
                )
            }

            HStack {
                LockScreenControlButton(
                    systemName: model.showsLyrics
                        ? "quote.bubble.fill"
                        : "quote.bubble",
                    label: model.showsLyrics ? "返回播放界面" : "歌词",
                    size: 14 * scale,
                    frameSize: 30 * scale,
                    isActive: model.showsLyrics
                ) {
                    model.showsLyrics.toggle()
                }

                Spacer(minLength: 0)

                LockScreenControlButton(
                    systemName: "shuffle",
                    label: snapshot.isShuffleEnabled
                        ? "关闭随机播放"
                        : "开启随机播放",
                    size: 14 * scale,
                    frameSize: 30 * scale,
                    isActive: snapshot.isShuffleEnabled,
                    activeColor: .red,
                    action: musicMonitor.toggleShuffle
                )
            }
        }
        .frame(height: 32 * scale)
    }
}

private struct LockScreenSpectrumBars: View {
    let spectrumMonitor: AudioSpectrumMonitor
    let isPlaying: Bool

    private let barCount = 6
    private let profile: [CGFloat] = [0.56, 0.86, 0.68, 1.0, 0.78, 0.58]

    var body: some View {
        TimelineView(
            .animation(
                minimumInterval: NotchTiming.thirtyFPS,
                paused: !isPlaying
            )
        ) { context in
            let time = isPlaying
                ? context.date.timeIntervalSinceReferenceDate
                : 0
            let levels = spectrumMonitor.levels

            HStack(alignment: .center, spacing: 1.5) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.58),
                                    Color.white
                                ],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                        .frame(
                            width: 1.7,
                            height: barHeight(
                                at: time,
                                index: index,
                                levels: levels
                            )
                        )
                }
            }
            .frame(width: 17.7, height: 16)
        }
        .accessibilityHidden(true)
    }

    private func barHeight(
        at time: TimeInterval,
        index: Int,
        levels: [CGFloat]
    ) -> CGFloat {
        let minimum: CGFloat = 4
        let weight = profile[index]

        if levels.contains(where: { $0 > 0.015 }) {
            let sourceIndex = min(
                levels.count - 1,
                Int(
                    Double(index) / Double(barCount)
                        * Double(levels.count)
                )
            )
            let level = min(max(levels[sourceIndex], 0), 1)
            let wobble = 0.88
                + 0.12 * sin(time * 4.7 + Double(index) * 1.63)
            return max(
                minimum,
                16 * level * weight * wobble
            )
        }

        let speed = 2.5 + Double(index % 3) * 0.55
        let phase = time * speed + Double(index) * 1.37
        let drift = sin(time * 0.83 + Double(index) * 2.1) * 0.55
        let jitter = sin(time * 5.1 + Double(index) * 0.73) * 0.16
        let wave = (sin(phase + drift + jitter) + 1) / 2
        let secondary = (sin(time * 1.7 + Double(index) * 0.41) + 1) / 2
        let mixed = wave * 0.72 + secondary * 0.28
        return max(
            minimum,
            (3.2 + 12.4 * mixed) * weight
        )
    }
}

struct LockScreenControlButton: View {
    let systemName: String
    let label: String
    let size: CGFloat
    let frameSize: CGFloat
    var isActive = false
    var activeColor = Color.white
    var direction: CGFloat? = nil
    let action: () -> Void

    @State private var isHovering = false
    @State private var rollTrigger = 0

    var body: some View {
        Button {
            if direction != nil { rollTrigger += 1 }
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(iconColor)
                .playbackRoll(
                    direction: direction,
                    frameSize: frameSize,
                    trigger: rollTrigger
                )
                .contentShape(Rectangle())
                .scaleEffect(isHovering ? 1.12 : 1)
                .animation(
                    .spring(response: 0.28, dampingFraction: 0.5),
                    value: isHovering
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private var iconColor: Color {
        return isActive
            ? activeColor
            : Color.white.opacity(isHovering ? 0.94 : 0.76)
    }
}

struct LockScreenProgressBar: View {
    @ObservedObject var musicMonitor: MusicMonitor
    let snapshot: MusicSnapshot
    let scale: CGFloat
    var showsTimeLabels = true
    var isActive = true

    @State private var scrubbedPosition: TimeInterval?
    @State private var isEditing = false

    @ViewBuilder
    var body: some View {
        TimelineView(
            .animation(minimumInterval: 0.25, paused: !isActive)
        ) { context in
            content(
                position: scrubbedPosition
                    ?? snapshot.elapsed(at: context.date)
            )
        }
    }

    private func content(position: TimeInterval) -> some View {
        Group {
            if showsTimeLabels {
                HStack(spacing: 7 * scale) {
                    Text(formatTime(position))
                        .frame(width: 26 * scale, alignment: .leading)

                    GeometryReader { proxy in
                        slider(
                            width: proxy.size.width,
                            position: position
                        )
                    }
                    .frame(height: 18 * scale)

                    Text(
                        "-\(formatTime(max(0, snapshot.duration - position)))"
                    )
                    .frame(width: 34 * scale, alignment: .trailing)
                }
            } else {
                GeometryReader { proxy in
                    slider(
                        width: proxy.size.width,
                        position: position
                    )
                }
                .frame(height: 18 * scale)
            }
        }
        .font(
            .system(
                size: 10.5 * scale,
                weight: .medium,
                design: .rounded
            )
        )
        .monospacedDigit()
        .foregroundStyle(Color.white.opacity(0.60))
        .frame(height: 18 * scale)
    }

    private func slider(
        width: CGFloat,
        position: TimeInterval
    ) -> some View {
        let thumbSize = 8.5 * scale
        let trackInset = thumbSize / 2
        let usableWidth = max(width - thumbSize, 1)
        let fraction = snapshot.duration > 0
            ? min(max(position / snapshot.duration, 0), 1)
            : 0
        let thumbCenter = trackInset + usableWidth * fraction
        let filledWidth = min(max(thumbCenter, 0), width)

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.20))
                .frame(width: width, height: 3 * scale)

            Capsule()
                .fill(Color.white.opacity(0.92))
                .frame(
                    width: filledWidth,
                    height: 3 * scale
                )

            Circle()
                .fill(Color.white.opacity(0.96))
                .frame(width: thumbSize, height: thumbSize)
                .scaleEffect(isEditing ? 1.15 : 1)
                .position(x: thumbCenter, y: 9 * scale)
        }
        .frame(width: width, height: 18 * scale)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { gesture in
                    guard snapshot.duration > 0 else { return }
                    isEditing = true
                    let fraction = dragFraction(
                        at: gesture.location.x,
                        width: width,
                        thumbSize: thumbSize
                    )
                    scrubbedPosition = snapshot.duration
                        * Double(fraction)
                }
                .onEnded { gesture in
                    guard snapshot.duration > 0 else { return }
                    let fraction = dragFraction(
                        at: gesture.location.x,
                        width: width,
                        thumbSize: thumbSize
                    )
                    musicMonitor.seek(
                        to: snapshot.duration * Double(fraction)
                    )
                    scrubbedPosition = nil
                    isEditing = false
                }
        )
        .animation(
            .easeOut(duration: 0.14),
            value: isEditing
        )
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue(
            "\(Int((fraction * 100).rounded()))%"
        )
    }

    private func dragFraction(
        at x: CGFloat,
        width: CGFloat,
        thumbSize: CGFloat
    ) -> Double {
        let usableWidth = max(width - thumbSize, 1)
        return Double(
            min(
                max((x - thumbSize / 2) / usableWidth, 0),
                1
            )
        )
    }

    private func formatTime(_ value: TimeInterval) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }

        let total = Int(value.rounded(.down))
        return String(
            format: "%d:%02d",
            total / 60,
            total % 60
        )
    }
}

