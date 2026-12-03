import SwiftUI
import UniformTypeIdentifiers
import ASBMUtilCore

struct MDMServerListView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = MDMServersViewModel()
    @State private var selectedServerID: String?
    @State private var showingDetail = false
    @State private var editor: ServerEditorDraft?
    @State private var pendingDelete: MdmServerWithId?
    @State private var actionError: String?

    private var selectedServer: MdmServerWithId? {
        viewModel.servers.first { $0.id == selectedServerID }
    }

    var body: some View {
        mainContent
            .navigationTitle("Servers (\(viewModel.servers.count))")
            .toolbar {
                ToolbarItem {
                    Button { editor = ServerEditorDraft() } label: {
                        Label("New Server", systemImage: "plus")
                    }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .help(appViewModel.isBusinessTenant
                          ? "Create a device management service (⇧⌘N)"
                          : "Creating servers needs an Apple Business Manager profile")
                    .disabled(!appViewModel.isBusinessTenant)
                }
                ToolbarItem {
                    Button {
                        Task { await loadServers() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Reload servers (⌘R)")
                }
            }
            .sheet(item: $editor) { draft in
                ServerEditorView(draft: draft) { saved in
                    let client = try await appViewModel.ensureConnected()
                    if let id = saved.id {
                        _ = try await client.updateMdmServer(id: id, name: saved.name)
                    } else {
                        guard let url = saved.certificateURL else { throw RuntimeError("Choose a certificate.") }
                        let cert = try MdmServerCertificate(contentsOf: url)
                        let created = try await client.createMdmServer(
                            name: saved.name, certificate: cert, enableMdmDisownFlag: saved.allowDisown
                        )
                        selectedServerID = created.id
                    }
                    await loadServers()
                }
            }
            .confirmationDialog(
                "Delete “\(pendingDelete?.serverName ?? pendingDelete?.id ?? "")”?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let server = pendingDelete { Task { await delete(server) } }
                }
            } message: {
                Text("Apple refuses while devices are still assigned to this server. This can’t be undone.")
            }
            .alert("Couldn’t Complete the Action", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actionError ?? "")
            }
            .inspector(isPresented: $showingDetail) {
                if let server = selectedServer {
                    MDMServerDetailView(server: server)
                        .environment(appViewModel)
                        .inspectorColumnWidth(min: 380, ideal: 500, max: 600)
                }
            }
            .onChange(of: selectedServerID) { _, newValue in
                showingDetail = newValue != nil
            }
            .task {
                if viewModel.servers.isEmpty && !viewModel.isLoading {
                    await loadServers()
                }
            }
    }

    @ViewBuilder
    private var mainContent: some View {
        if viewModel.isLoading {
            ProgressView("Loading servers...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage {
            ContentUnavailableView {
                Label("Error", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Retry") { Task { await loadServers() } }
            }
        } else if viewModel.servers.isEmpty {
            ContentUnavailableView("No Servers", systemImage: "server.rack")
        } else {
            serverTable
        }
    }

    private var serverTable: some View {
        Table(viewModel.servers, selection: $selectedServerID) {
            TableColumn("Name") { (server: MdmServerWithId) in
                Text(server.serverName ?? "-")
            }
            .width(min: 120, ideal: 200)

            TableColumn("Type") { (server: MdmServerWithId) in
                Text(server.serverType ?? "-")
            }
            .width(min: 80, ideal: 120)

            TableColumn("ID") { (server: MdmServerWithId) in
                Text(server.id)
                    .fontDesign(.monospaced)
                    .font(.caption)
            }
            .width(min: 100, ideal: 200)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, ids.count == 1, let server = viewModel.servers.first(where: { $0.id == id }) {
                Button("Rename…") { editor = ServerEditorDraft(server) }
                    .disabled(!appViewModel.isBusinessTenant)
                Button("Copy ID") { copy(server.id) }
                if let name = server.serverName { Button("Copy Name") { copy(name) } }
                Divider()
                Button("Delete…", role: .destructive) { pendingDelete = server }
                    .disabled(!appViewModel.isBusinessTenant)
            }
        }
        .onDeleteCommand {
            if appViewModel.isBusinessTenant, let server = selectedServer { pendingDelete = server }
        }
        .onCopyCommand {
            guard let server = selectedServer else { return [] }
            return [NSItemProvider(object: (server.serverName ?? server.id) as NSString)]
        }
    }

    private func delete(_ server: MdmServerWithId) async {
        do {
            let client = try await appViewModel.ensureConnected()
            try await client.deleteMdmServer(id: server.id)
            if selectedServerID == server.id { selectedServerID = nil }
            await loadServers()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func loadServers() async {
        do {
            let client = try await appViewModel.ensureConnected()
            await viewModel.loadServers(client: client)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Create / rename

struct ServerEditorDraft: Identifiable {
    var id: String?
    var name = ""
    var certificateURL: URL?
    var allowDisown = false

    init() {}
    init(_ server: MdmServerWithId) {
        id = server.id
        name = server.serverName ?? ""
    }

    var isNew: Bool { id == nil }
    var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a server name." }
        if isNew && certificateURL == nil { return "Choose the MDM server’s public key certificate." }
        return nil
    }
}

struct ServerEditorView: View {
    @State var draft: ServerEditorDraft
    let save: (ServerEditorDraft) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choosingCertificate = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                TextField("Name", text: $draft.name)
                if draft.isNew {
                    LabeledContent("Certificate") {
                        HStack {
                            Text(draft.certificateURL?.lastPathComponent ?? "None")
                                .foregroundStyle(draft.certificateURL == nil ? .secondary : .primary)
                            Button("Choose…") { choosingCertificate = true }
                        }
                    }
                    Toggle("Allow this server to release devices", isOn: $draft.allowDisown)
                }
            }
            .formStyle(.grouped)
            .fileImporter(isPresented: $choosingCertificate,
                          allowedContentTypes: [.x509Certificate, .data]) { result in
                if case .success(let url) = result { draft.certificateURL = url }
            }

            if let message = errorMessage ?? draft.problem {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(errorMessage == nil ? Color.secondary : Color.red)
                    .padding(.horizontal, 20)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Create" : "Rename") { Task { await commit() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.problem != nil || isSaving)
            }
            .padding(20)
        }
        .frame(width: 440)
    }

    private func commit() async {
        isSaving = true
        errorMessage = nil
        let url = draft.certificateURL
        let scoped = url?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { url?.stopAccessingSecurityScopedResource() } }
        do {
            try await save(draft)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }
}
