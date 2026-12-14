import AppKit
import SwiftUI

@main
struct MicProApp: App {
    @NSApplicationDelegateAdaptor(Probe.self) private var probe

    var body: some Scene {
        // Declared BEFORE Settings to avoid the macOS 15.5–26 Tahoe accessory openSettings() ordering issue.
        Window("Mic Pro Studio", id: "studio") {
            MicProStudioRootView(store: probe.studioStore)
                .onAppear {
                    probe.studioWindowDidAppear()
                }
                .onDisappear {
                    probe.studioWindowDidDisappear()
                }
        }
        .defaultSize(width: 1080, height: 700)
        .defaultLaunchBehavior(.suppressed)
        .commands {
            SidebarCommands()
            InspectorCommands()
            MicProCommands(store: probe.studioStore)
        }

        Settings {
            MicProAppSettingsView(store: probe.studioStore)
                .onAppear {
                    probe.settingsWindowDidAppear()
                }
                .onDisappear {
                    probe.settingsWindowDidDisappear()
                }
        }

        MenuBarExtra {
            MicProMenuBarView(store: probe.studioStore)
                .onAppear {
                    probe.menuBarExtraVisible = true
                    probe.refreshPowerStatus()
                    probe.studioStore.syncFromProbe()
                }
                .onDisappear {
                    probe.menuBarExtraVisible = false
                }
        } label: {
            MicProMenuBarLabel(store: probe.studioStore)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Always-mounted Menu Bar label — displays clean macOS SF Symbol + optional battery %
/// and acts as the reliable Scene-environment bridge for global hotkeys and CLI window triggers.
struct MicProMenuBarLabel: View {
    @Bindable var store: MicProStore
    @AppStorage("showMenuBarBattery") private var showMenuBarBattery = true
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private var iconName: String {
        if store.usbVolumeName != nil { return "externaldrive.fill" }
        guard store.bluetoothConnected else { return "mic" }
        if store.txCommon?.mute == true { return "mic.slash.fill" }
        if store.internalRecording { return "record.circle.fill" }
        if store.lc3Active { return "waveform" }
        return "mic.fill"
    }

    private var labelText: String? {
        if store.usbVolumeName != nil { return "USB" }
        guard showMenuBarBattery, store.bluetoothConnected, let batt = store.batteryPercent else { return nil }
        return store.powerConnected ? "⚡\(batt)%" : "\(batt)%"
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
            if let text = labelText {
                Text(text)
                    .monospacedDigit()
            }
        }
        .accessibilityLabel(accessibilitySummary)
        .onChange(of: store.studioOpenRequestToken) { _, _ in
            presentStudioWindow()
        }
        .onChange(of: store.settingsOpenRequestToken) { _, _ in
            presentSettingsWindow()
        }
    }

    private var accessibilitySummary: String {
        if store.usbVolumeName != nil { return "Mic Pro, USB Drive Connected" }
        guard store.bluetoothConnected else { return "Mic Pro, Disconnected" }
        var parts = ["Mic Pro"]
        if store.txCommon?.mute == true { parts.append("Muted") }
        if store.internalRecording { parts.append("Recording") }
        if let batt = store.batteryPercent { parts.append("\(batt) percent battery") }
        return parts.joined(separator: ", ")
    }

    private func presentStudioWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        openWindow(id: "studio")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            NSApp.activate()
            if let win = NSApp.windows.first(where: { $0.title == "Mic Pro Studio" || $0.identifier?.rawValue.contains("studio") == true }) {
                win.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func presentSettingsWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        openSettings()
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            NSApp.activate()
        }
    }
}

/// Native macOS Main Menu Bar Commands (`Microphone` menu + keyboard shortcuts).
struct MicProCommands: Commands {
    @Bindable var store: MicProStore

    var body: some Commands {
        CommandMenu("Microphone") {
            Button(store.txCommon?.mute == true ? "Unmute Microphone" : "Mute Microphone") {
                guard let muted = store.txCommon?.mute else { return }
                store.setTXSetting(group: .txCommon, field: "mute", value: muted ? "off" : "on")
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(!store.bluetoothConnected || !store.port10Authorized || store.txCommon == nil || store.lc3Active)

            Button(store.internalRecording ? "Stop On-Device Recording" : "Start On-Device Recording") {
                guard let rec = store.txCommon?.recording else { return }
                store.setTXSetting(group: .txCommon, field: "recording", value: rec ? "off" : "on")
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!store.bluetoothConnected || !store.port10Authorized || store.txCommon == nil || store.lc3Active)

            Divider()

            Button(store.lc3Active ? "Stop HD Live Monitor" : "Start HD Live Monitor") {
                if store.lc3Active {
                    store.stopLC3Session()
                } else {
                    store.startLC3Monitor(from: .studio)
                }
            }
            .disabled(!store.bluetoothConnected || !store.liblc3Available || !store.sppPort12Available)

            Divider()

            Button("Locate Mic (Flash Status Lights)") {
                store.triggerBlink()
            }
            .disabled(!store.bluetoothConnected || store.busy || !store.primaryControlAvailable)

            Button("Refresh Status") {
                store.refreshAllStatus()
            }
            .keyboardShortcut("r", modifiers: [.command])
        }
    }
}
