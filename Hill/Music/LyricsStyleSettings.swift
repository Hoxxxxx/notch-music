import Foundation

enum LyricsStyleScope: String, CaseIterable, Identifiable {
    case notch
    case lockScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notch:
            return "刘海"
        case .lockScreen:
            return "锁屏"
        }
    }

    fileprivate var keyPrefix: String {
        switch self {
        case .notch:
            return "LyricsStyle"
        case .lockScreen:
            return "LockScreenLyricsStyle"
        }
    }
}

enum LyricsStyleSettings {
    static let maximumBlurRatio = 2.8 / 1.2

    static func defaults(
        for scope: LyricsStyleScope
    ) -> (
        fontSize: Double,
        springDuration: Double,
        springBounce: Double,
        blurRadius: Double,
        scaleAmount: Double
    ) {
        switch scope {
        case .notch:
            return (16, 0.7, 0.9, 0.5, 0.9)
        case .lockScreen:
            return (14.5, 0.7, 0.9, 0.5, 0.85)
        }
    }
}

final class LyricsStyleSettingsStore: ObservableObject {
    static let notch = LyricsStyleSettingsStore(scope: .notch)
    static let lockScreen = LyricsStyleSettingsStore(scope: .lockScreen)

    let scope: LyricsStyleScope

    @Published var fontSize: Double {
        didSet { store(fontSize, as: "fontSize") }
    }

    @Published var springDuration: Double {
        didSet { store(springDuration, as: "springDuration") }
    }

    @Published var springBounce: Double {
        didSet { store(springBounce, as: "springBounce") }
    }

    @Published var blurRadius: Double {
        didSet { store(blurRadius, as: "blurRadius") }
    }

    @Published var scaleAmount: Double {
        didSet { store(scaleAmount, as: "scaleAmount") }
    }

    private let defaults: UserDefaults

    init(scope: LyricsStyleScope, defaults: UserDefaults = .standard) {
        self.scope = scope
        self.defaults = defaults
        let fallback = LyricsStyleSettings.defaults(for: scope)

        fontSize = Self.number(
            defaults,
            key: scope.keyPrefix + ".fontSize",
            fallback: fallback.fontSize,
            range: 12...28
        )
        springDuration = Self.number(
            defaults,
            key: scope.keyPrefix + ".springDuration",
            fallback: fallback.springDuration,
            range: 0.3...1.2
        )
        springBounce = Self.number(
            defaults,
            key: scope.keyPrefix + ".springBounce",
            fallback: fallback.springBounce,
            range: -0.25...1
        )
        blurRadius = Self.number(
            defaults,
            key: scope.keyPrefix + ".blurRadius",
            fallback: fallback.blurRadius,
            range: 0...3
        )
        scaleAmount = Self.number(
            defaults,
            key: scope.keyPrefix + ".scaleAmount",
            fallback: fallback.scaleAmount,
            range: 0.85...1
        )
    }

    func configuration(
        base: HillLyricsAnimationConfiguration
    ) -> HillLyricsAnimationConfiguration {
        var configuration = base
        configuration.fontSize = CGFloat(fontSize)
        configuration.springDuration = springDuration
        configuration.springBounce = springBounce
        configuration.blur = blurRadius > 0.01
        configuration.blurRadius = blurRadius
        configuration.maximumBlurRadius = blurRadius
            * LyricsStyleSettings.maximumBlurRatio
        configuration.scale = scaleAmount < 0.999
        configuration.inactiveScale = scaleAmount
        return configuration
    }

    private func store(_ value: Double, as name: String) {
        defaults.set(value, forKey: scope.keyPrefix + "." + name)
    }

    private static func number(
        _ defaults: UserDefaults,
        key: String,
        fallback: Double,
        range: ClosedRange<Double>
    ) -> Double {
        guard defaults.object(forKey: key) != nil else {
            return fallback
        }
        return min(
            max(defaults.double(forKey: key), range.lowerBound),
            range.upperBound
        )
    }
}
