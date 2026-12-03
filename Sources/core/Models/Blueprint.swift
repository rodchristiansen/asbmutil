import Foundation

// MARK: - Blueprints (Apple Business API)

/// Blueprint states Apple reports (`BlueprintStatus`).
public enum BlueprintStatuses {
    public static let known: [String] = ["ACTIVE", "TO_BE_DELETED"]
}

/// The resources a blueprint links to. The raw value is both the relationship path segment
/// and the JSON:API resource type Apple expects in linkage bodies.
public enum BlueprintRelationship: String, CaseIterable, Sendable, Codable {
    case apps
    case configurations
    case packages
    case orgDevices
    case users
    case userGroups

    /// Plural noun for messages, e.g. "user groups".
    public var noun: String {
        switch self {
        case .apps: return "apps"
        case .configurations: return "configurations"
        case .packages: return "packages"
        case .orgDevices: return "devices"
        case .users: return "users"
        case .userGroups: return "user groups"
        }
    }
}

/// A blueprint, flattened from the JSON:API resource. Relationship IDs are present only for
/// relationships Apple included in the response (see `include` on list and get).
public struct Blueprint: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String?
    public let description: String?
    public let status: String?
    public let appLicenseDeficient: Bool?
    public let createdDateTime: String?
    public let updatedDateTime: String?
    /// Linked resource IDs by relationship name, for relationships returned with data.
    public let relationships: [String: [String]]?

    init(from resource: BlueprintResource) {
        let a = resource.attributes
        id = resource.id
        name = a?.name
        description = a?.description
        status = a?.status
        appLicenseDeficient = a?.appLicenseDeficient
        createdDateTime = a?.createdDateTime
        updatedDateTime = a?.updatedDateTime
        var rels: [String: [String]] = [:]
        if let r = resource.relationships {
            let pairs: [(BlueprintRelationship, BlueprintResource.Linkage?)] = [
                (.apps, r.apps), (.configurations, r.configurations), (.packages, r.packages),
                (.orgDevices, r.orgDevices), (.users, r.users), (.userGroups, r.userGroups),
            ]
            for (rel, linkage) in pairs {
                if let data = linkage?.data { rels[rel.rawValue] = data.map(\.id) }
            }
        }
        relationships = rels.isEmpty ? nil : rels
    }
}

// MARK: - Wire types

struct BlueprintResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?
    let relationships: Relationships?

    struct Attributes: Decodable, Sendable {
        let name: String?
        let description: String?
        let status: String?
        let appLicenseDeficient: Bool?
        let createdDateTime: String?
        let updatedDateTime: String?
    }

    struct Linkage: Decodable, Sendable {
        let data: [ResourceRef]?
    }

    struct Relationships: Decodable, Sendable {
        let apps: Linkage?
        let configurations: Linkage?
        let packages: Linkage?
        let orgDevices: Linkage?
        let users: Linkage?
        let userGroups: Linkage?
    }
}

struct BlueprintResponse: Decodable, Sendable {
    let data: BlueprintResource
}

struct BlueprintsResponse: Decodable, Sendable {
    let data: [BlueprintResource]
    let links: PagedLinks?
    let meta: Meta?
}

struct BlueprintLinkagesResponse: Decodable, Sendable {
    let data: [ResourceRef]
    let links: PagedLinks?
    let meta: Meta?
}
