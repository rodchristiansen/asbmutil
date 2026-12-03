import SwiftUI
import ASBMUtilCore

// MARK: - Model

@Observable
@MainActor
final class PeopleViewModel {
    enum Kind: String, CaseIterable, Identifiable {
        case users = "Users"
        case groups = "User Groups"
        case units = "Org Units"
        var id: String { rawValue }
    }

    private(set) var users: [OrgUser] = []
    private(set) var groups: [UserGroup] = []
    private(set) var units: [OrganizationalUnit] = []
    private(set) var loaded: Set<Kind> = []
    private(set) var loading: Set<Kind> = []
    private(set) var errors: [Kind: String] = [:]

    /// Member IDs for the group or unit shown in the inspector, keyed by its ID.
    private(set) var members: [String: [String]] = [:]
    private(set) var membersError: String?

    var searchText = ""

    func load(_ kind: Kind, client: APIClient, force: Bool = false) async {
        if !force, loaded.contains(kind) || loading.contains(kind) { return }
        loading.insert(kind)
        errors[kind] = nil
        do {
            switch kind {
            case .users: users = try await client.listUsers(perPage: 1000)
            case .groups: groups = try await client.listUserGroups(perPage: 1000)
            case .units: units = try await client.listOrganizationalUnits(perPage: 1000)
            }
            loaded.insert(kind)
        } catch {
            errors[kind] = error.localizedDescription
        }
        loading.remove(kind)
    }

    func loadMembers(of id: String, kind: Kind, client: APIClient) async {
        guard members[id] == nil else { return }
        membersError = nil
        do {
            switch kind {
            case .groups: members[id] = try await client.listUserGroupMemberIds(groupId: id, perPage: 1000)
            case .units: members[id] = try await client.listOrganizationalUnitMemberIds(ouId: id, perPage: 1000)
            case .users: return
            }
        } catch {
            membersError = error.localizedDescription
        }
    }

    func reset() {
        users = []; groups = []; units = []
        loaded = []; loading = []; errors = [:]
        members = [:]; membersError = nil
    }

    func user(_ id: String) -> OrgUser? { users.first { $0.id == id } }
    func unitName(_ id: String?) -> String {
        guard let id else { return "" }
        return units.first { $0.id == id }?.name ?? id
    }

    var shownUsers: [OrgUser] {
        guard !searchText.isEmpty else { return users }
        return users.filter { u in
            [u.displayName, u.managedAppleAccount, u.email, u.employeeNumber, u.department, u.jobTitle, u.id]
                .contains { ($0 ?? "").localizedCaseInsensitiveContains(searchText) }
        }
    }

    var shownGroups: [UserGroup] {
        guard !searchText.isEmpty else { return groups }
        return groups.filter { [$0.name, $0.id].contains { ($0 ?? "").localizedCaseInsensitiveContains(searchText) } }
    }

    var shownUnits: [OrganizationalUnit] {
        guard !searchText.isEmpty else { return units }
        return units.filter { [$0.name, $0.description, $0.id].contains { ($0 ?? "").localizedCaseInsensitiveContains(searchText) } }
    }
}

private extension OrgUser {
    var sortName: String { displayName }
    var sortAccount: String { managedAppleAccount ?? email ?? "" }
    var sortStatus: String { status ?? "" }
    var sortDepartment: String { department ?? "" }
    var sortJobTitle: String { jobTitle ?? "" }
    var sortEmployeeNumber: String { employeeNumber ?? "" }
}

private extension UserGroup {
    var sortName: String { name ?? "" }
    var sortType: String { type ?? "" }
    var sortMembers: Int { totalMemberCount ?? 0 }
    var sortUpdated: String { updatedDateTime ?? "" }
}

private extension OrganizationalUnit {
    var sortName: String { name ?? "" }
    var sortDescription: String { description ?? "" }
    var sortUpdated: String { updatedDateTime ?? "" }
}

// MARK: - View

struct PeopleView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = PeopleViewModel()
    @AppStorage("people.kind") private var kind: PeopleViewModel.Kind = .users
    @State private var selection: Set<String> = []
    @State private var showingInspector = false
    @State private var checkedTenant = false
    @State private var userSort = [KeyPathComparator(\OrgUser.sortName)]
    @State private var groupSort = [KeyPathComparator(\UserGroup.sortName)]
    @State private var unitSort = [KeyPathComparator(\OrganizationalUnit.sortName)]
    @SceneStorage("people.userColumns") private var userColumns = TableColumnCustomization<OrgUser>()
    @SceneStorage("people.groupColumns") private var groupColumns = TableColumnCustomization<UserGroup>()

    var body: some View {
        content
            .navigationTitle("People")
            .navigationSubtitle(subtitle)
            .searchable(text: $viewModel.searchText, prompt: "Filter \(kind.rawValue.lowercased())")
            .toolbar { toolbar }
            .inspector(isPresented: $showingInspector) {
                inspector.inspectorColumnWidth(min: 320, ideal: 400, max: 560)
            }
            .onChange(of: selection) { _, new in if new.count == 1 { showingInspector = true } }
            .onChange(of: kind) { _, _ in
                selection = []
                load(kind)
            }
            .onChange(of: appViewModel.activeProfile) { _, _ in
                viewModel.reset()
                selection = []
                checkedTenant = false
            }
            .task(id: appViewModel.activeProfile) { await firstLoad() }
    }

    private var subtitle: String {
        guard viewModel.loaded.contains(kind) else { return "" }
        let (shown, total): (Int, Int) = switch kind {
        case .users: (viewModel.shownUsers.count, viewModel.users.count)
        case .groups: (viewModel.shownGroups.count, viewModel.groups.count)
        case .units: (viewModel.shownUnits.count, viewModel.units.count)
        }
        let noun = kind.rawValue.lowercased()
        return shown == total ? "\(total) \(noun)" : "\(shown) of \(total) \(noun)"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if checkedTenant && !appViewModel.isBusinessTenant && appViewModel.apiClient != nil {
            ContentUnavailableView {
                Label("Apple Business Only", systemImage: "building.2")
            } description: {
                Text("Users, user groups and organizational units are part of the Apple Business API. The profile “\(appViewModel.activeProfile)” is an Apple School Manager credential, which doesn’t offer them.")
            }
        } else if let error = viewModel.errors[kind] {
            ContentUnavailableView {
                Label("Couldn’t Load \(kind.rawValue)", systemImage: "exclamationmark.triangle")
            } description: { Text(error) } actions: {
                Button("Try Again") { load(kind, force: true) }
            }
        } else if viewModel.loading.contains(kind) && !viewModel.loaded.contains(kind) {
            ProgressView("Loading \(kind.rawValue.lowercased())…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch kind {
            case .users: usersTable
            case .groups: groupsTable
            case .units: unitsTable
            }
        }
    }

    private var usersTable: some View {
        Table(viewModel.shownUsers.sorted(using: userSort), selection: $selection, sortOrder: $userSort,
              columnCustomization: $userColumns) {
            TableColumn("Name", value: \.sortName) { (u: OrgUser) in Text(u.displayName) }
                .width(min: 120, ideal: 180).customizationID("name")
            TableColumn("Managed Apple Account", value: \.sortAccount) { (u: OrgUser) in
                Text(u.managedAppleAccount ?? u.email ?? "")
            }
            .width(min: 140, ideal: 220).customizationID("account")
            TableColumn("Status", value: \.sortStatus) { (u: OrgUser) in
                if let s = u.status { StatusBadge(status: s) }
            }
            .width(min: 70, ideal: 90).customizationID("status")
            TableColumn("Department", value: \.sortDepartment) { (u: OrgUser) in Text(u.department ?? "") }
                .width(min: 80, ideal: 140).customizationID("department")
            TableColumn("Job Title", value: \.sortJobTitle) { (u: OrgUser) in Text(u.jobTitle ?? "") }
                .width(min: 80, ideal: 140).customizationID("jobTitle").defaultVisibility(.hidden)
            TableColumn("Employee Number", value: \.sortEmployeeNumber) { (u: OrgUser) in
                Text(u.employeeNumber ?? "").monospacedDigit()
            }
            .width(min: 80, ideal: 120).customizationID("employeeNumber").defaultVisibility(.hidden)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let picked = viewModel.users.filter { ids.contains($0.id) }
            Button("Copy") { copy(picked.map { "\($0.displayName)\t\($0.managedAppleAccount ?? "")\t\($0.id)" }.joined(separator: "\n")) }
            Button("Copy as JSON") { copy(json(picked)) }
            if picked.count == 1, let u = picked.first {
                Divider()
                if let account = u.managedAppleAccount { Button("Copy Managed Apple Account") { copy(account) } }
                Button("Copy ID") { copy(u.id) }
            }
        }
        .onCopyCommand {
            let picked = viewModel.users.filter { selection.contains($0.id) }
            return picked.isEmpty ? [] : [NSItemProvider(object: json(picked) as NSString)]
        }
    }

    private var groupsTable: some View {
        Table(viewModel.shownGroups.sorted(using: groupSort), selection: $selection, sortOrder: $groupSort,
              columnCustomization: $groupColumns) {
            TableColumn("Name", value: \.sortName) { (g: UserGroup) in Text(g.name ?? g.id) }
                .width(min: 120, ideal: 200).customizationID("name")
            TableColumn("Type", value: \.sortType) { (g: UserGroup) in Text((g.type ?? "").capitalized) }
                .width(min: 70, ideal: 90).customizationID("type")
            TableColumn("Members", value: \.sortMembers) { (g: UserGroup) in
                Text(g.totalMemberCount.map(String.init) ?? "").monospacedDigit()
            }
            .width(min: 60, ideal: 80).customizationID("members")
            TableColumn("Org Unit") { (g: UserGroup) in Text(viewModel.unitName(g.ouId)) }
                .width(min: 80, ideal: 140).customizationID("ou")
            TableColumn("Updated", value: \.sortUpdated) { (g: UserGroup) in Text(g.updatedDateTime ?? "").monospacedDigit() }
                .width(min: 100, ideal: 160).customizationID("updated")
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let picked = viewModel.groups.filter { ids.contains($0.id) }
            Button("Copy as JSON") { copy(json(picked)) }
            if picked.count == 1, let g = picked.first { Button("Copy ID") { copy(g.id) } }
        }
        .onCopyCommand {
            let picked = viewModel.groups.filter { selection.contains($0.id) }
            return picked.isEmpty ? [] : [NSItemProvider(object: json(picked) as NSString)]
        }
    }

    private var unitsTable: some View {
        Table(viewModel.shownUnits.sorted(using: unitSort), selection: $selection, sortOrder: $unitSort) {
            TableColumn("Name", value: \.sortName) { (o: OrganizationalUnit) in Text(o.name ?? o.id) }
                .width(min: 120, ideal: 200)
            TableColumn("Description", value: \.sortDescription) { (o: OrganizationalUnit) in
                Text(o.description ?? "").foregroundStyle(.secondary)
            }
            .width(min: 120, ideal: 280)
            TableColumn("Updated", value: \.sortUpdated) { (o: OrganizationalUnit) in Text(o.updatedDateTime ?? "").monospacedDigit() }
                .width(min: 100, ideal: 160)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let picked = viewModel.units.filter { ids.contains($0.id) }
            Button("Copy as JSON") { copy(json(picked)) }
            if picked.count == 1, let o = picked.first { Button("Copy ID") { copy(o.id) } }
        }
        .onCopyCommand {
            let picked = viewModel.units.filter { selection.contains($0.id) }
            return picked.isEmpty ? [] : [NSItemProvider(object: json(picked) as NSString)]
        }
    }

    // MARK: Inspector

    @ViewBuilder
    private var inspector: some View {
        if selection.count == 1, let id = selection.first {
            Form {
                switch kind {
                case .users:
                    if let u = viewModel.user(id) { userDetail(u) }
                case .groups:
                    if let g = viewModel.groups.first(where: { $0.id == id }) {
                        Section("User Group") {
                            row("Name", g.name); row("Type", g.type?.capitalized); row("Status", g.status)
                            row("Members", g.totalMemberCount.map(String.init)); row("Org Unit", viewModel.unitName(g.ouId))
                            row("ID", g.id); row("Created", g.createdDateTime); row("Updated", g.updatedDateTime)
                        }
                        membersSection(id)
                    }
                case .units:
                    if let o = viewModel.units.first(where: { $0.id == id }) {
                        Section("Organizational Unit") {
                            row("Name", o.name); row("Description", o.description); row("ID", o.id)
                            row("Created", o.createdDateTime); row("Updated", o.updatedDateTime)
                        }
                        membersSection(id)
                    }
                }
            }
            .formStyle(.grouped)
            .task(id: id) {
                guard kind != .users else { return }
                let k = kind
                run { await viewModel.loadMembers(of: id, kind: k, client: $0) }
            }
        } else {
            ContentUnavailableView(selection.isEmpty ? "No Selection" : "\(selection.count) Selected",
                                   systemImage: "sidebar.right")
        }
    }

    @ViewBuilder
    private func userDetail(_ u: OrgUser) -> some View {
        Section("User") {
            row("Name", u.displayName); row("Managed Apple Account", u.managedAppleAccount); row("Email", u.email)
            if let s = u.status { LabeledContent("Status") { StatusBadge(status: s) } }
            row("External", u.isExternalUser.map { $0 ? "Yes" : "No" })
            row("ID", u.id)
        }
        Section("Work") {
            row("Job Title", u.jobTitle); row("Department", u.department); row("Division", u.division)
            row("Cost Center", u.costCenter); row("Employee Number", u.employeeNumber); row("Start Date", u.startDateTime)
        }
        if let phones = u.phoneNumbers, !phones.isEmpty {
            Section("Phone") {
                ForEach(phones, id: \.self) { p in row((p.type ?? "Phone").capitalized, p.phoneNumber) }
            }
        }
        if let roles = u.roleOuList, !roles.isEmpty {
            Section("Roles") {
                ForEach(roles, id: \.self) { r in row(r.roleName ?? "Role", viewModel.unitName(r.ouId)) }
            }
        }
        Section("Record") { row("Created", u.createdDateTime); row("Updated", u.updatedDateTime) }
    }

    @ViewBuilder
    private func membersSection(_ id: String) -> some View {
        Section("Members") {
            if let error = viewModel.membersError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            } else if let ids = viewModel.members[id] {
                if ids.isEmpty { Text("No members.").foregroundStyle(.secondary) }
                ForEach(ids, id: \.self) { m in
                    let u = viewModel.user(m)
                    VStack(alignment: .leading) {
                        Text(u?.displayName ?? m)
                        if let account = u?.managedAppleAccount {
                            Text(account).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu { Button("Copy ID") { copy(m) } }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(label) { Text(value).textSelection(.enabled) }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Show", selection: $kind) {
                ForEach(PeopleViewModel.Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Users, user groups or organizational units")
        }
        ToolbarItemGroup {
            Button { load(kind, force: true) } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .help("Reload \(kind.rawValue.lowercased()) (⌘R)")
            .disabled(viewModel.loading.contains(kind))

            Button { showingInspector.toggle() } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help("Show or hide the inspector (⌥⌘I)")
        }
    }

    // MARK: Actions

    private func firstLoad() async {
        do { _ = try await appViewModel.ensureConnected() } catch { checkedTenant = false; return }
        checkedTenant = true
        guard appViewModel.isBusinessTenant else { return }
        load(kind)
        // Names for member lists and org-unit columns come from the other lists.
        if kind != .users { load(.users) }
        if kind != .units { load(.units) }
    }

    private func load(_ k: PeopleViewModel.Kind, force: Bool = false) {
        run { await viewModel.load(k, client: $0, force: force) }
    }

    private func run(_ action: @escaping (APIClient) async -> Void) {
        Task {
            do {
                let client = try await appViewModel.ensureConnected()
                guard appViewModel.isBusinessTenant else { checkedTenant = true; return }
                await action(client)
            } catch {
                // Connection failures surface in the sidebar's status and the next load.
            }
        }
    }

    private func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
