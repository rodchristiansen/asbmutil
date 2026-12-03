import ArgumentParser
import ASBMUtilCore
import Foundation

// MARK: - configurations, apps, packages (Apple Business API)

private func printJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

private func client(_ profileName: String?) async throws -> APIClient {
    try await APIClient(credentials: Creds.load(profileName: profileName), profileName: profileName)
}

private func note(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func checkPaging(perPage: Int?, totalLimit: Int?) throws {
    if let perPage, !(1...1000).contains(perPage) { throw ValidationError("--per-page must be between 1 and 1000") }
    if let totalLimit, totalLimit < 1 { throw ValidationError("--total-limit must be greater than 0") }
}

/// Split and check a comma-separated platform list against Apple's documented values.
/// Accepts the short form too: `macos` → `PLATFORM_MACOS`.
private func parsePlatforms(_ raw: String?) throws -> [String]? {
    guard let raw else { return nil }
    let values = raw.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        .filter { !$0.isEmpty }
        .map { $0.hasPrefix("PLATFORM_") ? $0 : "PLATFORM_" + $0 }
    let unknown = values.filter { !ConfigurationPlatforms.known.contains($0) }
    guard unknown.isEmpty, !values.isEmpty else {
        throw ValidationError("Unknown platform(s): \(unknown.joined(separator: ", ")). Known: \(ConfigurationPlatforms.known.joined(separator: ", "))")
    }
    return values
}

private let platformsHelp = "Comma-separated platforms: macos, ios, tvos, visionos (or PLATFORM_MACOS, …)"

// MARK: configurations

struct Configurations: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "configurations",
        abstract: "Manage configurations, including custom settings profiles (Apple Business Manager only)",
        subcommands: [
            ConfigurationsList.self,
            ConfigurationsGet.self,
            ConfigurationsCreate.self,
            ConfigurationsUpdate.self,
            ConfigurationsDelete.self,
        ]
    )
}

struct ConfigurationsList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's configurations")

    @Option(name: .customLong("per-page"), help: "Configurations per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum configurations to return across all pages")
    var totalLimit: Int?

    @Option(name: .customLong("type"), help: "Show only configurations of this type, e.g. CUSTOM_SETTING")
    var type: String?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws { try checkPaging(perPage: perPage, totalLimit: totalLimit) }

    func run() async throws {
        var items = try await client(profileName).listConfigurations(perPage: perPage, totalLimit: totalLimit)
        if let type { items = items.filter { $0.type?.uppercased() == type.uppercased() } }
        note("Retrieved \(items.count) configuration(s).")
        try printJSON(items)
    }
}

struct ConfigurationsGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one configuration")

    @Argument(help: "Configuration ID")
    var id: String

    @Option(name: .customLong("save-profile"), help: "Write the custom settings profile to this file")
    var saveProfile: String?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let item = try await client(profileName).getConfiguration(id: id)
        if let saveProfile {
            guard let data = item.profileData else {
                throw RuntimeError("Configuration \(id) has no custom settings profile to save.")
            }
            try data.write(to: URL(fileURLWithPath: saveProfile))
            note("Wrote \(data.count) bytes to \(saveProfile).")
        }
        try printJSON(item)
    }
}

struct ConfigurationsCreate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "create",
        abstract: "Create a configuration",
        discussion: "For a custom setting, pass the .mobileconfig or .plist with --profile-file; it is uploaded base64-encoded under its file name."
    )

    @Option(name: .customLong("name"), help: "Configuration name")
    var name: String

    @Option(name: .customLong("type"), help: "Configuration type (default: CUSTOM_SETTING)")
    var type: String = "CUSTOM_SETTING"

    @Option(name: .customLong("platforms"), help: ArgumentHelp(stringLiteral: platformsHelp))
    var platforms: String?

    @Option(name: .customLong("profile-file"), help: "Configuration profile (.mobileconfig or .plist) for a custom setting")
    var profileFile: String?

    @Option(name: .customLong("profile-filename"), help: "File name to record for the profile (default: the file's own name)")
    var profileFilename: String?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard ConfigurationTypes.known.contains(type.uppercased()) else {
            throw ValidationError("Unknown --type '\(type)'. Known: \(ConfigurationTypes.known.joined(separator: ", "))")
        }
        _ = try parsePlatforms(platforms)
        if type.uppercased() == "CUSTOM_SETTING" && profileFile == nil {
            throw ValidationError("A CUSTOM_SETTING configuration needs --profile-file")
        }
    }

    func run() async throws {
        let data = try profileFile.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        let filename = profileFilename ?? profileFile.map { URL(fileURLWithPath: $0).lastPathComponent }
        let item = try await client(profileName).createConfiguration(
            name: name, type: type.uppercased(), platforms: try parsePlatforms(platforms),
            profile: data, profileFilename: filename
        )
        try printJSON(item)
    }
}

struct ConfigurationsUpdate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "update", abstract: "Change a configuration's name, platforms or profile")

    @Argument(help: "Configuration ID")
    var id: String

    @Option(name: .customLong("name"), help: "New name")
    var name: String?

    @Option(name: .customLong("platforms"), help: ArgumentHelp(stringLiteral: platformsHelp))
    var platforms: String?

    @Option(name: .customLong("profile-file"), help: "Replacement configuration profile (.mobileconfig or .plist)")
    var profileFile: String?

    @Option(name: .customLong("profile-filename"), help: "File name to record for the profile (default: the file's own name)")
    var profileFilename: String?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        _ = try parsePlatforms(platforms)
        guard name != nil || platforms != nil || profileFile != nil else {
            throw ValidationError("Pass at least one of --name, --platforms or --profile-file")
        }
    }

    func run() async throws {
        let data = try profileFile.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        let filename = profileFilename ?? profileFile.map { URL(fileURLWithPath: $0).lastPathComponent }
        let item = try await client(profileName).updateConfiguration(
            id: id, name: name, platforms: try parsePlatforms(platforms), profile: data, profileFilename: filename
        )
        try printJSON(item)
    }
}

struct ConfigurationsDelete: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "delete", abstract: "Delete a configuration (irreversible)")

    @Argument(help: "Configuration ID")
    var id: String

    @Flag(name: .customLong("yes"), help: "Required. Acknowledge that the configuration is deleted permanently.")
    var yes: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard yes else { throw ValidationError("configurations delete removes the configuration permanently. Re-run with --yes to proceed.") }
    }

    func run() async throws {
        try await client(profileName).deleteConfiguration(id: id)
        try printJSON(["deleted": id])
    }
}

// MARK: apps

struct Apps: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "apps",
        abstract: "List the organization's apps (Apple Business Manager only)",
        subcommands: [AppsList.self, AppsGet.self]
    )
}

struct AppsList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's apps")

    @Option(name: .customLong("per-page"), help: "Apps per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum apps to return across all pages")
    var totalLimit: Int?

    @Flag(name: .customLong("custom-only"), help: "Show only custom (B2B) apps")
    var customOnly: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws { try checkPaging(perPage: perPage, totalLimit: totalLimit) }

    func run() async throws {
        var items = try await client(profileName).listApps(perPage: perPage, totalLimit: totalLimit)
        if customOnly { items = items.filter { $0.isCustomApp == true } }
        note("Retrieved \(items.count) app(s).")
        try printJSON(items)
    }
}

struct AppsGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one app")

    @Argument(help: "App ID")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printJSON(try await client(profileName).getApp(id: id))
    }
}

// MARK: packages

struct Packages: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "packages",
        abstract: "List the organization's packages (Apple Business Manager only)",
        subcommands: [PackagesList.self, PackagesGet.self]
    )
}

struct PackagesList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's packages")

    @Option(name: .customLong("per-page"), help: "Packages per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum packages to return across all pages")
    var totalLimit: Int?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws { try checkPaging(perPage: perPage, totalLimit: totalLimit) }

    func run() async throws {
        let items = try await client(profileName).listPackages(perPage: perPage, totalLimit: totalLimit)
        note("Retrieved \(items.count) package(s).")
        try printJSON(items)
    }
}

struct PackagesGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one package")

    @Argument(help: "Package ID")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printJSON(try await client(profileName).getPackage(id: id))
    }
}
