import SwiftUI
import ASBMUtilCore

private extension MdmEnrolledDevice {
    var sortName: String { deviceName ?? "" }
    var sortSerial: String { serialNumber ?? "" }
    var sortFamily: String { productFamily ?? "" }
    var sortUser: String { enrolledUserId ?? "" }
}

struct EnrolledDevicesView: View {
    /// Opens the Devices view filtered to this serial number.
    let showInDevices: (String) -> Void

    @Environment(AppViewModel.self) private var appViewModel
    @State private var devices: [MdmEnrolledDevice] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var hasLoaded = false
    @State private var checkedTenant = false
    @State private var searchText = ""
    @State private var selection: Set<String> = []
    @State private var showingInspector = false
    @State private var sortOrder = [KeyPathComparator(\MdmEnrolledDevice.sortName)]
    @State private var details: [String: MdmEnrolledDeviceDetail] = [:]
    @State private var detailError: String?
    /// Bumped to rebuild the Table rather than let it diff a large change in rows (#46).
    @State private var tableGeneration = 0
    @State private var lastRowCount = 0
    @SceneStorage("enrolledDevices.columns") private var columnCustomization = TableColumnCustomization<MdmEnrolledDevice>()

    private static let rebuildThreshold = 200

    private var displayed: [MdmEnrolledDevice] {
        let rows = searchText.isEmpty ? devices : devices.filter { d in
            [d.deviceName, d.serialNumber, d.productFamily, d.enrolledUserId, d.id]
                .contains { ($0 ?? "").localizedCaseInsensitiveContains(searchText) }
        }
        return rows.sorted(using: sortOrder)
    }

    private var selectedDevices: [MdmEnrolledDevice] {
        devices.filter { selection.contains($0.id) }
    }

    var body: some View {
        content
            .navigationTitle("Enrolled Devices")
            .navigationSubtitle(subtitle)
            .searchable(text: $searchText, prompt: "Filter devices")
            .toolbar { toolbar }
            .inspector(isPresented: $showingInspector) {
                inspector.inspectorColumnWidth(min: 320, ideal: 400, max: 560)
            }
            .onChange(of: selection) { _, new in
                if new.count == 1 {
                    showingInspector = true
                    if let id = new.first { loadDetail(id) }
                }
            }
            .onChange(of: displayed.count) { _, new in
                if abs(new - lastRowCount) > Self.rebuildThreshold { tableGeneration &+= 1 }
                lastRowCount = new
            }
            .onChange(of: appViewModel.activeProfile) { _, _ in
                devices = []; details = [:]; selection = []
                hasLoaded = false; checkedTenant = false; errorMessage = nil
            }
            .task(id: appViewModel.activeProfile) { await firstLoad() }
    }

    private var subtitle: String {
        guard hasLoaded else { return "" }
        let shown = displayed.count, total = devices.count
        return shown == total ? "\(total) devices" : "\(shown) of \(total) devices"
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if checkedTenant && !appViewModel.isBusinessTenant && appViewModel.apiClient != nil {
            ContentUnavailableView {
                Label("Apple Business Only", systemImage: "building.2")
            } description: {
                Text("Apple’s device management service is part of the Apple Business API. The profile “\(appViewModel.activeProfile)” is an Apple School Manager credential, which doesn’t offer it.")
            }
        } else if let errorMessage, devices.isEmpty {
            ContentUnavailableView {
                Label("Couldn’t Load Enrolled Devices", systemImage: "exclamationmark.triangle")
            } description: { Text(errorMessage) } actions: {
                Button("Try Again", action: reload)
            }
        } else if isLoading && devices.isEmpty {
            ProgressView("Loading enrolled devices…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if hasLoaded && devices.isEmpty {
            ContentUnavailableView("No Enrolled Devices", systemImage: NavigationSection.enrolledDevices.icon,
                                   description: Text("No devices are enrolled in Apple’s device management service."))
        } else {
            table
        }
    }

    private var table: some View {
        Table(displayed, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
            TableColumn("Name", value: \.sortName) { (d: MdmEnrolledDevice) in
                Text(d.deviceName ?? "")
            }
            .width(min: 120, ideal: 200)
            .customizationID("name")

            TableColumn("Serial Number", value: \.sortSerial) { (d: MdmEnrolledDevice) in
                Text(d.serialNumber ?? "").fontDesign(.monospaced)
            }
            .width(min: 110, ideal: 140)
            .customizationID("serial")

            TableColumn("Product Family", value: \.sortFamily) { (d: MdmEnrolledDevice) in
                Text(d.productFamily ?? "")
            }
            .width(min: 80, ideal: 110)
            .customizationID("family")

            TableColumn("Enrolled User", value: \.sortUser) { (d: MdmEnrolledDevice) in
                Text(d.enrolledUserId ?? "").foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 200)
            .customizationID("user")

            TableColumn("ID", value: \.id) { (d: MdmEnrolledDevice) in
                Text(d.id).fontDesign(.monospaced).foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 220)
            .customizationID("id")
            .defaultVisibility(.hidden)
        }
        .id(tableGeneration)
        .contextMenu(forSelectionType: String.self) { ids in
            contextMenu(for: devices.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            if ids.count == 1 { selection = ids; showingInspector = true }
        }
        .onCopyCommand {
            selectedDevices.isEmpty ? [] : [NSItemProvider(object: Self.tsv(selectedDevices) as NSString)]
        }
    }

    @ViewBuilder
    private func contextMenu(for rows: [MdmEnrolledDevice]) -> some View {
        if !rows.isEmpty {
            Button("Copy") { copyString(Self.tsv(rows)) }
            Button("Copy as JSON") { copyString(Self.json(rows)) }
        }
        if rows.count == 1, let d = rows.first {
            Divider()
            if let serial = d.serialNumber {
                Button("Copy Serial Number") { copyString(serial) }
            }
            Button("Copy ID") { copyString(d.id) }
            if let serial = d.serialNumber,
               appViewModel.devices.contains(where: { $0.serialNumber == serial }) {
                Divider()
                Button("Show in Devices") { showInDevices(serial) }
            }
        }
    }

    // MARK: - Inspector

    @ViewBuilder
    private var inspector: some View {
        if selection.count == 1, let d = selectedDevices.first {
            EnrolledDeviceDetailView(device: d, detail: details[d.id], error: detailError) {
                details[d.id] = nil
                loadDetail(d.id)
            }
        } else {
            ContentUnavailableView(selection.isEmpty ? "No Selection" : "\(selection.count) Devices Selected",
                                   systemImage: "sidebar.right")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button(action: reload) {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .help("Reload enrolled devices (⌘R)")
            .disabled(isLoading)

            Button { showingInspector.toggle() } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help("Show or hide the device inspector (⌥⌘I)")
        }
    }

    // MARK: - Loading

    private func firstLoad() async {
        do {
            _ = try await appViewModel.ensureConnected()
        } catch {
            checkedTenant = false
            return
        }
        checkedTenant = true
        if appViewModel.isBusinessTenant, !hasLoaded { reload() }
    }

    private func reload() {
        Task {
            do {
                let client = try await appViewModel.ensureConnected()
                guard appViewModel.isBusinessTenant else { checkedTenant = true; return }
                isLoading = true
                errorMessage = nil
                devices = try await client.listMdmEnrolledDevices(perPage: 1000)
                details = [:]
                selection.formIntersection(devices.map(\.id))
                hasLoaded = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func loadDetail(_ id: String) {
        guard details[id] == nil else { return }
        detailError = nil
        Task {
            do {
                let client = try await appViewModel.ensureConnected()
                details[id] = try await client.getMdmEnrolledDeviceDetails(id: id)
            } catch {
                if selection == [id] { detailError = error.localizedDescription }
            }
        }
    }

    // MARK: - Pasteboard

    private func copyString(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    static func tsv(_ rows: [MdmEnrolledDevice]) -> String {
        rows.map { d in
            [d.deviceName ?? "", d.serialNumber ?? "", d.productFamily ?? "", d.enrolledUserId ?? "", d.id]
                .joined(separator: "\t")
        }.joined(separator: "\n")
    }

    static func json(_ rows: [MdmEnrolledDevice]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(rows) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Detail

struct EnrolledDeviceDetailView: View {
    let device: MdmEnrolledDevice
    let detail: MdmEnrolledDeviceDetail?
    let error: String?
    let reload: () -> Void

    var body: some View {
        Form {
            Section("Device") {
                row("Name", detail?.deviceName ?? device.deviceName)
                row("Serial Number", detail?.serialNumber ?? device.serialNumber)
                row("Model", detail?.deviceModel)
                row("Product Family", device.productFamily)
                row("Platform", detail?.platform)
                row("OS Version", detail?.osVersion)
                row("Enrolled User", device.enrolledUserId)
                row("ID", device.id)
            }
            if let detail {
                Section("Management") {
                    row("Last Check-In", detail.lastCheckInDateTime)
                    flag("FileVault", detail.isFileVaultEnabled)
                    flag("Firewall", detail.isFirewallEnabled)
                    row("Lock Status", detail.deviceLockStatus)
                    row("Erase Status", detail.deviceEraseStatus)
                    row("Lost Mode", detail.lostModeStatus)
                }
                Section("Storage") {
                    row("Capacity", detail.storageTotalCapacity.map(bytes))
                    row("Available", detail.storageFreeCapacity.map(bytes))
                }
                Section("Network") {
                    row("Wi-Fi MAC", detail.wifiMacAddress)
                    row("Bluetooth MAC", detail.bluetoothMacAddress)
                    row("Ethernet MAC", detail.ethernetMacAddress)
                    row("IMEI", detail.imei?.joined(separator: ", "))
                    row("MEID", detail.meid?.joined(separator: ", "))
                }
            } else if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    Button("Try Again", action: reload)
                }
            } else {
                Section { ProgressView("Loading details…").controlSize(.small) }
            }
        }
        .formStyle(.grouped)
    }

    private func bytes(_ value: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    @ViewBuilder
    private func flag(_ label: String, _ value: Bool?) -> some View {
        if let value {
            LabeledContent(label) { StatusBadge(status: value ? "ENABLED" : "DISABLED") }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(label) { Text(value).textSelection(.enabled) }
        }
    }
}
