import Foundation

// MARK: - Users, user groups and organizational units (Apple Business API)

/// Values Apple documents for `UserStatus`. Kept as strings on the models so a value Apple
/// adds later still decodes.
public enum UserStatuses {
    public static let known = ["NEW", "RELEASED", "ACTIVE", "DEACTIVATED", "LOCKED", "LOCKED_FOR_SHARED_IPAD"]
}

/// Values Apple documents for `UserGroupType`.
public enum UserGroupTypes {
    public static let known = ["STANDARD", "SMART"]
}

public struct UserPhoneNumber: Codable, Sendable, Hashable {
    public let phoneNumber: String?
    public let type: String?
}

public struct UserRoleOuMapping: Codable, Sendable, Hashable {
    public let roleName: String?
    public let ouId: String?
}

/// A person in the organization, flattened from the JSON:API `users` resource.
public struct OrgUser: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let firstName: String?
    public let middleName: String?
    public let lastName: String?
    public let status: String?
    public let managedAppleAccount: String?
    public let isExternalUser: Bool?
    public let roleOuList: [UserRoleOuMapping]?
    public let email: String?
    public let employeeNumber: String?
    public let costCenter: String?
    public let division: String?
    public let department: String?
    public let jobTitle: String?
    public let phoneNumbers: [UserPhoneNumber]?
    public let startDateTime: String?
    public let createdDateTime: String?
    public let updatedDateTime: String?

    public var displayName: String {
        let parts = [firstName, middleName, lastName].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? (managedAppleAccount ?? email ?? id) : parts.joined(separator: " ")
    }

    init(from r: UserResource) {
        let a = r.attributes
        id = r.id
        firstName = a?.firstName
        middleName = a?.middleName
        lastName = a?.lastName
        status = a?.status
        managedAppleAccount = a?.managedAppleAccount
        isExternalUser = a?.isExternalUser
        roleOuList = a?.roleOuList
        email = a?.email
        employeeNumber = a?.employeeNumber
        costCenter = a?.costCenter
        division = a?.division
        department = a?.department
        jobTitle = a?.jobTitle
        phoneNumbers = a?.phoneNumbers
        startDateTime = a?.startDateTime
        createdDateTime = a?.createdDateTime
        updatedDateTime = a?.updatedDateTime
    }
}

/// A user group, flattened from the JSON:API `userGroups` resource.
public struct UserGroup: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String?
    public let type: String?
    public let status: String?
    public let ouId: String?
    public let totalMemberCount: Int?
    public let createdDateTime: String?
    public let updatedDateTime: String?

    init(from r: UserGroupResource) {
        let a = r.attributes
        id = r.id
        name = a?.name
        type = a?.type
        status = a?.status
        ouId = a?.ouId
        totalMemberCount = a?.totalMemberCount
        createdDateTime = a?.createdDateTime
        updatedDateTime = a?.updatedDateTime
    }
}

/// An organizational unit, flattened from the JSON:API `organizationalUnits` resource.
public struct OrganizationalUnit: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String?
    public let description: String?
    public let createdDateTime: String?
    public let updatedDateTime: String?

    init(from r: OrganizationalUnitResource) {
        id = r.id
        name = r.attributes?.name
        description = r.attributes?.description
        createdDateTime = r.attributes?.createdDateTime
        updatedDateTime = r.attributes?.updatedDateTime
    }
}

// MARK: - Wire types

struct UserResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let firstName: String?
        let middleName: String?
        let lastName: String?
        let status: String?
        let managedAppleAccount: String?
        let isExternalUser: Bool?
        let roleOuList: [UserRoleOuMapping]?
        let email: String?
        let employeeNumber: String?
        let costCenter: String?
        let division: String?
        let department: String?
        let jobTitle: String?
        let phoneNumbers: [UserPhoneNumber]?
        let startDateTime: String?
        let createdDateTime: String?
        let updatedDateTime: String?
    }
}

struct UserGroupResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let ouId: String?
        let name: String?
        let type: String?
        let totalMemberCount: Int?
        let status: String?
        let createdDateTime: String?
        let updatedDateTime: String?
    }
}

struct OrganizationalUnitResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let name: String?
        let description: String?
        let createdDateTime: String?
        let updatedDateTime: String?
    }
}

/// `data` plus paging, shared by every list and linkages response here.
struct PeoplePage<Item: Decodable & Sendable>: Decodable, Sendable {
    let data: [Item]
    let links: PagedLinks?
    let meta: Meta?
}

struct PeopleSingle<Item: Decodable & Sendable>: Decodable, Sendable {
    let data: Item
}
