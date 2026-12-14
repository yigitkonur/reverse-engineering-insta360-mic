import Charts
import SwiftUI

private struct BatteryHourBucket: Identifiable {
    let hour: Date
    let level: Int
    let charging: Bool
    var id: Date { hour }
}

struct SwiftUIBatteryView: View {
    @Bindable var store: MicProStore
    @Environment(\.openSettings) private var openSettings

    private var hourlyBuckets: [BatteryHourBucket] {
        let cal = Calendar.current
        let now = Date()
        let cutoff = now.addingTimeInterval(-24 * 3600)
        var grouped: [Date: [PowerObservation]] = [:]

        for obs in store.batteryHistory where obs.at >= cutoff {
            guard let level = obs.battery, (1...100).contains(level) else { continue }
            let comps = cal.dateComponents([.year, .month, .day, .hour], from: obs.at)
            guard let hourDate = cal.date(from: comps) else { continue }
            grouped[hourDate, default: []].append(obs)
        }

        // Include live reading in the current hour bucket so chart reflects live status right away
        if store.bluetoothConnected, let live = store.batteryPercent, (1...100).contains(live) {
            let comps = cal.dateComponents([.year, .month, .day, .hour], from: now)
            if let currentHour = cal.date(from: comps), grouped[currentHour] == nil {
                grouped[currentHour] = [
                    PowerObservation(
                        at: now,
                        battery: live,
                        batteryReadAt: now,
                        cached: store.batteryIsCached,
                        connected: true,
                        capturing: store.isMicActiveInOtherApp,
                        clients: store.activeMicClients,
                        recording: store.internalRecording,
                        recordingReadAt: now,
                        charging: store.powerConnected
                    )
                ]
            }
        }

        return grouped.keys.sorted().compactMap { hour in
            guard let items = grouped[hour], !items.isEmpty else { return nil }
            let levels = items.compactMap(\.battery)
            guard !levels.isEmpty else { return nil }
            let avg = Int(round(Double(levels.reduce(0, +)) / Double(levels.count)))
            let wasCharging = items.contains { $0.charging == true }
            return BatteryHourBucket(hour: hour, level: avg, charging: wasCharging)
        }
    }

    private var measuredDrainSummary: String? {
        let segments = PowerInsights.segments(store.batteryHistory)
        guard let best = segments.filter({ $0.rate != nil }).max(by: { $0.duration < $1.duration }),
              let rate = best.rate else { return nil }
        let estHours = store.batteryPercent.map { Double($0) / max(0.5, rate) }
        if let hrs = estHours, hrs.isFinite, hrs > 0.2, hrs < 48 {
            return String(format: "Avg %.1f%%/hr during %@ (~%.1f hrs remaining)", rate, best.mode.lowercased(), hrs)
        }
        return String(format: "Avg %.1f%%/hr during %@", rate, best.mode.lowercased())
    }

    var body: some View {
        Form {
            Section("Battery Level") {
                if let batt = store.batteryPercent, store.bluetoothConnected {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            HStack(spacing: 6) {
                                Image(systemName: batterySymbol(level: batt, charging: store.powerConnected))
                                    .font(.title2)
                                    .foregroundStyle(batteryTint(level: batt, charging: store.powerConnected))
                                Text("\(batt)%")
                                    .font(.title2.weight(.semibold).monospacedDigit())
                            }
                            Spacer()
                            Text(store.powerConnected ? "Charging" : (store.batteryIsPort10Live ? "Live Reading" : "Recent Reading"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(store.powerConnected ? .green : .secondary)
                        }

                        Gauge(value: Double(batt), in: 0...100) {
                            EmptyView()
                        }
                        .gaugeStyle(.linearCapacity)
                        .tint(batteryTint(level: batt, charging: store.powerConnected))
                        .accessibilityLabel("Mic Pro battery level")
                        .accessibilityValue("\(batt) percent\(store.powerConnected ? ", charging" : "")")

                        if let drain = measuredDrainSummary {
                            Text(drain)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                } else if store.usbVolumeName != nil {
                    HStack(spacing: 12) {
                        Image(systemName: "bolt.batteryblock.fill")
                            .font(.title2)
                            .foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connected via USB-C")
                                .font(.subheadline.weight(.semibold))
                            Text("Mic Pro charges over USB-C while storage is mounted. Unplug USB-C to read live Bluetooth battery telemetry.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "battery.0percent")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Microphone Disconnected")
                                .font(.subheadline.weight(.semibold))
                            if let last = store.batteryPercent {
                                Text("Last known battery level: \(last)%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Connect your Mic Pro over Bluetooth to view live battery status.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Last 24 Hours") {
                if hourlyBuckets.count >= 2 {
                    Chart(hourlyBuckets) { bucket in
                        if bucket.charging {
                            RectangleMark(
                                xStart: .value("Hour", bucket.hour),
                                xEnd: .value("Hour End", bucket.hour.addingTimeInterval(3600)),
                                yStart: .value("Min", 0),
                                yEnd: .value("Max", 100)
                            )
                            .foregroundStyle(Color.green.opacity(0.10))
                        }

                        BarMark(
                            x: .value("Time", bucket.hour, unit: .hour),
                            y: .value("Battery", bucket.level)
                        )
                        .foregroundStyle(batteryTint(level: bucket.level, charging: bucket.charging))
                        .cornerRadius(3)
                    }
                    .chartYScale(domain: 0...100)
                    .chartYAxis {
                        AxisMarks(values: [0, 50, 100]) { value in
                            AxisGridLine()
                            AxisValueLabel {
                                if let intVal = value.as(Int.self) {
                                    Text("\(intVal)%")
                                        .font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .hour, count: 4)) { value in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.hour())
                        }
                    }
                    .frame(height: 154)
                    .padding(.vertical, 6)
                    .accessibilityLabel("Battery level over the last 24 hours, \(hourlyBuckets.count) hourly data points")
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Collecting Battery History")
                                .font(.subheadline.weight(.medium))
                            Text("Hourly battery usage appears here automatically as you use Mic Pro with your Mac.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 10)
                }
            }

            Section("Device") {
                LabeledContent("Serial") {
                    Text(store.serialSuffix.isEmpty ? "Not configured" : store.serialSuffix)
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Firmware") {
                    Text(store.firmwareVersion ?? "—")
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("App Version") {
                    Text("\(AppVersion.version) (\(AppVersion.revision))")
                        .font(.body.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                HStack {
                    Text("Configure Launch at Login, keyboard shortcuts, AI Worker endpoint, and developer logs in App Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("App Settings…") {
                        NSApp.setActivationPolicy(.regular)
                        NSApp.activate()
                        openSettings()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Battery")
    }

    private func batterySymbol(level: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case 88...100: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 15..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private func batteryTint(level: Int, charging: Bool) -> Color {
        if charging { return .green }
        if level <= 15 { return .red }
        if level <= 25 { return .orange }
        return .green
    }
}
