import ArgumentParser
import ASBMUtilCore
import Foundation

// MARK: - blueprints (Apple Business API)

extension BlueprintRelationship: ExpressibleByArgument {}

struct Blueprints: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "blueprints",
        abstract: "Manage blueprints and the apps, configurations, packages, devices, users and user groups they link (Apple Business Manager only)",
        subcommands: [
            BlueprintsList.self,
            BlueprintsGet.self,
            BlueprintsCreate.self,
            BlueprintsUpdate.self,
            BlueprintsDelete.self,
            BlueprintsLinks.self,
            BlueprintsLink.self,
            BlueprintsUnlink.self,
        ]
    )
}

private func printBlueprintJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

private func makeBlueprintClient(_ profileName: String?) async throws -> APIClient {
    try await APIClient(credentials: Creds.load(profileName: profileName), profileName: profileName)
}

private let relationshipNames = BlueprintRelationship.allCases.map(\.rawValue).joined(separator: ", ")

/// Parse a comma-separated list of relationship names, e.g. "apps,users".
private func parseRelationships(_ raw: String?) throws -> [BlueprintRelationship] {
    guard let raw else { return [] }
    return try raw.split(separator: ",").map { part in
        let name = part.trimmingCharacters(in: .whitespaces)
        guard let rel = BlueprintRelationship.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) else {
            throw ValidationError("Unknown relationship '\(name)'. Known: \(relationshipNames)")
        }
        return rel
    }
}

/// IDs from arguments, a comma-separated --ids value, or a file with one ID per line or the
/// first CSV column (`-` reads stdin). Blank lines and a header row named "id" are skipped.
private func collectIDs(args: [String], ids: String?, file: String?) throws -> [String] {
    var out = args
    if let ids {
        out += ids.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    if let file {
        let data = file == "-"
            ? FileHandle.standardInput.readDataToEndOfFile()
            : try Data(contentsOf: URL(fileURLWithPath: file))
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let first = line.split(separator: ",", maxSplits: 1).first.map(String.init) ?? ""
            let value = first.trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: "\"")))
            if !value.isEmpty, value.lowercased() != "id", value.lowercased() != "serial" { out.append(value) }
        }
    }
    var seen = Set<String>()
    return out.filter { !$0.isEmpty && seen.insert($0).inserted }
}

/// --apps, --users, ... options shared by create and update.
struct BlueprintLinkOptions: ParsableArguments {
    @Option(name: .customLong("apps"), help: "Comma-separated app IDs")
    var apps: String?
    @Option(name: .customLong("configurations"), help: "Comma-separated configuration IDs")
    var configurations: String?
    @Option(name: .customLong("packages"), help: "Comma-separated package IDs")
    var packages: String?
    @Option(name: .customLong("devices"), help: "Comma-separated device serial numbers")
    var devices: String?
    @Option(name: .customLong("users"), help: "Comma-separated user IDs")
    var users: String?
    @Option(name: .customLong("user-groups"), help: "Comma-separated user group IDs")
    var userGroups: String?

    var links: [BlueprintRelationship: [String]] {
        let pairs: [(BlueprintRelationship, String?)] = [
            (.apps, apps), (.configurations, configurations), (.packages, packages),
            (.orgDevices, devices), (.users, users), (.userGroups, userGroups),
        ]
        var out: [BlueprintRelationship: [String]] = [:]
        for (rel, raw) in pairs {
            guard let raw else { continue }
            out[rel] = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return out
    }
}

struct BlueprintsList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's blueprints")

    @Option(name: .customLong("include"), help: "Also return linked IDs for these relationships (comma-separated: \(relationshipNames))")
    var include: String?

    @Option(name: .customLong("relationship-limit"), help: "Most linked IDs to return per included relationship")
    var relationshipLimit: Int?

    @Option(name: .customLong("per-page"), help: "Blueprints per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum blueprints to return across all pages")
    var totalLimit: Int?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if let perPage, !(1...1000).contains(perPage) { throw ValidationError("--per-page must be between 1 and 1000") }
        if let totalLimit, totalLimit < 1 { throw ValidationError("--total-limit must be greater than 0") }
        if let relationshipLimit, relationshipLimit < 1 { throw ValidationError("--relationship-limit must be greater than 0") }
        _ = try parseRelationships(include)
    }

    func run() async throws {
        let blueprints = try await makeBlueprintClient(profileName).listBlueprints(
            include: try parseRelationships(include), relationshipLimit: relationshipLimit,
            perPage: perPage, totalLimit: totalLimit
        )
        FileHandle.standardError.write(Data("Retrieved \(blueprints.count) blueprint(s).\n".utf8))
        try printBlueprintJSON(blueprints)
    }
}

struct BlueprintsGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one blueprint")

    @Argument(help: "Blueprint ID")
    var id: String

    @Option(name: .customLong("include"), help: "Also return linked IDs for these relationships (comma-separated: \(relationshipNames))")
    var include: String?

    @Option(name: .customLong("relationship-limit"), help: "Most linked IDs to return per included relationship")
    var relationshipLimit: Int?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws { _ = try parseRelationships(include) }

    func run() async throws {
        try printBlueprintJSON(try await makeBlueprintClient(profileName).getBlueprint(
            id: id, include: try parseRelationships(include), relationshipLimit: relationshipLimit
        ))
    }
}

struct BlueprintsCreate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "create", abstract: "Create a blueprint, optionally linking resources")

    @Option(name: .customLong("name"), help: "Blueprint name")
    var name: String

    @Option(name: .customLong("description"), help: "Blueprint description")
    var description: String?

    @OptionGroup var linkOptions: BlueprintLinkOptions

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { throw ValidationError("--name must not be empty") }
    }

    func run() async throws {
        try printBlueprintJSON(try await makeBlueprintClient(profileName).createBlueprint(
            name: name, description: description, links: linkOptions.links
        ))
    }
}

struct BlueprintsUpdate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "update",
        abstract: "Rename a blueprint, change its description, or replace what it links",
        discussion: "A relationship option (--apps, --users, ...) replaces that relationship's links with exactly the IDs given; pass an empty value to clear it. Use 'blueprints link' and 'blueprints unlink' to add or remove without replacing."
    )

    @Argument(help: "Blueprint ID")
    var id: String

    @Option(name: .customLong("name"), help: "New name")
    var name: String?

    @Option(name: .customLong("description"), help: "New description")
    var description: String?

    @OptionGroup var linkOptions: BlueprintLinkOptions

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if name == nil && description == nil && linkOptions.links.isEmpty {
            throw ValidationError("Nothing to change: pass --name, --description or a relationship option.")
        }
    }

    func run() async throws {
        try printBlueprintJSON(try await makeBlueprintClient(profileName).updateBlueprint(
            id: id, name: name, description: description, replace: linkOptions.links
        ))
    }
}

struct BlueprintsDelete: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "delete", abstract: "Delete a blueprint (irreversible)")

    @Argument(help: "Blueprint ID")
    var id: String

    @Flag(name: .customLong("yes"), help: "Required. Acknowledge that the blueprint is deleted permanently.")
    var yes: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard yes else { throw ValidationError("blueprints delete removes the blueprint permanently. Re-run with --yes to proceed.") }
    }

    func run() async throws {
        try await makeBlueprintClient(profileName).deleteBlueprint(id: id)
        try printBlueprintJSON(["deleted": id])
    }
}

struct BlueprintsLinks: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "links",
        abstract: "List the IDs a blueprint links for one relationship (\(relationshipNames))"
    )

    @Argument(help: "Blueprint ID")
    var id: String

    @Argument(help: "Relationship: \(relationshipNames)")
    var relationship: BlueprintRelationship

    @Option(name: .customLong("per-page"), help: "IDs per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum IDs to return across all pages")
    var totalLimit: Int?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if let perPage, !(1...1000).contains(perPage) { throw ValidationError("--per-page must be between 1 and 1000") }
        if let totalLimit, totalLimit < 1 { throw ValidationError("--total-limit must be greater than 0") }
    }

    func run() async throws {
        let ids = try await makeBlueprintClient(profileName).listBlueprintLinks(
            id: id, relationship: relationship, perPage: perPage, totalLimit: totalLimit
        )
        FileHandle.standardError.write(Data("Blueprint links \(ids.count) \(relationship.noun).\n".utf8))
        try printBlueprintJSON(ids)
    }
}

struct BlueprintsLink: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "link",
        abstract: "Add apps, configurations, packages, devices, users or user groups to a blueprint"
    )

    @Argument(help: "Blueprint ID")
    var id: String

    @Argument(help: "Relationship: \(relationshipNames)")
    var relationship: BlueprintRelationship

    @Argument(help: "IDs to link (device serial numbers for orgDevices)")
    var ids: [String] = []

    @Option(name: .customLong("ids"), help: "Comma-separated IDs")
    var idList: String?

    @Option(name: .customLong("file"), help: "File with one ID per line or in the first CSV column (- reads stdin)")
    var file: String?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let all = try collectIDs(args: ids, ids: idList, file: file)
        guard !all.isEmpty else { throw ValidationError("No IDs given: pass them as arguments, --ids or --file.") }
        try await makeBlueprintClient(profileName).addBlueprintLinks(id: id, relationship: relationship, ids: all)
        try printBlueprintJSON(BlueprintLinkResult(blueprint: id, relationship: relationship.rawValue, linked: all.count))
    }
}

struct BlueprintsUnlink: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "unlink",
        abstract: "Remove apps, configurations, packages, devices, users or user groups from a blueprint"
    )

    @Argument(help: "Blueprint ID")
    var id: String

    @Argument(help: "Relationship: \(relationshipNames)")
    var relationship: BlueprintRelationship

    @Argument(help: "IDs to unlink (device serial numbers for orgDevices)")
    var ids: [String] = []

    @Option(name: .customLong("ids"), help: "Comma-separated IDs")
    var idList: String?

    @Option(name: .customLong("file"), help: "File with one ID per line or in the first CSV column (- reads stdin)")
    var file: String?

    @Flag(name: .customLong("yes"), help: "Required. Acknowledge that the blueprint stops applying to these resources.")
    var yes: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard yes else { throw ValidationError("blueprints unlink removes these links from the blueprint. Re-run with --yes to proceed.") }
    }

    func run() async throws {
        let all = try collectIDs(args: ids, ids: idList, file: file)
        guard !all.isEmpty else { throw ValidationError("No IDs given: pass them as arguments, --ids or --file.") }
        try await makeBlueprintClient(profileName).removeBlueprintLinks(id: id, relationship: relationship, ids: all)
        try printBlueprintJSON(BlueprintLinkResult(blueprint: id, relationship: relationship.rawValue, unlinked: all.count))
    }
}

private struct BlueprintLinkResult: Encodable {
    let blueprint: String
    let relationship: String
    var linked: Int? = nil
    var unlinked: Int? = nil
}
