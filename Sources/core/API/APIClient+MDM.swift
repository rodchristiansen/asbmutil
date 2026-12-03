import Foundation

// MARK: - Device management services and enrolled devices

extension APIClient {
    /// Fetch one device management service with every attribute Apple returns.
    /// Served by both the School Manager and Business APIs.
    public func getMdmServer(id: String) async throws -> MdmServerDetail {
        let response: MdmServerDetailResponse = try await send(
            Request(method: .GET, path: Endpoints.mdmServer(id).path, scope: creds.scope, body: nil)
        )
        return MdmServerDetail(from: response.data)
    }

    /// Create a device management service from its server token certificate (Business only).
    public func createMdmServer(
        name: String,
        certificate: MdmServerCertificate,
        enableMdmDisownFlag: Bool? = nil
    ) async throws -> MdmServerDetail {
        try requireBusiness("Creating a device management service", "POST /v1/mdmServers")
        var attributes: [String: Any] = [
            "serverName": name,
            "serverCertificate": certificate.json,
        ]
        if let enableMdmDisownFlag { attributes["enableMdmDisownFlag"] = enableMdmDisownFlag }
        let body: [String: Any] = [
            "data": ["type": "mdmServers", "attributes": attributes] as [String: Any],
        ]
        let response: MdmServerDetailResponse = try await send(
            Request(method: .POST, path: Endpoints.mdmServers.path, scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        return MdmServerDetail(from: response.data)
    }

    /// Update a device management service (Business only). Only the attributes passed are sent;
    /// Apple keeps the rest. `defaultProductFamilies` uses `MdmServerProductFamilies.known`.
    public func updateMdmServer(
        id: String,
        name: String? = nil,
        certificate: MdmServerCertificate? = nil,
        enableMdmDisownFlag: Bool? = nil,
        defaultProductFamilies: [String]? = nil
    ) async throws -> MdmServerDetail {
        try requireBusiness("Updating a device management service", "PATCH /v1/mdmServers/{id}")
        var attributes: [String: Any] = [:]
        if let name { attributes["serverName"] = name }
        if let certificate { attributes["serverCertificate"] = certificate.json }
        if let enableMdmDisownFlag { attributes["enableMdmDisownFlag"] = enableMdmDisownFlag }
        if let defaultProductFamilies { attributes["defaultProductFamilies"] = defaultProductFamilies }
        guard !attributes.isEmpty else {
            throw RuntimeError("updateMdmServer: nothing to change; pass at least one attribute.")
        }
        let body: [String: Any] = [
            "data": ["type": "mdmServers", "id": id, "attributes": attributes] as [String: Any],
        ]
        let response: MdmServerDetailResponse = try await send(
            Request(method: .PATCH, path: Endpoints.mdmServer(id).path, scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        return MdmServerDetail(from: response.data)
    }

    /// Delete a device management service (Business only). Apple refuses while devices are
    /// still assigned to it; unassign them first. Answers 204 No Content.
    public func deleteMdmServer(id: String) async throws {
        try requireBusiness("Deleting a device management service", "DELETE /v1/mdmServers/{id}")
        try await sendExpectingNoContent(method: .DELETE, path: Endpoints.mdmServer(id).path)
    }

    /// List devices enrolled in Apple Device Management service (Business only), following
    /// cursor pagination.
    public func listMdmEnrolledDevices(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [MdmEnrolledDevice] {
        try requireBusiness("Apple Device Management enrolled devices", "GET /v1/mdmDevices")
        var out: [MdmEnrolledDevice] = []
        var cursor: String? = nil
        var page = 0
        let maxPages = 1000
        repeat {
            if page >= maxPages {
                throw RuntimeError("listMdmEnrolledDevices: pagination exceeded \(maxPages) pages; results would be truncated at \(out.count) devices.")
            }
            var pairs: [(String, String)] = []
            if let perPage { pairs.append(("limit", String(perPage))) }
            if let cursor { pairs.append(("cursor", cursor)) }
            let response: MdmEnrolledDevicesResponse = try await send(
                Request(method: .GET, path: Self.path(Endpoints.mdmDevices.path, query: pairs), scope: creds.scope, body: nil)
            )
            out += response.data.map(\.record)
            if let totalLimit, out.count >= totalLimit { return Array(out.prefix(totalLimit)) }
            cursor = response.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: response.links?.next)
            page += 1
        } while cursor != nil
        return out
    }

    /// Management details for one device enrolled in Apple Device Management service (Business only).
    public func getMdmEnrolledDeviceDetails(id: String) async throws -> MdmEnrolledDeviceDetail {
        try requireBusiness("Apple Device Management device details", "GET /v1/mdmDevices/{id}/details")
        let response: MdmEnrolledDeviceDetailResponse = try await send(
            Request(method: .GET, path: Endpoints.mdmDeviceDetails(id).path, scope: creds.scope, body: nil)
        )
        return response.record
    }
}
