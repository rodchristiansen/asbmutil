import SwiftUI
import ASBMUtilCore

private extension DeviceAttributes {
    var sortProductFamily: String { productFamily ?? "" }
    var sortProductType: String { productType ?? "" }
    var sortStatus: String { status ?? "" }
    var sortPurchaseSourceType: String { purchaseSourceType ?? "" }
    var sortOrderNumber: String { orderNumber ?? "" }

    /// Numeric rank so "64GB" < "256GB" < "1TB" instead of lexicographic order.
    var sortCapacityRank: Double {
        guard let raw = deviceCapacity else { return -1 }
        let upper = raw.uppercased()
        let digits = upper.filter { $0.isNumber || $0 == "." }
        let value = Double(digits) ?? 0
        if upper.contains("TB") { return value * 1024 }
        if upper.contains("GB") { return value }
        if upper.contains("MB") { return value / 1024 }
        return value
    }

    var sortMigration: String { migrationSummary }
    var sortOrderDate: Date { Self.parseDate(orderDateTime) }
    var sortUpdatedDate: Date { Self.parseDate(updatedDateTime) }

    /// Sentinel for missing dates so empty rows sort to the bottom on ascending order.
    private static let missingDate = Date.distantPast

    private static func parseDate(_ s: String?) -> Date {
        guard let s, !s.isEmpty else { return missingDate }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: s) { return d }
        return missingDate
    }
}

struct DeviceTable: View {
    let devices: [DeviceAttributes]
    @Binding var selection: Set<String>
    @State private var sortOrder: [KeyPathComparator<DeviceAttributes>] = [
        KeyPathComparator(\.serialNumber)
    ]
    @State private var sortedDevices: [DeviceAttributes] = []
    /// Bumped to give the Table a fresh identity instead of letting it diff.
    @State private var tableGeneration = 0

    /// Row-count change above which the Table is rebuilt rather than updated in place.
    /// Diffing inserts makes AppKit build a row view for every inserted row (automatic row
    /// heights), which grows quadratically: clearing a one-row search on a 14k-device org
    /// hung the main thread for minutes (#46). A fresh table loads only the visible rows.
    private static let rebuildThreshold = 200

    var body: some View {
        Table(sortedDevices, selection: $selection, sortOrder: $sortOrder) {
            group1
            group2
        }
        .id(tableGeneration)
        .onAppear { sortedDevices = devices.sorted(using: sortOrder) }
        .onChange(of: devices) { _, new in
            replaceRows(with: new.sorted(using: sortOrder))
        }
        .onChange(of: sortOrder) { _, new in
            replaceRows(with: devices.sorted(using: new))
        }
    }

    private func replaceRows(with rows: [DeviceAttributes]) {
        if abs(rows.count - sortedDevices.count) > Self.rebuildThreshold {
            tableGeneration &+= 1
        }
        sortedDevices = rows
    }

    @TableColumnBuilder<DeviceAttributes, KeyPathComparator<DeviceAttributes>>
    private var group1: some TableColumnContent<DeviceAttributes, KeyPathComparator<DeviceAttributes>> {
        TableColumn("Serial Number", value: \.serialNumber) { (d: DeviceAttributes) in
            Text(d.serialNumber).fontDesign(.monospaced)
        }
        .width(min: 110, ideal: 140)

        TableColumn("Model", value: \.displayModel) { (d: DeviceAttributes) in
            Text(d.displayModel)
        }
        .width(min: 120, ideal: 180)

        TableColumn("Product Family", value: \.sortProductFamily) { (d: DeviceAttributes) in
            Text(d.productFamily ?? "")
        }
        .width(min: 80, ideal: 110)

        TableColumn("Product Type", value: \.sortProductType) { (d: DeviceAttributes) in
            Text(d.productType ?? "")
        }
        .width(min: 90, ideal: 120)

        TableColumn("Status", value: \.sortStatus) { (d: DeviceAttributes) in
            StatusBadge(status: d.status ?? "")
        }
        .width(min: 80, ideal: 100)
    }

    @TableColumnBuilder<DeviceAttributes, KeyPathComparator<DeviceAttributes>>
    private var group2: some TableColumnContent<DeviceAttributes, KeyPathComparator<DeviceAttributes>> {
        TableColumn("Storage", value: \.sortCapacityRank) { (d: DeviceAttributes) in
            Text(d.deviceCapacity ?? "")
        }
        .width(min: 60, ideal: 80)

        TableColumn("Source", value: \.sortPurchaseSourceType) { (d: DeviceAttributes) in
            Text(d.purchaseSourceType ?? "")
        }
        .width(min: 60, ideal: 100)

        TableColumn("Order Number", value: \.sortOrderNumber) { (d: DeviceAttributes) in
            Text(d.orderNumber ?? "")
        }
        .width(min: 80, ideal: 130)

        TableColumn("Order Date", value: \.sortOrderDate) { (d: DeviceAttributes) in
            Text(d.orderDateTime ?? "")
        }
        .width(min: 80, ideal: 120)

        TableColumn("Updated", value: \.sortUpdatedDate) { (d: DeviceAttributes) in
            Text(d.updatedDateTime ?? "")
        }
        .width(min: 80, ideal: 120)

        TableColumn("Migration", value: \.sortMigration) { (d: DeviceAttributes) in
            if let status = d.mdmMigrationStatus {
                StatusBadge(status: status)
            } else {
                Text(d.migrationSummary).foregroundStyle(.secondary)
            }
        }
        .width(min: 80, ideal: 110)
    }
}
