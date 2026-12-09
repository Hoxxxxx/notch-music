import AppKit
import MelismaKit
import SwiftUI

struct HillLyricsAnimationConfiguration: Equatable {
    var fontSize: CGFloat = 16.5
    var fontWeight: Double = 0.4
    var lineCount: Int = 3
    var springDuration: Double = 0.55
    var springBounce: Double = 0.75
    var glow = true
    var blur = true
    var scale = true
    var inactiveScale = 0.97
    var blurRadius: Double = 1.2
    var maximumBlurRadius: Double = 2.8
    var inactiveGray: Double = 0.72
    var wordFadeWidth: Double = 0.5
    var fpsCap = 60
    var renderScale: Double = 1
    var balancedWrapping = true

    var rowHeight: CGFloat {
        fontSize * 2.22
    }

    static let notch = HillLyricsAnimationConfiguration()

    static let compact: HillLyricsAnimationConfiguration = {
        var configuration = HillLyricsAnimationConfiguration()
        configuration.fontSize = 16
        configuration.springDuration = 0.5
        configuration.springBounce = 0.68
        return configuration
    }()
}

struct HillLyricsView: View {
    @StateObject private var ownedSurface = HillLyricsSurface()

    let snapshot: MusicSnapshot
    let state: LyricsController.State
    let width: CGFloat
    let height: CGFloat
    var showsBackButton = true
    var usesGlassBackButton = false
    var activeLineOnly = false
    var fillsHeight = false
    var topFadeHeight: CGFloat = 0
    var bottomFadeHeight: CGFloat = 0
    var animation = HillLyricsAnimationConfiguration.notch
    var surface: HillLyricsSurface? = nil
    var animates = true
    let onBack: () -> Void
    let onRetry: () -> Void

    private var activeSurface: HillLyricsSurface {
        surface ?? ownedSurface
    }

    var body: some View {
        Group {
            switch state {
            case .synced(let trackID, let lyrics)
                where trackID == snapshot.trackID:
                syncedView(lyrics, trackID: trackID)
            case .plain(let trackID, let text)
                where trackID == snapshot.trackID:
                plainView(text)
            case .instrumental(let trackID)
                where trackID == snapshot.trackID:
                message("纯音乐，请欣赏")
            case .unavailable(let trackID)
                where trackID == snapshot.trackID:
                message("暂时找不到这首歌的歌词")
            case .failed(let trackID)
                where trackID == snapshot.trackID:
                failureView
            default:
                loadingView
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .mask {
            let topFade = min(max(topFadeHeight, 0), height)
            let bottomFade = min(max(bottomFadeHeight, 0), height)
            let topOpaque = topFade > 0
                ? min(1, topFade / max(height, 1))
                : 0
            let bottomOpaque = bottomFade > 0
                ? max(0, 1 - bottomFade / max(height, 1))
                : 1

            LinearGradient(
                stops: [
                    .init(
                        color: topFade > 0 ? .clear : .black,
                        location: 0
                    ),
                    .init(
                        color: .black,
                        location: topOpaque
                    ),
                    .init(color: .black, location: bottomOpaque),
                    .init(
                        color: bottomFade > 0 ? .clear : .black,
                        location: 1
                    )
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .overlay(alignment: .topLeading) {
            if showsBackButton {
                Button(action: onBack) {
                    if usesGlassBackButton {
                        backButtonIcon
                            .glassEffect(
                                .regular.interactive(),
                                in: Circle()
                            )
                    } else {
                        backButtonIcon
                            .background(
                                Circle().fill(Color.black.opacity(0.26))
                            )
                            .overlay {
                                Circle().stroke(
                                    Color.white.opacity(0.06),
                                    lineWidth: 0.5
                                )
                            }
                    }
                }
                .buttonStyle(.plain)
                .help("返回播放界面")
                .accessibilityLabel("返回播放界面")
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { activeSurface.setVisible(animates) }
        .onDisappear { activeSurface.setVisible(false) }
        .onChange(of: animates) { _, isAnimating in
            activeSurface.setVisible(isAnimating)
        }
    }

    private var backButtonIcon: some View {
        Image(systemName: "chevron.left")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(
                .white.opacity(usesGlassBackButton ? 0.9 : 0.62)
            )
            .frame(width: 23, height: 23)
    }

    @ViewBuilder
    private func syncedView(
        _ lyrics: SyncedLyrics,
        trackID: String
    ) -> some View {
        let lineCount = activeLineOnly ? 1 : max(1, animation.lineCount)
        let viewportHeight = max(
            1,
            fillsHeight
                ? height
                : min(height, animation.rowHeight * CGFloat(lineCount))
        )

        if animates {
            TimelineView(
                .periodic(from: .now, by: 1.0 / 30.0)
            ) { context in
                syncedContent(
                    lyrics,
                    trackID: trackID,
                    viewportHeight: viewportHeight,
                    date: context.date
                )
            }
        } else {
            syncedContent(
                lyrics,
                trackID: trackID,
                viewportHeight: viewportHeight,
                date: Date()
            )
        }
    }

    private func syncedContent(
        _ lyrics: SyncedLyrics,
        trackID: String,
        viewportHeight: CGFloat,
        date: Date
    ) -> some View {
        let _ = activeSurface.synchronize(
            snapshot: snapshot,
            trackID: trackID,
            lyrics: lyrics,
            animation: animation,
            date: date
        )

        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            HillLyricsSurfaceView(lyrics: activeSurface.lyrics)
                .frame(width: width, height: viewportHeight)
            Spacer(minLength: 0)
        }
    }

    private func plainView(_ text: String) -> some View {
        ScrollView(.vertical) {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.56))
                .multilineTextAlignment(.center)
                .lineSpacing(6)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var loadingView: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(.white.opacity(0.55))

            Text("正在获取歌词")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func message(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "quote.bubble")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.35))

            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var failureView: some View {
        VStack(spacing: 10) {
            Text("歌词获取失败")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))

            Button(action: onRetry) {
                Text("重试")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(Color.white.opacity(0.1))
                    )
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HillLyricsSurfaceView: NSViewRepresentable {
    let lyrics: MelismaKit.LyricsView

    func makeNSView(context: Context) -> MelismaKit.LyricsView {
        lyrics
    }

    func updateNSView(
        _ nsView: MelismaKit.LyricsView,
        context: Context
    ) {}
}

@MainActor
final class HillLyricsSurface: ObservableObject {
    let lyrics = MelismaKit.LyricsView(frame: .zero)

    init(playsEntryAnimation: Bool = true) {
        lyrics.playsEntryAnimation = playsEntryAnimation
    }

    private var installedTrackID: String?
    private var installedLyrics: SyncedLyrics?
    private var installedConfiguration: MelismaKit.LyricsConfiguration?

    func setVisible(_ visible: Bool) {
        lyrics.automaticDisplayUpdates = visible
        if visible {
            lyrics.prepareWakeEntryAnimation()
        } else {
            lyrics.pruneTransientCaches()
        }
    }

    func synchronize(
        snapshot: MusicSnapshot,
        trackID: String,
        lyrics source: SyncedLyrics,
        animation: HillLyricsAnimationConfiguration,
        date: Date
    ) {
        let mediaTime = snapshot.elapsed(at: date)
        let needsInstall = installedTrackID != trackID
            || installedLyrics != source

        if needsInstall {
            let document = HillLyricsDocumentBuilder.document(from: source)
            let configuration = configuration(
                animation: animation,
                hasDuet: document.hasDuet
            )
            lyrics.configuration = configuration
            lyrics.install(
                document: document,
                time: mediaTime,
                playing: snapshot.isPlaying
            )
            installedTrackID = trackID
            installedLyrics = source
            installedConfiguration = configuration
        } else {
            let configuration = configuration(
                animation: animation,
                hasDuet: lyrics.document?.hasDuet ?? false
            )
            if installedConfiguration != configuration {
                lyrics.configuration = configuration
                installedConfiguration = configuration
            }
        }

        lyrics.synchronize(
            time: mediaTime,
            playing: snapshot.isPlaying,
            hostTime: CACurrentMediaTime()
        )
    }

    private func configuration(
        animation: HillLyricsAnimationConfiguration,
        hasDuet: Bool
    ) -> MelismaKit.LyricsConfiguration {
        var configuration = MelismaKit.LyricsConfiguration()
        configuration.fontName = "Helvetica Neue"
        configuration.fontNameCJK = "PingFang SC"
        configuration.fontSize = Double(animation.fontSize)
        configuration.fontWeight = animation.fontWeight
        configuration.alignPosition = 0.5
        configuration.alignAnchor = .center
        configuration.springDuration = animation.springDuration
        configuration.springBounce = animation.springBounce
        configuration.emphasis = true
        configuration.glow = animation.glow
        configuration.blur = animation.blur
        configuration.scale = animation.scale
        configuration.inactiveScale = animation.inactiveScale
        configuration.motion.blurRadius = animation.blurRadius
        configuration.motion.maximumBlurRadius = animation.maximumBlurRadius
        configuration.wordFadeWidth = animation.wordFadeWidth
        configuration.showTranslation = false
        configuration.showRuby = false
        configuration.showRomanization = false
        configuration.centerLines = !hasDuet
        configuration.balancedWrapping = animation.balancedWrapping
        configuration.fpsCap = animation.fpsCap
        configuration.renderScale = animation.renderScale
        configuration.surface = .window
        configuration.profile = .currentPlayer
        configuration.backdropColor = nil
        configuration.palette.mainActive = .white
        configuration.palette.mainInactive = MelismaKit.LyricsColor(
            animation.inactiveGray,
            animation.inactiveGray + 0.02,
            animation.inactiveGray + 0.05
        )
        configuration.palette.lineTimingInactive =
            configuration.palette.mainInactive
        configuration.palette.translation = MelismaKit.LyricsColor(
            0.55,
            0.58,
            0.64
        )
        return configuration
    }
}

private enum HillLyricsDocumentBuilder {
    static func document(
        from lyrics: SyncedLyrics
    ) -> MelismaKit.LyricsDocument {
        var groups: [MelismaKit.LyricGroup] = []
        var hasWordTiming = false
        var duration: TimeInterval = 0
        var lastAgent: String?
        var lastSide = false

        for line in lyrics.lines {
            let text = line.text.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard !text.isEmpty else { continue }

            let start = max(0, line.start)
            let end = max(line.end, start + 0.01)
            duration = max(duration, end)
            let range = MelismaKit.LyricRange(start, end)
            let timedWords = line.words ?? []
            let words: [MelismaKit.LyricWord]

            if timedWords.isEmpty {
                words = [
                    MelismaKit.LyricWord(
                        id: "\(line.id)-0",
                        text: text,
                        range: range
                    )
                ]
            } else {
                hasWordTiming = true
                words = timedWords.enumerated().compactMap {
                    index,
                    word in
                    guard !word.text.isEmpty else { return nil }
                    let wordStart = min(
                        max(word.start, start),
                        end
                    )
                    let wordEnd = min(
                        max(word.end, wordStart),
                        end
                    )
                    return MelismaKit.LyricWord(
                        id: "\(line.id)-\(index)",
                        text: word.text,
                        range: MelismaKit.LyricRange(
                            wordStart,
                            wordEnd
                        )
                    )
                }
            }

            var isDuet = false
            if let lineAgent = line.agent, !lineAgent.isEmpty {
                if let lastAgent, lineAgent != lastAgent {
                    lastSide.toggle()
                }
                lastAgent = lineAgent
                isDuet = lastSide
            }

            let main = MelismaKit.LyricLine(
                id: "\(line.id)",
                range: range,
                words: words.isEmpty
                    ? [
                        MelismaKit.LyricWord(
                            id: "\(line.id)-fallback",
                            text: text,
                            range: range
                        )
                    ]
                    : words,
                isWordTimed: !timedWords.isEmpty,
                isDuet: isDuet,
                agent: line.agent ?? "v1"
            )
            groups.append(MelismaKit.LyricGroup(main: main))
        }

        return MelismaKit.LyricsDocument(
            groups: groups,
            title: "",
            duration: duration,
            diagnostics: [],
            timingMode: hasWordTiming ? .word : .line
        )
    }
}
