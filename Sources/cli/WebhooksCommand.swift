import ArgumentParser
import ASBMUtilCore
import Foundation

// MARK: - webhooks (Apple Business API 2.8)

struct Webhooks: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "webhooks",
        abstract: "Manage webhooks that Apple calls when devices change (Apple Business Manager only, API 2.8)",
        subcommands: [
            WebhooksList.self,
            WebhooksGet.self,
            WebhooksCreate.self,
            WebhooksUpdate.self,
            WebhooksDelete.self,
            WebhooksDeliveries.self,
            WebhooksRedeliver.self,
            WebhooksPing.self,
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

/// Split and check a comma-separated list of event types against Apple's documented values.
private func parseEventTypes(_ raw: String) throws -> [String] {
    let types = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
    guard !types.isEmpty else { throw ValidationError("--events needs at least one event type") }
    let unknown = types.filter { !WebhookEventTypes.known.contains($0) }
    guard unknown.isEmpty else {
        throw ValidationError("Unknown event type(s): \(unknown.joined(separator: ", ")). Known: \(WebhookEventTypes.known.joined(separator: ", "))")
    }
    return types
}

private func checkHTTPSURL(_ url: String) throws {
    guard let comps = URLComponents(string: url), comps.scheme?.lowercased() == "https", comps.host?.isEmpty == false else {
        throw ValidationError("--url must be an https:// URL (got '\(url)')")
    }
}

/// The secret comes from --secret or, to keep it out of shell history, from a file (`-` reads stdin).
private func resolveSecret(secret: String?, secretFile: String?) throws -> String? {
    if let secret { return secret }
    guard let secretFile else { return nil }
    let data: Data
    if secretFile == "-" {
        data = FileHandle.standardInput.readDataToEndOfFile()
    } else {
        data = try Data(contentsOf: URL(fileURLWithPath: secretFile))
    }
    let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { throw ValidationError("--secret-file is empty") }
    return value
}

private let eventTypesHelp = "Comma-separated event types: \(WebhookEventTypes.known.joined(separator: ", "))"

struct WebhooksList: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the organization's webhooks")

    @Option(name: .customLong("per-page"), help: "Webhooks per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum webhooks to return across all pages")
    var totalLimit: Int?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if let perPage, !(1...1000).contains(perPage) { throw ValidationError("--per-page must be between 1 and 1000") }
        if let totalLimit, totalLimit < 1 { throw ValidationError("--total-limit must be greater than 0") }
    }

    func run() async throws {
        let hooks = try await makeClient(profileName).listWebhooks(perPage: perPage, totalLimit: totalLimit)
        FileHandle.standardError.write(Data("Retrieved \(hooks.count) webhook(s).\n".utf8))
        try printPrettyJSON(hooks)
    }
}

struct WebhooksGet: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "get", abstract: "Show one webhook")

    @Argument(help: "Webhook ID")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printPrettyJSON(try await makeClient(profileName).getWebhook(id: id))
    }
}

struct WebhooksCreate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "create", abstract: "Create a webhook")

    @Option(name: .customLong("name"), help: "Webhook name")
    var name: String

    @Option(name: .customLong("url"), help: "HTTPS URL that receives event notifications")
    var url: String

    @Option(name: .customLong("events"), help: ArgumentHelp(stringLiteral: eventTypesHelp))
    var events: String

    @Option(name: .customLong("secret"), help: "Shared secret Apple uses for the webhook. Apple never returns it.")
    var secret: String?

    @Option(name: .customLong("secret-file"), help: "Read the secret from this file instead (- reads stdin)")
    var secretFile: String?

    @Flag(name: .customLong("disabled"), help: "Create the webhook disabled (default: enabled)")
    var disabled: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard (secret != nil) != (secretFile != nil) else {
            throw ValidationError("Specify the secret with either --secret or --secret-file")
        }
        try checkHTTPSURL(url)
        _ = try parseEventTypes(events)
    }

    func run() async throws {
        let hook = try await makeClient(profileName).createWebhook(
            name: name,
            url: url,
            secret: try resolveSecret(secret: secret, secretFile: secretFile)!,
            eventTypes: try parseEventTypes(events),
            enabled: !disabled
        )
        try printPrettyJSON(hook)
    }
}

struct WebhooksUpdate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "update",
        abstract: "Change a webhook; attributes not given keep their current values"
    )

    @Argument(help: "Webhook ID")
    var id: String

    @Option(name: .customLong("name"), help: "New name")
    var name: String?

    @Option(name: .customLong("url"), help: "New HTTPS URL")
    var url: String?

    @Option(name: .customLong("events"), help: ArgumentHelp(stringLiteral: "Replace the subscribed events. " + eventTypesHelp))
    var events: String?

    @Option(name: .customLong("secret"), help: "New shared secret")
    var secret: String?

    @Option(name: .customLong("secret-file"), help: "Read the new secret from this file (- reads stdin)")
    var secretFile: String?

    @Flag(name: .customLong("enable"), help: "Enable the webhook")
    var enable: Bool = false

    @Flag(name: .customLong("disable"), help: "Disable the webhook")
    var disable: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard !(enable && disable) else { throw ValidationError("Use --enable or --disable, not both") }
        guard !(secret != nil && secretFile != nil) else { throw ValidationError("Use --secret or --secret-file, not both") }
        if let url { try checkHTTPSURL(url) }
        if let events { _ = try parseEventTypes(events) }
        guard name != nil || url != nil || events != nil || secret != nil || secretFile != nil || enable || disable else {
            throw ValidationError("Nothing to change: pass at least one of --name, --url, --events, --secret, --secret-file, --enable, --disable")
        }
    }

    func run() async throws {
        let hook = try await makeClient(profileName).updateWebhook(
            id: id,
            name: name,
            url: url,
            secret: try resolveSecret(secret: secret, secretFile: secretFile),
            eventTypes: try events.map(parseEventTypes),
            enabled: enable ? true : (disable ? false : nil)
        )
        try printPrettyJSON(hook)
    }
}

struct WebhooksDelete: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "delete", abstract: "Delete a webhook (irreversible)")

    @Argument(help: "Webhook ID")
    var id: String

    @Flag(name: .customLong("yes"), help: "Required. Acknowledge that the webhook is deleted permanently and stops receiving events.")
    var yes: Bool = false

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        guard yes else { throw ValidationError("webhooks delete removes the webhook permanently. Re-run with --yes to proceed.") }
    }

    func run() async throws {
        try await makeClient(profileName).deleteWebhook(id: id)
        try printPrettyJSON(["deleted": id])
    }
}

struct WebhooksDeliveries: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "deliveries", abstract: "List the deliveries made for a webhook")

    @Argument(help: "Webhook ID")
    var id: String

    @Option(name: .customLong("state"), help: "Only deliveries in this state: SUCCEEDED, FAILED or PENDING")
    var state: String?

    @Option(name: .customLong("since"), help: "Only deliveries created at or after this ISO 8601 UTC time")
    var since: String?

    @Option(name: .customLong("before"), help: "Only deliveries created before this ISO 8601 UTC time")
    var before: String?

    @Flag(name: .customLong("include-event"), help: "Include each delivery's event (type and payload)")
    var includeEvent: Bool = false

    @Option(name: .customLong("per-page"), help: "Deliveries per API request (1-1000; default: API default)")
    var perPage: Int?

    @Option(name: .customLong("total-limit"), help: "Maximum deliveries to return across all pages")
    var totalLimit: Int?

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func validate() throws {
        if let state, !WebhookDeliveryStates.known.contains(state.uppercased()) {
            throw ValidationError("--state must be one of \(WebhookDeliveryStates.known.joined(separator: ", "))")
        }
        if let since, APIClient.parseISO8601(since) == nil {
            throw ValidationError("--since must be an ISO 8601 UTC timestamp, e.g. 2026-11-01T00:00:00Z")
        }
        if let before, APIClient.parseISO8601(before) == nil {
            throw ValidationError("--before must be an ISO 8601 UTC timestamp, e.g. 2026-11-30T23:59:59Z")
        }
        if let perPage, !(1...1000).contains(perPage) { throw ValidationError("--per-page must be between 1 and 1000") }
        if let totalLimit, totalLimit < 1 { throw ValidationError("--total-limit must be greater than 0") }
    }

    func run() async throws {
        let deliveries = try await makeClient(profileName).listWebhookDeliveries(
            webhookId: id,
            state: state?.uppercased(),
            createdAtOrAfter: since,
            createdBefore: before,
            includeEvent: includeEvent,
            perPage: perPage,
            totalLimit: totalLimit
        )
        FileHandle.standardError.write(Data("Retrieved \(deliveries.count) deliver\(deliveries.count == 1 ? "y" : "ies").\n".utf8))
        try printPrettyJSON(deliveries)
    }
}

struct WebhooksRedeliver: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "redeliver", abstract: "Resend an existing delivery")

    @Argument(help: "Delivery ID, from `webhooks deliveries`")
    var deliveryId: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        try printPrettyJSON(try await makeClient(profileName).redeliverWebhookDelivery(deliveryId: deliveryId))
    }
}

struct WebhooksPing: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "ping", abstract: "Send a ping event to test that a webhook receives notifications")

    @Argument(help: "Webhook ID")
    var id: String

    @Option(name: .customLong("profile"), help: "Profile name to use for credentials")
    var profileName: String?

    func run() async throws {
        let pingId = try await makeClient(profileName).pingWebhook(id: id)
        FileHandle.standardError.write(Data("Ping sent. Check its delivery with: asbmutil webhooks deliveries \(id) --include-event\n".utf8))
        try printPrettyJSON(["webhookId": id, "pingId": pingId])
    }
}
