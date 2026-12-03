import Foundation

public enum Endpoints {
    public static func base(for scope: String) -> URL {
        switch scope {
        case "business.api":
            return URL(string: "https://api-business.apple.com/")!
        case "school.api":
            return URL(string: "https://api-school.apple.com/")!
        default:
            fatalError("unknown scope")
        }
    }
    case orgDevice(String)              // v1 single device lookup by serial
    case orgDeviceActivities
    case orgDeviceActivity(String)
    case mdmServers
    case mdmServerDevices(String)        // v1 devices assigned to an MDM server
    case appleCare(String)               // API 1.3: AppleCare coverage for a device
    case activationLockStatus(String)    // Activation Lock state and kind for a device
    case auditEvents                     // API 2.0: organization audit events
    case webhooks                        // API 2.8: webhook subscriptions
    case webhook(String)
    case webhookDeliveries(String)       // deliveries made for one webhook
    case webhookRedeliveries             // POST: resend an existing delivery
    case webhookPings                    // POST: send a ping event to a webhook
    case mdmServer(String)               // one device management service
    case mdmDevices                      // devices enrolled in Apple Device Management service
    case mdmDeviceDetails(String)

    public var path: String {
        switch self {
        case .orgDevice(let serial): return "/v1/orgDevices/\(serial)"
        case .orgDeviceActivities: return "/v1/orgDeviceActivities"
        case .orgDeviceActivity(let id): return "/v1/orgDeviceActivities/\(id)"
        case .mdmServers: return "/v1/mdmServers"
        case .mdmServerDevices(let id): return "/v1/mdmServers/\(id)/relationships/devices"
        case .appleCare(let deviceId): return "/v1/orgDevices/\(deviceId)/appleCareCoverage"
        case .activationLockStatus(let serial): return "/v1/orgDevices/\(serial)/activationLockStatus"
        case .auditEvents: return "/v1/auditEvents"
        case .webhooks: return "/v1/webhooks"
        case .webhook(let id): return "/v1/webhooks/\(Self.segment(id))"
        case .webhookDeliveries(let id): return "/v1/webhooks/\(Self.segment(id))/deliveries"
        case .webhookRedeliveries: return "/v1/webhookDeliveries"
        case .webhookPings: return "/v1/webhookPings"
        case .mdmServer(let id): return "/v1/mdmServers/\(Self.segment(id))"
        case .mdmDevices: return "/v1/mdmDevices"
        case .mdmDeviceDetails(let id): return "/v1/mdmDevices/\(Self.segment(id))/details"
        }
    }

    /// Percent-encode an opaque ID for use as one path segment.
    private static func segment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? id
    }
}
