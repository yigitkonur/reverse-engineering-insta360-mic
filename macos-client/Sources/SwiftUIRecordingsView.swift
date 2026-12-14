import AppKit
import SwiftUI

struct SwiftUIRecordingsView: View {
    @Bindable var store: MicProStore
    @State private var selectedID: RecordingRow.ID?
    @State private var sortOrder: [KeyPathComparator<RecordingRow>] = [
        KeyPathComparator(\.name, order: .reverse)
    ]

    private var filteredRecordings: [RecordingRow] {
        let q = store.recordingSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty
            ? store.recordings
            : store.recordings.filter { $0.name.lowercased().contains(q) || $0.format.lowercased().contains(q) }
        return base.sorted(using: sortOrder)
    }

    private var selectedRow: RecordingRow? {
        guard let selectedID else { return nil }
        return filteredRecordings.first(where: { $0.id == selectedID })
    }

    private var showingUSBUnavailableState: Bool {
        store.recordingTransport == "usb" && !store.isUSBAvailable
    }

    var body: some View {
        VStack(spacing: 0) {
            if showingUSBUnavailableState {
                ContentUnavailableView {
                    Label("Mic Pro USB Not Connected", systemImage: "cable.connector.horizontal")
                } description: {
                    Text("Connect your Mic Pro via USB-C to browse and copy full 32-bit float WAV recordings. Mounted drives appear automatically.")
                } actions: {
                    Button("Choose Folder…") {
                        store.chooseUSBDrivePanel()
                    }
                    if store.bluetoothConnected {
                        Button("Switch to Bluetooth") {
                            store.recordingTransport = "bluetooth"
                            store.refreshRecordings()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if filteredRecordings.isEmpty {
                if !store.recordingSearch.isEmpty {
                    ContentUnavailableView.search(text: store.recordingSearch)
                } else {
                    ContentUnavailableView {
                        Label("No Recordings Loaded", systemImage: "waveform.path.ecg.rectangle")
                    } description: {
                        Text(
                            store.bluetoothConnected
                                ? "Click Refresh to index Bluetooth OGG recordings from your Mic Pro, or plug in via USB-C for 32-bit float WAV files."
                                : "Connect your Mic Pro over Bluetooth or plug it in via USB-C to browse on-device recordings."
                        )
                    } actions: {
                        if store.primaryControlAvailable || store.isUSBAvailable {
                            Button("Load Recordings") {
                                store.refreshRecordings()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.recordingTransferActive)
                        }
                    }
                }
            } else {
                Table(of: RecordingRow.self, selection: $selectedID, sortOrder: $sortOrder) {
                    TableColumn("File Name", value: \.name) { row in
                        Label(row.name, systemImage: row.format == "WAV" ? "waveform" : "doc.text")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .width(min: 220, ideal: 320)

                    TableColumn("Format", value: \.format) { row in
                        Text(row.format)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (row.format == "WAV" ? Color.blue : Color.teal).opacity(0.14),
                                in: Capsule()
                            )
                    }
                    .width(min: 66, ideal: 76, max: 90)

                    TableColumn("Duration", value: \.durationSeconds) { row in
                        Text(row.durationText)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 72, ideal: 86, max: 110)

                    TableColumn("Size", value: \.sizeBytes) { row in
                        Text(row.sizeText)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 86, ideal: 110, max: 140)

                    TableColumn("Source", value: \.transport) { row in
                        Text(row.sourceLabel)
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 76, ideal: 90, max: 110)
                } rows: {
                    ForEach(filteredRecordings) { row in
                        TableRow(row)
                            .contextMenu {
                                Button("Export to Mac…") {
                                    store.downloadRecording(row)
                                }
                                .disabled(store.recordingTransferActive)
                            }
                    }
                }
            }

            if store.recordingTransferActive || !store.recordings.isEmpty || store.lastExportedRecordingPath != nil {
                Divider()
                transferFooter
            }
        }
        .navigationTitle("Recordings")
        .searchable(text: $store.recordingSearch, placement: .toolbar, prompt: "Search recordings")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Source", selection: $store.recordingTransport) {
                    Text("Auto").tag("auto")
                    Text("Bluetooth").tag("bluetooth")
                    Text(store.isUSBAvailable ? "USB" : "USB (Unplugged)").tag("usb")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 260)
                .disabled(store.recordingTransferActive)
                .onChange(of: store.recordingTransport) { _, _ in
                    store.refreshRecordings()
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.chooseUSBDrivePanel()
                } label: {
                    Label("Choose USB Folder", systemImage: "folder.badge.plus")
                }
                .help("Select a mounted Mic Pro USB folder")
                .disabled(store.recordingTransferActive)

                Button {
                    store.refreshRecordings()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh recording list")
                .disabled(store.recordingTransferActive || showingUSBUnavailableState || (!store.primaryControlAvailable && !store.isUSBAvailable))

                Button {
                    if let row = selectedRow {
                        store.downloadRecording(row)
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .help("Export selected recording to Mac (original stays on Mic Pro)")
                .disabled(selectedRow == nil || store.recordingTransferActive)
            }
        }
        .onAppear {
            if store.isUSBAvailable && store.recordings.isEmpty && !store.recordingTransferActive {
                store.recordingTransport = "usb"
                store.refreshRecordings()
            }
        }
    }

    private var transferFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.recordingsSummary)
                        .font(.caption.weight(.semibold))
                    if !store.recordingsStatus.isEmpty {
                        Text(store.recordingsStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let autoDel = store.autoDeleteAfterTransfer {
                    Label(
                        autoDel ? "Auto-Delete ON" : "Originals Preserved",
                        systemImage: autoDel ? "exclamationmark.triangle" : "lock.shield.fill"
                    )
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(autoDel ? .orange : .green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((autoDel ? Color.orange : Color.green).opacity(0.12), in: Capsule())
                }

                if let exported = store.lastExportedRecordingPath {
                    Button("Show Last Export") {
                        store.revealInFinder(URL(fileURLWithPath: exported))
                    }
                    .controlSize(.small)
                }

                if store.recordingTransferActive && store.recordingTransferCanCancel {
                    Button("Cancel") {
                        store.cancelRecordingTransfer()
                    }
                    .controlSize(.small)
                }
            }

            if store.recordingTransferActive {
                ProgressView(value: store.recordingTransferFraction)
                    .progressViewStyle(.linear)
                if !store.recordingTransferMetrics.isEmpty {
                    Text(store.recordingTransferMetrics)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
