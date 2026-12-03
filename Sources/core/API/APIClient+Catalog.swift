import Foundation

// MARK: - Configurations, apps and packages (Apple Business API)

private enum CatalogPath {
    static let configurations = "/v1/configurations"
    static let apps = "/v1/apps"
    static let packages = "/v1/packages"

    static func item(_ base: String, _ id: String) -> String {
        let segment = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? id
        return "\(base)/\(segment)"
    }
}

extension APIClient {
    // MARK: Configurations

    /// List the organization's configurations, following cursor pagination.
    public func listConfigurations(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [Configuration] {
        try requireBusiness("Configurations", "GET /v1/configurations")
        let resources: [ConfigurationResource] = try await collectPages(
            CatalogPath.configurations, perPage: perPage, totalLimit: totalLimit, label: "listConfigurations"
        ) { (r: ConfigurationsResponse) in (r.data, r.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: r.links?.next)) }
        return resources.map(Configuration.init(from:))
    }

    /// Fetch one configuration by ID.
    public func getConfiguration(id: String) async throws -> Configuration {
        try requireBusiness("Configurations", "GET /v1/configurations/{id}")
        let r: ConfigurationResponse = try await send(
            Request(method: .GET, path: CatalogPath.item(CatalogPath.configurations, id), scope: creds.scope, body: nil)
        )
        return Configuration(from: r.data)
    }

    /// Create a configuration. `profile` is the raw .plist / .mobileconfig bytes for a custom
    /// setting; Apple takes it base64-encoded with its filename.
    public func createConfiguration(
        name: String,
        type: String,
        platforms: [String]? = nil,
        profile: Data? = nil,
        profileFilename: String? = nil
    ) async throws -> Configuration {
        try requireBusiness("Configurations", "POST /v1/configurations")
        var attributes: [String: Any] = ["name": name, "type": type]
        if let platforms { attributes["configuredForPlatforms"] = platforms }
        if let custom = Self.customSettings(profile: profile, filename: profileFilename) {
            attributes["customSettingsValues"] = custom
        }
        let body: [String: Any] = ["data": ["type": "configurations", "attributes": attributes] as [String: Any]]
        let r: ConfigurationResponse = try await send(
            Request(method: .POST, path: CatalogPath.configurations, scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        return Configuration(from: r.data)
    }

    /// Update a configuration. Only the attributes passed are sent; Apple keeps the rest.
    public func updateConfiguration(
        id: String,
        name: String? = nil,
        platforms: [String]? = nil,
        profile: Data? = nil,
        profileFilename: String? = nil
    ) async throws -> Configuration {
        try requireBusiness("Configurations", "PATCH /v1/configurations/{id}")
        var attributes: [String: Any] = [:]
        if let name { attributes["name"] = name }
        if let platforms { attributes["configuredForPlatforms"] = platforms }
        if let custom = Self.customSettings(profile: profile, filename: profileFilename) {
            attributes["customSettingsValues"] = custom
        }
        guard !attributes.isEmpty else {
            throw RuntimeError("updateConfiguration: nothing to change; pass at least one attribute.")
        }
        let body: [String: Any] = [
            "data": ["type": "configurations", "id": id, "attributes": attributes] as [String: Any],
        ]
        let r: ConfigurationResponse = try await send(
            Request(method: .PATCH, path: CatalogPath.item(CatalogPath.configurations, id), scope: creds.scope,
                    body: try JSONSerialization.data(withJSONObject: body))
        )
        return Configuration(from: r.data)
    }

    /// Delete a configuration. Apple answers 204 No Content.
    public func deleteConfiguration(id: String) async throws {
        try requireBusiness("Configurations", "DELETE /v1/configurations/{id}")
        try await sendExpectingNoContent(method: .DELETE, path: CatalogPath.item(CatalogPath.configurations, id))
    }

    // MARK: Apps

    /// List the organization's apps, following cursor pagination.
    public func listApps(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [BusinessApp] {
        try requireBusiness("Apps", "GET /v1/apps")
        let resources: [AppResource] = try await collectPages(
            CatalogPath.apps, perPage: perPage, totalLimit: totalLimit, label: "listApps"
        ) { (r: AppsResponse) in (r.data, r.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: r.links?.next)) }
        return resources.map(BusinessApp.init(from:))
    }

    /// Fetch one app by ID.
    public func getApp(id: String) async throws -> BusinessApp {
        try requireBusiness("Apps", "GET /v1/apps/{id}")
        let r: AppResponse = try await send(
            Request(method: .GET, path: CatalogPath.item(CatalogPath.apps, id), scope: creds.scope, body: nil)
        )
        return BusinessApp(from: r.data)
    }

    // MARK: Packages

    /// List the organization's packages, following cursor pagination.
    public func listPackages(perPage: Int? = nil, totalLimit: Int? = nil) async throws -> [BusinessPackage] {
        try requireBusiness("Packages", "GET /v1/packages")
        let resources: [PackageResource] = try await collectPages(
            CatalogPath.packages, perPage: perPage, totalLimit: totalLimit, label: "listPackages"
        ) { (r: PackagesResponse) in (r.data, r.meta?.paging.nextCursor ?? Self.cursor(fromNextLink: r.links?.next)) }
        return resources.map(BusinessPackage.init(from:))
    }

    /// Fetch one package by ID.
    public func getPackage(id: String) async throws -> BusinessPackage {
        try requireBusiness("Packages", "GET /v1/packages/{id}")
        let r: PackageResponse = try await send(
            Request(method: .GET, path: CatalogPath.item(CatalogPath.packages, id), scope: creds.scope, body: nil)
        )
        return BusinessPackage(from: r.data)
    }

    // MARK: Helpers

    private static func customSettings(profile: Data?, filename: String?) -> [String: Any]? {
        guard profile != nil || filename != nil else { return nil }
        var values: [String: Any] = [:]
        if let profile { values["configurationProfile"] = profile.base64EncodedString() }
        if let filename { values["filename"] = filename }
        return values
    }

    /// Follow cursor pagination on a list endpoint, stopping at `totalLimit`.
    private func collectPages<Response: Decodable, Item>(
        _ base: String,
        perPage: Int?,
        totalLimit: Int?,
        label: String,
        page extract: (Response) -> ([Item], String?)
    ) async throws -> [Item] {
        var out: [Item] = []
        var cursor: String? = nil
        var page = 0
        let maxPages = 1000
        repeat {
            if page >= maxPages {
                throw RuntimeError("\(label): pagination exceeded \(maxPages) pages; results would be truncated at \(out.count) items.")
            }
            var pairs: [(String, String)] = []
            if let perPage { pairs.append(("limit", String(perPage))) }
            if let cursor { pairs.append(("cursor", cursor)) }
            let response: Response = try await send(
                Request(method: .GET, path: Self.path(base, query: pairs), scope: creds.scope, body: nil)
            )
            let (items, next) = extract(response)
            out += items
            if let totalLimit, out.count >= totalLimit { return Array(out.prefix(totalLimit)) }
            cursor = next
            page += 1
        } while cursor != nil
        return out
    }
}
