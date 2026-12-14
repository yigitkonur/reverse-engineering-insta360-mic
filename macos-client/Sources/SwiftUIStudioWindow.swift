import SwiftUI

struct MicProStudioRootView: View {
    @Bindable var store: MicProStore

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                if let banner = store.statusBanner {
                    bannerBar(text: banner, isError: store.statusIsError)
                }
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 920, idealWidth: 1080, minHeight: 620, idealHeight: 720)
        .alert(
            store.pendingGuardedAction?.actionTitle ?? "Microphone In Use",
            isPresented: Binding(
                get: { store.pendingGuardedAction != nil },
                set: { if !$0 { store.cancelPendingGuardedAction() } }
            )
        ) {
            Button("Continue Anyway", role: .destructive) {
                store.confirmPendingGuardedAction()
            }
            Button("Cancel", role: .cancel) {
                store.cancelPendingGuardedAction()
            }
        } message: {
            Text("\(store.activeMicClientSummary) is currently capturing audio from Mic Pro.\n\n\(store.pendingGuardedAction?.warningDetail ?? "")")
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if store.lc3Active {
                    Button(role: .destructive) {
                        store.stopLC3Session()
                    } label: {
                        Label("Stop 48 kHz", systemImage: "stop.circle.fill")
                    }
                    .help("Stop active 48 kHz LC3 audio session")
                }

                Button {
                    store.refreshAllStatus()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh Bluetooth, battery, and device status")
                .disabled(store.busy)
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(StudioSection.allCases, selection: $store.selectedSection) { section in
                HStack {
                    Label(section.title, systemImage: section.systemImage)
                    Spacer()
                    sidebarBadge(for: section)
                }
                .tag(section)
            }
            .listStyle(.sidebar)

            Divider()

            // Compact footer showing live device & clean battery/mute status
            HStack(spacing: 8) {
                Circle()
                    .fill(
                        store.bluetoothConnected && store.txCommon?.mute == true
                            ? Color.red
                            : (store.isMicActiveInOtherApp
                                ? Color.orange
                                : (store.bluetoothConnected ? Color.green : (store.usbVolumeName != nil ? Color.teal : Color.secondary.opacity(0.4))))
                    )
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.bluetoothConnected ? "Mic Pro" : (store.usbVolumeName != nil ? "Mic Pro (USB)" : "Disconnected"))
                        .font(.caption.weight(.semibold))
                    Text(sidebarFooterSubtitle)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 250)
    }

    private var sidebarFooterSubtitle: String {
        if !store.bluetoothConnected {
            return store.usbVolumeName.map { "USB · \($0)" } ?? "Offline"
        }
        let battText = store.batteryPercent.map { "\($0)%" } ?? "Connected"
        if store.txCommon?.mute == true { return "\(battText) · Muted" }
        if store.lc3Active { return "\(battText) · HD Live" }
        if store.isMicActiveInOtherApp { return "\(battText) · Mic Active" }
        return "\(battText) · \(store.port10Authorized ? "Ready" : "Locked")"
    }

    @ViewBuilder
    private func sidebarBadge(for section: StudioSection) -> some View {
        switch section {
        case .audio48k where store.lc3Active:
            Text("LIVE")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(store.lc3Mode == .recording ? Color.red : Color.green, in: Capsule())
        case .audio48k where store.isMicActiveInOtherApp:
            Image(systemName: "exclamationmark.shield.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .settings where store.bluetoothConnected && !store.port10Authorized:
            Image(systemName: "lock.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .eink where store.einkAutoSyncing:
            ProgressView()
                .controlSize(.mini)
        case .recordings where !store.recordings.isEmpty:
            Text("\(store.recordings.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch store.selectedSection {
        case .overview:
            SwiftUIOverviewView(store: store)
        case .audio48k:
            SwiftUIAudio48kView(store: store)
        case .settings:
            SwiftUISettingsView(store: store)
        case .eink:
            SwiftUIEInkStudioView(store: store)
        case .recordings:
            SwiftUIRecordingsView(store: store)
        case .diagnostics:
            SwiftUIDiagnosticsView(store: store)
        }
    }

    private func bannerBar(text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? Color.red : Color.green)
            Text(text)
                .font(.caption.weight(.medium))
                .lineLimit(2)
            Spacer()
            Button {
                store.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .help("Dismiss notification")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background((isError ? Color.red : Color.green).opacity(0.11))
    }
}
