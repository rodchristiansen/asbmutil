import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#elseif canImport(Crypto)
import Crypto
#endif

public actor APIClient {
    private var token: Token
    let creds: Credentials
    private let profileName: String
    private let session: URLSession
    /// False keeps the access token in memory only, never touching the stored
    /// credential backend (the Keychain on macOS).
    private let cachesToken: Bool

    // Retry configuration
    private let maxRetries = 3
    private let baseDelaySeconds: Double = 1.0
    private let maxDelaySeconds: Double = 60.0

    /// - Parameter cachesToken: When true (the default), the access token is
    ///   read from and saved to the stored credential backend so later runs
    ///   reuse it. Pass false for a caller that supplies its own credentials
    ///   and must not read or write that store; the token then lives only as
    ///   long as this client.
    public init(credentials: Credentials, profileName: String? = nil, cachesToken: Bool = true) async throws {
        creds = credentials
        self.cachesToken = cachesToken
        self.profileName = profileName ?? (cachesToken ? Keychain.getCurrentProfile() : "default")
        self.session = Self.makeSession(for: credentials.scope)

        // Try to load a cached token first
        if cachesToken, let cached = Keychain.loadToken(profileName: self.profileName), !cached.isExpired {
            token = cached
        } else {
            token = try await Self.fetchToken(creds, session: session)
            if cachesToken { Keychain.saveToken(token, profileName: self.profileName) }
        }
    }

    /// Build a URLSession that respects user-configured proxies.
    ///
    /// Default (no env vars set): URLSession honors the macOS system proxy / PAC.
    /// If `HTTPS_PROXY` (or `HTTP_PROXY`) is set, that proxy is applied to all
    /// requests on this session. `NO_PROXY` is matched against the auth host
    /// (`account.apple.com`) and the scope-specific API host; if every host this
    /// client reaches matches a `NO_PROXY` pattern, the env-var proxy is skipped
    /// and system proxy applies instead.
    private static func makeSession(for scope: String) -> URLSession {
        let cfg = URLSessionConfiguration.default
        #if canImport(Darwin)
        if let proxy = envProxyDictionary(for: scope) {
            cfg.connectionProxyDictionary = proxy
        }
        #endif
        return URLSession(configuration: cfg)
    }

    #if canImport(Darwin)
    private static func envProxyDictionary(for scope: String) -> [AnyHashable: Any]? {
        let env = ProcessInfo.processInfo.environment
        let raw = env["HTTPS_PROXY"] ?? env["https_proxy"]
            ?? env["HTTP_PROXY"] ?? env["http_proxy"]
        guard let raw, !raw.isEmpty else { return nil }

        let proxyString = raw.contains("://") ? raw : "http://\(raw)"
        guard let url = URL(string: proxyString),
              let host = url.host, !host.isEmpty
        else { return nil }

        let bypass = (env["NO_PROXY"] ?? env["no_proxy"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }

        let targets = ["account.apple.com", Endpoints.base(for: scope).host ?? ""]
            .filter { !$0.isEmpty }

        func bypassed(_ host: String) -> Bool {
            let h = host.lowercased()
            return bypass.contains { pattern in
                if pattern == "*" { return true }
                // Accept curl/Docker-style `*.foo`, `.foo`, and bare `foo` as suffix patterns.
                var p = pattern
                if p.hasPrefix("*.") {
                    p = String(p.dropFirst(2))
                } else if p.hasPrefix(".") {
                    p = String(p.dropFirst())
                }
                return h == p || h.hasSuffix("." + p)
            }
        }

        if !targets.isEmpty && targets.allSatisfy(bypassed) {
            return nil
        }

        let port = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
        return [
            kCFNetworkProxiesHTTPSEnable as String: 1,
            kCFNetworkProxiesHTTPSProxy as String: host,
            kCFNetworkProxiesHTTPSPort as String: port,
        ]
    }
    #endif

    private func makeURL(path: String, query: [URLQueryItem] = []) -> URL {
        var comp = URLComponents()
        comp.scheme = "https"
        comp.host   = Endpoints.base(for: creds.scope).host
        comp.path   = path
        comp.queryItems = query.isEmpty ? nil : query
        return comp.url!
    }

    private func fetchOrgDevicesPage(cursor: String?, devicesPerPage: Int? = nil) async throws -> OrgDevicesResponse {
        var query: [URLQueryItem] = []
        if let c = cursor { query.append(URLQueryItem(name: "cursor", value: c)) }
        if let l = devicesPerPage { query.append(URLQueryItem(name: "limit", value: String(l))) }

        let url = makeURL(path: "/v1/orgDevices", query: query)

        let req = Request<OrgDevicesResponse>(
            method: HTTPMethod.GET,
            path: url.path + "?" + (url.query ?? ""),
            scope: creds.scope,
            body: nil)
        return try await send(req)
    }

    /// Caller-supplied hooks for resuming a partially-completed pull.
    ///
    /// `startCursor` and `initialDevices` seed the pagination from a saved checkpoint and
    /// `initialPagesCompleted` carries the cumulative page count forward so callbacks see a
    /// monotonically increasing `pagesCompleted` across resumes. `onPageComplete` runs after
    /// each successful page; it receives only the new page's devices (so the caller can append
    /// to a spool rather than rewriting the full list) along with the running total.
    public struct ResumeHandle: Sendable {
        public let startCursor: String?
        public let initialDevices: [DeviceAttributes]
        public let initialPagesCompleted: Int
        public let onPageComplete: @Sendable (_ cursor: String?, _ newPageDevices: [DeviceAttributes], _ totalDevices: Int, _ pagesCompleted: Int) async throws -> Void

        public init(
            startCursor: String?,
            initialDevices: [DeviceAttributes],
            initialPagesCompleted: Int = 0,
            onPageComplete: @escaping @Sendable (String?, [DeviceAttributes], Int, Int) async throws -> Void
        ) {
            self.startCursor = startCursor
            self.initialDevices = initialDevices
            self.initialPagesCompleted = initialPagesCompleted
            self.onPageComplete = onPageComplete
        }
    }

    public func listDevices(
        devicesPerPage: Int? = nil,
        totalLimit: Int? = nil,
        showPagination: Bool = false,
        resume: ResumeHandle? = nil
    ) async throws -> [DeviceAttributes] {
        var cursor: String? = resume?.startCursor
        var out: [DeviceAttributes] = resume?.initialDevices ?? []
        let initialPagesCompleted = resume?.initialPagesCompleted ?? 0
        var pagesThisRun = 0

        // If a previous run already collected enough devices for our limit, return immediately
        // before issuing any request — the math below would otherwise underflow.
        if let totalLimit, out.count >= totalLimit {
            return Array(out.prefix(totalLimit))
        }

        // Resume state with no cursor means the previous run finished but the state was never
        // cleared. Return what we have and let the caller decide whether to clear it.
        if cursor == nil && resume != nil && !out.isEmpty {
            return out
        }

        repeat {
            let r = try await fetchOrgDevicesPage(cursor: cursor, devicesPerPage: devicesPerPage)
            let pageDeviceCount = r.data.count
            let remainingNeeded = totalLimit.map { max(0, $0 - out.count) }

            // If we have a total limit, only take what we need
            let devicesToTake = if let remaining = remainingNeeded {
                min(pageDeviceCount, remaining)
            } else {
                pageDeviceCount
            }

            let pageDevices = Array(r.data.prefix(devicesToTake))
            let newAttributes = pageDevices.map(\.attributes)
            out += newAttributes
            cursor = r.meta?.paging.nextCursor
            pagesThisRun += 1
            let cumulativePages = initialPagesCompleted + pagesThisRun

            if showPagination {
                let pageSizeInfo = devicesPerPage.map { " (devices per page: \($0))" } ?? ""
                let limitInfo = totalLimit.map { " [limit: \($0)]" } ?? ""
                FileHandle.standardError.write(Data("Page \(cumulativePages): retrieved \(devicesToTake)/\(pageDeviceCount) devices\(pageSizeInfo), total so far: \(out.count)\(limitInfo)\n".utf8))

                if let nextCursor = r.meta?.paging.nextCursor {
                    FileHandle.standardError.write(Data("  Next cursor: \(String(nextCursor.prefix(20)))...\n".utf8))
                } else {
                    FileHandle.standardError.write(Data("  No more pages available\n".utf8))
                }
            } else {
                let pageSizeInfo = devicesPerPage.map { " (devices per page: \($0))" } ?? ""
                FileHandle.standardError.write(Data("Page \(cumulativePages): found \(devicesToTake) devices\(pageSizeInfo), total so far: \(out.count)\n".utf8))
            }

            try await resume?.onPageComplete(cursor, newAttributes, out.count, cumulativePages)

            // Check if we've reached our total limit
            if let totalLimit = totalLimit, out.count >= totalLimit {
                if showPagination {
                    FileHandle.standardError.write(Data("Reached total limit of \(totalLimit) devices\n".utf8))
                }
                break
            }

            // Add a small delay between requests to be respectful to the API
            if cursor != nil {
                try await Task.sleep(nanoseconds: 100_000_000) // 0.1 second
            }
        } while cursor != nil

        if showPagination {
            let limitStatus = totalLimit.map { " (limited to \($0))" } ?? ""
            let totalPages = initialPagesCompleted + pagesThisRun
            FileHandle.standardError.write(Data("Pagination complete: \(out.count) total devices across \(totalPages) pages\(limitStatus)\n".utf8))
        }
        return out
    }

    // MARK: - Pre-flight Device Verification

    /// Check whether a single device exists in the org via `GET /v1/orgDevices/{serial}`.
    ///
    /// Returns `true` on HTTP 200 and `false` on HTTP 404. Any other status throws —
    /// an ambiguous response (auth, server error after retries, etc.) must not be
    /// silently treated as "not found", since that would drop a possibly-valid serial
    /// from an assign/unassign batch.
    public func deviceExists(serialNumber: String) async throws -> Bool {
        try await ensureValidToken()

        let url = URL(string: Endpoints.orgDevice(serialNumber).path, relativeTo: Endpoints.base(for: creds.scope))!
        var urlReq = URLRequest(url: url)
        urlReq.httpMethod = HTTPMethod.GET.rawValue
        urlReq.setValue("Bearer \(token.access_token)", forHTTPHeaderField: "Authorization")
        urlReq.setValue("application/json", forHTTPHeaderField: "Accept")

        let (_, http) = try await performRequestWithRetry(urlReq)
        switch http.statusCode {
        case 200: return true
        case 404: return false
        default: throw RuntimeError("HTTP error \(http.statusCode) while verifying device \(serialNumber)")
        }
    }

    /// Pre-flight a batch of serials, splitting them into devices that exist in the org,
    /// serials Apple reports as not found (HTTP 404), and serials whose status could not be
    /// determined (anything else, after retries).
    ///
    /// Lookups fan out with bounded concurrency, matching `enrichWithAppleCare`: Apple's API
    /// multiplexes over a single HTTP/2 connection per host and drops streams above ~4, so the
    /// default cap is deliberately low. Input order is preserved in each output bucket.
    public func verifyDevices(serials: [String], concurrency: Int = 4) async -> DeviceVerification {
        guard !serials.isEmpty else { return DeviceVerification(found: [], notFound: [], errored: []) }

        let results = await fanOut(serials: serials, concurrency: concurrency) { [self] serial in
            try await self.deviceExists(serialNumber: serial)
        }

        var found: [String] = []
        var notFound: [String] = []
        var errored: [(serial: String, message: String)] = []
        for serial in serials {
            switch results[serial] {
            case .success(true): found.append(serial)
            case .success(false): notFound.append(serial)
            case .failure(let error): errored.append((serial, error.localizedDescription))
            case nil: errored.append((serial, "no result"))
            }
        }
        return DeviceVerification(found: found, notFound: notFound, errored: errored)
    }

    /// Submit an organization device activity (`POST /v1/orgDeviceActivities`).
    ///
    /// `serviceId` is required for the assign/unassign types and ignored for the ones that carry no
    /// server relationship. `mdmMigrationDeadlineDateTime` (ISO 8601) is required for the two
    /// deadline-bearing migration types. The string-typed `activityType` overload below keeps the
    /// original call sites working.
    public func createDeviceActivity(
        type: DeviceActivityType,
        serials: [String],
        serviceId: String? = nil,
        mdmMigrationDeadlineDateTime: String? = nil
    ) async throws -> ActivityDetails {
        struct ActivityResponse: Decodable {
            let data: ActivityData
            struct ActivityData: Decodable {
                let id: String
                let type: String
                let attributes: ActivityAttributes
                struct ActivityAttributes: Decodable {
                    let status: String?
                    let activityType: String?
                    let createdDateTime: String?
                    let updatedDateTime: String?
                }
            }
        }

        if type.requiresMdmServer && serviceId == nil {
            throw RuntimeError("\(type.rawValue) requires a device management service ID.")
        }
        if type.requiresMigrationDeadline && mdmMigrationDeadlineDateTime == nil {
            throw RuntimeError("\(type.rawValue) requires a migration deadline (mdmMigrationDeadlineDateTime).")
        }
        if type.isBusinessOnly && creds.scope == "school.api" {
            throw RuntimeError("\(type.rawValue) is an Apple Business API feature (2.4+) and is not available on Apple School Manager tenants. The credential in use (profile '\(profileName)') is a School Manager account.")
        }

        let devices = serials.map { serial in
            ["type": "orgDevices", "id": serial]
        }

        var attributes: [String: Any] = ["activityType": type.rawValue]
        if let deadline = mdmMigrationDeadlineDateTime, type.requiresMigrationDeadline {
            attributes["activityTypeMetadata"] = ["mdmMigrationDeadlineDateTime": deadline]
        }

        var relationships: [String: Any] = ["devices": ["data": devices]]
        if let serviceId, type.requiresMdmServer {
            relationships["mdmServer"] = ["data": ["type": "mdmServers", "id": serviceId]]
        }

        let requestBody: [String: Any] = [
            "data": [
                "type": "orgDeviceActivities",
                "attributes": attributes,
                "relationships": relationships
            ]
        ]

        let body = try JSONSerialization.data(withJSONObject: requestBody)
        let response: ActivityResponse
        do {
            response = try await send(
                Request(
                    method: .POST,
                    path: Endpoints.orgDeviceActivities.path,
                    scope: creds.scope,
                    body: body
                )
            )
        } catch let error as RuntimeError where type.isMigrationType && creds.scope == "school.api" {
            // Apple lists device management service migration in School Manager API 1.6 (changelog
            // 2026-08-12) but rolls the release out per tenant; until it lands the School host
            // rejects the new activity types. An unknown activityType comes back as 409
            // ENTITY_ERROR.ATTRIBUTE.TYPE (observed live); 400/422 cover other validation shapes.
            // Say so instead of leaving a bare 4xx.
            if let code = error.statusCode, [400, 409, 422].contains(code) {
                throw RuntimeError("\(error.description). \(type.rawValue) is part of Apple School Manager API 1.6, which Apple is still rolling out; this tenant (profile '\(profileName)') may not serve it yet. The same activity works on Apple Business API 2.3+.", statusCode: code)
            }
            throw error
        }

        // Get server details for enhanced response
        var serverDetails: MdmServerWithId? = nil
        if let serviceId, type.requiresMdmServer {
            let servers = try await listMdmServers()
            serverDetails = servers.first { $0.id == serviceId }
        }

        return ActivityDetails(
            id: response.data.id,
            activityType: response.data.attributes.activityType ?? type.rawValue,
            status: response.data.attributes.status ?? "PENDING",
            createdDateTime: response.data.attributes.createdDateTime ?? "",
            updatedDateTime: response.data.attributes.updatedDateTime ?? "",
            deviceCount: serials.count,
            deviceSerials: serials,
            mdmServerName: serverDetails?.serverName,
            mdmServerType: serverDetails?.serverType,
            mdmServerId: type.requiresMdmServer ? serviceId : nil,
            mdmMigrationDeadlineDateTime: type.requiresMigrationDeadline ? mdmMigrationDeadlineDateTime : nil
        )
    }

    /// String-typed overload for the original assign/unassign call sites.
    public func createDeviceActivity(activityType: String, serials: [String], serviceId: String) async throws -> ActivityDetails {
        guard let type = DeviceActivityType(rawValue: activityType) else {
            throw RuntimeError("Unknown activity type '\(activityType)'. Expected one of: \(DeviceActivityType.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return try await createDeviceActivity(type: type, serials: serials, serviceId: serviceId)
    }

    // MARK: - Device Management Service Migration (API 1.6 School / 2.3 Business)

    /// Assign devices to a device management service and schedule a no-erase migration that must
    /// complete by `deadline` (ISO 8601, at most 90 days out). Devices stay enrolled in their current
    /// service until they migrate; Apple prompts users and enforces the deadline on-device.
    public func scheduleMdmMigration(serials: [String], serviceId: String, deadline: String) async throws -> ActivityDetails {
        try await createDeviceActivity(
            type: .assignDevicesWithMdmMigrationDeadline,
            serials: serials,
            serviceId: serviceId,
            mdmMigrationDeadlineDateTime: deadline
        )
    }

    /// Move the deadline of an in-progress migration. Serials with no migration pending are reported
    /// as failures in the activity log rather than rejected up front.
    public func updateMdmMigrationDeadline(serials: [String], deadline: String) async throws -> ActivityDetails {
        try await createDeviceActivity(
            type: .updateMdmMigrationDeadline,
            serials: serials,
            mdmMigrationDeadlineDateTime: deadline
        )
    }

    /// Cancel an in-progress migration for each serial.
    public func cancelMdmMigration(serials: [String]) async throws -> ActivityDetails {
        try await createDeviceActivity(type: .cancelMdmMigration, serials: serials)
    }

    /// Read each serial's migration eligibility, state and deadline from `GET /v1/orgDevices/{serial}`.
    ///
    /// One request per serial, fanned out with bounded concurrency; input order is preserved. A
    /// serial that cannot be read yields a record with `error` set instead of failing the batch.
    public func mdmMigrationStatus(serials: [String], concurrency: Int = 4) async -> [MdmMigrationRecord] {
        let results = await fanOut(serials: serials, concurrency: concurrency) { [self] serial in
            try await self.getDeviceAttributes(serialNumber: serial)
        }

        return serials.map { serial in
            switch results[serial] {
            case .success(let device):
                return MdmMigrationRecord(device: device)
            case .failure(let error):
                return MdmMigrationRecord(serialNumber: serial, isMdmMigrationCapable: nil, mdmMigrationStatus: nil, mdmMigrationDeadlineDateTime: nil, status: nil, deviceManagementServiceId: nil, error: error.localizedDescription)
            case nil:
                return MdmMigrationRecord(serialNumber: serial, isMdmMigrationCapable: nil, mdmMigrationStatus: nil, mdmMigrationDeadlineDateTime: nil, status: nil, deviceManagementServiceId: nil, error: "no result")
            }
        }
    }

    /// Re-read each device and reconcile its migration state against the intended end state.
    ///
    /// `.scheduled(deadline:)` expects an active migration (REQUESTED or STARTED) whose deadline
    /// matches the one submitted; a device that already reports SUCCESS also counts. `.cancelled`
    /// expects no active migration.
    public func confirmMdmMigration(serials: [String], expected: MigrationExpectation, concurrency: Int = 4) async -> MigrationReconciliation {
        let records = await mdmMigrationStatus(serials: serials, concurrency: concurrency)
        var asExpected: [MdmMigrationRecord] = []
        var mismatched: [MdmMigrationRecord] = []
        var errored: [(serial: String, message: String)] = []

        for record in records {
            if let error = record.error {
                errored.append((record.serialNumber, error))
                continue
            }
            let matches: Bool
            switch expected {
            case .scheduled(let deadline):
                let state = MdmMigrationStatus(rawValue: record.mdmMigrationStatus ?? "")
                let stateOK = state?.isActive == true || state == .success
                let deadlineOK = Self.sameInstant(record.mdmMigrationDeadlineDateTime, deadline)
                matches = stateOK && (state == .success || deadlineOK)
            case .cancelled:
                matches = !record.hasActiveMigration
            }
            if matches { asExpected.append(record) } else { mismatched.append(record) }
        }

        return MigrationReconciliation(asExpected: asExpected, mismatched: mismatched, errored: errored)
    }

    /// Compare two ISO 8601 timestamps by instant so `17:00:00Z` and `17:00:00.000Z` agree.
    /// Falls back to string equality when either side doesn't parse.
    private static func sameInstant(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        if let da = parseISO8601(a), let db = parseISO8601(b) {
            return abs(da.timeIntervalSince(db)) < 1
        }
        return a == b
    }

    /// Parse an ISO 8601 timestamp with or without fractional seconds.
    public static func parseISO8601(_ s: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: s)
    }

    // MARK: - Release Devices (API 2.4 Business)

    /// Release devices from the organization. Irreversible: the devices drop out of the org, lose
    /// their enrollment assignment, and are removed from Blueprints and the built-in service.
    /// Apple Business only; School tenants are refused before any request is sent.
    public func releaseDevices(serials: [String]) async throws -> ActivityDetails {
        try await createDeviceActivity(type: .releaseDevices, serials: serials)
    }

    /// Re-read each serial after a release settled. A released device reads back as HTTP 404 or
    /// carries `releasedFromOrgDateTime`; anything else is still present.
    public func confirmRelease(serials: [String], concurrency: Int = 4) async -> ReleaseReconciliation {
        let results = await fanOut(serials: serials, concurrency: concurrency) { [self] serial -> Bool in
            do {
                let device = try await self.getDeviceAttributes(serialNumber: serial)
                return device.releasedFromOrgDateTime != nil
            } catch let error as RuntimeError where error.statusCode == 404 {
                return true
            }
        }

        var released: [String] = []
        var present: [String] = []
        var errored: [(serial: String, message: String)] = []
        for serial in serials {
            switch results[serial] {
            case .success(true): released.append(serial)
            case .success(false): present.append(serial)
            case .failure(let error): errored.append((serial, error.localizedDescription))
            case nil: errored.append((serial, "no result"))
            }
        }
        return ReleaseReconciliation(released: released, stillPresent: present, errored: errored)
    }

    /// List all device activities (assignment history) from the tenant.
    /// The /v1/orgDeviceActivities endpoint returns activity data with relationships.
    public func listActivities() async throws -> [ActivitySummary] {
        struct ActivitiesResponse: Decodable {
            let data: [ActivityData]
            struct ActivityData: Decodable {
                let id: String
                let type: String?
                let attributes: ActivityAttrs
                let relationships: ActivityRelationships?
                struct ActivityAttrs: Decodable {
                    let activityType: String?
                    let status: String?
                    let createdDateTime: String?
                    let updatedDateTime: String?
                    let deviceCount: Int?
                }
                struct ActivityRelationships: Decodable {
                    let mdmServer: ServerRef?
                    let devices: DevicesRef?
                    struct ServerRef: Decodable {
                        let data: ServerData?
                        struct ServerData: Decodable {
                            let id: String
                        }
                    }
                    struct DevicesRef: Decodable {
                        let data: [DeviceRef]?
                        struct DeviceRef: Decodable {
                            let id: String
                        }
                    }
                }
            }
        }

        let response: ActivitiesResponse = try await send(
            Request(
                method: .GET,
                path: Endpoints.orgDeviceActivities.path,
                scope: creds.scope,
                body: nil
            )
        )

        // Resolve server names
        let servers = try await listMdmServers()
        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })

        return response.data.map { item in
            let serverId = item.relationships?.mdmServer?.data?.id ?? ""
            let server = serverMap[serverId]
            let deviceSerials = item.relationships?.devices?.data?.map(\.id) ?? []
            let count = item.attributes.deviceCount ?? deviceSerials.count
            return ActivitySummary(
                id: item.id,
                activityType: item.attributes.activityType ?? "",
                status: item.attributes.status ?? "",
                createdDateTime: item.attributes.createdDateTime ?? "",
                updatedDateTime: item.attributes.updatedDateTime ?? "",
                deviceCount: count,
                deviceSerials: deviceSerials,
                mdmServerName: server?.serverName,
                mdmServerId: serverId
            )
        }
    }

    public func activityStatus(id: String) async throws -> String {
        struct Status: Decodable {
            let data: StatusData
            struct StatusData: Decodable {
                let attributes: StatusAttributes
                struct StatusAttributes: Decodable {
                    let status: String
                }
            }
        }
        let response: Status = try await send(
            Request(
                method: .GET,
                path: Endpoints.orgDeviceActivity(id).path,
                scope: creds.scope,
                body: nil
            )
        )
        return response.data.attributes.status
    }

    /// A device activity is in a terminal state once Apple stops processing it.
    public static func isTerminalActivityStatus(_ status: String) -> Bool {
        switch status.uppercased() {
        case "COMPLETE", "COMPLETED", "FAILED", "ERROR", "STOPPED":
            return true
        default:
            return false
        }
    }

    /// Poll an activity until it reaches a terminal state or the timeout elapses.
    ///
    /// Returns the final status string, or `"TIMEOUT"` if the deadline passed before the
    /// activity settled. `onPoll` fires after each status read so callers can surface progress.
    ///
    /// Both `intervalSeconds` and `timeoutSeconds` must be positive: a zero interval would
    /// busy-loop against the API and a negative one would trap on the `UInt64` sleep conversion.
    public func waitForActivityTerminal(
        id: String,
        intervalSeconds: Int,
        timeoutSeconds: Int,
        onPoll: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard intervalSeconds >= 1 else {
            throw RuntimeError("Poll interval must be at least 1 second (got \(intervalSeconds)).")
        }
        guard timeoutSeconds >= 1 else {
            throw RuntimeError("Poll timeout must be at least 1 second (got \(timeoutSeconds)).")
        }
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline {
            let status = try await activityStatus(id: id)
            onPoll?(status)
            if Self.isTerminalActivityStatus(status) {
                return status
            }
            try await Task.sleep(nanoseconds: UInt64(intervalSeconds) * 1_000_000_000)
        }
        return "TIMEOUT"
    }

    /// Re-query each serial's assigned MDM server and reconcile it against the expected end state.
    ///
    /// `expected: .assigned(serverId)` confirms each device now reports that server; `.unassigned(serverId)`
    /// confirms each device is no longer on that server (it may be unassigned or moved elsewhere). Serials
    /// whose assignment can't be read (after retries) land in `errored` rather than being reported as a
    /// mismatch. Lookups fan out with bounded concurrency; input order is preserved per bucket.
    public func confirmAssignment(
        serials: [String],
        expected: AssignmentExpectation,
        concurrency: Int = 4
    ) async -> AssignmentReconciliation {
        guard !serials.isEmpty else { return AssignmentReconciliation(asExpected: [], mismatched: [], errored: []) }

        let results = await fanOut(serials: serials, concurrency: concurrency) { [self] serial -> String? in
            try await self.getAssignedMdmRaw(deviceId: serial).data?.id
        }

        var asExpected: [String] = []
        var mismatched: [(serial: String, assignedTo: String?)] = []
        var errored: [(serial: String, message: String)] = []
        for serial in serials {
            switch results[serial] {
            case .success(let current):
                let matches: Bool
                switch expected {
                case .assigned(let serverId): matches = (current == serverId)
                case .unassigned(let serverId): matches = (current != serverId)
                }
                if matches {
                    asExpected.append(serial)
                } else {
                    mismatched.append((serial, current))
                }
            case .failure(let error):
                errored.append((serial, error.localizedDescription))
            case nil:
                errored.append((serial, "no result"))
            }
        }
        return AssignmentReconciliation(asExpected: asExpected, mismatched: mismatched, errored: errored)
    }

    public func listMdmServers() async throws -> [MdmServerWithId] {
        let response: MdmServersResponse = try await send(
            Request(
                method: .GET,
                path: Endpoints.mdmServers.path,
                scope: creds.scope,
                body: nil
            )
        )
        return response.data.map { server in
            MdmServerWithId(
                id: server.id,
                serverName: server.attributes.serverName,
                serverType: server.attributes.serverType,
                createdDateTime: server.attributes.createdDateTime,
                updatedDateTime: server.attributes.updatedDateTime
            )
        }
    }

    /// Fetch all device serial numbers assigned to an MDM server (paginated).
    ///
    /// Throws `RuntimeError` if pagination exceeds `maxPages`, rather than silently
    /// returning a truncated list — callers need to know they got incomplete results.
    public func listMdmServerDevices(serverId: String) async throws -> [String] {
        var serials: [String] = []
        var nextURL: String? = Endpoints.mdmServerDevices(serverId).path + "?limit=1000"
        var page = 0
        let maxPages = 50

        while let urlPath = nextURL {
            if page >= maxPages {
                throw RuntimeError("listMdmServerDevices: pagination exceeded \(maxPages) pages for server \(serverId); results would be truncated at \(serials.count) serials.")
            }
            let response: MdmServerDevicesResponse = try await send(
                Request(
                    method: .GET,
                    path: urlPath,
                    scope: creds.scope,
                    body: nil
                )
            )
            serials += response.data.map(\.id)
            nextURL = response.links?.next
            page += 1
        }

        return serials
    }

    /// Raw MDM relationship query -- returns only server ID, no name resolution.
    public func getAssignedMdmRaw(deviceId: String) async throws -> AssignedServerResponse {
        return try await send(
            Request(
                method: .GET,
                path: "/v1/orgDevices/\(deviceId)/relationships/assignedServer",
                scope: creds.scope,
                body: nil
            )
        )
    }

    public func getAssignedMdm(deviceId: String) async throws -> EnhancedAssignedServerResponse {
        let response = try await getAssignedMdmRaw(deviceId: deviceId)

        // If there's no assigned server, return the basic response
        guard let assignedData = response.data else {
            return EnhancedAssignedServerResponse(
                data: nil,
                links: response.links
            )
        }

        // Look up the server details to get the name
        let servers = try await listMdmServers()
        let serverDetails = servers.first { $0.id == assignedData.id }

        return EnhancedAssignedServerResponse(
            data: EnhancedAssignedServerData(
                type: assignedData.type,
                id: assignedData.id,
                serverName: serverDetails?.serverName,
                serverType: serverDetails?.serverType
            ),
            links: response.links
        )
    }

    public func getMdmServerIdByName(_ name: String) async throws -> String {
        let servers = try await listMdmServers()
        guard let server = servers.first(where: { $0.serverName?.lowercased() == name.lowercased() }) else {
            throw RuntimeError("MDM server '\(name)' not found. Available servers: \(servers.compactMap(\.serverName).joined(separator: ", "))")
        }
        return server.id
    }

    // MARK: - Get Device by Serial

    /// Read a single device's attributes by serial number (`GET /v1/orgDevices/{serial}`), with no
    /// AppleCare or assigned-server follow-up calls.
    public func getDeviceAttributes(serialNumber: String) async throws -> DeviceAttributes {
        struct SingleDeviceResponse: Decodable {
            let data: DeviceData
        }
        let response: SingleDeviceResponse = try await send(
            Request(
                method: .GET,
                path: Endpoints.orgDevice(serialNumber).path,
                scope: creds.scope,
                body: nil
            )
        )
        return response.data.attributes
    }

    /// Get a single device's full attributes by serial number
    public func getDevice(serialNumber: String) async throws -> DeviceInfo {
        let attributes = try await getDeviceAttributes(serialNumber: serialNumber)

        // Fetch AppleCare coverage (non-fatal if it fails)
        var coverages: [AppleCareAttributes]? = nil
        do {
            let acResponse = try await getAppleCareCoverage(deviceSerialNumber: serialNumber)
            if !acResponse.coverages.isEmpty {
                coverages = acResponse.coverages
            }
        } catch {
            // Device may not have AppleCare -- that's fine
        }

        // Fetch assigned MDM server (non-fatal if it fails)
        var mdmInfo: AssignedMdmInfo? = nil
        do {
            let mdmResponse = try await getAssignedMdm(deviceId: serialNumber)
            if let data = mdmResponse.data {
                mdmInfo = AssignedMdmInfo(
                    id: data.id,
                    serverName: data.serverName,
                    serverType: data.serverType
                )
            }
        } catch {
            // Device may not be assigned -- that's fine
        }

        return DeviceInfo(
            device: attributes,
            appleCareCoverage: coverages,
            assignedMdm: mdmInfo
        )
    }

    // MARK: - AppleCare Coverage (API 1.3)

    /// Get AppleCare coverage for a device by serial number
    public func getAppleCareCoverage(deviceSerialNumber: String) async throws -> AppleCareCoverage {
        let response: AppleCareResponse = try await send(
            Request(
                method: .GET,
                path: Endpoints.appleCare(deviceSerialNumber).path,
                scope: creds.scope,
                body: nil
            )
        )

        return AppleCareCoverage(
            deviceSerialNumber: deviceSerialNumber,
            coverages: response.data.map(\.attributes)
        )
    }

    // MARK: - Activation Lock Status

    /// Read a device's Activation Lock state and kind
    /// (`GET /v1/orgDevices/{serial}/activationLockStatus`).
    ///
    /// Returns nil when Apple will not report the state: the read fails with a server
    /// error for a device carrying an internal-only lock state. That is "unknown", never
    /// "unlocked", so callers must not read nil as disabled. Other failures throw.
    public func getActivationLockStatus(serialNumber: String) async throws -> ActivationLockStatus? {
        struct Response: Decodable {
            struct DataItem: Decodable {
                struct Attributes: Decodable {
                    let isLocked: Bool?
                    let lockType: String?
                }
                let attributes: Attributes
            }
            let data: DataItem
        }
        do {
            let response: Response = try await send(
                Request(
                    method: .GET,
                    path: Endpoints.activationLockStatus(serialNumber).path,
                    scope: creds.scope,
                    body: nil
                )
            )
            return ActivationLockStatus(
                deviceSerialNumber: serialNumber,
                isLocked: response.data.attributes.isLocked ?? false,
                lockType: response.data.attributes.lockType
            )
        } catch let error as RuntimeError {
            if let status = error.statusCode, (500...599).contains(status) {
                return nil
            }
            throw error
        }
    }

    /// Fan out per-device AppleCare coverage lookups with bounded concurrency.
    ///
    /// Apple's API has no bulk AppleCare endpoint — `/v1/orgDevices/{serial}/appleCareCoverage`
    /// is one serial per call. To enrich a large device list we dispatch a capped number of
    /// concurrent requests; the `send()`/retry path already handles 429s with Retry-After backoff.
    ///
    /// When `retryFailedSequentially` is true (default), serials that exhaust retries in the
    /// parallel pass are retried once more sequentially (concurrency 1). Apple's API uses
    /// HTTP/2 multiplexing over a single TCP connection per host, so higher parallelism means
    /// more server-side stream resets. 4 is the sweet spot for this API.
    public func enrichWithAppleCare(
        devices: [DeviceAttributes],
        concurrency: Int = 4,
        retryFailedSequentially: Bool = true,
        showProgress: Bool = false
    ) async -> [DeviceInfo] {
        guard !devices.isEmpty else { return [] }
        let cap = max(1, min(concurrency, 32))
        let total = devices.count

        if showProgress {
            FileHandle.standardError.write(
                Data("Fetching AppleCare coverage for \(total) devices (concurrency: \(cap))...\n".utf8)
            )
        }

        enum Outcome: Sendable {
            case found([AppleCareAttributes])
            case none
            case failed(String)
        }

        var coverageBySerial: [String: [AppleCareAttributes]] = [:]
        var failedSerials: [String] = []
        var completed = 0

        await withTaskGroup(of: (String, Outcome).self) { group in
            var index = 0

            while index < cap && index < total {
                let serial = devices[index].serialNumber
                group.addTask { [self] in
                    do {
                        let coverage = try await self.getAppleCareCoverage(deviceSerialNumber: serial)
                        return (serial, coverage.coverages.isEmpty ? .none : .found(coverage.coverages))
                    } catch {
                        return (serial, .failed(error.localizedDescription))
                    }
                }
                index += 1
            }

            while let (serial, outcome) = await group.next() {
                switch outcome {
                case .found(let coverages):
                    coverageBySerial[serial] = coverages
                case .none:
                    break
                case .failed(let message):
                    failedSerials.append(serial)
                    if showProgress {
                        FileHandle.standardError.write(
                            Data("  AppleCare lookup failed for \(serial): \(message)\n".utf8)
                        )
                    }
                }
                completed += 1
                if showProgress && (completed % 25 == 0 || completed == total) {
                    FileHandle.standardError.write(
                        Data("  AppleCare: \(completed)/\(total)\n".utf8)
                    )
                }
                if index < total {
                    let next = devices[index].serialNumber
                    group.addTask { [self] in
                        do {
                            let coverage = try await self.getAppleCareCoverage(deviceSerialNumber: next)
                            return (next, coverage.coverages.isEmpty ? .none : .found(coverage.coverages))
                        } catch {
                            return (next, .failed(error.localizedDescription))
                        }
                    }
                    index += 1
                }
            }
        }

        let pass1Covered = coverageBySerial.count
        let pass1Failed = failedSerials.count
        let pass1None = total - pass1Covered - pass1Failed

        if showProgress {
            FileHandle.standardError.write(
                Data("AppleCare pass 1: \(pass1Covered) with coverage, \(pass1None) without, \(pass1Failed) errored\n".utf8)
            )
        }

        var stillFailed: [String] = []
        if retryFailedSequentially && !failedSerials.isEmpty {
            if showProgress {
                FileHandle.standardError.write(
                    Data("AppleCare pass 2: retrying \(failedSerials.count) failed serials sequentially...\n".utf8)
                )
            }
            var recovered = 0
            for (i, serial) in failedSerials.enumerated() {
                do {
                    let coverage = try await getAppleCareCoverage(deviceSerialNumber: serial)
                    if !coverage.coverages.isEmpty {
                        coverageBySerial[serial] = coverage.coverages
                    }
                    recovered += 1
                } catch {
                    stillFailed.append(serial)
                    if showProgress {
                        FileHandle.standardError.write(
                            Data("  AppleCare pass 2 failed for \(serial): \(error.localizedDescription)\n".utf8)
                        )
                    }
                }
                if showProgress && ((i + 1) % 25 == 0 || i + 1 == failedSerials.count) {
                    FileHandle.standardError.write(
                        Data("  AppleCare pass 2: \(i + 1)/\(failedSerials.count)\n".utf8)
                    )
                }
            }
            if showProgress {
                FileHandle.standardError.write(
                    Data("AppleCare pass 2: recovered \(recovered - stillFailed.count), \(stillFailed.count) still errored\n".utf8)
                )
            }
        } else {
            stillFailed = failedSerials
        }

        if showProgress {
            let finalCovered = coverageBySerial.count
            let finalFailed = stillFailed.count
            let finalNone = total - finalCovered - finalFailed
            FileHandle.standardError.write(
                Data("AppleCare final: \(finalCovered) with coverage, \(finalNone) without, \(finalFailed) errored (retries exhausted)\n".utf8)
            )
            if !stillFailed.isEmpty {
                FileHandle.standardError.write(
                    Data("Failed serials: \(stillFailed.joined(separator: ","))\n".utf8)
                )
                FileHandle.standardError.write(
                    Data("Rerun with: asbmutil get-devices-info --serials \(stillFailed.joined(separator: ","))\n".utf8)
                )
            }
        }

        return devices.map { device in
            DeviceInfo(
                device: device,
                appleCareCoverage: coverageBySerial[device.serialNumber],
                assignedMdm: nil
            )
        }
    }

    // MARK: - Audit Events (API 2.0)

    /// Query organization audit events within a time range, following cursor pagination.
    ///
    /// `startTimestamp`/`endTimestamp` are required by Apple and must be ISO8601 UTC (e.g.
    /// `2026-06-01T00:00:00Z`). Apple supports only a single `type`, `subjectId`, and `actorId`
    /// per query, so each is a scalar filter. Pass `type` (e.g. `DEVICE_ASSIGNED_TO_SERVER`) to
    /// scope to one event kind — the basis for migration verification. `eventsPerPage` controls
    /// page size (Apple max 1000); `totalLimit` caps the events returned across all pages.
    public func listAuditEvents(
        startTimestamp: String,
        endTimestamp: String,
        type: String? = nil,
        subjectId: String? = nil,
        actorId: String? = nil,
        eventsPerPage: Int? = nil,
        totalLimit: Int? = nil
    ) async throws -> [AuditEventRecord] {
        // Audit Events is an Apple Business API feature (2.0+). The Apple School Manager API
        // (1.x) does not expose it, so the request 404s ("PATH_ERROR: The resource
        // 'v1/auditEvents' does not exist") on a School tenant. Fail early with a clear message
        // rather than surfacing a confusing not-found from the server.
        guard creds.scope != "school.api" else {
            throw RuntimeError("Audit Events is an Apple Business API feature (2.0+) and is not available on Apple School Manager tenants. The credential in use (profile '\(profileName)') is a School Manager account, so GET /v1/auditEvents returns 404. Use an Apple Business Manager API key to query audit events.")
        }

        var out: [AuditEventRecord] = []
        var cursor: String? = nil
        var page = 0
        let maxPages = 1000

        repeat {
            if page >= maxPages {
                throw RuntimeError("listAuditEvents: pagination exceeded \(maxPages) pages; results would be truncated at \(out.count) events.")
            }
            let path = auditEventsPath(
                start: startTimestamp,
                end: endTimestamp,
                type: type,
                subjectId: subjectId,
                actorId: actorId,
                limit: eventsPerPage,
                cursor: cursor
            )
            let response: AuditEventsResponse = try await send(
                Request(method: .GET, path: path, scope: creds.scope, body: nil)
            )
            out += response.data.map(AuditEventRecord.init(from:))

            if let totalLimit, out.count >= totalLimit {
                return Array(out.prefix(totalLimit))
            }

            cursor = response.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: response.links?.next)
            page += 1
            if cursor != nil {
                try await Task.sleep(nanoseconds: 100_000_000) // 0.1s courtesy delay, matching listDevices
            }
        } while cursor != nil

        return out
    }

    /// Build the `/v1/auditEvents` path with its filter query, fully percent-encoded.
    ///
    /// Both the bracketed filter keys (`filter[startTimestamp]` → `filter%5BstartTimestamp%5D`) and
    /// the values are encoded here. This matters because `send()` re-parses the path with
    /// `URL(string:)`: if that string contains any character it must encode (e.g. a literal `[`),
    /// the parser re-encodes the whole query component — turning our already-encoded `%2B` into
    /// `%252B` (double encoding). Handing it a fully-valid string sidesteps that, and pre-encoding
    /// values keeps cursor tokens with `+`, `/`, or `=` intact (a raw `+` would otherwise reach the
    /// server as a space).
    private func auditEventsPath(
        start: String,
        end: String,
        type: String?,
        subjectId: String?,
        actorId: String?,
        limit: Int?,
        cursor: String?
    ) -> String {
        var pairs: [(String, String)] = [
            ("filter[startTimestamp]", start),
            ("filter[endTimestamp]", end),
        ]
        if let type { pairs.append(("filter[type]", type)) }
        if let subjectId { pairs.append(("filter[subjectId]", subjectId)) }
        if let actorId { pairs.append(("filter[actorId]", actorId)) }
        if let limit { pairs.append(("limit", String(limit))) }
        if let cursor { pairs.append(("cursor", cursor)) }
        return Self.path(Endpoints.auditEvents.path, query: pairs)
    }

    /// Extract the `cursor` query parameter from a paging `links.next` URL, for the deployments
    /// that paginate via `links` rather than `meta.paging.nextCursor`.
    static func cursor(fromNextLink link: String?) -> String? {
        guard let link, let comps = URLComponents(string: link) else { return nil }
        return comps.queryItems?.first(where: { $0.name == "cursor" })?.value
    }

    // MARK: - Webhooks (API 2.8 Business)

    /// Webhooks are an Apple Business API feature (2.8+); the School Manager API has no
    /// `/v1/webhooks`, so fail early with a clear message instead of the server's 404.
    func requireBusiness(_ feature: String, _ path: String) throws {
        guard creds.scope != "school.api" else {
            throw RuntimeError("\(feature) is an Apple Business API feature (2.8+) and is not available on Apple School Manager tenants. The credential in use (profile '\(profileName)') is a School Manager account, so \(path) returns 404.")
        }
    }

    /// List the organization's webhooks, following cursor pagination.
    public func listWebhooks(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [Webhook] {
        try requireBusiness("Webhooks", "GET /v1/webhooks")
        var out: [Webhook] = []
        var cursor: String? = nil
        var page = 0
        let maxPages = 1000
        repeat {
            if page >= maxPages {
                throw RuntimeError("listWebhooks: pagination exceeded \(maxPages) pages; results would be truncated at \(out.count) webhooks.")
            }
            var pairs: [(String, String)] = []
            if let perPage { pairs.append(("limit", String(perPage))) }
            if let cursor { pairs.append(("cursor", cursor)) }
            let response: WebhooksResponse = try await send(
                Request(method: .GET, path: Self.path(Endpoints.webhooks.path, query: pairs), scope: creds.scope, body: nil)
            )
            out += response.data.map(Webhook.init(from:))
            if let totalLimit, out.count >= totalLimit { return Array(out.prefix(totalLimit)) }
            cursor = response.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: response.links?.next)
            page += 1
        } while cursor != nil
        return out
    }

    /// Fetch one webhook by ID.
    public func getWebhook(id: String) async throws -> Webhook {
        try requireBusiness("Webhooks", "GET /v1/webhooks/{id}")
        let response: WebhookResponse = try await send(
            Request(method: .GET, path: Endpoints.webhook(id).path, scope: creds.scope, body: nil)
        )
        return Webhook(from: response.data)
    }

    /// Create a webhook. Apple requires every attribute; the secret is never returned.
    public func createWebhook(
        name: String,
        url: String,
        secret: String,
        eventTypes: [String],
        enabled: Bool = true
    ) async throws -> Webhook {
        try requireBusiness("Webhooks", "POST /v1/webhooks")
        let body: [String: Any] = [
            "data": [
                "type": "webhooks",
                "attributes": [
                    "name": name,
                    "url": url,
                    "secret": secret,
                    "eventTypes": eventTypes,
                    "enabled": enabled,
                ] as [String: Any],
            ] as [String: Any],
        ]
        let response: WebhookResponse = try await send(
            Request(method: .POST, path: Endpoints.webhooks.path, scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        return Webhook(from: response.data)
    }

    /// Update a webhook. Only the attributes passed are sent; Apple keeps the rest.
    public func updateWebhook(
        id: String,
        name: String? = nil,
        url: String? = nil,
        secret: String? = nil,
        eventTypes: [String]? = nil,
        enabled: Bool? = nil
    ) async throws -> Webhook {
        try requireBusiness("Webhooks", "PATCH /v1/webhooks/{id}")
        var attributes: [String: Any] = [:]
        if let name { attributes["name"] = name }
        if let url { attributes["url"] = url }
        if let secret { attributes["secret"] = secret }
        if let eventTypes { attributes["eventTypes"] = eventTypes }
        if let enabled { attributes["enabled"] = enabled }
        guard !attributes.isEmpty else {
            throw RuntimeError("updateWebhook: nothing to change; pass at least one attribute.")
        }
        let body: [String: Any] = [
            "data": ["type": "webhooks", "id": id, "attributes": attributes] as [String: Any],
        ]
        let response: WebhookResponse = try await send(
            Request(method: .PATCH, path: Endpoints.webhook(id).path, scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        return Webhook(from: response.data)
    }

    /// Delete a webhook. Apple answers 204 No Content.
    public func deleteWebhook(id: String) async throws {
        try requireBusiness("Webhooks", "DELETE /v1/webhooks/{id}")
        try await sendExpectingNoContent(method: .DELETE, path: Endpoints.webhook(id).path)
    }

    /// List the deliveries made for one webhook, newest filters first, following pagination.
    ///
    /// `state` is one of `WebhookDeliveryStates.known`. The time bounds are ISO 8601 UTC.
    /// `includeEvent` asks Apple to include each delivery's event (type and payload).
    public func listWebhookDeliveries(
        webhookId: String,
        state: String? = nil,
        createdAtOrAfter: String? = nil,
        createdBefore: String? = nil,
        includeEvent: Bool = false,
        perPage: Int? = nil,
        totalLimit: Int? = nil
    ) async throws -> [WebhookDeliveryRecord] {
        try requireBusiness("Webhooks", "GET /v1/webhooks/{id}/deliveries")
        var out: [WebhookDeliveryRecord] = []
        var cursor: String? = nil
        var page = 0
        let maxPages = 1000
        repeat {
            if page >= maxPages {
                throw RuntimeError("listWebhookDeliveries: pagination exceeded \(maxPages) pages; results would be truncated at \(out.count) deliveries.")
            }
            var pairs: [(String, String)] = []
            if let state { pairs.append(("filter[deliveryState]", state)) }
            if let createdAtOrAfter { pairs.append(("filter[createdDateTimeAtOrAfter]", createdAtOrAfter)) }
            // Apple's parameter name, spelled as documented.
            if let createdBefore { pairs.append(("filter[createdDateTimeAtBefore]", createdBefore)) }
            if includeEvent { pairs.append(("include", "event")) }
            if let perPage { pairs.append(("limit", String(perPage))) }
            if let cursor { pairs.append(("cursor", cursor)) }
            let response: WebhookDeliveriesResponse = try await send(
                Request(method: .GET, path: Self.path(Endpoints.webhookDeliveries(webhookId).path, query: pairs),
                        scope: creds.scope, body: nil)
            )
            let events = Dictionary(
                (response.included ?? []).map { ($0.id, $0.record) },
                uniquingKeysWith: { first, _ in first }
            )
            out += response.data.map { WebhookDeliveryRecord(from: $0, events: events) }
            if let totalLimit, out.count >= totalLimit { return Array(out.prefix(totalLimit)) }
            cursor = response.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: response.links?.next)
            page += 1
        } while cursor != nil
        return out
    }

    /// Resend an existing delivery. Apple creates a new delivery based on it.
    public func redeliverWebhookDelivery(deliveryId: String) async throws -> WebhookDeliveryRecord {
        try requireBusiness("Webhooks", "POST /v1/webhookDeliveries")
        let body: [String: Any] = [
            "data": [
                "type": "webhookDeliveries",
                "relationships": [
                    "template": ["data": ["type": "webhookDeliveries", "id": deliveryId]],
                ],
            ] as [String: Any],
        ]
        let response: WebhookDeliveryResponse = try await send(
            Request(method: .POST, path: Endpoints.webhookRedeliveries.path, scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        let events = Dictionary(
            (response.included ?? []).map { ($0.id, $0.record) },
            uniquingKeysWith: { first, _ in first }
        )
        return WebhookDeliveryRecord(from: response.data, events: events)
    }

    /// Send a ping event to a webhook to test that it receives notifications. Returns the ping ID.
    public func pingWebhook(id: String) async throws -> String {
        try requireBusiness("Webhooks", "POST /v1/webhookPings")
        let body: [String: Any] = [
            "data": [
                "type": "webhookPings",
                "relationships": [
                    "webhook": ["data": ["type": "webhooks", "id": id]],
                ],
            ] as [String: Any],
        ]
        let response: WebhookPingResponse = try await send(
            Request(method: .POST, path: Endpoints.webhookPings.path, scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        return response.data.id
    }

    /// Append a fully percent-encoded query to a path. See `auditEventsPath` for why both the
    /// bracketed keys and the values are encoded before `send()` re-parses the string.
    static func path(_ base: String, query pairs: [(String, String)]) -> String {
        guard !pairs.isEmpty else { return base }
        let valueAllowed = CharacterSet.urlQueryAllowed.subtracting(.init(charactersIn: "+&=?#[]/"))
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: valueAllowed) ?? s }
        func encKey(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        return base + "?" + pairs.map { "\(encKey($0.0))=\(enc($0.1))" }.joined(separator: "&")
    }

    /// Send a request whose success answer has no body (204 No Content).
    func sendExpectingNoContent(method: HTTPMethod, path: String, body: Data? = nil) async throws {
        try await ensureValidToken()
        let url = URL(string: path, relativeTo: Endpoints.base(for: creds.scope))!
        var urlReq = URLRequest(url: url)
        urlReq.httpMethod = method.rawValue
        if let body {
            urlReq.httpBody = body
            urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        urlReq.setValue("Bearer \(token.access_token)", forHTTPHeaderField: "Authorization")
        urlReq.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, http) = try await performRequestWithRetry(urlReq)
        if (200..<300).contains(http.statusCode) { return }
        FileHandle.standardError.write(Data("HTTP \(http.statusCode)\n".utf8))
        FileHandle.standardError.write(data)
        FileHandle.standardError.write(Data("\n".utf8))
        throw RuntimeError("HTTP error \(http.statusCode)", statusCode: http.statusCode)
    }

    /// Refresh the access token if the cached one has expired.
    private func ensureValidToken() async throws {
        if token.isExpired {
            token = try await Self.fetchToken(creds, session: session)
            if cachesToken { Keychain.saveToken(token, profileName: profileName) }
        }
    }

    public func send<T: Decodable>(_ req: Request<T>) async throws -> T {
        try await ensureValidToken()

        let url: URL = req.path.hasPrefix("https://")
            ? URL(string: req.path)!
            : URL(string: req.path, relativeTo: Endpoints.base(for: creds.scope))!

        var urlReq = URLRequest(url: url)
        urlReq.httpMethod = req.method.rawValue
        urlReq.httpBody = req.body
        urlReq.setValue("Bearer \(token.access_token)", forHTTPHeaderField: "Authorization")
        urlReq.setValue("application/json", forHTTPHeaderField: "Accept")

        // Set Content-Type for requests with body
        if req.body != nil {
            urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, http) = try await performRequestWithRetry(urlReq)

        // Handle successful responses
        if http.statusCode == 200 || http.statusCode == 201 {
            return try JSONDecoder().decode(T.self, from: data)
        }

        // Non-retryable error - print diagnostic and throw
        FileHandle.standardError.write(
            Data("HTTP \(http.statusCode)\n".utf8)
        )
        FileHandle.standardError.write(data)
        FileHandle.standardError.write(Data("\n".utf8))
        throw RuntimeError("HTTP error \(http.statusCode)", statusCode: http.statusCode)
    }

    /// Execute a request with retry/backoff and return the final response.
    ///
    /// Retries 429/5xx/408 and transient network errors per the retry policy, then
    /// returns the last `(data, response)` pair for any other status — including 4xx —
    /// without throwing, so callers can branch on the status code (e.g. treat 404 as
    /// "not found" rather than an error). Throws only on network failure or once
    /// retries are exhausted.
    private func performRequestWithRetry(_ urlReq: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error?

        for attempt in 0...maxRetries {
            do {
                let (data, resp) = try await session.data(for: urlReq)
                guard let http = resp as? HTTPURLResponse else {
                    throw RuntimeError("Invalid response type")
                }

                // Handle 429 (Rate Limited) and other retryable errors
                if shouldRetry(statusCode: http.statusCode, attempt: attempt) {
                    let delay = calculateBackoffDelay(attempt: attempt, response: http)

                    FileHandle.standardError.write(
                        Data("HTTP \(http.statusCode) - Retrying in \(String(format: "%.1f", delay))s (attempt \(attempt + 1)/\(maxRetries + 1))\n".utf8)
                    )

                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    continue
                }

                return (data, http)

            } catch {
                lastError = error

                // Don't retry on decoding errors or other non-network errors
                if !isNetworkError(error) || attempt == maxRetries {
                    throw error
                }

                let delay = calculateBackoffDelay(attempt: attempt, response: nil)
                FileHandle.standardError.write(
                    Data("Network error - Retrying in \(String(format: "%.1f", delay))s (attempt \(attempt + 1)/\(maxRetries + 1)): \(error.localizedDescription)\n".utf8)
                )

                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }

        throw lastError ?? RuntimeError("All retry attempts failed")
    }

    private func shouldRetry(statusCode: Int, attempt: Int) -> Bool {
        guard attempt < maxRetries else { return false }

        switch statusCode {
        case 429: // Rate Limited
            return true
        case 500...599: // Server errors
            return true
        case 408: // Request Timeout
            return true
        default:
            return false
        }
    }

    private func calculateBackoffDelay(attempt: Int, response: HTTPURLResponse?) -> Double {
        // Check for Retry-After header in 429 responses
        if let response = response,
           response.statusCode == 429,
           let retryAfterString = response.value(forHTTPHeaderField: "Retry-After"),
           let retryAfter = Double(retryAfterString) {
            return min(retryAfter, maxDelaySeconds)
        }

        // Exponential backoff: baseDelay * 2^attempt with jitter
        let exponentialDelay = baseDelaySeconds * pow(2.0, Double(attempt))
        let jitter = Double.random(in: 0.8...1.2) // +/-20% jitter
        let delay = exponentialDelay * jitter

        return min(delay, maxDelaySeconds)
    }

    /// Whether an error is a transport-level failure worth retrying on a fresh connection.
    ///
    /// Besides the obvious connectivity codes, this covers HTTP/2 stream failures. On Linux,
    /// URLSession rides libcurl and multiplexes concurrent requests over one HTTP/2 connection;
    /// when a stream dies (`PROTOCOL_ERROR`, or the server sending a `transfer-encoding: chunked`
    /// header that HTTP/2 forbids) every stream in flight on that connection fails with it. Those
    /// surface as `URLError` codes that are not network codes, or as foreign error types with the
    /// curl message in the description, so match on both. A retry after backoff lands on a new
    /// connection.
    private func isNetworkError(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet,
                 .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed,
                 .badServerResponse, .cannotParseResponse, .unknown:
                return true
            default:
                break
            }
        }
        let text = "\(error) \(error.localizedDescription)"
        let markers = ["HTTP/2", "PROTOCOL_ERROR", "Invalid HTTP header", "stream", "connection reset", "Connection reset", "Empty reply", "transfer closed"]
        return markers.contains { text.contains($0) }
    }

    // MARK: - Fan-out helper

    /// Run `operation` once per distinct serial with bounded concurrency, then retry any serial
    /// that failed, sequentially, before reporting it as an error.
    ///
    /// Two passes because a single transport failure can take down every request sharing a
    /// connection (see `isNetworkError`); the per-request retry inside `send` handles most of it,
    /// and the sequential pass mops up the rest on a quiet connection. Results are keyed by
    /// serial; callers walk their own input order so duplicates and ordering are preserved.
    private func fanOut<T: Sendable>(
        serials: [String],
        concurrency: Int,
        retryFailedSequentially: Bool = true,
        operation: @escaping @Sendable (String) async throws -> T
    ) async -> [String: Result<T, Error>] {
        var uniqueSerials: [String] = []
        var seen = Set<String>()
        for serial in serials where seen.insert(serial).inserted {
            uniqueSerials.append(serial)
        }
        guard !uniqueSerials.isEmpty else { return [:] }
        let cap = max(1, min(concurrency, 32))
        let total = uniqueSerials.count

        var results: [String: Result<T, Error>] = [:]

        await withTaskGroup(of: (String, Result<T, Error>).self) { group in
            var index = 0
            func enqueue(_ serial: String) {
                group.addTask {
                    do {
                        return (serial, .success(try await operation(serial)))
                    } catch {
                        return (serial, .failure(error))
                    }
                }
            }
            while index < cap && index < total {
                enqueue(uniqueSerials[index])
                index += 1
            }
            while let (serial, result) = await group.next() {
                results[serial] = result
                if index < total {
                    enqueue(uniqueSerials[index])
                    index += 1
                }
            }
        }

        guard retryFailedSequentially else { return results }

        let failed = uniqueSerials.filter {
            if case .failure(let error) = results[$0] { return isNetworkError(error) }
            return false
        }
        for serial in failed {
            do {
                results[serial] = .success(try await operation(serial))
            } catch {
                results[serial] = .failure(error)
            }
        }
        return results
    }

    private static func fetchToken(_ c: Credentials,
                                session: URLSession) async throws -> Token {

        let jwt = try makeJWT(c)
        let allowed = CharacterSet.urlQueryAllowed.subtracting(.init(charactersIn: "+&="))
        let params: [(String,String)] = [
            ("grant_type", "client_credentials"),
            ("client_id",  c.clientId),
            ("client_assertion_type",
             "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"),
            ("client_assertion", jwt),
            ("scope", c.scope)
        ]

        let query = params
            .map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&")

        var components = URLComponents(
            string: "https://account.apple.com/auth/oauth2/v2/token"
        )!
        components.percentEncodedQuery = query

        var req = URLRequest(url: components.url!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded",
                     forHTTPHeaderField: "Content-Type")

        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        if http?.statusCode != 200 {
            FileHandle.standardError.write(Data("TOKEN-URL -> \(req.url!.absoluteString)\n".utf8))
            FileHandle.standardError.write(data)   // Apple's JSON
            FileHandle.standardError.write(Data("\n".utf8))
            throw RuntimeError("authentication failed -- HTTP \(http?.statusCode ?? 0)")
        }
        return try JSONDecoder().decode(Token.self, from: data)
    }

    private static func makeJWT(_ c: Credentials) throws -> String {
        let header = ["alg": "ES256", "kid": c.keyId, "typ": "JWT"]
        let now    = Int(Date().timeIntervalSince1970)
        let claims: [String: Any] = [
            "iss": c.clientId,
            "sub": c.clientId,
            "aud": "https://account.apple.com/auth/oauth2/v2/token",
            "iat": now,
            "exp": now + 1_200,
            "jti": UUID().uuidString
        ]

        func b64url(_ o: Any) throws -> String {
            let d = try JSONSerialization.data(withJSONObject: o)
            return d.base64EncodedString()
                    .replacingOccurrences(of: "=", with: "")
                    .replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_")
        }

        let header64 = try b64url(header)
        let claims64 = try b64url(claims)
        let unsigned = header64 + "." + claims64

        let key = try makeKey(from: c.privateKeyPEM)
        let sig = try key.signature(for: Data(unsigned.utf8))
                        .rawRepresentation

        let sig64 = Data(sig).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")

        return unsigned + "." + sig64
    }
}

#if canImport(CryptoKit)
import CryptoKit
#elseif canImport(Crypto)
import Crypto
#endif

private func makeKey(from pem: String) throws -> P256.Signing.PrivateKey {
    let clean = pem.trimmingCharacters(in: .whitespacesAndNewlines)
    do {                                        // try PKCS#8 first
        return try P256.Signing.PrivateKey(pemRepresentation: clean)
    } catch {
        guard clean.contains("BEGIN EC PRIVATE KEY") else { throw error }
        // fall back: convert SEC-1 -> PKCS#8 via /usr/bin/openssl
        guard let pkcs8 = try convertSEC1toPKCS8(clean) else { throw error }
        return try P256.Signing.PrivateKey(pemRepresentation: pkcs8)
    }
}

private func convertSEC1toPKCS8(_ sec1: String) throws -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
    p.arguments = ["pkcs8", "-topk8", "-nocrypt", "-inform", "PEM", "-outform", "PEM"]
    let inPipe = Pipe();  p.standardInput  = inPipe
    let outPipe = Pipe(); p.standardOutput = outPipe
    try p.run()
    inPipe.fileHandleForWriting.write(Data(sec1.utf8))
    inPipe.fileHandleForWriting.closeFile()
    let pkcs8 = try outPipe.fileHandleForReading.readToEnd().flatMap { String(data: $0, encoding: .utf8) }
    p.waitUntilExit()
    return p.terminationStatus == 0 ? pkcs8 : nil
}
