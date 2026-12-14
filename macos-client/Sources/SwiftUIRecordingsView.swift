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

    var body: some View {
        VStack(spacing: 0) {
            controlsBar
            Divider()

            if filteredRecordings.isEmpty {
                emptyState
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

            Divider()
            transferFooter
        }
        .navigationTitle("Recordings")
        .onAppear {
            if store.usbVolumeName != nil && store.recordings.isEmpty && !store.recordingTransferActive {
                store.recordingTransport = "usb"
                store.refreshRecordings()
            }
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 12) {
            Picker("Source", selection: $store.recordingTransport) {
                Text("Auto").tag("auto")
                Text("Bluetooth (OGG)").tag("bluetooth")
                Text("USB (WAV/OGG)").tag("usb")
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 310)
            .disabled(store.recordingTransferActive)
            .onChange(of: store.recordingTransport) { _, _ in
                store.refreshRecordings()
            }

            TextField("Filter filenames…", text: $store.recordingSearch)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            Spacer()

            Button("USB Drive…") {
                store.chooseUSBDrivePanel()
            }
            .fixedSize()
            .disabled(store.recordingTransferActive)

            Button {
                store.refreshRecordings()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.recordingTransferActive || (!store.primaryControlAvailable && store.usbVolumeName == nil && store.recordingTransport != "usb"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "waveform.path.ecg.rectangle")
                .font(.system(size: 42))
                .foregroundStyle(.tertiary)
            Text(store.recordings.isEmpty ? "No Recordings Loaded Yet" : "No Matching Filenames")
                .font(.title3.weight(.semibold))
            Text(
                store.recordings.isEmpty
                    ? "Click Refresh to index Bluetooth OGG recordings over Port 10, or plug in the transmitter via USB-C for full 32-bit float WAV files."
                    : "Try clearing the search filter."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)

            if store.recordings.isEmpty {
                Button("Load Recordings") {
                    store.refreshRecordings()
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.recordingTransferActive || (!store.primaryControlAvailable && store.usbVolumeName == nil && store.recordingTransport != "usb"))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var transferFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.recordingsSummary)
                        .font(.caption.weight(.semibold))
                    Text(store.recordingsStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                if let autoDel = store.autoDeleteAfterTransfer {
                    Label(
                        autoDel ? "Auto-Delete ON" : "Read-Only · Auto-Delete OFF",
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

                Button("Export Selected") {
                    if let row = selectedRow {
                        store.downloadRecording(row)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedRow == nil || store.recordingTransferActive)
            }

            if store.recordingTransferActive || store.recordingTransferFraction > 0 {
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
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}
