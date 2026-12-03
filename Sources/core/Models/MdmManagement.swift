import Foundation

// MARK: - Device management services (full record)

/// Values Apple documents for `MdmServerProductFamily`, the product families a device
/// management service is the default for.
public enum MdmServerProductFamilies {
    public static let known: [String] = ["APPLE_TV", "IPAD", "IPHONE", "IPOD", "MAC", "VISION", "WATCH"]
}

/// Values Apple documents for `MdmServerStatus`.
public enum MdmServerStatuses {
    public static let known: [String] = ["ACTIVE", "INACTIVE", "DELETED"]
}

/// One device management service with every attribute Apple returns from
/// `GET/POST/PATCH /v1/mdmServers[/{id}]`. Enum values stay strings so a value Apple adds
/// later still decodes.
public struct MdmServerDetail: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let serverName: String?
    public let serverType: String?
    public let status: String?
    public let enableMdmDisownFlag: Bool?
    public let defaultProductFamilies: [String]?
    public let deviceCount: Int?
    public let lastConnectedDateTime: String?
    public let lastConnectedIp: String?
    public let createdDateTime: String?
    public let updatedDateTime: String?

    init(from resource: MdmServerDetailResource) {
        let a = resource.attributes
        id = resource.id
        serverName = a?.serverName
        serverType = a?.serverType
        status = a?.status
        enableMdmDisownFlag = a?.enableMdmDisownFlag
        defaultProductFamilies = a?.defaultProductFamilies
        deviceCount = a?.deviceCount
        lastConnectedDateTime = a?.lastConnectedDateTime
        lastConnectedIp = a?.lastConnectedIp
        createdDateTime = a?.createdDateTime
        updatedDateTime = a?.updatedDateTime
    }
}

/// The server token certificate Apple asks for when creating or re-keying a device
/// management service: the file name and its contents.
public struct MdmServerCertificate: Sendable {
    public let name: String
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    /// Read a certificate file. A PEM file is sent as its base64 body; a DER file is sent as is.
    public init(contentsOf url: URL) throws {
        let raw = try Data(contentsOf: url)
        name = url.lastPathComponent
        if let text = String(data: raw, encoding: .utf8), text.contains("-----BEGIN") {
            let body = text.split(separator: "\n")
                .filter { !$0.hasPrefix("-----") }
                .joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let decoded = Data(base64Encoded: body) else {
                throw RuntimeError("\(name) looks like PEM but its body is not valid base64.")
            }
            data = decoded
        } else {
            data = raw
        }
    }

    var json: [String: Any] {
        ["name": name, "data": data.base64EncodedString()]
    }
}

// MARK: - Devices enrolled in Apple's device management service

/// A device enrolled in Apple Device Management service (`GET /v1/mdmDevices`).
public struct MdmEnrolledDevice: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let deviceName: String?
    public let serialNumber: String?
    public let productFamily: String?
    public let enrolledUserId: String?
}

/// Management details for one enrolled device (`GET /v1/mdmDevices/{id}/details`).
public struct MdmEnrolledDeviceDetail: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let deviceName: String?
    public let deviceModel: String?
    public let serialNumber: String?
    public let platform: String?
    public let osVersion: String?
    public let lastCheckInDateTime: String?
    public let isFileVaultEnabled: Bool?
    public let isFirewallEnabled: Bool?
    public let deviceLockStatus: String?
    public let deviceEraseStatus: String?
    public let lostModeStatus: String?
    public let storageTotalCapacity: Int?
    public let storageFreeCapacity: Int?
    public let wifiMacAddress: String?
    public let bluetoothMacAddress: String?
    public let ethernetMacAddress: String?
    public let imei: [String]?
    public let meid: [String]?
}

// MARK: - Wire types

struct MdmServerDetailResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let serverName: String?
        let serverType: String?
        let status: String?
        let enableMdmDisownFlag: Bool?
        let defaultProductFamilies: [String]?
        let deviceCount: Int?
        let lastConnectedDateTime: String?
        let lastConnectedIp: String?
        let createdDateTime: String?
        let updatedDateTime: String?
    }
}

struct MdmServerDetailResponse: Decodable, Sendable {
    let data: MdmServerDetailResource
}

struct MdmEnrolledDeviceResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let deviceName: String?
        let serialNumber: String?
        let productFamily: String?
        let enrolledUserId: String?
    }

    var record: MdmEnrolledDevice {
        MdmEnrolledDevice(
            id: id,
            deviceName: attributes?.deviceName,
            serialNumber: attributes?.serialNumber,
            productFamily: attributes?.productFamily,
            enrolledUserId: attributes?.enrolledUserId
        )
    }
}

struct MdmEnrolledDevicesResponse: Decodable, Sendable {
    let data: [MdmEnrolledDeviceResource]
    let links: PagedLinks?
    let meta: Meta?
}

struct MdmEnrolledDeviceDetailResponse: Decodable, Sendable {
    let data: Resource

    struct Resource: Decodable, Sendable {
        let id: String
        let attributes: Attributes?
    }

    struct Attributes: Decodable, Sendable {
        let deviceName: String?
        let deviceModel: String?
        let serialNumber: String?
        let platform: String?
        let osVersion: String?
        let lastCheckInDateTime: String?
        let isFileVaultEnabled: Bool?
        let isFirewallEnabled: Bool?
        let deviceLockStatus: String?
        let deviceEraseStatus: String?
        let lostModeStatus: String?
        let storageTotalCapacity: Int?
        let storageFreeCapacity: Int?
        let wifiMacAddress: String?
        let bluetoothMacAddress: String?
        let ethernetMacAddress: String?
        let imei: [String]?
        let meid: [String]?
    }

    var record: MdmEnrolledDeviceDetail {
        let a = data.attributes
        return MdmEnrolledDeviceDetail(
            id: data.id,
            deviceName: a?.deviceName,
            deviceModel: a?.deviceModel,
            serialNumber: a?.serialNumber,
            platform: a?.platform,
            osVersion: a?.osVersion,
            lastCheckInDateTime: a?.lastCheckInDateTime,
            isFileVaultEnabled: a?.isFileVaultEnabled,
            isFirewallEnabled: a?.isFirewallEnabled,
            deviceLockStatus: a?.deviceLockStatus,
            deviceEraseStatus: a?.deviceEraseStatus,
            lostModeStatus: a?.lostModeStatus,
            storageTotalCapacity: a?.storageTotalCapacity,
            storageFreeCapacity: a?.storageFreeCapacity,
            wifiMacAddress: a?.wifiMacAddress,
            bluetoothMacAddress: a?.bluetoothMacAddress,
            ethernetMacAddress: a?.ethernetMacAddress,
            imei: a?.imei,
            meid: a?.meid
        )
    }
}
