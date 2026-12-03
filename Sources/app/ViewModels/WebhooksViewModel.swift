import Foundation
import ASBMUtilCore

@Observable
@MainActor
final class WebhooksViewModel {
    private(set) var webhooks: [Webhook] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var hasLoaded = false

    var searchText = ""

    /// Deliveries for the webhook shown in the inspector.
    private(set) var deliveries: [WebhookDeliveryRecord] = []
    private(set) var deliveriesFor: String?
    private(set) var isLoadingDeliveries = false
    private(set) var deliveriesError: String?
    var deliveryStateFilter: String? = nil

    /// Last result of a ping, redelivery or other action, shown as a status line.
    var actionMessage: String?

    private var deliveriesTask: Task<Void, Never>?

    var displayedWebhooks: [Webhook] {
        guard !searchText.isEmpty else { return webhooks }
        return webhooks.filter { w in
            [w.name, w.url, w.id].contains { ($0 ?? "").localizedCaseInsensitiveContains(searchText) }
                || (w.eventTypes ?? []).contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    func load(client: APIClient) async {
        isLoading = true
        errorMessage = nil
        do {
            webhooks = try await client.listWebhooks()
            hasLoaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func reset() {
        deliveriesTask?.cancel()
        webhooks = []
        deliveries = []
        deliveriesFor = nil
        errorMessage = nil
        deliveriesError = nil
        actionMessage = nil
        hasLoaded = false
    }

    func loadDeliveries(for webhookId: String, client: APIClient) {
        deliveriesTask?.cancel()
        if deliveriesFor != webhookId { deliveries = [] }
        deliveriesFor = webhookId
        isLoadingDeliveries = true
        deliveriesError = nil
        let state = deliveryStateFilter
        deliveriesTask = Task {
            do {
                let result = try await client.listWebhookDeliveries(
                    webhookId: webhookId, state: state, includeEvent: true, perPage: 100, totalLimit: 500
                )
                guard !Task.isCancelled else { return }
                deliveries = result.sorted { ($0.createdDateTime ?? "") > ($1.createdDateTime ?? "") }
            } catch {
                guard !Task.isCancelled else { return }
                deliveriesError = error.localizedDescription
            }
            isLoadingDeliveries = false
        }
    }

    // MARK: - Actions

    func save(_ draft: WebhookDraft, client: APIClient) async throws {
        let events = WebhookEventTypes.known.filter { draft.eventTypes.contains($0) }
        if let id = draft.id {
            let saved = try await client.updateWebhook(
                id: id,
                name: draft.name,
                url: draft.url,
                secret: draft.secret.isEmpty ? nil : draft.secret,
                eventTypes: events,
                enabled: draft.enabled
            )
            replace(saved)
            actionMessage = "Saved “\(saved.name ?? saved.id)”."
        } else {
            let saved = try await client.createWebhook(
                name: draft.name, url: draft.url, secret: draft.secret, eventTypes: events, enabled: draft.enabled
            )
            webhooks.append(saved)
            actionMessage = "Created “\(saved.name ?? saved.id)”."
        }
    }

    func setEnabled(_ enabled: Bool, for webhook: Webhook, client: APIClient) async {
        do {
            replace(try await client.updateWebhook(id: webhook.id, enabled: enabled))
            actionMessage = "\(enabled ? "Enabled" : "Disabled") “\(webhook.name ?? webhook.id)”."
        } catch {
            actionMessage = error.localizedDescription
        }
    }

    func delete(_ targets: [Webhook], client: APIClient) async {
        var failures: [String] = []
        for w in targets {
            do {
                try await client.deleteWebhook(id: w.id)
                webhooks.removeAll { $0.id == w.id }
            } catch {
                failures.append("\(w.name ?? w.id): \(error.localizedDescription)")
            }
        }
        actionMessage = failures.isEmpty
            ? "Deleted \(targets.count == 1 ? "“\(targets[0].name ?? targets[0].id)”" : "\(targets.count) webhooks")."
            : failures.joined(separator: "\n")
    }

    func ping(_ webhook: Webhook, client: APIClient) async {
        do {
            let id = try await client.pingWebhook(id: webhook.id)
            actionMessage = "Ping sent to “\(webhook.name ?? webhook.id)” (\(id))."
            if deliveriesFor == webhook.id { loadDeliveries(for: webhook.id, client: client) }
        } catch {
            actionMessage = error.localizedDescription
        }
    }

    func redeliver(_ delivery: WebhookDeliveryRecord, client: APIClient) async {
        do {
            let new = try await client.redeliverWebhookDelivery(deliveryId: delivery.id)
            actionMessage = "Redelivery queued (\(new.id))."
            if let id = deliveriesFor { loadDeliveries(for: id, client: client) }
        } catch {
            actionMessage = error.localizedDescription
        }
    }

    private func replace(_ webhook: Webhook) {
        if let i = webhooks.firstIndex(where: { $0.id == webhook.id }) {
            webhooks[i] = webhook
        } else {
            webhooks.append(webhook)
        }
    }

    // MARK: - Pasteboard

    static func json(_ webhooks: [Webhook]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(webhooks) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func tsv(_ webhooks: [Webhook]) -> String {
        webhooks.map { w in
            [w.name ?? "", w.url ?? "", (w.enabled ?? false) ? "enabled" : "disabled",
             (w.eventTypes ?? []).joined(separator: ","), w.id].joined(separator: "\t")
        }.joined(separator: "\n")
    }
}

/// Editable copy of a webhook for the create/edit sheet. The secret is write-only: Apple
/// never returns it, so on edit an empty field keeps the current one.
struct WebhookDraft: Identifiable {
    var id: String?
    var name = ""
    var url = "https://"
    var secret = ""
    var eventTypes: Set<String> = Set(WebhookEventTypes.known)
    var enabled = true

    var isNew: Bool { id == nil }

    init() {}

    init(_ webhook: Webhook) {
        id = webhook.id
        name = webhook.name ?? ""
        url = webhook.url ?? ""
        eventTypes = Set(webhook.eventTypes ?? [])
        enabled = webhook.enabled ?? true
    }

    var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a name." }
        guard let u = URL(string: url), u.scheme?.lowercased() == "https", u.host?.isEmpty == false else {
            return "The URL must start with https:// and name a host."
        }
        if isNew && secret.isEmpty { return "Enter a secret; Apple signs each delivery with it." }
        if eventTypes.isEmpty { return "Choose at least one event type." }
        return nil
    }
}

enum WebhookEventTitle {
    static func title(_ raw: String) -> String {
        switch raw {
        case "ORG_DEVICE_ATTRIBUTE_CHANGED": return "Device Attribute Changed"
        case "ORG_DEVICE_ATTRIBUTE_MIGRATION_DETAILS_CHANGED": return "Migration Details Changed"
        case "ORG_DEVICE_RELATIONSHIP_ASSIGNED_SERVER_CHANGED": return "Assigned Server Changed"
        case "ORG_DEVICE_RELATIONSHIP_WARRANTY_CHANGED": return "Warranty Changed"
        default: return raw.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
        }
    }
}
