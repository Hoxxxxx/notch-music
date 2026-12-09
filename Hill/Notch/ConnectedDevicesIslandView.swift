import SwiftUI

struct ConnectedDevicesIslandView: View {
    let devices: [ConnectedDevice]
    let macBattery: BatteryReading?
    let isRefreshing: Bool
    let width: CGFloat
    let onRefresh: () -> Void

    var body: some View {
        Group {
            if devices.isEmpty && macBattery == nil {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: NotchLayout.deviceRowSpacing) {
                        if let macBattery {
                            MacBatteryRow(battery: macBattery)
                        }
                        ForEach(devices) { device in
                            ForEach(batteryRows(for: device)) { row in
                                ConnectedDeviceRow(row: row)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.top)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .task {
            onRefresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled else { return }
                onRefresh()
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "headphones")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white.opacity(0.18))

            Text(isRefreshing ? "正在读取设备…" : "暂无设备电量信息")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.42))

            if !isRefreshing {
                Text("连接蓝牙设备后在此查看电量")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.26))
            }
        }
        .frame(
            maxWidth: .infinity,
            minHeight: NotchLayout.deviceEmptyHeight,
            maxHeight: .infinity
        )
        .accessibilityElement(children: .combine)
    }

    private func batteryRows(
        for device: ConnectedDevice
    ) -> [DeviceBatteryRowModel] {
        guard device.showsEarBatteryParts else {
            return [
                DeviceBatteryRowModel(
                    id: device.id,
                    icon: device.iconName,
                    title: device.name,
                    level: device.overallBattery,
                    isCharging: false
                )
            ]
        }

        var rows: [DeviceBatteryRowModel] = []
        if let left = device.leftBattery {
            rows.append(
                DeviceBatteryRowModel(
                    id: device.id + "-left",
                    icon: device.leftEarIcon,
                    title: "\(device.name) · 左耳",
                    level: left,
                    isCharging: false
                )
            )
        }
        if let right = device.rightBattery {
            rows.append(
                DeviceBatteryRowModel(
                    id: device.id + "-right",
                    icon: device.rightEarIcon,
                    title: "\(device.name) · 右耳",
                    level: right,
                    isCharging: false
                )
            )
        }
        if let caseBattery = device.caseBattery {
            rows.append(
                DeviceBatteryRowModel(
                    id: device.id + "-case",
                    icon: device.chargingCaseIcon,
                    title: "\(device.name) · 充电盒",
                    level: caseBattery,
                    isCharging: false
                )
            )
        }
        if rows.isEmpty {
            rows.append(
                DeviceBatteryRowModel(
                    id: device.id,
                    icon: device.iconName,
                    title: device.name,
                    level: device.overallBattery,
                    isCharging: false
                )
            )
        }
        return rows
    }
}

private struct DeviceBatteryRowModel: Identifiable {
    let id: String
    let icon: String
    let title: String
    let level: Int?
    let isCharging: Bool
}

private struct ConnectedDeviceRow: View {
    let row: DeviceBatteryRowModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.icon)
                .font(.system(size: 18, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.white.opacity(0.9))
                .frame(width: 30, height: 30)

            Text(row.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            if let level = row.level {
                HStack(spacing: 6) {
                    DeviceBatteryRing(
                        level: level,
                        isCharging: row.isCharging
                    )

                    Text("\(level)%")
                        .font(
                            .system(
                                size: 12,
                                weight: .semibold,
                                design: .rounded
                            )
                        )
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.88))
                        .frame(
                            width: batteryPercentageWidth,
                            alignment: .trailing
                        )
                }
            } else {
                Text("--")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.4))
            }
        }
        .frame(height: NotchLayout.deviceRowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        if let level = row.level {
            return row.isCharging ? "充电中，\(level)%" : "\(level)%"
        }
        return "电量未知"
    }
}

private struct MacBatteryRow: View {
    let battery: BatteryReading

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 18, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.white.opacity(0.9))
                .frame(width: 30, height: 30)

            Text("这台 Mac")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.9))

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                DeviceBatteryRing(
                    level: battery.level,
                    isCharging: battery.isCharging
                )

                Text("\(battery.level)%")
                    .font(
                        .system(
                            size: 12,
                            weight: .semibold,
                            design: .rounded
                        )
                    )
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.88))
                    .frame(
                        width: batteryPercentageWidth,
                        alignment: .trailing
                    )
            }
        }
        .frame(height: NotchLayout.deviceRowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("这台 Mac")
        .accessibilityValue(
            battery.isCharging
                ? "充电中，\(battery.level)%"
                : "\(battery.level)%"
        )
    }
}

private struct DeviceBatteryRing: View {
    let level: Int
    let isCharging: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: 2)

            Circle()
                .trim(from: 0, to: CGFloat(level) / 100)
                .stroke(
                    batteryTint(level),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.22), value: level)

            if isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(batteryTint(level))
                    .shadow(color: .black.opacity(0.55), radius: 1)
                    .offset(x: -6.5, y: -6.5)
            }
        }
        .frame(width: 16, height: 16)
    }
}

private let batteryPercentageWidth: CGFloat = 38

private func batteryTint(_ level: Int) -> Color {
    if level <= 10 {
        return Color(red: 1.0, green: 0.36, blue: 0.36)
    }
    if level <= 20 {
        return Color(red: 1.0, green: 0.72, blue: 0.32)
    }
    return Color(red: 0.32, green: 0.95, blue: 0.6)
}
