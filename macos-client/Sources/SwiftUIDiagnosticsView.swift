import AppKit
import SwiftUI

struct SwiftUIDiagnosticsView: View {
    @Bindable var store: MicProStore
    @State private var showDeveloperDiagnostics = false

    var body: some View {
        Form {
            Section("Battery & Usage Summary") {
                Text(store.powerInsightsText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)

                HStack(spacing: 10) {
                    Button("Refresh Battery") {
                        store.refreshAllStatus()
                    }
                    .controlSize(.small)

                    Button("Open Data Folder") {
                        store.openDataFolder()
                    }
                    .controlSize(.small)
                }
            }

            Section("App Preferences") {
                Picker("Open Studio Shortcut", selection: Binding(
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

                Toggle("Show Screen-Edge Quick Dock", isOn: Binding(
                    get: { store.edgeDockEnabled },
                    set: { store.setEdgeDock(enabled: $0) }
                ))
                Toggle("Compact Edge Dock", isOn: Binding(
                    get: { store.edgeDockCompact },
                    set: { store.setEdgeDock(compact: $0) }
                ))
                .disabled(!store.edgeDockEnabled)
                Toggle("Keep Edge Dock Expanded", isOn: Binding(
                    get: { store.edgeDockAlways },
                    set: { store.setEdgeDock(always: $0) }
                ))
                .disabled(!store.edgeDockEnabled)
            }

            Section("Device Info") {
                LabeledContent("Serial") {
                    Text(store.serialSuffix)
                        .font(.caption.monospaced())
                }
                LabeledContent("Firmware") {
                    Text(store.firmwareVersion ?? "—")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("App Version") {
                    Text("\(AppVersion.version) (\(AppVersion.revision))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            if store.codexEnabled {
                Section("Quota") {
                    HStack {
                        Text(store.codexDetail.isEmpty ? store.codexSummary : store.codexDetail)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                        Spacer()
                        Button("Refresh") {
                            store.probe?.codexQuota.refresh(force: true)
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section {
                DisclosureGroup("Developer Diagnostics & Logs", isExpanded: $showDeveloperDiagnostics) {
                    VStack(alignment: .leading, spacing: 12) {
                        LabeledContent("Bluetooth Address") {
                            Text(store.deviceAddress)
                                .font(.caption.monospaced())
                        }
                        LabeledContent("48 kHz Codec Library") {
                            Text(store.liblc3Path ?? "Not found (brew install liblc3)")
                                .font(.caption.monospaced())
                                .foregroundStyle(store.liblc3Available ? Color.secondary : Color.orange)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        HStack(spacing: 10) {
                            Button {
                                store.toggleDiscoveryObservation()
                            } label: {
                                Label(store.discoveryScanActive ? "Stop BLE Scan" : "Observe BLE (60s)", systemImage: store.discoveryScanActive ? "stop.circle" : "wave.3.right")
                            }
                            .controlSize(.small)
                            .disabled(store.busy && !store.discoveryScanActive)

                            Button("Legacy Diagnostics…") {
                                store.probe?.showDiagnostic()
                            }
                            .controlSize(.small)

                            Button("Open Logs Folder") {
                                store.openLogsFolder()
                            }
                            .controlSize(.small)

                            Spacer()

                            Button("Copy Log") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(store.recentLogLines, forType: .string)
                                store.setBanner("Copied diagnostic log to clipboard.", isError: false)
                            }
                            .controlSize(.small)

                            Button("Reload") {
                                store.refreshLogTail()
                            }
                            .controlSize(.small)
                        }

                        ScrollView {
                            Text(store.recentLogLines.isEmpty ? "No log output yet." : store.recentLogLines)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(10)
                        }
                        .frame(height: 200)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(.top, 8)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Battery & Advanced")
        .onAppear {
            store.refreshLogTail()
        }
    }
}
