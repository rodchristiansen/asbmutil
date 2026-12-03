import Foundation

// MARK: - Blueprints (Apple Business API)

extension APIClient {
    /// Most IDs Apple takes in one linkage request; larger lists are sent in chunks.
    static let blueprintLinkageChunk = 1000

    private static func blueprintPath(_ id: String? = nil, _ relationship: BlueprintRelationship? = nil) -> String {
        var p = "/v1/blueprints"
        if let id {
            p += "/" + (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? id)
        }
        if let relationship { p += "/relationships/\(relationship.rawValue)" }
        return p
    }

    /// `include` and per-relationship `limit[...]` query pairs for list and get.
    private static func blueprintIncludePairs(_ include: [BlueprintRelationship], relationshipLimit: Int?) -> [(String, String)] {
        guard !include.isEmpty else { return [] }
        var pairs = [("include", include.map(\.rawValue).joined(separator: ","))]
        if let relationshipLimit {
            pairs += include.map { ("limit[\($0.rawValue)]", String(relationshipLimit)) }
        }
        return pairs
    }

    /// List the organization's blueprints, following cursor pagination.
    ///
    /// `include` asks Apple to return the linked IDs for those relationships, up to
    /// `relationshipLimit` each (Apple's default when nil).
    public func listBlueprints(
        include: [BlueprintRelationship] = [],
        relationshipLimit: Int? = nil,
        perPage: Int? = nil,
        totalLimit: Int? = nil
    ) async throws -> [Blueprint] {
        try requireBusiness("Blueprints", "GET /v1/blueprints")
        var out: [Blueprint] = []
        var cursor: String? = nil
        var page = 0
        let maxPages = 1000
        repeat {
            if page >= maxPages {
                throw RuntimeError("listBlueprints: pagination exceeded \(maxPages) pages; results would be truncated at \(out.count) blueprints.")
            }
            var pairs = Self.blueprintIncludePairs(include, relationshipLimit: relationshipLimit)
            if let perPage { pairs.append(("limit", String(perPage))) }
            if let cursor { pairs.append(("cursor", cursor)) }
            let response: BlueprintsResponse = try await send(
                Request(method: .GET, path: Self.path(Self.blueprintPath(), query: pairs), scope: creds.scope, body: nil)
            )
            out += response.data.map(Blueprint.init(from:))
            if let totalLimit, out.count >= totalLimit { return Array(out.prefix(totalLimit)) }
            cursor = response.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: response.links?.next)
            page += 1
        } while cursor != nil
        return out
    }

    /// Fetch one blueprint by ID, optionally with the IDs of some relationships.
    public func getBlueprint(
        id: String,
        include: [BlueprintRelationship] = [],
        relationshipLimit: Int? = nil
    ) async throws -> Blueprint {
        try requireBusiness("Blueprints", "GET /v1/blueprints/{id}")
        let pairs = Self.blueprintIncludePairs(include, relationshipLimit: relationshipLimit)
        let response: BlueprintResponse = try await send(
            Request(method: .GET, path: Self.path(Self.blueprintPath(id), query: pairs), scope: creds.scope, body: nil)
        )
        return Blueprint(from: response.data)
    }

    /// Create a blueprint, optionally linking resources in the same request.
    public func createBlueprint(
        name: String,
        description: String? = nil,
        links: [BlueprintRelationship: [String]] = [:]
    ) async throws -> Blueprint {
        try requireBusiness("Blueprints", "POST /v1/blueprints")
        var attributes: [String: Any] = ["name": name]
        if let description { attributes["description"] = description }
        var data: [String: Any] = ["type": "blueprints", "attributes": attributes]
        let relationships = Self.blueprintRelationshipsBody(links)
        if !relationships.isEmpty { data["relationships"] = relationships }
        let response: BlueprintResponse = try await send(
            Request(method: .POST, path: Self.blueprintPath(), scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: ["data": data]))
        )
        return Blueprint(from: response.data)
    }

    /// Update a blueprint's name or description. A relationship passed in `replace` has its
    /// linked IDs replaced with exactly that list; relationships not passed are left alone.
    public func updateBlueprint(
        id: String,
        name: String? = nil,
        description: String? = nil,
        replace: [BlueprintRelationship: [String]] = [:]
    ) async throws -> Blueprint {
        try requireBusiness("Blueprints", "PATCH /v1/blueprints/{id}")
        var attributes: [String: Any] = [:]
        if let name { attributes["name"] = name }
        if let description { attributes["description"] = description }
        let relationships = Self.blueprintRelationshipsBody(replace)
        guard !attributes.isEmpty || !relationships.isEmpty else {
            throw RuntimeError("updateBlueprint: nothing to change; pass a name, description or relationship.")
        }
        var data: [String: Any] = ["type": "blueprints", "id": id]
        if !attributes.isEmpty { data["attributes"] = attributes }
        if !relationships.isEmpty { data["relationships"] = relationships }
        let response: BlueprintResponse = try await send(
            Request(method: .PATCH, path: Self.blueprintPath(id), scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: ["data": data]))
        )
        return Blueprint(from: response.data)
    }

    /// Delete a blueprint. Apple answers 204 No Content.
    public func deleteBlueprint(id: String) async throws {
        try requireBusiness("Blueprints", "DELETE /v1/blueprints/{id}")
        try await sendExpectingNoContent(method: .DELETE, path: Self.blueprintPath(id))
    }

    /// List the IDs of one kind of resource linked to a blueprint, following pagination.
    public func listBlueprintLinks(
        id: String,
        relationship: BlueprintRelationship,
        perPage: Int? = nil,
        totalLimit: Int? = nil
    ) async throws -> [String] {
        try requireBusiness("Blueprints", "GET /v1/blueprints/{id}/relationships/\(relationship.rawValue)")
        var out: [String] = []
        var cursor: String? = nil
        var page = 0
        let maxPages = 1000
        repeat {
            if page >= maxPages {
                throw RuntimeError("listBlueprintLinks: pagination exceeded \(maxPages) pages; results would be truncated at \(out.count) IDs.")
            }
            var pairs: [(String, String)] = []
            if let perPage { pairs.append(("limit", String(perPage))) }
            if let cursor { pairs.append(("cursor", cursor)) }
            let response: BlueprintLinkagesResponse = try await send(
                Request(method: .GET, path: Self.path(Self.blueprintPath(id, relationship), query: pairs),
                        scope: creds.scope, body: nil)
            )
            out += response.data.map(\.id)
            if let totalLimit, out.count >= totalLimit { return Array(out.prefix(totalLimit)) }
            cursor = response.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: response.links?.next)
            page += 1
        } while cursor != nil
        return out
    }

    /// Link resources to a blueprint. Apple answers 204 No Content.
    public func addBlueprintLinks(id: String, relationship: BlueprintRelationship, ids: [String]) async throws {
        try requireBusiness("Blueprints", "POST /v1/blueprints/{id}/relationships/\(relationship.rawValue)")
        try await sendBlueprintLinkages(.POST, id: id, relationship: relationship, ids: ids)
    }

    /// Unlink resources from a blueprint. Apple answers 204 No Content.
    public func removeBlueprintLinks(id: String, relationship: BlueprintRelationship, ids: [String]) async throws {
        try requireBusiness("Blueprints", "DELETE /v1/blueprints/{id}/relationships/\(relationship.rawValue)")
        try await sendBlueprintLinkages(.DELETE, id: id, relationship: relationship, ids: ids)
    }

    private func sendBlueprintLinkages(
        _ method: HTTPMethod, id: String, relationship: BlueprintRelationship, ids: [String]
    ) async throws {
        guard !ids.isEmpty else { throw RuntimeError("No \(relationship.noun) IDs given.") }
        var start = 0
        while start < ids.count {
            let chunk = Array(ids[start..<min(start + Self.blueprintLinkageChunk, ids.count)])
            let body: [String: Any] = ["data": chunk.map { ["type": relationship.rawValue, "id": $0] }]
            try await sendExpectingNoContent(
                method: method, path: Self.blueprintPath(id, relationship),
                body: try JSONSerialization.data(withJSONObject: body)
            )
            start += chunk.count
        }
    }

    private static func blueprintRelationshipsBody(_ links: [BlueprintRelationship: [String]]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (rel, ids) in links {
            out[rel.rawValue] = ["data": ids.map { ["type": rel.rawValue, "id": $0] }]
        }
        return out
    }
}
