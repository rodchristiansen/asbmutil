import ArgumentParser
import ASBMUtilCore
import Foundation

// MARK: - mdm-servers

struct MdmServers: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mdm-servers",
        abstract: "Show, create, update and delete device management services",
        discussion: "get works on Apple School Manager and Apple Business Manager; create, update and delete are Apple Business Manager only.",
        subcommands: [
            MdmServersList.self,
            MdmServersGet.self,
            MdmServersCreate.self,
            MdmServersUpdate.self,
            MdmServersDelete.self,
        ]
    )
}

private func printPrettyJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

private func makeClient(_ profileName: String?) async throws -> APIClient {
    try await APIClient(credentials: Creds.load(profileName: profileName), profileName: profileName)
}

/// Accept a server ID or a server name, so `mdm-servers get "Production MDM"` works too.
private func resolveServerId(_ idOrName: String, client: APIClient) async throws -> String {
    let servers = try await client.listMdmServers()
    if servers.contains(where: { $0.id == idOrName }) { return idOrName }
    if let match = servers.first(where: { $0.serverName?.caseInsensitiveCompare(idOrName) == .orderedSame }) {
        return match.id
    }
    // Not in the list (the list may lag a just-created server): treat it as an ID.
    return idOrName
}

private func parseProductFamilies(_ raw: String) throws -> [String] {
    let values = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
    let unknown = values.filter { !MdmServerProductFamilies.known.contains($0) }
    guard unknown.isEmpty else {
        throw ValidationError("Unknown product family: \(unknown.joined(separator: ", ")). Known: \(MdmServerProductFamilies.known.joined(separator: ", "))")
    }
    return values
}

private func loadCertificate(_ path: String) throws -> MdmServerCertificate {
    try MdmServerCertificate(contentsOf: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
}

struct MdmServersList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List device management services (same as list-mdm-servers)")

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printPrettyJSON(try await makeClient(profileName).listMdmServers())
    }
}

struct MdmServersGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "get",
        abstract: "Show one device management service: status, device count, default product families, last connection"
    )

    @Argument(help: "Server ID or name")
    var server: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let client = try await makeClient(profileName)
        try printPrettyJSON(try await client.getMdmServer(id: try await resolveServerId(server, client: client)))
    }
}

struct MdmServersCreate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "create",
        abstract: "Create a device management service (Apple Business Manager only)"
    )

    @Option(name: .customLong("name"), help: "Server name")
    var name: String

    @Option(name: .customLong("certificate"), help: "Path to the MDM server's public key certificate (.cer or .pem)")
    var certificate: String

    @Flag(inversion: .prefixedNo, help: "Allow the MDM server to release (disown) devices")
    var allowDisown: Bool?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let server = try await makeClient(profileName).createMdmServer(
            name: name, certificate: try loadCertificate(certificate), enableMdmDisownFlag: allowDisown
        )
        try printPrettyJSON(server)
    }
}

struct MdmServersUpdate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "update",
        abstract: "Rename a device management service, replace its certificate or change its defaults (Apple Business Manager only)"
    )

    @Argument(help: "Server ID or name")
    var server: String

    @Option(name: .customLong("name"), help: "New server name")
    var name: String?

    @Option(name: .customLong("certificate"), help: "Path to a replacement public key certificate (.cer or .pem)")
    var certificate: String?

    @Flag(inversion: .prefixedNo, help: "Allow the MDM server to release (disown) devices")
    var allowDisown: Bool?

    @Option(name: .customLong("default-for"), help: "Comma-separated product families this server is the default for: \(MdmServerProductFamilies.known.joined(separator: ", ")). Pass \"\" to clear.")
    var defaultFor: String?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if name == nil, certificate == nil, allowDisown == nil, defaultFor == nil {
            throw ValidationError("Nothing to change: pass --name, --certificate, --allow-disown/--no-allow-disown or --default-for")
        }
        if let defaultFor { _ = try parseProductFamilies(defaultFor) }
    }

    func run() async throws {
        let client = try await makeClient(profileName)
        let id = try await resolveServerId(server, client: client)
        let updated = try await client.updateMdmServer(
            id: id,
            name: name,
            certificate: try certificate.map(loadCertificate),
            enableMdmDisownFlag: allowDisown,
            defaultProductFamilies: try defaultFor.map(parseProductFamilies)
        )
        try printPrettyJSON(updated)
    }
}

struct MdmServersDelete: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "delete",
        abstract: "Delete a device management service (Apple Business Manager only, irreversible)",
        discussion: "Apple refuses to delete a server that still has devices assigned. Unassign them first."
    )

    @Argument(help: "Server ID or name")
    var server: String

    @Flag(name: .customLong("yes"), help: "Required. Acknowledge that the server is deleted permanently.")
    var yes: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard yes else { throw ValidationError("mdm-servers delete removes the server permanently. Re-run with --yes to proceed.") }
    }

    func run() async throws {
        let client = try await makeClient(profileName)
        let id = try await resolveServerId(server, client: client)
        try await client.deleteMdmServer(id: id)
        try printPrettyJSON(["deleted": id])
    }
}

// MARK: - mdm-devices

struct MdmDevices: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mdm-devices",
        abstract: "Devices enrolled in Apple Device Management service (Apple Business Manager only)",
        subcommands: [MdmDevicesList.self, MdmDevicesDetails.self]
    )
}

struct MdmDevicesList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List devices enrolled in Apple Device Management service")

    @Option(name: .customLong("per-page"), help: "Devices per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum devices to return across all pages")
    var totalLimit: Int?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if let perPage, !(1...1000).contains(perPage) { throw ValidationError("--per-page must be between 1 and 1000") }
        if let totalLimit, totalLimit < 1 { throw ValidationError("--total-limit must be greater than 0") }
    }

    func run() async throws {
        let devices = try await makeClient(profileName).listMdmEnrolledDevices(perPage: perPage, totalLimit: totalLimit)
        FileHandle.standardError.write(Data("Retrieved \(devices.count) enrolled device(s).\n".utf8))
        try printPrettyJSON(devices)
    }
}

struct MdmDevicesDetails: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "details",
        abstract: "Show management details for an enrolled device: OS, last check-in, FileVault, firewall, lock and lost mode"
    )

    @Argument(help: "Enrolled device ID (the id from mdm-devices list)")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printPrettyJSON(try await makeClient(profileName).getMdmEnrolledDeviceDetails(id: id))
    }
}
