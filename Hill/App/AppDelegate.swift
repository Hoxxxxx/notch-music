import AppKit
import Combine
import Sparkle
import SwiftUI

enum MenuBarIconStyle: String, CaseIterable, Identifiable {
    static let storageKey = "NotchMusic.menuBarIconStyle"

    case notch = "notch"
    case note = "music.note"
    case playlist = "music.note.list"
    case notes = "music.quarternote.3"
    case waveform = "waveform"
    case headphones = "headphones"
    case record = "opticaldisc.fill"

    var id: String { rawValue }

    var systemImage: String? {
        switch self {
        case .notch:
            return nil
        default:
            return rawValue
        }
    }

    var displayName: String {
        switch self {
        case .notch:
            return "刘海"
        case .note:
            return "音符"
        case .playlist:
            return "播放列表"
        case .notes:
            return "多重音符"
        case .waveform:
            return "波形"
        case .headphones:
            return "耳机"
        case .record:
            return "唱片"
        }
    }
}

enum MenuBarIconRenderer {
    static let notchIcon: NSImage = makeNotchIcon()

    static func image(for style: MenuBarIconStyle) -> NSImage? {
        if style == .notch {
            return notchIcon
        }

        guard let systemImage = style.systemImage else { return nil }
        let image = NSImage(
            systemSymbolName: systemImage,
            accessibilityDescription: "Hill"
        )
        image?.isTemplate = true
        return image
    }

    private static func makeNotchIcon() -> NSImage {
        let pointSize: CGFloat = 18
        let image = NSImage(
            size: NSSize(width: pointSize, height: pointSize),
            flipped: true
        ) { rect in
            let side = min(rect.width, rect.height)
            let origin = CGPoint(
                x: rect.midX - side / 2,
                y: rect.midY - side / 2
            )

            func roundedPath(
                _ frame: CGRect,
                radius: CGFloat
            ) -> NSBezierPath {
                NSBezierPath(
                    roundedRect: NSRect(
                        x: origin.x + frame.minX * side,
                        y: origin.y + frame.minY * side,
                        width: frame.width * side,
                        height: frame.height * side
                    ),
                    xRadius: radius * side,
                    yRadius: radius * side
                )
            }

            let ring = roundedPath(
                CGRect(x: 0.055, y: 0.055, width: 0.89, height: 0.89),
                radius: 0.245
            )
            ring.append(
                roundedPath(
                    CGRect(x: 0.138, y: 0.138, width: 0.724, height: 0.724),
                    radius: 0.16
                )
            )
            ring.windingRule = .evenOdd
            NSColor.white.setFill()
            ring.fill()

            let fillFrame = CGRect(
                x: 0.178,
                y: 0.178,
                width: 0.644,
                height: 0.644
            )
            let fillPath = roundedPath(fillFrame, radius: 0.12)
            if let context = NSGraphicsContext.current?.cgContext,
               let gradient = CGGradient(
                   colorsSpace: CGColorSpaceCreateDeviceRGB(),
                   colors: [
                       NSColor.white.withAlphaComponent(0).cgColor,
                       NSColor.white.withAlphaComponent(0.8).cgColor
                   ] as CFArray,
                   locations: [0, 1]
               ) {
                context.saveGState()
                context.addPath(fillPath.cgPath)
                context.clip()
                let centerX = origin.x + fillFrame.midX * side
                context.drawLinearGradient(
                    gradient,
                    start: CGPoint(
                        x: centerX,
                        y: origin.y + fillFrame.minY * side
                    ),
                    end: CGPoint(
                        x: centerX,
                        y: origin.y + fillFrame.maxY * side
                    ),
                    options: []
                )
                context.restoreGState()
            }

            let notch = roundedPath(
                CGRect(x: 0.383, y: 0.178, width: 0.234, height: 0.115),
                radius: 0.0575
            )
            notch.append(
                NSBezierPath(
                    rect: NSRect(
                        x: origin.x + 0.383 * side,
                        y: origin.y + 0.178 * side,
                        width: 0.234 * side,
                        height: 0.0575 * side
                    )
                )
            )
            NSColor.white.setFill()
            notch.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

enum ApplicationIconStyle: String, CaseIterable, Identifiable {
    static let storageKey = "NotchMusic.applicationIconStyle"

    case violet = "violet"
    case ocean = "ocean"
    case sunset = "sunset"
    case mint = "mint"
    case rose = "rose"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .violet:
            return "紫罗兰"
        case .ocean:
            return "海洋蓝"
        case .sunset:
            return "日落橙"
        case .mint:
            return "薄荷绿"
        case .rose:
            return "玫瑰粉"
        }
    }

    var assetName: String {
        switch self {
        case .violet:
            return "AppIconDefault"
        case .ocean:
            return "AppIconOcean"
        case .sunset:
            return "AppIconSunset"
        case .mint:
            return "AppIconMint"
        case .rose:
            return "AppIconRose"
        }
    }

    var themeColorHex: String {
        switch self {
        case .violet:
            return "#9465B6"
        case .ocean:
            return "#4894BA"
        case .sunset:
            return "#C46A65"
        case .mint:
            return "#43A78A"
        case .rose:
            return "#C8668C"
        }
    }

    static func migrateStoredValueIfNeeded() {
        let defaults = UserDefaults.standard
        guard let storedValue = defaults.string(forKey: storageKey) else {
            return
        }
        guard ApplicationIconStyle(rawValue: storedValue) == nil else {
            return
        }
        defaults.set(
            ApplicationIconStyle.ocean.rawValue,
            forKey: storageKey
        )
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let musicMonitor = MusicMonitor()
    let systemActivityMonitor = SystemActivityMonitor()
    let audioSpectrumMonitor = AudioSpectrumMonitor()
    let systemHUDController = SystemHUDController()
    let batteryMonitor = BatteryMonitor()
    let appVolumeMixer = AppVolumeMixer()
    let deviceConnectionMonitor = DeviceConnectionMonitor()
    let mouseScrollController = MouseScrollController()

    private var statusItem: NSStatusItem?
    private var panelController: NotchPanelController?
    private var lockScreenPlaybackController: LockScreenPlaybackController?
    private var settingsWindowController: NSWindowController?
    private var onboardingWindowController: NSWindowController?
    private var menuBarIconObserver: DefaultsKeyObserver?
    private var applicationIconObserver: DefaultsKeyObserver?
    private var cancellables: Set<AnyCancellable> = []
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        MusicControlLayoutSettings.migrateStoredValueIfNeeded()
        SoundHUDSettings.migrateColoredVolumePreferenceIfNeeded()
        ApplicationIconStyle.migrateStoredValueIfNeeded()
        SystemHUDStyle.migrateRemovedStylesIfNeeded()
        UserDefaults.standard.set(
            false,
            forKey: NotchLayout.notchPreviewActive
        )
        NSApp.setActivationPolicy(.accessory)
        applyApplicationIcon()

        panelController = NotchPanelController(
            musicMonitor: musicMonitor,
            systemActivityMonitor: systemActivityMonitor,
            audioSpectrumMonitor: audioSpectrumMonitor,
            systemHUDController: systemHUDController,
            batteryMonitor: batteryMonitor,
            appVolumeMixer: appVolumeMixer,
            deviceConnectionMonitor: deviceConnectionMonitor,
            onOpenSettings: showSettings
        )
        panelController?.show()
        lockScreenPlaybackController = LockScreenPlaybackController(
            musicMonitor: musicMonitor,
            systemActivityMonitor: systemActivityMonitor,
            appVolumeMixer: appVolumeMixer,
            audioSpectrumMonitor: audioSpectrumMonitor
        )
        lockScreenPlaybackController?.start()
        configureStatusItem()
        observeMenuBarIconChanges()
        observeApplicationIconChanges()
        observePlaybackForSpectrum()
        observeScreenLockForHUD()
        systemHUDController.start()
        batteryMonitor.start()
        appVolumeMixer.startAtLaunchIfNeeded()
        deviceConnectionMonitor.start()
        mouseScrollController.start()
        CalendarPrefetch.start()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        if !OnboardingSettings.isCompleted {
            showOnboarding()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        musicMonitor.stop()
        lockScreenPlaybackController?.stop()
        systemActivityMonitor.stop()
        audioSpectrumMonitor.stop()
        systemHUDController.stop()
        batteryMonitor.stop()
        appVolumeMixer.stop()
        deviceConnectionMonitor.stop()
        mouseScrollController.stop()
        cancellables.removeAll()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        systemHUDController.refreshAvailability()
        batteryMonitor.refresh()
        mouseScrollController.refreshAvailability()
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "Hill"

        let menu = NSMenu()
        let settingsItem = menu.addItem(
            withTitle: "设置…",
            action: #selector(showSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self

        let checkUpdatesItem = menu.addItem(
            withTitle: "检查更新…",
            action: #selector(checkForUpdates),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self

        let quitItem = menu.addItem(
            withTitle: "退出 Hill",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self

        item.menu = menu
        statusItem = item
        updateStatusItemImage()
    }

    private func observeMenuBarIconChanges() {
        menuBarIconObserver = DefaultsKeyObserver(
            keys: [MenuBarIconStyle.storageKey]
        ) { [weak self] in
            self?.updateStatusItemImage()
        }
    }

    private func observeApplicationIconChanges() {
        applicationIconObserver = DefaultsKeyObserver(
            keys: [ApplicationIconStyle.storageKey]
        ) { [weak self] in
            self?.applyApplicationIcon()
        }
    }

    private func applyApplicationIcon() {
        let storedValue = UserDefaults.standard.string(
            forKey: ApplicationIconStyle.storageKey
        )
        let style = storedValue.flatMap(ApplicationIconStyle.init(rawValue:))
            ?? .ocean

        guard let image = NSImage(named: style.assetName) else { return }
        NSApp.applicationIconImage = image
        applyBundleIcon(style: style, image: image)
    }

    private func applyBundleIcon(
        style: ApplicationIconStyle,
        image: NSImage
    ) {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return }
        NSWorkspace.shared.setIcon(
            style == .ocean ? nil : image,
            forFile: bundleURL.path,
            options: []
        )
    }

    private func updateStatusItemImage() {
        guard let button = statusItem?.button else { return }

        let storedValue = UserDefaults.standard.string(
            forKey: MenuBarIconStyle.storageKey
        )
        let style = storedValue.flatMap(MenuBarIconStyle.init(rawValue:))
            ?? .notch
        button.image = MenuBarIconRenderer.image(for: style)
    }

    private func observePlaybackForSpectrum() {
        Publishers.CombineLatest(
            musicMonitor.$snapshot
                .map { $0?.isPlaying == true },
            systemActivityMonitor.$isScreenLocked
        )
        .map { isPlaying, isLocked in isPlaying && !isLocked }
        .removeDuplicates()
        .sink { [weak self] isActive in
            self?.audioSpectrumMonitor.setPlaybackActive(isActive)
        }
        .store(in: &cancellables)
    }

    private func observeScreenLockForHUD() {
        systemHUDController.setScreenLocked(
            systemActivityMonitor.isScreenLocked
        )
        systemActivityMonitor.$isScreenLocked
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isLocked in
                self?.systemHUDController.setScreenLocked(isLocked)
            }
            .store(in: &cancellables)
    }

    @objc func showSettings() {
        NSApp.activate(ignoringOtherApps: true)

        // The status-item menu is still tracking when its action fires.
        // Defer opening until the menu closes and the app finishes activating.
        DispatchQueue.main.async {
            self.showSettingsWindow()
        }
    }

    @objc func showOnboarding() {
        NSApp.activate(ignoringOtherApps: true)

        if onboardingWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 600),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "欢迎使用 Hill"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentViewController = NSHostingController(
                rootView: OnboardingView { [weak self] in
                    self?.finishOnboarding()
                }
            )
            window.contentView?.wantsLayer = true
            window.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
            window.center()
            onboardingWindowController = NSWindowController(window: window)
        }

        if let window = onboardingWindowController?.window,
           let screen = NSScreen.main,
           !screen.visibleFrame.intersects(window.frame) {
            window.center()
        }

        onboardingWindowController?.showWindow(nil)
        onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finishOnboarding() {
        OnboardingSettings.markCompleted()
        onboardingWindowController?.close()
        onboardingWindowController = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === onboardingWindowController?.window else {
            return
        }
        OnboardingSettings.markCompleted()
        onboardingWindowController = nil
    }

    private func showSettingsWindow() {
        if settingsWindowController == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Hill 设置"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentViewController = NSHostingController(
                rootView: SettingsView()
                    .environmentObject(musicMonitor)
                    .environmentObject(systemActivityMonitor)
                    .environmentObject(audioSpectrumMonitor)
                    .environment(
                        \.audioSpectrumMonitorReference,
                        audioSpectrumMonitor
                    )
                    .environmentObject(systemHUDController)
                    .environmentObject(batteryMonitor)
                    .environmentObject(mouseScrollController)
                    .environmentObject(appVolumeMixer)
            )
            window.contentView?.wantsLayer = true
            window.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
            window.center()
            settingsWindowController = NSWindowController(window: window)
        }

        if let window = settingsWindowController?.window,
           let screen = NSScreen.main,
           !screen.visibleFrame.intersects(window.frame) {
            window.center()
        }

        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func checkForUpdates() {
        updaterController.checkForUpdates(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func screenParametersDidChange() {
        panelController?.screenParametersDidChange()
        lockScreenPlaybackController?.screenParametersDidChange()
    }
}
