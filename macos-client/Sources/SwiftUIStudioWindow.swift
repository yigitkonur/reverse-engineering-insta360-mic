import SwiftUI

struct MicProStudioRootView: View {
    @Bindable var store: MicProStore
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSubtitle(windowSubtitle)
        .frame(minWidth: 860, idealWidth: 1080, minHeight: 620, idealHeight: 700)
        .onChange(of: store.settingsOpenRequestToken) { _, _ in
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            openSettings()
        }
        .alert(
            store.pendingGuardedAction?.action.actionTitle ?? "Microphone Is in Use",
            isPresented: Binding(
                get: { store.pendingGuardedAction?.surface == .studio },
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
            Text("\(store.activeMicClientSummary) is currently capturing audio from Mic Pro.\n\n\(store.pendingGuardedAction?.action.warningDetail ?? "")")
        }
        .alert(
            isPresented: Binding(
                get: { store.studioAlertError != nil },
                set: { if !$0 { store.studioAlertError = nil } }
            ),
            error: store.studioAlertError
        ) { _ in
            Button("OK", role: .cancel) {
                store.studioAlertError = nil
            }
        } message: { err in
            Text(err.recoverySuggestion ?? "")
        }
        .toolbar {
            statusToolbarItem

            ToolbarItemGroup(placement: .primaryAction) {
                if store.lc3Active {
                    Button(role: .destructive) {
                        store.stopLC3Session()
                    } label: {
                        Label("Stop 48 kHz", systemImage: "stop.circle.fill")
                    }
                    .help("Stop active 48 kHz HD Audio session")
                }

                if store.selectedSection != .eink && store.selectedSection != .recordings {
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
    }

    @ToolbarContentBuilder
    private var statusToolbarItem: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .status) {
                toolbarStatusContent
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .status) {
                toolbarStatusContent
            }
        }
    }

    @ViewBuilder
    private var toolbarStatusContent: some View {
        if store.settingWriteInFlight || store.einkAutoSyncing {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(store.einkAutoSyncing ? "Syncing E-Ink…" : "Updating Mic Pro…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let text = store.toolbarStatusText {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .transition(.opacity)
        }
    }

    private var windowSubtitle: String {
        if !store.bluetoothConnected {
            if let usb = store.usbVolumeName { return "USB Drive · \(usb)" }
            return store.handoffSuppressed ? "Switched to Phone" : "Disconnected"
        }
        var parts: [String] = []
        if store.txCommon?.mute == true {
            parts.append("Muted")
        } else if store.internalRecording {
            parts.append("Recording on Device")
        } else if store.lc3Active {
            parts.append("48 kHz HD Live")
        } else {
            parts.append("Connected")
        }
        if let batt = store.batteryPercent {
            parts.append(store.powerConnected ? "Charging \(batt)%" : "\(batt)%")
        }
        return parts.joined(separator: " · ")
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

            HStack(spacing: 8) {
                Circle()
                    .fill(sidebarDotColor)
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
        .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 245)
    }

    private var sidebarDotColor: Color {
        if store.bluetoothConnected {
            if store.txCommon?.mute == true || store.internalRecording { return .red }
            if store.lc3Active { return .blue }
            if store.isMicActiveInOtherApp { return .orange }
            return .green
        }
        if store.usbVolumeName != nil { return .teal }
        return .secondary.opacity(0.4)
    }

    private var sidebarFooterSubtitle: String {
        if !store.bluetoothConnected {
            return store.usbVolumeName.map { "USB · \($0)" } ?? "Offline"
        }
        let battText = store.batteryPercent.map { "\($0)%" } ?? "Connected"
        if store.txCommon?.mute == true { return "\(battText) · Muted" }
        if store.internalRecording { return "\(battText) · Recording" }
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
            Image(systemName: "mic.badge.exclamationmark")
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
        case .battery where store.bluetoothConnected && store.batteryPercent != nil:
            if let batt = store.batteryPercent {
                Text("\(batt)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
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
        case .battery:
            SwiftUIBatteryView(store: store)
        }
    }
}
