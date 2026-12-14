import AppKit
import SwiftUI

struct SwiftUIDiagnosticsView: View {
    @Bindable var store: MicProStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 16) {
                    powerInsightsCard
                    appPreferencesCard
                }

                advancedToolsCard

                if store.codexEnabled {
                    codexCard
                }

                liveLogCard
            }
            .padding(22)
        }
        .navigationTitle("Power & Logs")
        .onAppear {
            store.refreshLogTail()
        }
    }

    private var powerInsightsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Battery & Drain Insights", systemImage: "bolt.batteryblock.fill")
                    .font(.headline)
                Spacer()
                Button("Refresh") {
                    store.refreshAllStatus()
                }
                .controlSize(.small)
            }

            Text(store.powerInsightsText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)
                .textSelection(.enabled)

            if !store.powerAdviceText.isEmpty {
                Divider()
                Text(store.powerAdviceText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Open Data Folder") {
                    store.openDataFolder()
                }
                .controlSize(.small)

                Button("Open Logs Folder") {
                    store.openLogsFolder()
                }
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var appPreferencesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("App & Hardware Configuration", systemImage: "gearshape.2.fill")
                .font(.headline)

            LabeledContent("Paired Serial Suffix") {
                Text(store.serialSuffix)
                    .font(.caption.monospaced())
            }
            LabeledContent("Firmware Version (0x1001)") {
                Text(store.firmwareVersion ?? "Read on Port 10 sync")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Bluetooth MAC") {
                Text(store.deviceAddress)
                    .font(.caption.monospaced())
            }
            LabeledContent("liblc3 Codec") {
                Text(store.liblc3Path ?? "Not installed (brew install liblc3)")
                    .font(.caption.monospaced())
                    .foregroundStyle(store.liblc3Available ? Color.secondary : Color.orange)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let raw13 = store.sppTelemetryByte13 {
                LabeledContent("SPP 0xF3[0x13] Raw Byte") {
                    Text("\(raw13) (0x\(String(format: "%02X", raw13)))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            LabeledContent("App Version") {
                Text("\(AppVersion.version) (\(AppVersion.revision))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            Divider()

            Picker("Global Studio Shortcut", selection: Binding(
                get: { store.panelShortcutSelection },
                set: { store.selectShortcut($0) }
            )) {
                ForEach(Array(PanelShortcut.labels.enumerated()), id: \.offset) { idx, label in
                    Text(label).tag(idx)
                }
            }

            if let err = store.panelShortcutError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Toggle("Show Edge Dock", isOn: Binding(
                get: { store.edgeDockEnabled },
                set: { store.setEdgeDock(enabled: $0) }
            ))
            Toggle("Compact Edge Dock", isOn: Binding(
                get: { store.edgeDockCompact },
                set: { store.setEdgeDock(compact: $0) }
            ))
            .disabled(!store.edgeDockEnabled)
            Toggle("Keep Edge Dock Always Expanded", isOn: Binding(
                get: { store.edgeDockAlways },
                set: { store.setEdgeDock(always: $0) }
            ))
            .disabled(!store.edgeDockEnabled)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var advancedToolsCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Label("Bluetooth & Protocol Diagnostics", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.headline)
                Text("Run read-only 60s BLE broadcast observation or inspect raw Bluetooth state without mutating settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                store.toggleDiscoveryObservation()
            } label: {
                Label(store.discoveryScanActive ? "Stop BLE Scan" : "Observe BLE (60s)", systemImage: store.discoveryScanActive ? "stop.circle" : "wave.3.right")
            }
            .disabled(store.busy && !store.discoveryScanActive)

            Button("Bluetooth Window…") {
                store.probe?.showDiagnostic()
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var codexCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Codex Quota", systemImage: "gauge.with.dots.needle.67percent")
                    .font(.headline)
                Spacer()
                Button("Refresh Quota") {
                    store.probe?.codexQuota.refresh(force: true)
                }
                .controlSize(.small)
            }
            Text(store.codexDetail.isEmpty ? store.codexSummary : store.codexDetail)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var liveLogCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Live Diagnostic Log (probe.log)", systemImage: "terminal.fill")
                    .font(.headline)
                Spacer()
                Button("Copy Log") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.recentLogLines, forType: .string)
                    store.setBanner("Copied recent diagnostic log to clipboard.", isError: false)
                }
                .controlSize(.small)

                Button("Reload") {
                    store.refreshLogTail()
                }
                .controlSize(.small)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(store.recentLogLines.isEmpty ? "No log output yet." : store.recentLogLines)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(10)
                        Color.clear
                            .frame(height: 1)
                            .id("log-bottom")
                    }
                }
                .onChange(of: store.recentLogLines) { _, _ in
                    proxy.scrollTo("log-bottom", anchor: .bottom)
                }
                .onAppear {
                    proxy.scrollTo("log-bottom", anchor: .bottom)
                }
            }
            .frame(height: 240)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
