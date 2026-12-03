import Foundation

// MARK: - Configurations, apps and packages (Apple Business API)

/// Configuration types Apple documents (`ConfigurationType`). Models keep plain strings so a
/// value Apple adds later still decodes; this list is for validation and help text.
public enum ConfigurationTypes {
    public static let known: [String] = [
        "AIR_DROP", "AIR_PRINT", "APP_ACCESS", "APPLE_INTELLIGENCE_SIRI", "APPLICATION_LAYER_FIREWALL",
        "AUTHENTICATION_SCREEN_LOCK", "CERTIFICATE", "CONFERENCE_ROOM_DISPLAY", "CONTENT_CACHING",
        "CUSTOM_PROFILE", "CUSTOM_SETTING", "DATA_MANAGEMENT", "ENERGY_SAVER", "FILE_VAULT", "GATE_KEEPER",
        "ICLOUD", "LOGIN_WINDOW", "MEDIA_MANAGEMENT", "SOFTWARE_UPDATE", "VPN", "WEB_CLIP", "WEB_FILTER", "WIFI",
    ]
}

/// Platforms a configuration can target (`ConfigurationPlatform`).
public enum ConfigurationPlatforms {
    public static let known: [String] = ["PLATFORM_MACOS", "PLATFORM_IOS", "PLATFORM_TVOS", "PLATFORM_VISIONOS"]
}

/// A configuration, flattened from the JSON:API resource.
public struct Configuration: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let type: String?
    public let name: String?
    public let configuredForPlatforms: [String]?
    public let createdDateTime: String?
    public let updatedDateTime: String?
    /// Filename of the custom settings profile, e.g. `Settings.mobileconfig`.
    public let profileFilename: String?
    /// The custom settings profile as Apple returns it: base64 of the .plist / .mobileconfig bytes.
    public let configurationProfile: String?

    init(from resource: ConfigurationResource) {
        let a = resource.attributes
        id = resource.id
        type = a?.type
        name = a?.name
        configuredForPlatforms = a?.configuredForPlatforms
        createdDateTime = a?.createdDateTime
        updatedDateTime = a?.updatedDateTime
        profileFilename = a?.customSettingsValues?.filename
        configurationProfile = a?.customSettingsValues?.configurationProfile
    }

    /// The profile bytes, decoded from base64.
    public var profileData: Data? {
        configurationProfile.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
    }
}

/// An app the organization has, flattened from the JSON:API resource.
public struct BusinessApp: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String?
    public let bundleId: String?
    public let version: String?
    public let supportedOS: [String]?
    public let isCustomApp: Bool?
    public let appStoreUrl: String?
    public let websiteUrl: String?

    init(from resource: AppResource) {
        let a = resource.attributes
        id = resource.id
        name = a?.name
        bundleId = a?.bundleId
        version = a?.version
        supportedOS = a?.supportedOS
        isCustomApp = a?.isCustomApp
        appStoreUrl = a?.appStoreUrl
        websiteUrl = a?.websiteUrl
    }
}

/// A package the organization has uploaded, flattened from the JSON:API resource.
public struct BusinessPackage: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String?
    public let version: String?
    public let description: String?
    public let bundleIds: [String]?
    public let url: String?
    public let hash: String?
    public let createdDateTime: String?
    public let updatedDateTime: String?

    init(from resource: PackageResource) {
        let a = resource.attributes
        id = resource.id
        name = a?.name
        version = a?.version
        description = a?.description
        bundleIds = a?.bundleIds
        url = a?.url
        hash = a?.hash
        createdDateTime = a?.createdDateTime
        updatedDateTime = a?.updatedDateTime
    }
}

// MARK: - Wire types

struct ConfigurationResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let type: String?
        let name: String?
        let configuredForPlatforms: [String]?
        let customSettingsValues: CustomSettingsValues?
        let createdDateTime: String?
        let updatedDateTime: String?
    }

    struct CustomSettingsValues: Decodable, Sendable {
        let configurationProfile: String?
        let filename: String?
    }
}

struct ConfigurationResponse: Decodable, Sendable { let data: ConfigurationResource }

struct ConfigurationsResponse: Decodable, Sendable {
    let data: [ConfigurationResource]
    let links: PagedLinks?
    let meta: Meta?
}

struct AppResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let name: String?
        let bundleId: String?
        let websiteUrl: String?
        let version: String?
        let supportedOS: [String]?
        let isCustomApp: Bool?
        let appStoreUrl: String?
    }
}

struct AppResponse: Decodable, Sendable { let data: AppResource }

struct AppsResponse: Decodable, Sendable {
    let data: [AppResource]
    let links: PagedLinks?
    let meta: Meta?
}

struct PackageResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let name: String?
        let url: String?
        let hash: String?
        let bundleIds: [String]?
        let description: String?
        let version: String?
        let createdDateTime: String?
        let updatedDateTime: String?
    }
}

struct PackageResponse: Decodable, Sendable { let data: PackageResource }

struct PackagesResponse: Decodable, Sendable {
    let data: [PackageResource]
    let links: PagedLinks?
    let meta: Meta?
}
