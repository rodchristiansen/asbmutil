import Foundation

// MARK: - Webhooks (Apple Business API 2.8)

/// Event types a webhook can subscribe to (`WebhookEventType`). Kept as plain strings on the
/// models so a value Apple adds later still decodes; this list is for validation and help text.
public enum WebhookEventTypes {
    public static let known: [String] = [
        "ORG_DEVICE_ATTRIBUTE_CHANGED",
        "ORG_DEVICE_ATTRIBUTE_MIGRATION_DETAILS_CHANGED",
        "ORG_DEVICE_RELATIONSHIP_ASSIGNED_SERVER_CHANGED",
        "ORG_DEVICE_RELATIONSHIP_WARRANTY_CHANGED",
    ]
}

/// Delivery states Apple reports and accepts in `filter[deliveryState]`.
public enum WebhookDeliveryStates {
    public static let known: [String] = ["SUCCEEDED", "FAILED", "PENDING"]
}

/// A webhook, flattened from the JSON:API resource. Apple never returns the secret.
public struct Webhook: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String?
    public let enabled: Bool?
    public let eventTypes: [String]?
    public let url: String?
    public let createdDateTime: String?
    public let updatedDateTime: String?

    init(from resource: WebhookResource) {
        id = resource.id
        name = resource.attributes?.name
        enabled = resource.attributes?.enabled
        eventTypes = resource.attributes?.eventTypes
        url = resource.attributes?.url
        createdDateTime = resource.attributes?.createdDateTime
        updatedDateTime = resource.attributes?.updatedDateTime
    }
}

/// An event a webhook delivery sent, flattened from the included `webhookEvents` resource.
public struct WebhookEventRecord: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let eventType: String?
    public let payload: String?
    public let isPingEvent: Bool?
    public let createdDateTime: String?
}

/// One attempt to deliver an event to a webhook URL, flattened from `webhookDeliveries`.
public struct WebhookDeliveryRecord: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let deliveryState: String?
    public let redelivery: Bool?
    public let createdDateTime: String?
    public let sentDateTime: String?
    public let errorMessage: String?
    public let requestURL: String?
    public let responseStatusCode: Int?
    public let responseBody: String?
    public let eventId: String?
    /// Present when the deliveries were requested with the event included.
    public let event: WebhookEventRecord?

    init(from resource: WebhookDeliveryResource, events: [String: WebhookEventRecord]) {
        let a = resource.attributes
        id = resource.id
        deliveryState = a?.deliveryState
        redelivery = a?.redelivery
        createdDateTime = a?.createdDateTime
        sentDateTime = a?.sentDateTime
        errorMessage = a?.errorMessage
        requestURL = a?.request?.url
        // Apple's reference nests `response` inside `request`, while its field list names it
        // as a sibling attribute; accept either.
        let response = a?.response ?? a?.request?.response
        responseStatusCode = response?.httpStatusCode
        responseBody = response?.body
        eventId = resource.relationships?.event?.data?.id
        event = eventId.flatMap { events[$0] }
    }
}

// MARK: - Wire types

struct WebhookResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let name: String?
        let enabled: Bool?
        let eventTypes: [String]?
        let url: String?
        let createdDateTime: String?
        let updatedDateTime: String?
    }
}

struct WebhookResponse: Decodable, Sendable {
    let data: WebhookResource
}

struct WebhooksResponse: Decodable, Sendable {
    let data: [WebhookResource]
    let links: PagedLinks?
    let meta: Meta?
}

struct PagedLinks: Decodable, Sendable {
    let next: String?
}

struct WebhookDeliveryResource: Decodable, Sendable {
    let id: String
    let attributes: Attributes?
    let relationships: Relationships?

    struct Attributes: Decodable, Sendable {
        let createdDateTime: String?
        let deliveryState: String?
        let errorMessage: String?
        let redelivery: Bool?
        let sentDateTime: String?
        let request: RequestInfo?
        let response: ResponseInfo?
    }

    struct RequestInfo: Decodable, Sendable {
        let url: String?
        let response: ResponseInfo?
    }

    struct ResponseInfo: Decodable, Sendable {
        let httpStatusCode: Int?
        let body: String?
    }

    struct Relationships: Decodable, Sendable {
        let event: EventLink?
        struct EventLink: Decodable, Sendable {
            let data: ResourceRef?
        }
    }
}

struct ResourceRef: Decodable, Sendable {
    let type: String
    let id: String
}

struct WebhookEventResource: Decodable, Sendable {
    let id: String
    let type: String?
    let attributes: Attributes?

    struct Attributes: Decodable, Sendable {
        let eventType: String?
        let payload: String?
        let isPingEvent: Bool?
        let createdDateTime: String?
    }

    var record: WebhookEventRecord {
        WebhookEventRecord(
            id: id,
            eventType: attributes?.eventType,
            payload: attributes?.payload,
            isPingEvent: attributes?.isPingEvent,
            createdDateTime: attributes?.createdDateTime
        )
    }
}

struct WebhookDeliveryResponse: Decodable, Sendable {
    let data: WebhookDeliveryResource
    let included: [WebhookEventResource]?
}

struct WebhookDeliveriesResponse: Decodable, Sendable {
    let data: [WebhookDeliveryResource]
    let included: [WebhookEventResource]?
    let links: PagedLinks?
    let meta: Meta?
}

struct WebhookPingResponse: Decodable, Sendable {
    let data: ResourceRef
}
