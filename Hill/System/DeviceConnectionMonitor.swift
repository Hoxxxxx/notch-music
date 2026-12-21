import CoreAudio
import Foundation

struct DeviceConnectionPresentation: Equatable {
    let deviceName: String
    let model: AirPodsModelKind
    let batteryLevel: Double?
}

enum ConnectedDeviceKind: String, Equatable {
    case airPods
    case headphones
    case speaker
    case mouse
    case keyboard
    case trackpad
    case gameController
    case other

    var symbolName: String {
        switch self {
        case .airPods:
            return "airpods"
        case .headphones:
            return "headphones"
        case .speaker:
            return "hifispeaker.fill"
        case .mouse:
            return "computermouse.fill"
        case .keyboard:
            return "keyboard.fill"
        case .trackpad:
            return "rectangle.and.hand.point.up.left.fill"
        case .gameController:
            return "gamecontroller.fill"
        case .other:
            return "dot.radiowaves.left.and.right"
        }
    }

    var sortRank: Int {
        switch self {
        case .airPods:
            return 0
        case .headphones:
            return 1
        case .speaker:
            return 2
        case .mouse:
            return 3
        case .keyboard:
            return 4
        case .trackpad:
            return 5
        case .gameController:
            return 6
        case .other:
            return 7
        }
    }
}

struct ConnectedDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: ConnectedDeviceKind
    let airPodsModel: AirPodsModelKind?
    let batteryLevel: Int?
    let leftBattery: Int?
    let rightBattery: Int?
    let caseBattery: Int?

    var iconName: String {
        airPodsModel?.systemImage ?? kind.symbolName
    }

    var leftEarIcon: String {
        airPodsModel == .airPodsPro ? "airpodpro.left" : "airpod.left"
    }

    var rightEarIcon: String {
        airPodsModel == .airPodsPro ? "airpodpro.right" : "airpod.right"
    }

    var chargingCaseIcon: String {
        airPodsModel == .airPodsPro
            ? "airpodspro.chargingcase.wireless.fill"
            : "airpods.chargingcase.fill"
    }

    var showsEarBatteryParts: Bool {
        guard let airPodsModel else { return false }
        return airPodsModel != .airPodsMax
    }

    var displayedRowCount: Int {
        guard showsEarBatteryParts else { return 1 }
        let partCount = [leftBattery, rightBattery, caseBattery]
            .compactMap { $0 }
            .count
        return max(partCount, 1)
    }

    var overallBattery: Int? {
        let ears = [leftBattery, rightBattery].compactMap { $0 }
        if let lowest = ears.min() {
            return lowest
        }
        return batteryLevel ?? caseBattery
    }
}

@MainActor
final class DeviceConnectionMonitor: ObservableObject {
    private static let keepsAirPodsPresentationVisible = false

    @Published private(set) var presentation: DeviceConnectionPresentation?
    @Published private(set) var connectedDevices: [ConnectedDevice] = []
    @Published private(set) var isRefreshingDevices = false

    private var defaultOutputListener: AudioObjectPropertyListenerBlock?
    private var lastOutputIdentifier: String?
    private var classificationTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var devicesTask: Task<Void, Never>?
    private var isStarted = false

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let output = Self.defaultOutputDevice()
        lastOutputIdentifier = output?.identifier
        if Self.keepsAirPodsPresentationVisible,
           let output,
           output.isAirPods {
            presentConnectedAirPods(output)
        }

        var address = Self.defaultOutputAddress
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.defaultOutputDidChange()
            }
        }
        guard AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            listener
        ) == noErr else {
            isStarted = false
            return
        }
        defaultOutputListener = listener
    }

    func stop() {
        hideTask?.cancel()
        hideTask = nil
        classificationTask?.cancel()
        classificationTask = nil
        devicesTask?.cancel()
        devicesTask = nil
        isRefreshingDevices = false
        presentation = nil
        connectedDevices = []

        if let defaultOutputListener {
            var address = Self.defaultOutputAddress
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                DispatchQueue.main,
                defaultOutputListener
            )
        }
        defaultOutputListener = nil
        lastOutputIdentifier = nil
        isStarted = false
    }

    func refreshConnectedDevices() {
        guard devicesTask == nil else { return }
        isRefreshingDevices = true
        devicesTask = Task { [weak self] in
            let devices = await Self.loadConnectedDevices()
            guard !Task.isCancelled, let self else { return }
            self.connectedDevices = devices
            self.isRefreshingDevices = false
            self.devicesTask = nil
        }
    }

    private func defaultOutputDidChange() {
        let output = Self.defaultOutputDevice()
        guard output?.identifier != lastOutputIdentifier else { return }
        lastOutputIdentifier = output?.identifier

        guard let output, output.isAirPods else {
            dismiss()
            return
        }
        presentConnectedAirPods(output)
    }

    private func presentConnectedAirPods(_ output: AudioOutputDevice) {
        classificationTask?.cancel()
        hideTask?.cancel()
        hideTask = nil

        showConnectedAirPods(
            output,
            model: AirPodsModelKind.inferred(
                from: output.name,
                productID: nil
            ),
            batteryLevel: nil,
            startsHideTimer: true
        )

        classificationTask = Task { [weak self] in
            let info = await Self.airPodsConnectionInfo(for: output)
            guard !Task.isCancelled, let self else { return }
            guard let current = Self.defaultOutputDevice(),
                  current.identifier == output.identifier,
                  self.presentation != nil else {
                return
            }
            self.showConnectedAirPods(
                output,
                model: AirPodsModelKind.inferred(
                    from: output.name,
                    productID: info.productID
                ),
                batteryLevel: info.batteryLevel,
                startsHideTimer: false
            )
        }
    }

    private func showConnectedAirPods(
        _ output: AudioOutputDevice,
        model: AirPodsModelKind,
        batteryLevel: Double?,
        startsHideTimer: Bool
    ) {
        presentation = DeviceConnectionPresentation(
            deviceName: output.name,
            model: model,
            batteryLevel: batteryLevel
        )

        guard startsHideTimer,
              !Self.keepsAirPodsPresentationVisible else {
            return
        }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    private func dismiss() {
        classificationTask?.cancel()
        classificationTask = nil
        hideTask?.cancel()
        hideTask = nil
        presentation = nil
    }

    private nonisolated static func airPodsConnectionInfo(
        for output: AudioOutputDevice
    ) async -> AirPodsConnectionInfo {
        await bluetoothConnectionInfo(for: output.uid)
    }

    private nonisolated static func bluetoothConnectionInfo(
        for deviceUID: String?
    ) async -> AirPodsConnectionInfo {
        await Task.detached(priority: .utility) {
            guard let deviceUID,
                  let targetAddress = normalizedDeviceAddress(deviceUID),
                  let sections = bluetoothSections()
            else {
                return AirPodsConnectionInfo()
            }

            for section in sections {
                guard let devices = section["device_connected"]
                    as? [[String: Any]] else {
                    continue
                }
                for entry in devices {
                    for value in entry.values {
                        guard let details = value as? [String: Any],
                              let address = details["device_address"]
                                as? String,
                              normalizedDeviceAddress(address)
                                == targetAddress else {
                            continue
                        }
                        return AirPodsConnectionInfo(
                            productID: productID(from: details),
                            batteryLevel: batteryLevel(from: details)
                        )
                    }
                }
            }
            return AirPodsConnectionInfo()
        }.value
    }

    private nonisolated static func loadConnectedDevices() async
        -> [ConnectedDevice] {
        await Task.detached(priority: .utility) {
            guard let sections = bluetoothSections() else { return [] }
            let activeAirPodsSerials =
                requiresActiveAirPodsSerialScan(sections)
                ? activeAirPodsSerialNumbers()
                : []

            var devices: [ConnectedDevice] = []
            for section in sections {
                guard let entries = section["device_connected"]
                    as? [[String: Any]] else {
                    continue
                }
                for entry in entries {
                    for (name, value) in entry {
                        guard let details = value as? [String: Any],
                              let address = details["device_address"]
                                as? String else {
                            continue
                        }
                        let battery = batteryPercent(
                            details["device_batteryLevel"]
                        )
                        var left = batteryPercent(
                            details["device_batteryLevelLeft"]
                        )
                        var right = batteryPercent(
                            details["device_batteryLevelRight"]
                        )
                        let caseBattery = batteryPercent(
                            details["device_batteryLevelCase"]
                        )
                        if let leftSerial =
                            details["device_serialNumberLeft"] as? String,
                           let rightSerial =
                            details["device_serialNumberRight"] as? String {
                            let leftIsActive =
                                activeAirPodsSerials.contains(leftSerial)
                            let rightIsActive =
                                activeAirPodsSerials.contains(rightSerial)
                            if leftIsActive || rightIsActive {
                                left = leftIsActive ? left : nil
                                right = rightIsActive ? right : nil
                            }
                        }
                        guard battery != nil || left != nil
                            || right != nil || caseBattery != nil else {
                            continue
                        }
                        let kind = connectedDeviceKind(
                            name: name,
                            details: details,
                            hasEarBattery: left != nil
                                || right != nil
                                || caseBattery != nil
                        )
                        devices.append(
                            ConnectedDevice(
                                id: normalizedDeviceAddress(address)
                                    ?? address,
                                name: name,
                                kind: kind,
                                airPodsModel: kind == .airPods
                                    ? AirPodsModelKind.inferred(
                                        from: name,
                                        productID: productID(from: details)
                                    )
                                    : nil,
                                batteryLevel: battery,
                                leftBattery: left,
                                rightBattery: right,
                                caseBattery: caseBattery
                            )
                        )
                    }
                }
            }

            return devices.sorted {
                if $0.kind.sortRank != $1.kind.sortRank {
                    return $0.kind.sortRank < $1.kind.sortRank
                }
                return $0.name.localizedStandardCompare($1.name)
                    == .orderedAscending
            }
        }.value
    }

    private nonisolated static func requiresActiveAirPodsSerialScan(
        _ sections: [[String: Any]]
    ) -> Bool {
        for section in sections {
            guard let entries = section["device_connected"]
                as? [[String: Any]] else {
                continue
            }
            for entry in entries {
                for (name, value) in entry {
                    guard let details = value as? [String: Any],
                          details["device_address"] is String else {
                        continue
                    }
                    if details["device_serialNumberLeft"] != nil
                        || details["device_serialNumberRight"] != nil {
                        return true
                    }
                    let lowerName = name.lowercased()
                    if lowerName.contains("airpods")
                        || lowerName.contains("beats") {
                        return true
                    }
                }
            }
        }
        return false
    }

    private nonisolated static func bluetoothSections()
        -> [[String: Any]]? {
        let process = Process()
        process.executableURL = URL(
            fileURLWithPath: "/usr/sbin/system_profiler"
        )
        process.arguments = ["SPBluetoothDataType", "-json"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let json = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let sections = json["SPBluetoothDataType"]
                as? [[String: Any]] else {
            return nil
        }
        return sections
    }

    private nonisolated static func activeAirPodsSerialNumbers()
        -> Set<String> {
        let process = Process()
        process.executableURL = URL(
            fileURLWithPath: "/usr/sbin/ioreg"
        )
        process.arguments = [
            "-l", "-w", "0", "-r", "-c", "IOHIDUserDevice"
        ]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8),
              let expression = try? NSRegularExpression(
                pattern: #""SerialNumber"\s*=\s*"([^"]+)""#
              ) else {
            return []
        }

        let range = NSRange(output.startIndex..., in: output)
        return Set(
            expression.matches(in: output, range: range).compactMap {
                match in
                guard let valueRange = Range(match.range(at: 1), in: output)
                else {
                    return nil
                }
                return String(output[valueRange])
            }
        )
    }

    private nonisolated static func connectedDeviceKind(
        name: String,
        details: [String: Any],
        hasEarBattery: Bool
    ) -> ConnectedDeviceKind {
        let minorType = (details["device_minorType"] as? String ?? "")
            .lowercased()
        let lowerName = name.lowercased()
        let vendor = (details["device_vendorID"] as? String ?? "")
            .lowercased()

        if hasEarBattery {
            return .airPods
        }
        if lowerName.contains("airpods")
            || lowerName.contains("beats")
            || (vendor.contains("004c") && minorType.contains("headphone")) {
            return .airPods
        }
        if minorType.contains("headphone") || minorType.contains("headset")
            || lowerName.contains("headphone")
            || lowerName.contains("耳机") {
            return .headphones
        }
        if minorType.contains("mouse") || lowerName.contains("mouse")
            || lowerName.contains("鼠标") {
            return .mouse
        }
        if minorType.contains("keyboard") || lowerName.contains("keyboard")
            || lowerName.contains("键盘") {
            return .keyboard
        }
        if minorType.contains("trackpad") || lowerName.contains("trackpad")
            || lowerName.contains("触控板") {
            return .trackpad
        }
        if minorType.contains("speaker") || lowerName.contains("speaker")
            || lowerName.contains("homepod")
            || lowerName.contains("音箱") {
            return .speaker
        }
        if minorType.contains("game") || minorType.contains("joystick")
            || minorType.contains("controller")
            || lowerName.contains("controller") {
            return .gameController
        }
        return .other
    }

    private nonisolated static func productID(
        from details: [String: Any]
    ) -> UInt16? {
        if let number = details["device_productID"] as? NSNumber {
            return UInt16(truncatingIfNeeded: number.uint32Value)
        }
        guard let rawValue = details["device_productID"] as? String else {
            return nil
        }
        return UInt16(
            rawValue.replacingOccurrences(
                of: "0x",
                with: "",
                options: .caseInsensitive
            ),
            radix: 16
        )
    }

    private nonisolated static func batteryPercent(
        _ rawValue: Any?
    ) -> Int? {
        guard let level = batteryPercentage(rawValue) else { return nil }
        return Int((level * 100).rounded())
    }

    private nonisolated static func batteryLevel(
        from details: [String: Any]
    ) -> Double? {
        let primaryKeys = [
            "device_batteryLevel",
            "device_batteryLevelLeft",
            "device_batteryLevelRight"
        ]
        let primaryLevels = primaryKeys.compactMap {
            batteryPercentage(details[$0])
        }
        if let level = primaryLevels.min() {
            return level
        }
        return batteryPercentage(details["device_batteryLevelCase"])
    }

    private nonisolated static func batteryPercentage(
        _ rawValue: Any?
    ) -> Double? {
        let value: Double?
        if let number = rawValue as? NSNumber {
            value = number.doubleValue
        } else if let string = rawValue as? String {
            value = Double(
                string.filter { $0.isNumber || $0 == "." }
            )
        } else {
            value = nil
        }
        guard let value else { return nil }
        return min(max(value / 100, 0), 1)
    }

    private nonisolated static func normalizedDeviceAddress(
        _ value: String
    ) -> String? {
        let address = value.hasSuffix(":output")
            ? String(value.dropLast(":output".count))
            : value
        let normalized = address
            .filter(\.isHexDigit)
            .uppercased()
        return normalized.isEmpty ? nil : normalized
    }

    private static var defaultOutputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func defaultOutputDevice() -> AudioOutputDevice? {
        var address = defaultOutputAddress
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        ) == noErr, deviceID != kAudioObjectUnknown else {
            return nil
        }

        let uid = stringProperty(
            deviceID: deviceID,
            selector: kAudioDevicePropertyDeviceUID
        )
        let name = stringProperty(
            deviceID: deviceID,
            selector: kAudioObjectPropertyName
        ) ?? "AirPods"
        let manufacturer = stringProperty(
            deviceID: deviceID,
            selector: kAudioObjectPropertyManufacturer
        )
        let transportType = uint32Property(
            deviceID: deviceID,
            selector: kAudioDevicePropertyTransportType
        )

        return AudioOutputDevice(
            id: deviceID,
            uid: uid,
            name: name,
            manufacturer: manufacturer,
            transportType: transportType
        )
    }

    private static func stringProperty(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr, let value else {
            return nil
        }
        return value.takeRetainedValue() as String
    }

    private static func uint32Property(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            &size,
            &value
        ) == noErr else {
            return nil
        }
        return value
    }
}

private struct AudioOutputDevice {
    let id: AudioDeviceID
    let uid: String?
    let name: String
    let manufacturer: String?
    let transportType: UInt32?

    var identifier: String {
        uid ?? String(id)
    }

    var isAirPods: Bool {
        name.localizedCaseInsensitiveContains("AirPods")
            || uid?.localizedCaseInsensitiveContains("AirPods") == true
            || (
                transportType == kAudioDeviceTransportTypeBluetooth
                    && manufacturer?.localizedCaseInsensitiveContains(
                        "Apple"
                    ) == true
            )
    }
}

private struct AirPodsConnectionInfo {
    let productID: UInt16?
    let batteryLevel: Double?

    init(
        productID: UInt16? = nil,
        batteryLevel: Double? = nil
    ) {
        self.productID = productID
        self.batteryLevel = batteryLevel
    }
}
