import Foundation

// MARK: - Users, user groups and organizational units (Apple Business API)

extension APIClient {
    private static let maxPeoplePages = 1000

    private func requirePeopleBusiness(_ path: String) throws {
        guard creds.scope != "school.api" else {
            throw RuntimeError("Users, user groups and organizational units are Apple Business API features and are not available on Apple School Manager tenants. The credential in use (profile '\(profileName)') is a School Manager account, so \(path) returns 404.")
        }
    }

    private static func idSegment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(.init(charactersIn: "/"))) ?? id
    }

    /// Follow cursor pagination for one list endpoint, mapping each page's items.
    private func pagedPeople<Item: Decodable & Sendable, Out>(
        _ basePath: String,
        label: String,
        perPage: Int?,
        totalLimit: Int?,
        map: (Item) -> Out
    ) async throws -> [Out] {
        try requirePeopleBusiness("GET \(basePath)")
        var out: [Out] = []
        var cursor: String? = nil
        var page = 0
        repeat {
            if page >= Self.maxPeoplePages {
                throw RuntimeError("\(label): pagination exceeded \(Self.maxPeoplePages) pages; results would be truncated at \(out.count) items.")
            }
            var pairs: [(String, String)] = []
            if let perPage { pairs.append(("limit", String(perPage))) }
            if let cursor { pairs.append(("cursor", cursor)) }
            let response: PeoplePage<Item> = try await send(
                Request(method: .GET, path: Self.path(basePath, query: pairs), scope: creds.scope, body: nil)
            )
            out += response.data.map(map)
            if let totalLimit, out.count >= totalLimit { return Array(out.prefix(totalLimit)) }
            cursor = response.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: response.links?.next)
            page += 1
        } while cursor != nil
        return out
    }

    private func singlePeople<Item: Decodable & Sendable>(_ path: String) async throws -> Item {
        try requirePeopleBusiness("GET \(path)")
        let response: PeopleSingle<Item> = try await send(
            Request(method: .GET, path: path, scope: creds.scope, body: nil)
        )
        return response.data
    }

    // MARK: Users

    /// List the organization's users (`GET /v1/users`), following pagination.
    public func listUsers(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [OrgUser] {
        try await pagedPeople("/v1/users", label: "listUsers", perPage: perPage, totalLimit: totalLimit) {
            (r: UserResource) in OrgUser(from: r)
        }
    }

    /// Fetch one user by ID (`GET /v1/users/{id}`).
    public func getUser(id: String) async throws -> OrgUser {
        OrgUser(from: try await singlePeople("/v1/users/\(Self.idSegment(id))") as UserResource)
    }

    // MARK: User groups

    /// List the organization's user groups (`GET /v1/userGroups`), following pagination.
    public func listUserGroups(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [UserGroup] {
        try await pagedPeople("/v1/userGroups", label: "listUserGroups", perPage: perPage, totalLimit: totalLimit) {
            (r: UserGroupResource) in UserGroup(from: r)
        }
    }

    /// Fetch one user group by ID (`GET /v1/userGroups/{id}`).
    public func getUserGroup(id: String) async throws -> UserGroup {
        UserGroup(from: try await singlePeople("/v1/userGroups/\(Self.idSegment(id))") as UserGroupResource)
    }

    /// IDs of the users in a group (`GET /v1/userGroups/{id}/relationships/users`).
    public func listUserGroupMemberIds(groupId: String, perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [String] {
        try await pagedPeople(
            "/v1/userGroups/\(Self.idSegment(groupId))/relationships/users",
            label: "listUserGroupMemberIds", perPage: perPage, totalLimit: totalLimit
        ) { (r: ResourceRef) in r.id }
    }

    // MARK: Organizational units

    /// List the organization's organizational units (`GET /v1/organizationalUnits`).
    public func listOrganizationalUnits(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [OrganizationalUnit] {
        try await pagedPeople("/v1/organizationalUnits", label: "listOrganizationalUnits", perPage: perPage, totalLimit: totalLimit) {
            (r: OrganizationalUnitResource) in OrganizationalUnit(from: r)
        }
    }

    /// Fetch one organizational unit by ID (`GET /v1/organizationalUnits/{id}`).
    public func getOrganizationalUnit(id: String) async throws -> OrganizationalUnit {
        OrganizationalUnit(from: try await singlePeople("/v1/organizationalUnits/\(Self.idSegment(id))") as OrganizationalUnitResource)
    }

    /// IDs of the users in an organizational unit
    /// (`GET /v1/organizationalUnits/{id}/relationships/users`).
    public func listOrganizationalUnitMemberIds(ouId: String, perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [String] {
        try await pagedPeople(
            "/v1/organizationalUnits/\(Self.idSegment(ouId))/relationships/users",
            label: "listOrganizationalUnitMemberIds", perPage: perPage, totalLimit: totalLimit
        ) { (r: ResourceRef) in r.id }
    }
}
