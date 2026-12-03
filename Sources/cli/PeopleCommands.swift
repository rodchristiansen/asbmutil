import ArgumentParser
import ASBMUtilCore
import Foundation

// MARK: - users, user-groups, org-units (Apple Business API)

private func printPeopleJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

private func peopleClient(_ profileName: String?) async throws -> APIClient {
    try await APIClient(credentials: Creds.load(profileName: profileName), profileName: profileName)
}

private func note(_ s: String) {
    FileHandle.standardError.write(Data((s + "\n").utf8))
}

/// Paging options every list command here shares.
struct PeoplePaging: ParsableArguments {
    @Option(name: .customLong("per-page"), help: "Items per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum items to return across all pages")
    var totalLimit: Int?

    func validate() throws {
        if let perPage, !(1...1000).contains(perPage) { throw ValidationError("--per-page must be between 1 and 1000") }
        if let totalLimit, totalLimit < 1 { throw ValidationError("--total-limit must be greater than 0") }
    }
}

/// Member listings print IDs, or with --details each member's user record.
private func printMembers(_ ids: [String], details: Bool, client: APIClient) async throws {
    note("Retrieved \(ids.count) member ID(s).")
    guard details else { return try printPeopleJSON(ids) }
    // One request per user, sequentially: Apple drops bursts of parallel connections.
    var users: [OrgUser] = []
    for id in ids { users.append(try await client.getUser(id: id)) }
    try printPeopleJSON(users)
}

// MARK: users

struct Users: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "users",
        abstract: "List and show the organization's users (Apple Business Manager only)",
        subcommands: [UsersList.self, UsersGet.self]
    )
}

struct UsersList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's users")

    @OptionGroup var paging: PeoplePaging

    @Option(name: .customLong("status"), help: "Only users with this status: \(UserStatuses.known.joined(separator: ", "))")
    var status: String?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if let status, !UserStatuses.known.contains(status.uppercased()) {
            throw ValidationError("Unknown --status '\(status)'. Known: \(UserStatuses.known.joined(separator: ", "))")
        }
    }

    func run() async throws {
        var users = try await peopleClient(profileName).listUsers(perPage: paging.perPage, totalLimit: paging.totalLimit)
        // Apple's list endpoint has no status filter, so filter what came back.
        if let status { users = users.filter { $0.status == status.uppercased() } }
        note("Retrieved \(users.count) user(s).")
        try printPeopleJSON(users)
    }
}

struct UsersGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one user")

    @Argument(help: "User ID")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printPeopleJSON(try await peopleClient(profileName).getUser(id: id))
    }
}

// MARK: user-groups

struct UserGroups: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "user-groups",
        abstract: "List user groups and their members (Apple Business Manager only)",
        subcommands: [UserGroupsList.self, UserGroupsGet.self, UserGroupsMembers.self]
    )
}

struct UserGroupsList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's user groups")

    @OptionGroup var paging: PeoplePaging

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let groups = try await peopleClient(profileName).listUserGroups(perPage: paging.perPage, totalLimit: paging.totalLimit)
        note("Retrieved \(groups.count) user group(s).")
        try printPeopleJSON(groups)
    }
}

struct UserGroupsGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one user group")

    @Argument(help: "User group ID")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printPeopleJSON(try await peopleClient(profileName).getUserGroup(id: id))
    }
}

struct UserGroupsMembers: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "members", abstract: "List the user IDs in a user group")

    @Argument(help: "User group ID")
    var id: String

    @OptionGroup var paging: PeoplePaging

    @Flag(name: .customLong("details"), help: "Fetch each member's user record instead of printing IDs")
    var details = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let client = try await peopleClient(profileName)
        let ids = try await client.listUserGroupMemberIds(groupId: id, perPage: paging.perPage, totalLimit: paging.totalLimit)
        try await printMembers(ids, details: details, client: client)
    }
}

// MARK: org-units

struct OrgUnits: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "org-units",
        abstract: "List organizational units and their users (Apple Business Manager only)",
        subcommands: [OrgUnitsList.self, OrgUnitsGet.self, OrgUnitsMembers.self]
    )
}

struct OrgUnitsList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's organizational units")

    @OptionGroup var paging: PeoplePaging

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let units = try await peopleClient(profileName).listOrganizationalUnits(perPage: paging.perPage, totalLimit: paging.totalLimit)
        note("Retrieved \(units.count) organizational unit(s).")
        try printPeopleJSON(units)
    }
}

struct OrgUnitsGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one organizational unit")

    @Argument(help: "Organizational unit ID")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printPeopleJSON(try await peopleClient(profileName).getOrganizationalUnit(id: id))
    }
}

struct OrgUnitsMembers: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "members", abstract: "List the user IDs in an organizational unit")

    @Argument(help: "Organizational unit ID")
    var id: String

    @OptionGroup var paging: PeoplePaging

    @Flag(name: .customLong("details"), help: "Fetch each member's user record instead of printing IDs")
    var details = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let client = try await peopleClient(profileName)
        let ids = try await client.listOrganizationalUnitMemberIds(ouId: id, perPage: paging.perPage, totalLimit: paging.totalLimit)
        try await printMembers(ids, details: details, client: client)
    }
}
