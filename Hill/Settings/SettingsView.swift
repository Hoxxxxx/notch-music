import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct SettingsPreviewsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var settingsPreviewsActive: Bool {
        get { self[SettingsPreviewsActiveKey.self] }
        set { self[SettingsPreviewsActiveKey.self] = newValue }
    }
}

private struct SettingsPreviewViewport<Content: View>: View {
    @Environment(\.settingsPreviewsActive) private var outerPreviewsActive
    @State private var isVisible = false

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .environment(
                \.settingsPreviewsActive,
                outerPreviewsActive && isVisible
            )
            .onScrollVisibilityChange(threshold: 0.05) { visible in
                isVisible = visible
            }
    }
}

private struct TopModuleDropDelegate: DropDelegate {
    let target: NotchContentPage
    @Binding var dragged: NotchContentPage?
    @Binding var orderRaw: String

    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target else { return }

        var order = TopModuleSettings.order(from: orderRaw)
        guard let sourceIndex = order.firstIndex(of: dragged),
              let targetIndex = order.firstIndex(of: target) else {
            return
        }

        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            order.move(
                fromOffsets: IndexSet(integer: sourceIndex),
                toOffset: targetIndex > sourceIndex
                    ? targetIndex + 1
                    : targetIndex
            )
            orderRaw = TopModuleSettings.encode(order)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }
}

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general
    case mouse
    case hud
    case battery
    case music
    case detection
    case permissions
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:
            return "通用"
        case .mouse:
            return "鼠标"
        case .hud:
            return "HUD"
        case .battery:
            return "电池"
        case .music:
            return "音乐"
        case .detection:
            return "系统检测"
        case .permissions:
            return "授权"
        case .about:
            return "关于"
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape.fill"
        case .mouse:
            return "computermouse.fill"
        case .hud:
            return "slider.horizontal.3"
        case .battery:
            return "battery.75"
        case .music:
            return "music.note"
        case .detection:
            return "eye.fill"
        case .permissions:
            return "lock.shield.fill"
        case .about:
            return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general:
            return Color(red: 0.62, green: 0.67, blue: 0.80)
        case .mouse:
            return Color(red: 0.30, green: 0.76, blue: 0.86)
        case .hud:
            return Color(red: 0.74, green: 0.50, blue: 1.00)
        case .battery:
            return Color(red: 0.35, green: 0.82, blue: 0.52)
        case .music:
            return Color(red: 1.00, green: 0.45, blue: 0.50)
        case .detection:
            return Color(red: 1.00, green: 0.70, blue: 0.28)
        case .permissions:
            return Color(red: 0.40, green: 0.78, blue: 0.68)
        case .about:
            return Color(red: 0.42, green: 0.66, blue: 1.00)
        }
    }
}
private enum HUDPage: String, CaseIterable, Identifiable {
    case volume
    case lighting

    var id: String { rawValue }

    var title: String {
        switch self {
        case .volume:
            return "音量"
        case .lighting:
            return "亮度与键盘"
        }
    }
}

private enum IconSettingsPage: String, CaseIterable, Identifiable {
    case menuBar
    case application

    var id: String { rawValue }

    var title: String {
        switch self {
        case .menuBar:
            return "菜单栏"
        case .application:
            return "应用"
        }
    }
}

private enum NotchBackgroundVisibility: String, CaseIterable, Identifiable {
    case off
    case playback
    case always

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off:
            return "关闭"
        case .playback:
            return "播放时"
        case .always:
            return "始终显示"
        }
    }
}

struct SettingsView: View {
    private static var lastSelectedCategory = SettingsCategory.general

    @State private var selectedCategory = SettingsView.lastSelectedCategory
    @State private var selectedHUDPage = HUDPage.volume
    @State private var selectedIconSettingsPage = IconSettingsPage.menuBar
    @State private var isPointerInsideSettings = false
    @State private var isNotchHovering = false
    @State private var selectedMusicControlSlot: Int?
    @State private var draggedTopModule: NotchContentPage?
    @State private var draftNotchWidthAdjustment = 0
    @State private var draftNotchHeightAdjustment = 0
    @State private var isNotchPreviewing = false
    @State private var aboutConfettiStart: Date?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.audioSpectrumMonitorReference)
    private var audioSpectrumMonitorReference
    @EnvironmentObject private var musicMonitor: MusicMonitor
    @EnvironmentObject private var systemActivityMonitor: SystemActivityMonitor
    @EnvironmentObject private var systemHUDController: SystemHUDController
    @EnvironmentObject private var batteryMonitor: BatteryMonitor
    @EnvironmentObject private var mouseScrollController: MouseScrollController
    @EnvironmentObject private var appVolumeMixer: AppVolumeMixer
    @StateObject private var lockScreenPreviewModel =
        LockScreenPlaybackModel()
    @ObservedObject private var notchLyricsStyle =
        LyricsStyleSettingsStore.notch
    @ObservedObject private var lockScreenLyricsStyle =
        LyricsStyleSettingsStore.lockScreen
    @State private var lyricsStyleScope: LyricsStyleScope = .notch
    @AppStorage(SystemHUDSettings.style)
    private var systemHUDStyleRaw = SystemHUDStyle.customOSD.rawValue
    @AppStorage(SystemHUDSettings.volumeEnabled)
    private var volumeHUDEnabled = true
    @AppStorage(SystemHUDSettings.brightnessEnabled)
    private var brightnessHUDEnabled = true
    @AppStorage(SystemHUDSettings.keyboardBrightnessEnabled)
    private var keyboardBrightnessHUDEnabled = true
    @AppStorage(SystemHUDSettings.audioFeedbackEnabled)
    private var audioFeedbackEnabled = false
    @AppStorage(SystemHUDSettings.hapticFeedbackEnabled)
    private var hapticFeedbackEnabled = false
    @AppStorage(SystemHUDSettings.nativeControlsVisible)
    private var showsNativeSystemControls = false
    @AppStorage(SystemHUDSettings.volumeStep)
    private var volumeStep = 5
    @AppStorage(SystemHUDSettings.volumeFineStep)
    private var volumeFineStep = 2
    @AppStorage(SystemHUDSettings.brightnessStep)
    private var brightnessStep = 5
    @AppStorage(SystemHUDSettings.brightnessFineStep)
    private var brightnessFineStep = 2
    @AppStorage(LightingHUDSettings.duration)
    private var lightingHUDDuration = LightingHUDSettings.defaultDuration
    @AppStorage(LightingHUDSettings.style)
    private var lightingHUDStyleRaw = LightingHUDStyle.glow.rawValue
    @AppStorage(LightingHUDSettings.speed)
    private var lightingHUDSpeedRaw = SoundHUDSpeed.smooth.rawValue
    @AppStorage(LightingHUDSettings.showsPercentage)
    private var lightingHUDShowsPercentage = true
    @AppStorage(LightingHUDSettings.hidesLabel)
    private var lightingHUDHidesLabel = false
    @AppStorage(SoundHUDSettings.duration)
    private var soundHUDDuration = SoundHUDSettings.defaultDuration
    @AppStorage(SoundHUDSettings.style)
    private var soundHUDStyleRaw = SoundHUDStyle.decibel.rawValue
    @AppStorage(SoundHUDSettings.speed)
    private var soundHUDSpeedRaw = SoundHUDSpeed.smooth.rawValue
    @AppStorage(SoundHUDSettings.showsPercentage)
    private var soundHUDShowsPercentage = true
    @AppStorage(SoundHUDSettings.hidesLabel)
    private var soundHUDHidesLabel = false
    @AppStorage(SoundHUDSettings.content)
    private var soundHUDContentRaw = SoundHUDContent.device.rawValue
    @AppStorage(MusicSpectrumSettings.enabled)
    private var musicSpectrumEnabled = true
    @AppStorage(MusicControlLayoutSettings.storageKey)
    private var musicControlLayoutRaw =
        MusicControlLayoutSettings.defaultRawValue
    @AppStorage(TopModuleSettings.orderKey)
    private var topModuleOrderRaw = TopModuleSettings.defaultOrderRaw
    @AppStorage(TopModuleSettings.hiddenKey)
    private var topModuleHiddenRaw = ""
    @AppStorage(ProgressTrackStyle.storageKey)
    private var progressTrackStyleRaw = ProgressTrackStyle.classic.rawValue
    @AppStorage(NotchBackgroundSettings.enabled)
    private var notchBackgroundEnabled = true
    @AppStorage(NotchBackgroundSettings.effect)
    private var notchBackgroundEffectRaw = NotchBackgroundEffect.aurora.rawValue
    @AppStorage(NotchBackgroundSettings.alwaysVisible)
    private var notchBackgroundAlwaysVisible = false
    @AppStorage(NotchThemeColor.storageKey)
    private var defaultThemeColorHex = NotchThemeColor.defaultHex
    @AppStorage(LockScreenPlaybackSettings.isEnabledKey)
    private var showsLockScreenPlayback = true
    @AppStorage(LockScreenPlaybackSettings.backgroundStyleKey)
    private var lockScreenBackgroundStyleRaw =
        LockScreenBackgroundStyle.tintedGlass.rawValue
    @AppStorage(NotchLayout.alwaysExpanded)
    private var keepsNotchExpanded = false
    @AppStorage(SystemDetectionSettings.screenRecordingDetection)
    private var screenRecordingDetectionEnabled = true
    @AppStorage(SystemDetectionSettings.screenRecordingIndicator)
    private var showsScreenRecordingIndicator = true
    @AppStorage(SystemDetectionSettings.focusDetection)
    private var focusDetectionEnabled = true
    @AppStorage(SystemDetectionSettings.focusIndicator)
    private var showsFocusIndicator = true
    @AppStorage(SystemDetectionSettings.focusLabel)
    private var showsFocusLabel = true
    @AppStorage(SystemDetectionSettings.focusCompactHint)
    private var usesCompactFocusHint = false
    @AppStorage(SystemDetectionSettings.capsLockIndicator)
    private var showsCapsLockIndicator = true
    @AppStorage(SystemDetectionSettings.capsLockLabel)
    private var showsCapsLockLabel = true
    @AppStorage(SystemDetectionSettings.capsLockColor)
    private var capsLockColorRaw = CapsLockIndicatorColor.blue.rawValue
    @AppStorage(SystemDetectionSettings.cameraDetection)
    private var cameraDetectionEnabled = true
    @AppStorage(SystemDetectionSettings.microphoneDetection)
    private var microphoneDetectionEnabled = true
    @AppStorage(NotchLayout.physicalNotchOutline)
    private var showsPhysicalNotchOutline = false
    @AppStorage(NotchLayout.notchWidthAdjustment)
    private var notchWidthAdjustmentValue = 0
    @AppStorage(NotchLayout.notchHeightAdjustment)
    private var notchHeightAdjustmentValue = 0
    @AppStorage(NotchLayout.notchPreviewWidth)
    private var notchPreviewWidthValue = 0
    @AppStorage(NotchLayout.notchPreviewHeight)
    private var notchPreviewHeightValue = 0
    @AppStorage(NotchLayout.notchPreviewActive)
    private var notchPreviewActiveValue = false
    @AppStorage(MenuBarIconStyle.storageKey)
    private var menuBarIconStyleRaw = MenuBarIconStyle.notch.rawValue
    @AppStorage(ApplicationIconStyle.storageKey)
    private var applicationIconStyleRaw = ApplicationIconStyle.ocean.rawValue
    @AppStorage(MouseScrollSettings.activeKey)
    private var mouseScrollActive = true
    @AppStorage(MouseScrollSettings.enabledKey)
    private var mouseScrollSmoothingEnabled = true
    @AppStorage(MouseScrollSettings.reverseVerticalKey)
    private var mouseScrollReverseVertical = false
    @AppStorage(MouseScrollSettings.reverseHorizontalKey)
    private var mouseScrollReverseHorizontal = false
    @AppStorage(MouseScrollSettings.speedKey)
    private var mouseScrollSpeed = 2.90
    @AppStorage(MouseScrollSettings.durationKey)
    private var mouseScrollDuration = 4.50
    @AppStorage(BatteryHUDSettings.showsBatteryInNotch)
    private var showsBatteryInNotch = true
    @AppStorage(BatteryHUDSettings.chargingHUDEnabled)
    private var chargingBatteryHUDEnabled = true
    @AppStorage(BatteryHUDSettings.lowBatteryHUDEnabled)
    private var lowBatteryHUDEnabled = true
    @AppStorage(BatteryHUDSettings.fullBatteryHUDEnabled)
    private var fullBatteryHUDEnabled = true
    @AppStorage(BatteryHUDSettings.lowBatteryThreshold)
    private var lowBatteryThresholdValue = 20
    @AppStorage(BatteryHUDSettings.fullBatteryThreshold)
    private var fullBatteryThresholdValue = 100
    @AppStorage(BatteryHUDSettings.hudDuration)
    private var batteryHUDDuration = 3.0

    var body: some View {
        ZStack(alignment: .topLeading) {
            SettingsBackdrop()

            VStack(spacing: 0) {
                Group {
                    if selectedCategory == .about {
                        selectedSettingsContent
                    } else {
                        ScrollView {
                            selectedSettingsContent
                        }
                        .padding(.top, 16)
                        .padding(.bottom, 16)
                        .scrollIndicators(.visible)
                        .id(selectedCategory)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            SettingsSidebar(selectedCategory: $selectedCategory)
                .padding(.leading, 12)
                .frame(maxHeight: .infinity, alignment: .center)
                .zIndex(2)
        }
        .frame(width: 520, height: 720)
        .environment(
            \.settingsPreviewsActive,
            isPointerInsideSettings && !isNotchHovering
        )
        .onHover { hovering in
            if isPointerInsideSettings != hovering {
                isPointerInsideSettings = hovering
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: .notchHoverStateDidChange
            )
        ) { notification in
            isNotchHovering =
                notification.userInfo?["isHovering"] as? Bool ?? false
        }
        .onAppear {
            musicMonitor.refreshNow()
            systemHUDController.refreshAvailability()
            batteryMonitor.refresh()
            mouseScrollController.refreshAvailability()
            draftNotchWidthAdjustment = notchWidthAdjustmentValue
            draftNotchHeightAdjustment = notchHeightAdjustmentValue
            endNotchPreview()
        }
        .onDisappear {
            endNotchPreview()
        }
        .onChange(of: selectedCategory) { _, category in
            SettingsView.lastSelectedCategory = category
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            systemHUDController.refreshAvailability()
            mouseScrollController.refreshAvailability()
        }
    }

    @ViewBuilder
    private var selectedSettingsContent: some View {
        Group {
            switch selectedCategory {
            case .general:
                VStack(spacing: 12) {
                    glassCard {
                        iconSettingsSection
                    }

                    glassCard {
                        themeColorSection
                    }

                    glassCard {
                        topModuleSection
                    }

                    glassCard {
                        notchBehaviorSection
                    }
                }

            case .mouse:
                glassCard {
                    mouseScrollSection
                }

            case .hud:
                VStack(spacing: 12) {
                    glassCard {
                        systemHUDStyleSection
                    }

                    hudPagePicker

                    if selectedHUDPage == .volume {
                        glassCard {
                            soundNotificationSection
                        }

                        glassCard {
                            soundControlsSection
                        }
                    } else {
                        glassCard {
                            lightingNotificationSection
                        }

                        glassCard {
                            lightingDetailsSection
                        }
                    }

                    glassCard {
                        systemHUDControlsSection
                    }
                }

            case .battery:
                VStack(spacing: 12) {
                    glassCard {
                        batteryStatusSection
                    }

                    glassCard {
                        batteryHUDSection
                    }
                }

            case .music:
                VStack(spacing: 12) {
                    glassCard {
                        musicSection
                    }

                    glassCard {
                        lyricsStyleSection
                    }

                    glassCard {
                        lockScreenPlaybackSection
                    }

                    glassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            progressTrackSection

                            Divider()
                                .opacity(0.5)

                            musicSpectrumSection
                        }
                    }

                    glassCard {
                        notchBackgroundSection
                    }

                    glassCard {
                        musicControlsSection
                    }

                }

            case .detection:
                glassCard {
                    VStack(alignment: .leading, spacing: 14) {
                        sectionHeader(
                            title: "状态指示器",
                            systemImage: "switch.2"
                        )

                        Text("统一管理屏幕录制、专注模式、Caps Lock 与隐私状态在灵动岛中的显示。")
                            .settingsCaption()

                        Divider()
                            .opacity(0.5)

                        screenRecordingSection

                        Divider()
                            .opacity(0.5)

                        focusModeSection

                        Divider()
                            .opacity(0.5)

                        capsLockSection

                        Divider()
                            .opacity(0.5)

                        privacyIndicatorsSection
                    }
                }

            case .permissions:
                glassCard {
                    PermissionsSettingsView()
                }

            case .about:
                ZStack {
                    if let aboutConfettiStart {
                        ConfettiLayer(startDate: aboutConfettiStart)
                            .clipped()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }

                    VStack(spacing: 0) {
                        Spacer(minLength: 0)

                        VStack(spacing: 20) {
                            appLogo

                            VStack(spacing: 5) {
                                appName

                                appTagline
                                    .multilineTextAlignment(.center)
                            }

                            privacyNotice

                            aboutLinks
                        }
                        .frame(maxWidth: 380)
                        .transition(
                            .asymmetric(
                                insertion: .offset(x: 0, y: -220)
                                    .combined(with: .opacity),
                                removal: .opacity
                            )
                        )

                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear {
                    if aboutConfettiStart == nil {
                        aboutConfettiStart = Date()
                    }
                }
            }
        }
        .padding(.leading, 74)
        .padding(.trailing, 20)
    }

    private var appLogo: some View {
        Image(selectedApplicationIconStyle.assetName)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: 64, height: 64)
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
            .accessibilityHidden(true)
    }

    private var appName: some View {
        SparklesText(text: "Hill")
            .font(.system(size: 20, weight: .bold, design: .rounded))
    }

    private var appTagline: some View {
        Text("在灵动岛里显示 Apple Music 当前播放的歌曲")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
    }

    private var systemHUDStyleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader(
                    title: "系统 HUD",
                    systemImage: "slider.horizontal.3"
                )

                Spacer()

                Text(selectedSystemHUDStyle.displayName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: SystemHUDStyle.allCases.count
                ),
                spacing: 8
            ) {
                ForEach(SystemHUDStyle.allCases) { style in
                    systemHUDStyleButton(style)
                }
            }

            Text(
                "选择系统 HUD 的布局。音量与灯光的样式、时长和反馈在下方标签中设置。"
            )
                .settingsCaption()
        }
    }

    private var hudPagePicker: some View {
        SettingsPageTabs(
            titles: HUDPage.allCases.map(\.title),
            selectedIndex: HUDPage.allCases.firstIndex(of: selectedHUDPage) ?? 0
        ) { index in
            selectedHUDPage = HUDPage.allCases[index]
        }
    }

    private var systemHUDControlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "控制",
                systemImage: "dial.medium.fill"
            )

            settingToggle(
                title: "显示系统原生控制",
                detail: "开启后音量、亮度键交由 macOS 处理；关闭后由灵动岛 HUD 接管",
                systemImage: "rectangle.slash",
                isOn: $showsNativeSystemControls
            )

            Text(
                showsNativeSystemControls
                    ? "当前保留 macOS 原生控制；系统变化仍会同步显示在灵动岛 HUD。"
                    : systemHUDController.accessibilityGranted
                        ? "原生控制已隐藏；硬件键由 Hill 接管并使用自定义步长。"
                        : "隐藏原生控制需要辅助功能权限；未授权时 macOS 仍会显示原生控制。"
            )
                .settingsCaption()

            HStack(spacing: 8) {
                Circle()
                    .fill(
                        systemHUDController.interceptionActive
                            || systemHUDController.passiveMonitoringActive
                            ? Color.green
                            : Color.orange
                    )
                    .frame(width: 6, height: 6)

                Text(
                    systemHUDController.interceptionActive
                        ? "硬件键拦截已启用"
                        : systemHUDController.passiveMonitoringActive
                            ? "被动 HUD 监测已启用"
                            : "暂无可监测的系统控件"
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

                Spacer()

                if !systemHUDController.accessibilityGranted {
                    Button("去授权") {
                        openPermissionsPage()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var batteryStatusSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader(
                    title: "电池状态",
                    systemImage: "battery.75"
                )

                Spacer()

                Text("内置电池")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if let status = batteryMonitor.status {
                HStack(spacing: 12) {
                    BatteryLevelGlyph(
                        level: status.level,
                        tint: BatteryHUDAppearance.tint(for: status),
                        width: 54,
                        height: 26,
                        isCharging: status.isCharging,
                        isPluggedIn: status.isPluggedIn,
                        animationDuration: 0.3
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(batteryPowerStateText(status))
                            .font(.system(size: 12, weight: .medium))

                        Text(batteryPowerDetailText(status))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Text("\(status.level)%")
                        .font(
                            .system(
                                size: 20,
                                weight: .bold,
                                design: .rounded
                            )
                        )
                        .monospacedDigit()
                        .foregroundStyle(
                            BatteryHUDAppearance.tint(for: status)
                        )
                }
                .padding(10)
                .background(
                    Color.primary.opacity(0.035),
                    in: RoundedRectangle(
                        cornerRadius: 12,
                        style: .continuous
                    )
                )

                settingToggle(
                    title: "在展开的刘海栏显示电池",
                    detail: "显示当前电量和电源状态",
                    systemImage: "battery.50percent",
                    isOn: $showsBatteryInNotch
                )
            } else {
                Text("当前 Mac 没有可用的内置电池。")
                    .settingsCaption()
            }
        }
    }

    private var batteryHUDSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: "电量提醒",
                systemImage: "bell.badge.fill"
            )

            Text("接入电源、电量过低或充满时，在刘海区域短暂显示电池状态。")
                .settingsCaption()

            settingToggle(
                title: "接入电源时提醒",
                detail: "插上电源后显示充电状态",
                systemImage: "bolt.fill",
                isOn: $chargingBatteryHUDEnabled
            )
            .disabled(!batteryMonitor.hasBattery)

            settingToggle(
                title: "电量低时提醒",
                detail: "电量降到阈值时显示提醒",
                systemImage: "battery.25",
                isOn: $lowBatteryHUDEnabled
            )
            .disabled(!batteryMonitor.hasBattery)

            settingToggle(
                title: "充满时提醒",
                detail: "电量达到阈值时显示提醒",
                systemImage: "battery.100",
                isOn: $fullBatteryHUDEnabled
            )
            .disabled(!batteryMonitor.hasBattery)

            Divider()
                .opacity(0.5)

            batterySlider(
                title: "低电量阈值",
                value: lowBatteryThresholdBinding,
                range: 5...30,
                suffix: "%"
            )
            .disabled(!batteryMonitor.hasBattery || !lowBatteryHUDEnabled)
            .opacity(
                batteryMonitor.hasBattery && lowBatteryHUDEnabled ? 1 : 0.5
            )

            batterySlider(
                title: "充满阈值",
                value: fullBatteryThresholdBinding,
                range: 80...100,
                suffix: "%"
            )
            .disabled(!batteryMonitor.hasBattery || !fullBatteryHUDEnabled)
            .opacity(
                batteryMonitor.hasBattery && fullBatteryHUDEnabled ? 1 : 0.5
            )

            batterySlider(
                title: "显示时长",
                value: $batteryHUDDuration,
                range: 1...10,
                suffix: " 秒"
            )
            .disabled(!batteryMonitor.hasBattery)
            .opacity(batteryMonitor.hasBattery ? 1 : 0.5)

            Divider()
                .opacity(0.5)

            HStack(spacing: 8) {
                batteryTestButton(
                    title: "充电",
                    systemImage: "bolt.fill",
                    kind: .charging
                )
                .disabled(
                    !batteryMonitor.hasBattery || !chargingBatteryHUDEnabled
                )

                batteryTestButton(
                    title: "低电量",
                    systemImage: "battery.25",
                    kind: .lowBattery
                )
                .disabled(
                    !batteryMonitor.hasBattery || !lowBatteryHUDEnabled
                )

                batteryTestButton(
                    title: "已充满",
                    systemImage: "battery.100",
                    kind: .fullBattery
                )
                .disabled(
                    !batteryMonitor.hasBattery || !fullBatteryHUDEnabled
                )
            }

            Text("测试按钮会立即显示对应的真实刘海 HUD。")
                .settingsCaption()
        }
    }

    private var lowBatteryThresholdBinding: Binding<Double> {
        Binding(
            get: { Double(lowBatteryThresholdValue) },
            set: {
                lowBatteryThresholdValue = Int($0.rounded())
            }
        )
    }

    private var fullBatteryThresholdBinding: Binding<Double> {
        Binding(
            get: { Double(fullBatteryThresholdValue) },
            set: {
                fullBatteryThresholdValue = Int($0.rounded())
            }
        )
    }

    private func batterySlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        suffix: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))

                Spacer()

                Text("\(Int(value.wrappedValue.rounded()))\(suffix)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Slider(value: value, in: range, step: 1)
                .tint(.green)
        }
    }

    private func batteryTestButton(
        title: String,
        systemImage: String,
        kind: BatteryHUDKind
    ) -> some View {
        Button {
            batteryMonitor.showTestHUD(kind)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func batteryPowerStateText(_ status: BatteryReading) -> String {
        if status.isFullyCharged {
            return "已充满"
        }
        if status.isCharging {
            return "正在充电"
        }
        if status.isPluggedIn {
            return "已接入电源"
        }
        return "正在使用电池"
    }

    private func batteryPowerDetailText(_ status: BatteryReading) -> String {
        if status.isInLowPowerMode {
            return "低电量模式已开启"
        }
        if let minutes = status.timeToFullCharge {
            return "预计 \(minutes) 分钟充满"
        }
        if status.isPluggedIn {
            return "电源已连接"
        }
        return "未连接电源"
    }

    private var selectedLightingStyle: LightingHUDStyle {
        LightingHUDStyle(rawValue: lightingHUDStyleRaw) ?? .glow
    }

    private var selectedLightingSpeed: SoundHUDSpeed {
        SoundHUDSpeed(rawValue: lightingHUDSpeedRaw) ?? .smooth
    }

    private var lightingNotificationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: "灯光",
                systemImage: "sun.max.fill"
            )

            Text("调整屏幕亮度或键盘背光时在灵动岛显示灯光通知。")
                .settingsCaption()

            soundToggleRow(
                title: "显示器亮度",
                isOn: $brightnessHUDEnabled
            )
            .disabled(!systemHUDController.availability.displayBrightness)
            .opacity(
                systemHUDController.availability.displayBrightness ? 1 : 0.48
            )

            soundToggleRow(
                title: "键盘背光",
                isOn: $keyboardBrightnessHUDEnabled
            )
            .disabled(!systemHUDController.availability.keyboardBrightness)
            .opacity(
                systemHUDController.availability.keyboardBrightness ? 1 : 0.48
            )

            Divider()
                .opacity(0.5)

            HStack {
                Text("持续时间")
                    .font(.system(size: 12, weight: .medium))

                Spacer()

                Text(String(format: "%.1f s", lightingHUDDuration))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }

            Slider(
                value: $lightingHUDDuration,
                in: 0.5...5,
                step: 0.5
            )
            .tint(.accentColor)

            HStack {
                Text("0.5 s")
                Spacer()
                Text("5.0 s")
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.tertiary)

            HStack(spacing: 8) {
                ForEach(LightingHUDStyle.allCases) { style in
                    SettingsPreviewViewport {
                        LightingStyleButton(
                            style: style,
                            speed: selectedLightingSpeed,
                            isSelected: selectedLightingStyle == style
                        ) {
                            lightingHUDStyleRaw = style.rawValue
                        }
                    }
                }
            }

            Text("“强调色”沿用显示器暖黄与键盘背光蓝色；“光晕”为纯白渐变光柱。")
                .settingsCaption()

            soundToggleRow(
                title: "显示百分比",
                isOn: $lightingHUDShowsPercentage
            )
            soundToggleRow(
                title: "隐藏标签",
                isOn: $lightingHUDHidesLabel
            )

            Divider()
                .opacity(0.5)

            Text("动画速度")
                .font(.system(size: 12, weight: .medium))

            HStack(spacing: 8) {
                ForEach(SoundHUDSpeed.allCases) { speed in
                    lightingSpeedButton(speed)
                }
            }

            Text("HUD 布局可在本页顶部切换。")
                .settingsCaption()
        }
    }

    private var lightingDetailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "亮度",
                systemImage: "dial.medium.fill"
            )

            stepSlider(
                title: "亮度步长",
                value: $brightnessStep
            )
            stepSlider(
                title: "亮度微调步长",
                value: $brightnessFineStep
            )

            Text("按住 Option + Shift 调整亮度键可使用微调步长。")
                .settingsCaption()

            Text(hardwareStatusText)
                .settingsCaption()
        }
    }

    private var selectedSoundStyle: SoundHUDStyle {
        SoundHUDStyle(rawValue: soundHUDStyleRaw) ?? .decibel
    }

    private var selectedSoundSpeed: SoundHUDSpeed {
        SoundHUDSpeed(rawValue: soundHUDSpeedRaw) ?? .smooth
    }

    private var selectedSoundContent: SoundHUDContent {
        SoundHUDContent(rawValue: soundHUDContentRaw) ?? .device
    }

    private var soundNotificationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                sectionHeader(
                    title: "声音",
                    systemImage: "speaker.wave.2.fill"
                )

                Spacer()

                Toggle("", isOn: $volumeHUDEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.accentColor)
                    .disabled(!systemHUDController.availability.volume)
                    .opacity(
                        systemHUDController.availability.volume ? 1 : 0.48
                    )
            }

            Text("调整音量时在灵动岛显示声音通知。")
                .settingsCaption()

            Divider()
                .opacity(0.5)

            HStack {
                Text("持续时间")
                    .font(.system(size: 12, weight: .medium))

                Spacer()

                Text(String(format: "%.1f s", soundHUDDuration))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }

            Slider(
                value: $soundHUDDuration,
                in: 0.5...5,
                step: 0.5
            )
            .tint(.accentColor)

            HStack {
                Text("0.5 s")
                Spacer()
                Text("5.0 s")
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.tertiary)

            HStack(spacing: 8) {
                ForEach(SoundHUDStyle.allCases) { style in
                    SettingsPreviewViewport {
                        SoundStyleButton(
                            style: style,
                            speed: selectedSoundSpeed,
                            isSelected: selectedSoundStyle == style
                        ) {
                            soundHUDStyleRaw = style.rawValue
                        }
                    }
                }
            }

            Text("“跟随封面”会取专辑封面主色；“分贝”会随音量从绿色过渡到红色。")
                .settingsCaption()

            soundToggleRow(
                title: "显示百分比",
                isOn: $soundHUDShowsPercentage
            )
            soundToggleRow(
                title: "隐藏标签",
                isOn: $soundHUDHidesLabel
            )

            Divider()
                .opacity(0.5)

            Text("动画速度")
                .font(.system(size: 12, weight: .medium))

            HStack(spacing: 8) {
                ForEach(SoundHUDSpeed.allCases) { speed in
                    soundSpeedButton(speed)
                }
            }

            Divider()
                .opacity(0.5)

            Text("图标")
                .font(.system(size: 12, weight: .medium))

            HStack(spacing: 8) {
                ForEach(SoundHUDContent.allCases) { content in
                    soundContentButton(content)
                }
            }

            Text("HUD 布局可在本页顶部切换。")
                .settingsCaption()
        }
    }

    private var soundControlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "按键与反馈",
                systemImage: "dial.medium.fill"
            )

            settingToggle(
                title: "音频反馈",
                detail: "调整音量时播放轻量反馈音",
                systemImage: "speaker.badge.plus",
                isOn: $audioFeedbackEnabled
            )

            settingToggle(
                title: "触感反馈",
                detail: "调整音量时在触控板上提供轻微震动",
                systemImage: "hand.tap.fill",
                isOn: $hapticFeedbackEnabled
            )

            stepSlider(
                title: "音量步长",
                value: $volumeStep
            )
            stepSlider(
                title: "音量微调步长",
                value: $volumeFineStep
            )

            Text("按住 Option + Shift 调整音量键可使用微调步长。")
                .settingsCaption()

            if !systemHUDController.interceptionActive {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)

                    Text(
                        showsNativeSystemControls
                            ? "“显示系统原生控制”已开启，音量键由 macOS 处理，步长不会生效。"
                            : "当前未获得辅助功能权限，音量键仍由 macOS 处理；授权后步长才会生效。"
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer()

                    if !systemHUDController.accessibilityGranted {
                        Button("去授权") {
                            openPermissionsPage()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func speedStyleButton(
        _ speed: SoundHUDSpeed,
        isSelected: Bool,
        accessibilityLabel: String,
        onSelect: @escaping () -> Void
    ) -> some View {
        Button(action: onSelect) {
            VStack(spacing: 5) {
                Image(systemName: speed.systemImage)
                    .font(.system(size: 13, weight: .semibold))

                Text(speed.displayName)
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(
                isSelected ? Color.accentColor : Color.secondary
            )
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .settingsSelectionCard(
                isSelected: isSelected,
                cornerRadius: 12,
                selectedBorderOpacity: 0.72
            )
            .contentShape(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .help(speed.displayName)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func lightingSpeedButton(_ speed: SoundHUDSpeed) -> some View {
        speedStyleButton(
            speed,
            isSelected: selectedLightingSpeed == speed,
            accessibilityLabel: "灯光动画速度 \(speed.displayName)"
        ) {
            lightingHUDSpeedRaw = speed.rawValue
        }
    }

    private func soundSpeedButton(_ speed: SoundHUDSpeed) -> some View {
        speedStyleButton(
            speed,
            isSelected: selectedSoundSpeed == speed,
            accessibilityLabel: "动画速度 \(speed.displayName)"
        ) {
            soundHUDSpeedRaw = speed.rawValue
        }
    }

    private func soundContentButton(_ content: SoundHUDContent) -> some View {
        let isSelected = selectedSoundContent == content

        return Button {
            soundHUDContentRaw = content.rawValue
        } label: {
            SettingsPreviewViewport {
                SoundIconPreview(content: content)
                    .frame(height: 38)
                    .padding(4)
                    .frame(maxWidth: .infinity)
                    .settingsSelectionCard(
                        isSelected: isSelected,
                        cornerRadius: 12,
                        selectedBorderOpacity: 0.72
                    )
            }
                .contentShape(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .help(content.displayName)
        .accessibilityLabel(content.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func soundToggleRow(
        title: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12, weight: .medium))

            Spacer()

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.accentColor)
        }
    }

    private var musicSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Apple Music")
                .font(.system(size: 13, weight: .semibold))

            Text(statusText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                if musicMonitor.isConnected {
                    Button("断开连接") {
                        musicMonitor.disconnect()
                    }

                    Button("打开 Apple Music") {
                        musicMonitor.openAppleMusic()
                    }
                } else {
                    Button("连接 Apple Music") {
                        musicMonitor.connect()
                    }
                }

                if musicMonitor.needsPermission {
                    Button("去授权") {
                        openPermissionsPage()
                    }
                }
            }
        }
    }

    private var lyricsStyleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: "歌词样式",
                systemImage: "textformat.size"
            )

            Text("分别调整刘海与锁屏歌词的字号、动画和附加效果。")
                .settingsCaption()

            Picker("", selection: $lyricsStyleScope) {
                ForEach(LyricsStyleScope.allCases) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            SettingsPreviewViewport {
                LyricsStylePreview(
                    animation: activeLyricsStyle.configuration(
                        base: lyricsStyleScope == .notch ? .notch : .compact
                    )
                )
            }

            lyricsStyleSlider(
                title: "字号",
                value: lyricsStyleBinding(\.fontSize),
                range: 12...28,
                step: 0.5,
                valueText: String(
                    format: "%.1f pt",
                    activeLyricsStyle.fontSize
                )
            )

            lyricsStyleSlider(
                title: "弹簧时长",
                value: lyricsStyleBinding(\.springDuration),
                range: 0.3...1.2,
                step: 0.05,
                valueText: String(
                    format: "%.2f s",
                    activeLyricsStyle.springDuration
                )
            )

            lyricsStyleSlider(
                title: "回弹",
                value: lyricsStyleBinding(\.springBounce),
                range: -0.25...1.0,
                step: 0.05,
                valueText: String(
                    format: "%.2f",
                    activeLyricsStyle.springBounce
                )
            )

            lyricsStyleSlider(
                title: "模糊",
                value: lyricsStyleBinding(\.blurRadius),
                range: 0...3,
                step: 0.1,
                valueText: String(
                    format: "%.1f",
                    activeLyricsStyle.blurRadius
                )
            )

            lyricsStyleSlider(
                title: "缩放",
                value: lyricsStyleBinding(\.scaleAmount),
                range: 0.85...1.0,
                step: 0.01,
                valueText: String(
                    format: "%.2f",
                    activeLyricsStyle.scaleAmount
                )
            )
        }
    }

    private var activeLyricsStyle: LyricsStyleSettingsStore {
        lyricsStyleScope == .notch ? notchLyricsStyle : lockScreenLyricsStyle
    }

    private func lyricsStyleBinding<Value>(
        _ keyPath: ReferenceWritableKeyPath<LyricsStyleSettingsStore, Value>
    ) -> Binding<Value> {
        Binding(
            get: { activeLyricsStyle[keyPath: keyPath] },
            set: { activeLyricsStyle[keyPath: keyPath] = $0 }
        )
    }

    private func lyricsStyleSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        valueText: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))

                Spacer()

                Text(valueText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Slider(value: value, in: range, step: step)
                .tint(.accentColor)
        }
    }

    private var lockScreenPlaybackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: "锁屏播放组件",
                systemImage: "lock.rectangle"
            )

            Text("锁屏后在屏幕中央显示当前播放的 Apple Music 卡片，支持播放控制、进度拖动和同步歌词。")
                .settingsCaption()

            settingToggle(
                title: "显示锁屏播放组件",
                detail: "关闭后锁屏时不再显示播放卡片",
                systemImage: "lock.display",
                isOn: $showsLockScreenPlayback
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("卡片样式")
                    .font(.system(size: 11.5, weight: .medium))

                SettingsPageTabs(
                    titles: LockScreenBackgroundStyle.allCases.map(\.title),
                    selectedIndex: LockScreenBackgroundStyle.allCases
                        .firstIndex(of: lockScreenBackgroundStyle) ?? 1
                ) { index in
                    lockScreenBackgroundStyleRaw =
                        LockScreenBackgroundStyle.allCases[index].rawValue
                }

                Text(lockScreenStyleDescription)
                .settingsCaption()
            }

            Divider()
                .opacity(0.5)

            SettingsPreviewViewport {
                lockScreenPlaybackPreview
            }

            Text(
                musicMonitor.snapshot == nil
                    ? "当前没有播放内容，预览使用示例数据。"
                    : "预览会跟随当前播放的歌曲更新。"
            )
            .settingsCaption()
        }
    }

    private var lockScreenPlaybackPreview: some View {
        GeometryReader { proxy in
            let previewWidth = min(
                lockScreenBackgroundStyle == .cinematic
                    ? 402
                    : 386,
                proxy.size.width
            )

            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.16, green: 0.18, blue: 0.30),
                        Color(red: 0.34, green: 0.20, blue: 0.28)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                LockScreenPlaybackView(
                    musicMonitor: musicMonitor,
                    model: lockScreenPreviewModel,
                    snapshotOverride: lockScreenPreviewSnapshot,
                    allowsInteraction: false
                )
                .frame(
                    width: previewWidth,
                    height: 190
                )
            }
            .frame(
                width: proxy.size.width,
                height: proxy.size.height
            )
        }
        .frame(height: 220)
        .clipShape(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        }
        .opacity(showsLockScreenPlayback ? 1 : 0.5)
        .grayscale(showsLockScreenPlayback ? 0 : 0.6)
        .accessibilityHidden(true)
    }

    private var lockScreenPreviewSnapshot: MusicSnapshot {
        musicMonitor.snapshot ?? Self.lockScreenPlaceholderSnapshot
    }

    private var lockScreenBackgroundStyle: LockScreenBackgroundStyle {
        LockScreenBackgroundStyle(rawValue: lockScreenBackgroundStyleRaw)
            ?? .tintedGlass
    }

    private var lockScreenStyleDescription: String {
        switch lockScreenBackgroundStyle {
        case .liquidGlass:
            return "使用系统原生液态玻璃，透明度更高，会透出更多锁屏背景。"
        case .tintedGlass:
            return "使用深色着色玻璃，文字对比度更稳定。"
        case .cinematic:
            return "右侧封面与模糊背景会在有动态资源时自动播放，没有动态封面时回退为静态专辑封面。首次加载需要联网。"
        }
    }

    private static let lockScreenPlaceholderSnapshot = MusicSnapshot(
        trackID: "Hill.settings.lockScreenPreview",
        title: "Hill",
        artist: "Apple Music",
        album: "",
        duration: 244,
        position: 96,
        isPlaying: false,
        volume: 0.8,
        isShuffleEnabled: false,
        artwork: nil,
        sampledAt: Date()
    )

    private var iconSettingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader(
                    title: "图标",
                    systemImage: "app.dashed"
                )

                Spacer()

                Text(
                    selectedIconSettingsPage == .menuBar
                        ? MenuBarIconStyle(
                            rawValue: menuBarIconStyleRaw
                        )?.displayName ?? ""
                        : selectedApplicationIconStyle.displayName
                )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            iconSettingsPagePicker

            if selectedIconSettingsPage == .menuBar {
                menuBarIconContent
            } else {
                applicationIconContent
            }
        }
    }

    private var themeColorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "主题色",
                systemImage: "paintpalette.fill"
            )

            HStack {
                Text("默认主题色")
                    .font(.system(size: 12, weight: .medium))

                Spacer()

                ColorPicker(
                    "默认主题色",
                    selection: defaultThemeColorBinding,
                    supportsOpacity: false
                )
                .labelsHidden()
            }

            HStack(spacing: 10) {
                ForEach(ApplicationIconStyle.allCases) { style in
                    themeColorPresetButton(style)
                }

                themeColorPresetButton(
                    hex: "#FFFFFF",
                    label: "白色"
                )

                Spacer(minLength: 0)
            }

            Text("有专辑封面时跟随封面取色；未获取到封面时用于日历高亮和动态背景。")
                .settingsCaption()
        }
    }

    private func themeColorPresetButton(
        _ style: ApplicationIconStyle
    ) -> some View {
        themeColorPresetButton(
            hex: style.themeColorHex,
            label: style.displayName
        )
    }

    private func themeColorPresetButton(
        hex: String,
        label: String
    ) -> some View {
        let isSelected = defaultThemeColorHex.caseInsensitiveCompare(
            hex
        ) == .orderedSame

        return Button {
            defaultThemeColorHex = hex
        } label: {
            Circle()
                .fill(NotchThemeColor.color(from: hex))
                .frame(width: 24, height: 24)
                .overlay {
                    Circle()
                        .strokeBorder(
                            isSelected
                                ? Color.accentColor
                                : Color.primary.opacity(0.16),
                            lineWidth: isSelected ? 2.5 : 1
                        )
                }
                .shadow(
                    color: Color.black.opacity(0.18),
                    radius: 2,
                    y: 1
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel("主题色 \(label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var iconSettingsPagePicker: some View {
        SettingsPageTabs(
            titles: IconSettingsPage.allCases.map(\.title),
            selectedIndex: IconSettingsPage.allCases.firstIndex(
                of: selectedIconSettingsPage
            ) ?? 0
        ) { index in
            selectedIconSettingsPage = IconSettingsPage.allCases[index]
        }
    }

    private var menuBarIconContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 6),
                    count: 7
                ),
                spacing: 6
            ) {
                ForEach(MenuBarIconStyle.allCases) { style in
                    menuBarIconButton(style)
                }
            }

            Text("选择后菜单栏图标会立即更新，无需重新启动应用。")
                .settingsCaption()
        }
    }

    private func menuBarIconButton(
        _ style: MenuBarIconStyle
    ) -> some View {
        let isSelected = style.rawValue == menuBarIconStyleRaw

        return Button {
            menuBarIconStyleRaw = style.rawValue
        } label: {
            menuBarIconGlyph(style)
                .foregroundStyle(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.72)
                )
                .frame(width: 48, height: 48)
                .settingsSelectionCard(
                    isSelected: isSelected,
                    cornerRadius: 10
                )
                .contentShape(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .help(style.displayName)
        .accessibilityLabel("菜单栏图标 \(style.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func menuBarIconGlyph(
        _ style: MenuBarIconStyle
    ) -> some View {
        if style == .notch {
            Image(nsImage: MenuBarIconRenderer.notchIcon)
                .resizable()
                .renderingMode(.template)
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 20, height: 20)
                .frame(height: 22)
        } else {
            Image(systemName: style.systemImage ?? "music.note")
                .font(.system(size: 19, weight: .semibold))
                .frame(height: 22)
        }
    }

    private var applicationIconContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: 5
                ),
                spacing: 8
            ) {
                ForEach(ApplicationIconStyle.allCases) { style in
                    applicationIconButton(style)
                }
            }

            Text("选择后运行中的应用图标和访达中的应用文件图标都会立即更新（需要应用位于可写位置）。")
                .settingsCaption()
        }
    }

    private func applicationIconButton(
        _ style: ApplicationIconStyle
    ) -> some View {
        let isSelected = style.rawValue == applicationIconStyleRaw

        return Button {
            applicationIconStyleRaw = style.rawValue
        } label: {
            VStack(spacing: 5) {
                Image(style.assetName)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)
                    .shadow(
                        color: .black.opacity(0.22),
                        radius: 4,
                        y: 2
                    )

                Text(style.displayName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 70, height: 70)
            .settingsSelectionCard(
                isSelected: isSelected,
                cornerRadius: 12
            )
            .contentShape(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .help(style.displayName)
        .accessibilityLabel("应用图标 \(style.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var selectedApplicationIconStyle: ApplicationIconStyle {
        ApplicationIconStyle(rawValue: applicationIconStyleRaw) ?? .ocean
    }

    private var topModuleOrder: [NotchContentPage] {
        TopModuleSettings.order(from: topModuleOrderRaw)
    }

    private var topModuleHidden: Set<NotchContentPage> {
        TopModuleSettings.hiddenPages(from: topModuleHiddenRaw)
    }

    private var visibleTopModuleCount: Int {
        topModuleOrder.filter { !topModuleHidden.contains($0) }.count
    }

    private var topModuleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "顶部模块",
                systemImage: "square.grid.2x2"
            )

            VStack(spacing: 8) {
                ForEach(topModuleOrder, id: \.self) { page in
                    topModuleRow(page)

                    if page != topModuleOrder.last {
                        Divider()
                            .opacity(0.5)
                    }
                }
            }

            Text("拖动右侧手柄调整顺序；左侧最多显示 3 个模块，隐藏其中一个时电池模块会自动前移到左侧。")
                .settingsCaption()

            HStack {
                Spacer()

                Button("恢复默认") {
                    topModuleOrderRaw =
                        TopModuleSettings.defaultOrderRaw
                    topModuleHiddenRaw = ""
                }
                .controlSize(.small)
            }
        }
    }

    private func topModuleRow(
        _ page: NotchContentPage
    ) -> some View {
        return HStack(spacing: 10) {
            Image(systemName: page.systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18)

            Text(page.title)
                .font(.system(size: 12, weight: .medium))

            Spacer(minLength: 8)

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
                .help("拖动调整顺序")

            Toggle(
                "",
                isOn: topModuleVisibilityBinding(for: page)
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(.accentColor)
            .disabled(
                visibleTopModuleCount == 1
                    && !topModuleHidden.contains(page)
            )
        }
        .contentShape(Rectangle())
        .onDrag {
            draggedTopModule = page
            return NSItemProvider(object: page.rawValue as NSString)
        }
        .onDrop(
            of: [UTType.plainText],
            delegate: TopModuleDropDelegate(
                target: page,
                dragged: $draggedTopModule,
                orderRaw: $topModuleOrderRaw
            )
        )
    }

    private func topModuleVisibilityBinding(
        for page: NotchContentPage
    ) -> Binding<Bool> {
        Binding(
            get: {
                !topModuleHidden.contains(page)
            },
            set: { visible in
                var hidden = topModuleHidden
                if visible {
                    hidden.remove(page)
                } else {
                    guard visibleTopModuleCount > 1 else { return }
                    hidden.insert(page)
                }
                topModuleHiddenRaw = TopModuleSettings.encode(
                    hidden: hidden
                )
            }
        )
    }

    private var notchBehaviorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "灵动岛显示",
                systemImage: "menubar.rectangle"
            )

            settingToggle(
                title: "始终展开灵动岛",
                detail: "保持显示完整音乐面板，鼠标移开后不会自动收起",
                systemImage: "pin.fill",
                isOn: $keepsNotchExpanded
            )

            Text("关闭后会恢复为悬停展开，鼠标移开时自动收起。")
                .settingsCaption()

            Divider()
                .opacity(0.5)

            settingToggle(
                title: "显示物理灵动岛轮廓",
                detail: "在灵动岛面板上用虚线标出摄像头灵动岛的真实位置",
                systemImage: "rectangle.dashed",
                isOn: $showsPhysicalNotchOutline
            )

            Divider()
                .opacity(0.5)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("刘海尺寸校准")
                        .font(.system(size: 11.5, weight: .medium))

                    Spacer()

                    Text(isNotchPreviewing ? "预览中" : "自动")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(
                            isNotchPreviewing ? Color.red : Color.secondary
                        )
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            isNotchPreviewing
                                ? Color.red.opacity(0.12)
                                : Color.primary.opacity(0.07),
                            in: Capsule()
                        )
                }

                notchAdjustmentSlider(
                    title: "宽度",
                    value: $draftNotchWidthAdjustment,
                    limit: NotchLayout.notchWidthAdjustmentLimit
                )

                notchAdjustmentSlider(
                    title: "高度",
                    value: $draftNotchHeightAdjustment,
                    limit: NotchLayout.notchHeightAdjustmentLimit
                )

                Text("拖动时屏幕顶部会显示红色预览框，确认无误后点「应用」才会生效。")
                    .settingsCaption()

                HStack(spacing: 8) {
                    Button("恢复自动") {
                        draftNotchWidthAdjustment = 0
                        draftNotchHeightAdjustment = 0
                    }
                    .controlSize(.small)
                    .disabled(
                        draftNotchWidthAdjustment == 0
                            && draftNotchHeightAdjustment == 0
                    )

                    Spacer()

                    Button("取消") {
                        cancelNotchPreview()
                    }
                    .controlSize(.small)
                    .disabled(!isNotchPreviewing)

                    Button("应用") {
                        applyNotchPreview()
                    }
                    .controlSize(.small)
                    .disabled(!isNotchPreviewing)
                }
            }
            .onChange(of: draftNotchWidthAdjustment) { _, _ in
                updateNotchPreview()
            }
            .onChange(of: draftNotchHeightAdjustment) { _, _ in
                updateNotchPreview()
            }
        }
    }

    private func notchAdjustmentSlider(
        title: String,
        value: Binding<Int>,
        limit: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Text(
                    value.wrappedValue == 0
                        ? "自动"
                        : String(format: "%+d pt", value.wrappedValue)
                )
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
            }

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: -Double(limit)...Double(limit),
                step: 1
            )
            .tint(.accentColor)
        }
    }

    private func updateNotchPreview() {
        guard draftNotchWidthAdjustment != notchWidthAdjustmentValue
                || draftNotchHeightAdjustment != notchHeightAdjustmentValue
        else {
            endNotchPreview()
            return
        }

        isNotchPreviewing = true
        notchPreviewWidthValue = draftNotchWidthAdjustment
        notchPreviewHeightValue = draftNotchHeightAdjustment
        notchPreviewActiveValue = true
    }

    private func endNotchPreview() {
        isNotchPreviewing = false
        notchPreviewActiveValue = false
    }

    private func cancelNotchPreview() {
        draftNotchWidthAdjustment = notchWidthAdjustmentValue
        draftNotchHeightAdjustment = notchHeightAdjustmentValue
        endNotchPreview()
    }

    private func applyNotchPreview() {
        notchWidthAdjustmentValue = draftNotchWidthAdjustment
        notchHeightAdjustmentValue = draftNotchHeightAdjustment
        endNotchPreview()
    }

    private var progressTrackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader(
                    title: "进度条样式",
                    systemImage: "capsule.portrait"
                )

                Spacer()

                Text(selectedProgressTrackStyle.displayName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: 2
                ),
                spacing: 8
            ) {
                ForEach(ProgressTrackStyle.allCases) { style in
                    progressTrackStyleButton(style)
                }
            }

            Text("样式会立即应用到灵动岛中的播放进度条，并在播放时呈现对应动画。")
                .settingsCaption()
        }
    }

    private func progressTrackStyleButton(
        _ style: ProgressTrackStyle
    ) -> some View {
        let isSelected = style == selectedProgressTrackStyle

        return Button {
            progressTrackStyleRaw = style.rawValue
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                progressTrackStylePreview(style)
                    .frame(height: 16)

                HStack(spacing: 6) {
                    Image(systemName: style.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(
                            isSelected ? Color.accentColor : .secondary
                        )

                    Text(style.displayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)

                    Spacer(minLength: 2)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .settingsSelectionCard(
                isSelected: isSelected,
                cornerRadius: 12
            )
            .contentShape(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .help(style.displayName)
        .accessibilityLabel("播放进度条 \(style.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func progressTrackStylePreview(
        _ style: ProgressTrackStyle
    ) -> some View {
        GeometryReader { geometry in
            let fillWidth = max(geometry.size.width * 0.68, 14)

            ZStack(alignment: .leading) {
                if style == .classic {
                    Capsule()
                        .fill(Color.white.opacity(0.20))
                        .frame(height: 5)

                    Capsule()
                        .fill(Color.white.opacity(0.84))
                        .frame(width: fillWidth, height: 5)
                } else {
                    SoftAuroraProgressTrack(
                        color: progressTrackAccent,
                        isPlaying: false,
                        isActive: false
                    )
                    .frame(width: geometry.size.width, height: 10)
                    .mask {
                        Rectangle()
                            .frame(width: fillWidth, height: 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .shadow(
                        color: progressTrackAccent.opacity(0.4),
                        radius: 3,
                        y: 1
                    )
                }

            }
            .frame(maxHeight: .infinity)
        }
    }

    private var notchBackgroundSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader(
                    title: "动态背景",
                    systemImage: "sparkles"
                )

                Spacer()

                Text(selectedNotchBackgroundEffect.displayName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("显示时机")
                    .font(.system(size: 12, weight: .medium))

                Spacer()

                SettingsPageTabs(
                    titles: NotchBackgroundVisibility.allCases.map(\.title),
                    selectedIndex: NotchBackgroundVisibility.allCases
                        .firstIndex(
                            of: notchBackgroundVisibility.wrappedValue
                        ) ?? 0
                ) { index in
                    notchBackgroundVisibility.wrappedValue =
                        NotchBackgroundVisibility.allCases[index]
                }
                .frame(width: 238)
            }

            Divider()
                .opacity(0.5)

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: 4
                ),
                spacing: 8
            ) {
                ForEach(NotchBackgroundEffect.availableCases) { effect in
                    notchBackgroundEffectButton(effect)
                }
            }

            Text(notchBackgroundSummary)
                .settingsCaption()
        }
    }

    private var notchBackgroundSummary: String {
        if selectedNotchBackgroundEffect == .albumFlow {
            switch notchBackgroundVisibility.wrappedValue {
            case .off:
                return "底部动态背景已关闭。"
            case .playback:
                return "背景会流动展示资料库中的专辑封面，并在暂停播放时淡出。"
            case .always:
                return "背景会流动展示资料库中的专辑封面，并始终保持显示。"
            }
        }

        switch notchBackgroundVisibility.wrappedValue {
        case .off:
            return "底部动态背景已关闭。"
        case .playback:
            return "背景动画会跟随当前专辑封面主色，并在暂停播放时淡出。"
        case .always:
            return "背景动画会跟随当前专辑封面主色，并始终保持显示。"
        }
    }

    private func notchBackgroundEffectButton(
        _ effect: NotchBackgroundEffect
    ) -> some View {
        let isSelected = effect == selectedNotchBackgroundEffect

        return Button {
            notchBackgroundEffectRaw = effect.rawValue
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    notchBackgroundAccent.opacity(
                                        isSelected ? 0.46 : 0.20
                                    ),
                                    Color.black.opacity(0.48)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    Image(systemName: effect.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(
                            isSelected
                                ? Color.white
                                : Color.primary.opacity(0.72)
                        )
                }
                .frame(height: 34)

                Text(effect.displayName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
            }
            .frame(maxWidth: .infinity)
            .padding(7)
            .settingsSelectionCard(
                isSelected: isSelected,
                cornerRadius: 12
            )
            .contentShape(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .help(effect.displayName)
        .accessibilityLabel("动态背景 \(effect.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var notchBackgroundAccent: Color {
        guard let snapshot = musicMonitor.snapshot,
              snapshot.artwork != nil else {
            return NotchThemeColor.color(from: defaultThemeColorHex)
        }
        return Color(nsColor: snapshot.accentColor)
    }

    private var defaultThemeColorBinding: Binding<Color> {
        Binding(
            get: {
                NotchThemeColor.color(from: defaultThemeColorHex)
            },
            set: { color in
                defaultThemeColorHex = NotchThemeColor.hex(from: color)
            }
        )
    }

    private var selectedNotchBackgroundEffect: NotchBackgroundEffect {
        let effect =
            NotchBackgroundEffect(rawValue: notchBackgroundEffectRaw)
                ?? .aurora
        return effect.isAvailable ? effect : .aurora
    }

    private var notchBackgroundVisibility:
        Binding<NotchBackgroundVisibility> {
        Binding(
            get: {
                guard notchBackgroundEnabled else { return .off }
                return notchBackgroundAlwaysVisible ? .always : .playback
            },
            set: { visibility in
                notchBackgroundEnabled = visibility != .off
                notchBackgroundAlwaysVisible = visibility == .always
            }
        )
    }

    private var selectedProgressTrackStyle: ProgressTrackStyle {
        ProgressTrackStyle(rawValue: progressTrackStyleRaw) ?? .classic
    }

    private var progressTrackAccent: Color {
        guard let snapshot = musicMonitor.snapshot,
              snapshot.artwork != nil else {
            return NotchThemeColor.color(from: defaultThemeColorHex)
        }
        return Color(nsColor: snapshot.bottomBackgroundColor)
    }

    private var musicControlsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader(
                    title: "媒体控制",
                    systemImage: "playpause.fill"
                )

                Spacer()

                Text("\(musicControlSlots.compactMap { $0 }.count)/\(MusicControlLayoutSettings.slotCount)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(
                        0..<MusicControlLayoutSettings.slotCount,
                        id: \.self
                    ) { index in
                        musicControlSlot(index)
                    }
                }
                .padding(7)
                .frame(maxWidth: .infinity)
                .background(
                    Color.black.opacity(
                        colorScheme == .dark ? 0.22 : 0.06
                    ),
                    in: RoundedRectangle(
                        cornerRadius: 14,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(0.08),
                            lineWidth: 0.8
                        )
                }

                Button(action: clearSelectedMusicControlSlot) {
                    Image(systemName: "trash")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(
                            canClearSelectedMusicControlSlot
                                ? Color.primary.opacity(0.82)
                                : Color.secondary.opacity(0.35)
                        )
                        .frame(width: 52, height: 56)
                        .background(
                            Color.primary.opacity(0.045),
                            in: RoundedRectangle(
                                cornerRadius: 14,
                                style: .continuous
                            )
                        )
                        .overlay {
                            RoundedRectangle(
                                cornerRadius: 14,
                                style: .continuous
                            )
                            .strokeBorder(
                                Color.primary.opacity(0.08),
                                lineWidth: 0.8
                            )
                        }
                }
                .buttonStyle(.plain)
                .disabled(!canClearSelectedMusicControlSlot)
                .help("清空选中的槽位")
                .accessibilityLabel("清空选中的槽位")
            }

            Text("在槽位之间拖动控件，或从下方面板拖入；点击槽位后可用右侧按钮清空。")
                .settingsCaption()

            Divider()
                .opacity(0.5)

            Text("控制面板")
                .font(.system(size: 12, weight: .semibold))

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: MusicControlItem.allCases.count
                ),
                spacing: 8
            ) {
                ForEach(MusicControlItem.allCases) { item in
                    musicControlPaletteButton(item)
                }
            }

            HStack {
                Text("音乐频谱固定在进度条下方，可在下方单独启用。")
                    .settingsCaption()

                Spacer(minLength: 8)

                Button("恢复默认") {
                    selectedMusicControlSlot = nil
                    musicControlLayoutRaw =
                        MusicControlLayoutSettings.defaultRawValue
                }
                .controlSize(.small)
            }
        }
    }

    private var musicControlSlots: [MusicControlItem?] {
        MusicControlLayoutSettings.decode(musicControlLayoutRaw)
    }

    private var canClearSelectedMusicControlSlot: Bool {
        guard let selectedMusicControlSlot,
              musicControlSlots.indices.contains(selectedMusicControlSlot)
        else {
            return false
        }
        return musicControlSlots[selectedMusicControlSlot] != nil
    }

    private func musicControlSlot(_ index: Int) -> some View {
        let item = musicControlSlots[index]
        let isSelected = selectedMusicControlSlot == index

        return Button {
            selectedMusicControlSlot = index
        } label: {
            ZStack {
                if let item {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.86))
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .settingsSelectionCard(
                isSelected: isSelected,
                cornerRadius: 10,
                selectedFillOpacity: 0.16,
                unselectedFillOpacity: 0.045,
                selectedBorderOpacity: 0.72
            )
            .contentShape(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .draggable(item?.rawValue ?? "")
        .dropDestination(for: String.self) { payloads, _ in
            guard let rawValue = payloads.first,
                  let item = MusicControlItem(rawValue: rawValue) else {
                return false
            }
            placeMusicControl(item, in: index)
            return true
        }
        .help(item?.title ?? "空槽位")
        .accessibilityLabel(item?.title ?? "空槽位 \(index + 1)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func musicControlPaletteButton(
        _ item: MusicControlItem
    ) -> some View {
        let isPlaced = musicControlSlots.contains(item)

        return Button {
            if let existingIndex = musicControlSlots.firstIndex(of: item) {
                selectedMusicControlSlot = existingIndex
            } else if let emptyIndex = musicControlSlots.firstIndex(
                where: { $0 == nil }
            ) {
                placeMusicControl(item, in: emptyIndex)
            } else if let targetIndex = selectedMusicControlSlot {
                placeMusicControl(item, in: targetIndex)
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 16, weight: .semibold))

                Text(item.title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .foregroundStyle(
                isPlaced
                    ? Color.accentColor
                    : Color.primary.opacity(0.82)
            )
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                isPlaced
                    ? Color.accentColor.opacity(0.13)
                    : Color.primary.opacity(0.045),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isPlaced
                            ? Color.accentColor.opacity(0.52)
                            : Color.primary.opacity(0.08),
                        lineWidth: 0.8
                    )
            }
            .contentShape(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .draggable(item.rawValue)
        .help(item.title)
        .accessibilityLabel(item.title)
    }

    private func placeMusicControl(
        _ item: MusicControlItem,
        in targetIndex: Int
    ) {
        var slots = musicControlSlots
        guard slots.indices.contains(targetIndex) else { return }

        if let sourceIndex = slots.firstIndex(of: item) {
            guard sourceIndex != targetIndex else {
                selectedMusicControlSlot = targetIndex
                return
            }
            slots.swapAt(sourceIndex, targetIndex)
        } else {
            slots[targetIndex] = item
        }

        musicControlLayoutRaw = MusicControlLayoutSettings.encode(slots)
        selectedMusicControlSlot = targetIndex
    }

    private func clearSelectedMusicControlSlot() {
        guard let selectedMusicControlSlot else { return }
        var slots = musicControlSlots
        guard slots.indices.contains(selectedMusicControlSlot) else { return }

        slots[selectedMusicControlSlot] = nil
        musicControlLayoutRaw = MusicControlLayoutSettings.encode(slots)
    }

    private var musicSpectrumSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "音乐频谱",
                systemImage: "waveform.path.ecg"
            )

            settingToggle(
                title: "启用实时频谱",
                detail: "分析 Apple Music 音频并在灵动岛显示频谱",
                systemImage: "waveform",
                isOn: $musicSpectrumEnabled
            )

            Divider()
                .opacity(0.5)

            MusicSpectrumDetail(
                isEnabled: musicSpectrumEnabled,
                monitor: audioSpectrumMonitorReference
            )
        }
    }

    private var screenRecordingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "屏幕录制",
                systemImage: "rectangle.dashed.badge.record"
            )

            settingToggle(
                title: "启用屏幕录制检测",
                detail: "实时检测系统全局屏幕捕获状态",
                systemImage: "rectangle.inset.filled.and.person.filled",
                isOn: $screenRecordingDetectionEnabled
            )

            settingToggle(
                title: "显示录制指示器",
                detail: "录制时在灵动岛右侧显示状态图标",
                systemImage: "record.circle",
                isOn: $showsScreenRecordingIndicator
            )
            .disabled(!screenRecordingDetectionEnabled)
            .opacity(screenRecordingDetectionEnabled ? 1 : 0.48)

            Divider()
                .opacity(0.5)

            statusRow(
                title: "检测状态",
                status: screenRecordingStatusText,
                color: screenRecordingStatusColor
            )

            Text("使用事件驱动的私有 CoreGraphics 接口读取屏幕捕获状态，不访问画面内容。")
                .settingsCaption()
        }
    }

    private var focusModeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "勿扰模式",
                systemImage: "moon.fill"
            )

            settingToggle(
                title: "启用专注模式检测",
                detail: "监听系统 Focus 会话变化",
                systemImage: "moon.circle",
                isOn: $focusDetectionEnabled
            )

            settingToggle(
                title: "显示专注指示器",
                detail: "专注模式开启时在灵动岛显示状态",
                systemImage: "moon.stars",
                isOn: $showsFocusIndicator
            )
            .disabled(!focusDetectionEnabled)
            .opacity(focusDetectionEnabled ? 1 : 0.48)

            settingToggle(
                title: "显示专注标签",
                detail: "在指示器旁显示模式名称",
                systemImage: "tag",
                isOn: $showsFocusLabel
            )
            .disabled(!focusDetectionEnabled || !showsFocusIndicator)
            .opacity(
                focusDetectionEnabled && showsFocusIndicator ? 1 : 0.48
            )

            settingToggle(
                title: "以简短提示显示专注模式",
                detail: "仅显示模式名称，省略“专注”前缀",
                systemImage: "text.line.first.and.arrowtriangle.forward",
                isOn: $usesCompactFocusHint
            )
            .disabled(
                !focusDetectionEnabled
                    || !showsFocusIndicator
                    || !showsFocusLabel
            )
            .opacity(
                focusDetectionEnabled && showsFocusIndicator && showsFocusLabel
                    ? 1
                    : 0.48
            )

            Divider()
                .opacity(0.5)

            statusRow(
                title: "专注状态",
                status: focusStatusText,
                color: focusStatusColor
            )

            if focusDetectionEnabled,
               !systemActivityMonitor.isFocusStatusReadable {
                HStack(spacing: 8) {
                    Text("读取专注状态需要“完全磁盘访问权限”")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)

                    Spacer()

                    Button("去授权") {
                        openFullDiskAccessSettings()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                }
            }

            Text("读取本机 Focus 断言文件判断状态，不读取通知内容；授权后需重启 Hill。")
                .settingsCaption()
        }
    }

    private var capsLockSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "Caps Lock 指示器",
                systemImage: "capslock.fill"
            )

            settingToggle(
                title: "显示 Caps Lock 指示器",
                detail: "开启大写锁定时显示灵动岛指示器",
                systemImage: "capslock",
                isOn: $showsCapsLockIndicator
            )

            settingToggle(
                title: "显示 Caps Lock 标签",
                detail: "在图标旁显示 Caps Lock 文字",
                systemImage: "character.cursor.ibeam",
                isOn: $showsCapsLockLabel
            )
            .disabled(!showsCapsLockIndicator)
            .opacity(showsCapsLockIndicator ? 1 : 0.48)

            HStack(spacing: 10) {
                Text("Caps Lock 颜色")
                    .font(.system(size: 12, weight: .medium))

                Spacer()

                HStack(spacing: 6) {
                    ForEach(CapsLockIndicatorColor.allCases) { color in
                        capsLockColorButton(color)
                    }
                }
            }
            .disabled(!showsCapsLockIndicator)
            .opacity(showsCapsLockIndicator ? 1 : 0.48)

            Text("仅在本地读取 Caps Lock 状态，不监听或记录键盘输入。")
                .settingsCaption()
        }
    }

    private var privacyIndicatorsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "隐私指示器",
                systemImage: "hand.raised.fill"
            )

            settingToggle(
                title: "启用相机检测",
                detail: "检测相机是否正被任何应用使用",
                systemImage: "video.fill",
                isOn: $cameraDetectionEnabled
            )

            settingToggle(
                title: "启用麦克风检测",
                detail: "检测输入设备是否正被任何应用使用",
                systemImage: "mic.fill",
                isOn: $microphoneDetectionEnabled
            )

            Divider()
                .opacity(0.5)

            statusRow(
                title: "相机状态",
                status: cameraStatusText,
                color: cameraStatusColor
            )

            statusRow(
                title: "麦克风状态",
                status: microphoneStatusText,
                color: microphoneStatusColor
            )

            Text("通过 CoreMediaIO 和 CoreAudio 读取设备活动状态，不访问画面、照片或音频内容。")
                .settingsCaption()
        }
    }

    private var mouseScrollSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: "鼠标滚动",
                systemImage: "computermouse.fill"
            )

            Text("平滑处理鼠标滚轮事件，并可按需翻转滚动方向。触控板保持系统原生行为。")
                .settingsCaption()

            settingToggle(
                title: "启用鼠标滚动",
                detail: "关闭后停止接管滚轮，恢复系统默认行为",
                systemImage: "power",
                isOn: $mouseScrollActive
            )

            settingToggle(
                title: "平滑滚动",
                detail: "将离散的滚轮增量转换为连续滚动",
                systemImage: "waveform.path",
                isOn: $mouseScrollSmoothingEnabled
            )
            .disabled(!mouseScrollActive)
            .opacity(mouseScrollActive ? 1 : 0.48)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("速度增益")
                        .font(.system(size: 11.5, weight: .medium))

                    Spacer()

                    Text(String(format: "%.2f", mouseScrollSpeed))
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }

                Slider(
                    value: $mouseScrollSpeed,
                    in: MouseScrollSettings.speedRange,
                    step: 0.05
                )
                .tint(.accentColor)

                HStack {
                    Text("1.0")
                    Spacer()
                    Text("10.0")
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
            }
            .disabled(!mouseScrollActive || !mouseScrollSmoothingEnabled)
            .opacity(mouseScrollActive && mouseScrollSmoothingEnabled ? 1 : 0.48)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("持续时间")
                        .font(.system(size: 11.5, weight: .medium))

                    Spacer()

                    Text(String(format: "%.2f", mouseScrollDuration))
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }

                Slider(
                    value: $mouseScrollDuration,
                    in: MouseScrollSettings.durationRange,
                    step: 0.05
                )
                .tint(.accentColor)

                HStack {
                    Text("1.0")
                    Spacer()
                    Text("5.0")
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
            }
            .disabled(!mouseScrollActive || !mouseScrollSmoothingEnabled)
            .opacity(mouseScrollActive && mouseScrollSmoothingEnabled ? 1 : 0.48)

            Divider()
                .opacity(0.5)

            Text("滚动方向")
                .font(.system(size: 12, weight: .medium))

            settingToggle(
                title: "翻转垂直滚动",
                detail: "交换上下滚动方向",
                systemImage: "arrow.up.arrow.down",
                isOn: $mouseScrollReverseVertical
            )
            .disabled(!mouseScrollActive)
            .opacity(mouseScrollActive ? 1 : 0.48)

            settingToggle(
                title: "翻转水平滚动",
                detail: "交换左右滚动方向",
                systemImage: "arrow.left.arrow.right",
                isOn: $mouseScrollReverseHorizontal
            )
            .disabled(!mouseScrollActive)
            .opacity(mouseScrollActive ? 1 : 0.48)

            Divider()
                .opacity(0.5)

            HStack(spacing: 8) {
                Circle()
                    .fill(mouseScrollStatus.color)
                    .frame(width: 6, height: 6)

                Text(mouseScrollStatus.text)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                if mouseScrollActive, !mouseScrollController.accessibilityGranted {
                    Button("去授权") {
                        openPermissionsPage()
                    }
                    .controlSize(.small)
                }
            }

            Text("开发版重新构建后若权限失效，请在系统设置中将 Hill 关闭再开启。若同时运行 Mos、LinearMouse 等滚动工具，请只保留一个接管程序。")
                .settingsCaption()
        }
    }

    private var mouseScrollStatus: (text: String, color: Color) {
        guard mouseScrollActive else {
            return ("鼠标滚动已关闭", .secondary)
        }

        let needsEventTap = mouseScrollSmoothingEnabled
            || mouseScrollReverseVertical
            || mouseScrollReverseHorizontal

        guard needsEventTap else {
            return ("滚动接管已关闭", .secondary)
        }
        guard mouseScrollController.accessibilityGranted else {
            return ("需要辅助功能权限", .orange)
        }
        guard mouseScrollController.isActive else {
            return ("未能启动，请检查权限或工具冲突", .orange)
        }
        return ("已接管鼠标滚动", .green)
    }

    private func sectionHeader(
        title: String,
        systemImage: String
    ) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary)
    }

    private func openPermissionsPage() {
        withAnimation(.spring(response: 0.46, dampingFraction: 0.86)) {
            selectedCategory = .permissions
        }
    }

    private func openFullDiskAccessSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func settingToggle(
        title: String,
        detail: String,
        systemImage: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))

                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.accentColor)
        }
    }

    private func statusRow(
        title: String,
        status: String,
        color: Color
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))

            Spacer()

            Circle()
                .fill(color)
                .frame(width: 6, height: 6)

            Text(status)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(color)
                .multilineTextAlignment(.trailing)
        }
    }

    private func capsLockColorButton(
        _ color: CapsLockIndicatorColor
    ) -> some View {
        let isSelected = color.rawValue == capsLockColorRaw

        return Button {
            capsLockColorRaw = color.rawValue
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(color.color)
                    .frame(width: 7, height: 7)

                Text(color.displayName)
                    .font(.system(size: 9.5, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                isSelected
                    ? color.color.opacity(0.18)
                    : Color.primary.opacity(0.045),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isSelected
                            ? color.color.opacity(0.58)
                            : Color.primary.opacity(0.08),
                        lineWidth: 0.8
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Caps Lock 颜色 \(color.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var privacyNotice: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 56, weight: .medium))
                .foregroundStyle(.secondary)

            Text("Hill 通过 AppleScript 读取曲目并发送播放控制，不上传歌曲文件、封面或播放记录。歌词优先来自 AMLL TTML DB（GitHub），未命中时回退到 lrclib.net：仅在需要时发送歌名、歌手、专辑与时长，不包含音频和个人信息。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var aboutLinks: some View {
        VStack(spacing: 12) {
            VStack(spacing: 10) {
                HStack(spacing: 9) {
                    Text("版本 \(versionString)")

                    Divider()
                        .frame(height: 10)

                    Text("macOS \(minimumSystemVersion)+")
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)

                Link(
                    destination: URL(
                        string: "https://github.com/Hoxxxxx/notch-music"
                    )!
                ) {
                    HStack(spacing: 8) {
                        Image("GitHubMark")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 13, height: 13)

                        Text("GitHub")
                            .fontWeight(.semibold)

                        Text("Hoxxxxx/notch-music")
                            .foregroundStyle(.secondary)

                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .font(.system(size: 11))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(
                        Color.primary.opacity(0.055),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                Color.primary.opacity(0.08),
                                lineWidth: 0.8
                            )
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("在 GitHub 打开 Hill 仓库")
                .accessibilityLabel("GitHub 仓库 Hoxxxxx/notch-music")
            }

        }
        .padding(.top, 2)
    }

    private func glassCard<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return content()
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(
                    colorScheme == .dark
                        ? Color.black.opacity(0.18)
                        : Color.white.opacity(0.46)
                )
            }
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(colorScheme == .dark ? 0.10 : 0.34),
                    lineWidth: 0.8
                )
            }
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.10 : 0.04),
                radius: 8,
                y: 4
            )
    }

    private var selectedSystemHUDStyle: SystemHUDStyle {
        SystemHUDStyle(rawValue: systemHUDStyleRaw) ?? .customOSD
    }

    private func systemHUDStyleButton(_ style: SystemHUDStyle) -> some View {
        let isSelected = style == selectedSystemHUDStyle

        return Button {
            systemHUDStyleRaw = style.rawValue
        } label: {
            VStack(spacing: 5) {
                SettingsPreviewViewport {
                    SystemHUDPreview(style: style)
                        .frame(height: 48)
                }

                Text(style.displayName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .settingsSelectionCard(
                isSelected: isSelected,
                cornerRadius: 12,
                selectedFillOpacity: 0.16,
                selectedBorderOpacity: 0.72,
                selectedBorderWidth: 1,
                unselectedBorderWidth: 1
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(style.displayName)
        .accessibilityLabel("系统 HUD 样式 \(style.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func stepSlider(
        title: String,
        value: Binding<Int>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))

                Spacer()

                Text("\(value.wrappedValue)%")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: 1...20,
                step: 1
            )
            .tint(.accentColor)

            HStack {
                Text("1%")
                Spacer()
                Text("20%")
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.tertiary)
        }
    }

    private var hardwareStatusText: String {
        let availability = systemHUDController.availability
        var unavailable: [String] = []
        if !availability.volume {
            unavailable.append("音量")
        }
        if !availability.displayBrightness {
            unavailable.append("内建屏亮度")
        }
        if !availability.keyboardBrightness {
            unavailable.append("键盘背光")
        }

        if unavailable.isEmpty {
            return "当前硬件接口可用。外接显示器暂不支持亮度控制。"
        }
        return "当前不可用：\(unavailable.joined(separator: "、"))。外接显示器亮度集成暂未启用。"
    }

    private var statusText: String {
        if !musicMonitor.isConnected {
            return "尚未连接。连接后需要允许 Hill 控制 Apple Music。"
        }
        if musicMonitor.needsPermission {
            return "需要自动化权限。请在系统设置中允许 Hill 控制 Apple Music。"
        }
        if !musicMonitor.isMusicRunning {
            return "Apple Music 当前未运行。"
        }
        if let snapshot = musicMonitor.snapshot {
            return "正在显示：\(snapshot.title)"
        }
        return "已连接，等待 Apple Music 播放歌曲。"
    }

    private var screenRecordingStatusText: String {
        if !screenRecordingDetectionEnabled {
            return "未启用"
        }
        if !systemActivityMonitor.screenRecordingDetectionSupported {
            return "当前系统不支持"
        }
        return systemActivityMonitor.isScreenRecording
            ? "正在录制"
            : "活跃 · 未录制"
    }

    private var screenRecordingStatusColor: Color {
        guard screenRecordingDetectionEnabled,
              systemActivityMonitor.screenRecordingDetectionSupported else {
            return .secondary
        }
        return systemActivityMonitor.isScreenRecording
            ? Color(red: 0.78, green: 0.43, blue: 1.0)
            : .green
    }

    private var focusStatusText: String {
        if !focusDetectionEnabled {
            return "未启用"
        }
        guard systemActivityMonitor.isFocusStatusReadable else {
            return "需要完全磁盘访问权限"
        }
        guard systemActivityMonitor.isFocusActive else {
            return "活跃 · 无专注模式"
        }
        let name = systemActivityMonitor.focusName
        return name.isEmpty ? "活跃 · 专注模式" : "活跃 · \(name)"
    }

    private var focusStatusColor: Color {
        guard focusDetectionEnabled else { return .secondary }
        guard systemActivityMonitor.isFocusStatusReadable else { return .orange }
        return systemActivityMonitor.isFocusActive
            ? Color(red: 0.67, green: 0.54, blue: 1.0)
            : .green
    }

    private var cameraStatusText: String {
        guard cameraDetectionEnabled else { return "未启用" }
        return systemActivityMonitor.isCameraActive ? "使用中" : "不活跃"
    }

    private var cameraStatusColor: Color {
        guard cameraDetectionEnabled else { return .secondary }
        return systemActivityMonitor.isCameraActive ? .orange : .green
    }

    private var microphoneStatusText: String {
        guard microphoneDetectionEnabled else { return "未启用" }
        return systemActivityMonitor.isMicrophoneActive ? "使用中" : "不活跃"
    }

    private var microphoneStatusColor: Color {
        guard microphoneDetectionEnabled else { return .secondary }
        return systemActivityMonitor.isMicrophoneActive ? .orange : .green
    }

    private var versionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var minimumSystemVersion: String {
        guard let value = Bundle.main.infoDictionary?[
            "LSMinimumSystemVersion"
        ] as? String else {
            return "—"
        }
        return value.hasSuffix(".0") ? String(value.dropLast(2)) : value
    }
}

private struct LyricsStylePreview: View {
    let animation: HillLyricsAnimationConfiguration

    @Environment(\.settingsPreviewsActive) private var previewsActive
    @State private var anchor = Date()

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.08, green: 0.07, blue: 0.12),
                                Color(red: 0.03, green: 0.03, blue: 0.05)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                TimelineView(
                    .animation(
                        minimumInterval: 1.0 / 30.0,
                        paused: !previewsActive
                    )
                ) { context in
                    lyricsView(
                        width: width,
                        time: previewsActive
                            ? LyricsStylePreviewSample.time(
                                at: context.date,
                                since: anchor
                            )
                            : LyricsStylePreviewSample.idleTime
                    )
                }
            }
            .clipShape(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
            }
        }
        .frame(height: 182)
    }

    private func lyricsView(
        width: CGFloat,
        time: TimeInterval
    ) -> some View {
        HillLyricsView(
            snapshot: LyricsStylePreviewSample.snapshot(at: time),
            state: .synced(
                trackID: LyricsStylePreviewSample.trackID,
                lyrics: LyricsStylePreviewSample.lyrics
            ),
            width: width,
            height: 168,
            showsBackButton: false,
            animation: animation,
            animates: previewsActive,
            onBack: {},
            onRetry: {}
        )
    }
}

private enum LyricsStylePreviewSample {
    static let trackID = "lyrics-style-preview"
    static let lyrics = SyncedLyrics(lines: makeLines())
    static let duration: TimeInterval = (lyrics.lines.last?.end ?? 8) + 0.8
    static let idleTime: TimeInterval = 2.4

    static func time(at date: Date, since anchor: Date) -> TimeInterval {
        let elapsed = max(0, date.timeIntervalSince(anchor))
        return elapsed.truncatingRemainder(dividingBy: duration)
    }

    static func snapshot(at time: TimeInterval) -> MusicSnapshot {
        MusicSnapshot(
            trackID: trackID,
            title: "歌词样式预览",
            artist: "Hill",
            album: "",
            duration: duration,
            position: time,
            isPlaying: true,
            volume: 1,
            isShuffleEnabled: false,
            artwork: nil,
            sampledAt: Date()
        )
    }

    private static func makeLines() -> [LyricLine] {
        let entries: [[String]] = [
            ["夜色", "落在", "窗边"],
            ["城市", "的灯", "一盏一盏"],
            ["我们", "把时间", "放慢一点"],
            ["让风", "从指缝里", "经过"],
            ["所有", "没说完的话"]
        ]

        var lines: [LyricLine] = []
        var cursor: TimeInterval = 0.25

        for (index, entry) in entries.enumerated() {
            var time = cursor
            var words: [LyricWord] = []

            for text in entry {
                let duration = 0.4 + Double(text.count) * 0.06
                words.append(
                    LyricWord(
                        text: text,
                        start: time,
                        end: time + duration
                    )
                )
                time += duration
            }

            lines.append(
                LyricLine(
                    id: index,
                    start: cursor,
                    end: time,
                    text: entry.joined(),
                    words: words
                )
            )
            cursor = time + 0.25
        }

        return lines
    }
}
