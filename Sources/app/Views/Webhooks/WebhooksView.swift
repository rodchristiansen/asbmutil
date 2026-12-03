import SwiftUI
import ASBMUtilCore

private extension Webhook {
    var sortName: String { name ?? "" }
    var sortURL: String { url ?? "" }
    var sortEnabled: Int { (enabled ?? false) ? 1 : 0 }
    var sortUpdated: String { updatedDateTime ?? createdDateTime ?? "" }
    var eventSummary: String {
        (eventTypes ?? []).map(WebhookEventTitle.title).joined(separator: ", ")
    }
}

struct WebhooksView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @State private var viewModel = WebhooksViewModel()
    @State private var selection: Set<String> = []
    @State private var showingInspector = false
    @State private var sortOrder = [KeyPathComparator(\Webhook.sortName)]
    @State private var checkedTenant = false
    @State private var draft: WebhookDraft?
    @State private var pendingDelete: [Webhook] = []
    @SceneStorage("webhooks.columns") private var columnCustomization = TableColumnCustomization<Webhook>()

    private var sortedWebhooks: [Webhook] {
        viewModel.displayedWebhooks.sorted(using: sortOrder)
    }

    private var selectedWebhooks: [Webhook] {
        viewModel.webhooks.filter { selection.contains($0.id) }
    }

    var body: some View {
        content
            .navigationTitle("Webhooks")
            .navigationSubtitle(subtitle)
            .searchable(text: $viewModel.searchText, prompt: "Filter webhooks")
            .toolbar { toolbar }
            .inspector(isPresented: $showingInspector) {
                inspector.inspectorColumnWidth(min: 340, ideal: 420, max: 600)
            }
            .onChange(of: selection) { _, new in
                if new.count == 1 { showingInspector = true }
            }
            .onChange(of: appViewModel.activeProfile) { _, _ in
                viewModel.reset()
                selection = []
                checkedTenant = false
            }
            .task(id: appViewModel.activeProfile) { await firstLoad() }
            .sheet(item: $draft) { d in
                WebhookEditorView(draft: d) { saved in
                    try await viewModel.save(saved, client: try await appViewModel.ensureConnected())
                }
            }
            .confirmationDialog(deleteTitle, isPresented: deleteConfirmationShown, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    let targets = pendingDelete
                    run { client in
                        await viewModel.delete(targets, client: client)
                        selection.subtract(targets.map(\.id))
                    }
                }
            } message: {
                Text("Apple stops sending events to \(pendingDelete.count == 1 ? "this URL" : "these URLs") right away. This can’t be undone.")
            }
    }

    private var subtitle: String {
        guard viewModel.hasLoaded else { return "" }
        let shown = viewModel.displayedWebhooks.count, total = viewModel.webhooks.count
        return shown == total ? "\(total) webhooks" : "\(shown) of \(total) webhooks"
    }

    private var deleteTitle: String {
        pendingDelete.count == 1
            ? "Delete “\(pendingDelete[0].name ?? pendingDelete[0].id)”?"
            : "Delete \(pendingDelete.count) webhooks?"
    }

    private var deleteConfirmationShown: Binding<Bool> {
        Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if checkedTenant && !appViewModel.isBusinessTenant && appViewModel.apiClient != nil {
            ContentUnavailableView {
                Label("Apple Business Only", systemImage: "building.2")
            } description: {
                Text("Webhooks are part of the Apple Business API. The profile “\(appViewModel.activeProfile)” is an Apple School Manager credential, which doesn’t offer them.")
            }
        } else if let error = viewModel.errorMessage, viewModel.webhooks.isEmpty {
            ContentUnavailableView {
                Label("Couldn’t Load Webhooks", systemImage: "exclamationmark.triangle")
            } description: { Text(error) } actions: {
                Button("Try Again", action: reload)
            }
        } else if viewModel.isLoading && viewModel.webhooks.isEmpty {
            ProgressView("Loading webhooks…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.hasLoaded && viewModel.webhooks.isEmpty {
            ContentUnavailableView {
                Label("No Webhooks", systemImage: "antenna.radiowaves.left.and.right")
            } description: {
                Text("A webhook tells Apple to post device changes to your URL as they happen.")
            } actions: {
                Button("New Webhook…") { draft = WebhookDraft() }
            }
        } else {
            VStack(spacing: 0) {
                table
                if let message = viewModel.actionMessage {
                    Divider()
                    HStack {
                        Text(message).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button("Dismiss") { viewModel.actionMessage = nil }
                            .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.bar)
                }
            }
        }
    }

    private var table: some View {
        Table(sortedWebhooks, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
            TableColumn("Name", value: \.sortName) { (w: Webhook) in
                Text(w.name ?? w.id)
            }
            .width(min: 120, ideal: 180)
            .customizationID("name")

            TableColumn("Enabled", value: \.sortEnabled) { (w: Webhook) in
                StatusBadge(status: (w.enabled ?? false) ? "ACTIVE" : "DISABLED")
            }
            .width(min: 70, ideal: 90)
            .customizationID("enabled")

            TableColumn("URL", value: \.sortURL) { (w: Webhook) in
                Text(w.url ?? "").fontDesign(.monospaced).help(w.url ?? "")
            }
            .width(min: 160, ideal: 300)
            .customizationID("url")

            TableColumn("Events", value: \.eventSummary) { (w: Webhook) in
                Text(w.eventSummary).foregroundStyle(.secondary).help(w.eventSummary)
            }
            .width(min: 140, ideal: 280)
            .customizationID("events")

            TableColumn("Updated", value: \.sortUpdated) { (w: Webhook) in
                Text(w.sortUpdated).monospacedDigit()
            }
            .width(min: 100, ideal: 160)
            .customizationID("updated")

            TableColumn("ID", value: \.id) { (w: Webhook) in
                Text(w.id).fontDesign(.monospaced).foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 220)
            .customizationID("id")
            .defaultVisibility(.hidden)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            contextMenu(for: viewModel.webhooks.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            if ids.count == 1, let w = viewModel.webhooks.first(where: { ids.contains($0.id) }) {
                draft = WebhookDraft(w)
            }
        }
        .onCopyCommand {
            selectedWebhooks.isEmpty ? [] : [NSItemProvider(object: WebhooksViewModel.tsv(selectedWebhooks) as NSString)]
        }
        .onDeleteCommand {
            if !selectedWebhooks.isEmpty { pendingDelete = selectedWebhooks }
        }
    }

    @ViewBuilder
    private func contextMenu(for webhooks: [Webhook]) -> some View {
        if webhooks.count == 1, let w = webhooks.first {
            Button("Edit…") { draft = WebhookDraft(w) }
            Button("Send Ping") { run { await viewModel.ping(w, client: $0) } }
            if w.enabled ?? false {
                Button("Disable") { run { await viewModel.setEnabled(false, for: w, client: $0) } }
            } else {
                Button("Enable") { run { await viewModel.setEnabled(true, for: w, client: $0) } }
            }
            Divider()
            if let url = w.url { Button("Copy URL") { copyString(url) } }
            Button("Copy ID") { copyString(w.id) }
        }
        if !webhooks.isEmpty {
            Button("Copy as JSON") { copyString(WebhooksViewModel.json(webhooks)) }
            Divider()
            Button("Delete…", role: .destructive) { pendingDelete = webhooks }
        }
    }

    // MARK: - Inspector

    @ViewBuilder
    private var inspector: some View {
        if selection.count == 1, let w = selectedWebhooks.first {
            WebhookDetailView(
                webhook: w,
                viewModel: viewModel,
                loadDeliveries: { run { viewModel.loadDeliveries(for: w.id, client: $0) } },
                redeliver: { d in run { await viewModel.redeliver(d, client: $0) } }
            )
            .id(w.id)
        } else {
            ContentUnavailableView(selection.isEmpty ? "No Selection" : "\(selection.count) Webhooks Selected",
                                   systemImage: "sidebar.right")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { draft = WebhookDraft() } label: {
                Label("New Webhook", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .help("Create a webhook (⇧⌘N)")
            .disabled(!canAct)

            Button {
                if let w = selectedWebhooks.first { run { await viewModel.ping(w, client: $0) } }
            } label: {
                Label("Send Ping", systemImage: "paperplane")
            }
            .help("Send a test event to the selected webhook")
            .disabled(selection.count != 1 || !canAct)

            Button(action: reload) {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .help("Reload webhooks (⌘R)")
            .disabled(viewModel.isLoading)

            Button { showingInspector.toggle() } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help("Show or hide the webhook inspector (⌥⌘I)")
        }
    }

    private var canAct: Bool { appViewModel.isBusinessTenant && appViewModel.apiClient != nil }

    // MARK: - Actions

    private func firstLoad() async {
        do {
            _ = try await appViewModel.ensureConnected()
        } catch {
            checkedTenant = false
            return
        }
        checkedTenant = true
        if appViewModel.isBusinessTenant, !viewModel.hasLoaded { reload() }
    }

    private func reload() {
        run { client in
            await viewModel.load(client: client)
            selection.formIntersection(viewModel.webhooks.map(\.id))
        }
    }

    /// Runs an action with a connected Business client; School tenants get the gated view instead.
    private func run(_ action: @escaping (APIClient) async -> Void) {
        Task {
            do {
                let client = try await appViewModel.ensureConnected()
                guard appViewModel.isBusinessTenant else { checkedTenant = true; return }
                await action(client)
            } catch {
                viewModel.actionMessage = error.localizedDescription
            }
        }
    }

    private func copyString(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

// MARK: - Detail

struct WebhookDetailView: View {
    let webhook: Webhook
    @Bindable var viewModel: WebhooksViewModel
    let loadDeliveries: () -> Void
    let redeliver: (WebhookDeliveryRecord) -> Void
    @State private var selectedDelivery: WebhookDeliveryRecord.ID?

    var body: some View {
        Form {
            Section("Webhook") {
                row("Name", webhook.name)
                LabeledContent("Enabled") {
                    StatusBadge(status: (webhook.enabled ?? false) ? "ACTIVE" : "DISABLED")
                }
                row("URL", webhook.url)
                row("ID", webhook.id)
                row("Created", webhook.createdDateTime)
                row("Updated", webhook.updatedDateTime)
            }
            Section("Events") {
                ForEach(webhook.eventTypes ?? [], id: \.self) { type in
                    Text(WebhookEventTitle.title(type)).help(type)
                }
            }
            Section {
                deliveriesList
            } header: {
                HStack {
                    Text("Deliveries")
                    Spacer()
                    Picker("State", selection: $viewModel.deliveryStateFilter) {
                        Text("All").tag(String?.none)
                        ForEach(WebhookDeliveryStates.known, id: \.self) { s in
                            Text(s.capitalized).tag(String?.some(s))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button(action: loadDeliveries) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Reload deliveries")
                    .accessibilityLabel("Reload deliveries")
                }
            }
            if let d = viewModel.deliveries.first(where: { $0.id == selectedDelivery }) {
                deliveryDetail(d)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: loadDeliveries)
        .onChange(of: viewModel.deliveryStateFilter) { loadDeliveries() }
    }

    @ViewBuilder
    private var deliveriesList: some View {
        if let error = viewModel.deliveriesError {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        } else if viewModel.isLoadingDeliveries && viewModel.deliveries.isEmpty {
            ProgressView().controlSize(.small)
        } else if viewModel.deliveries.isEmpty {
            Text("No deliveries yet.").foregroundStyle(.secondary)
        } else {
            List(viewModel.deliveries, selection: $selectedDelivery) { d in
                HStack {
                    StatusBadge(status: d.deliveryState ?? "")
                    VStack(alignment: .leading) {
                        Text(d.event.map { WebhookEventTitle.title($0.eventType ?? "") } ?? "Event")
                        Text(d.createdDateTime ?? "").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                    if let code = d.responseStatusCode {
                        Text("HTTP \(code)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .contextMenu {
                    Button("Redeliver") { redeliver(d) }
                    Button("Copy Delivery ID") { copy(d.id) }
                    if let payload = d.event?.payload { Button("Copy Payload") { copy(payload) } }
                }
            }
            .frame(minHeight: 160, idealHeight: 240)
        }
    }

    @ViewBuilder
    private func deliveryDetail(_ d: WebhookDeliveryRecord) -> some View {
        Section("Delivery") {
            row("ID", d.id)
            row("State", d.deliveryState)
            row("Created", d.createdDateTime)
            row("Sent", d.sentDateTime)
            row("Redelivery", d.redelivery.map { $0 ? "Yes" : "No" })
            row("Request URL", d.requestURL)
            row("Response", d.responseStatusCode.map { "HTTP \($0)" })
            row("Error", d.errorMessage)
            if let body = d.responseBody, !body.isEmpty {
                LabeledContent("Response Body") {
                    Text(body).fontDesign(.monospaced).textSelection(.enabled).lineLimit(8)
                }
            }
            if let payload = d.event?.payload, !payload.isEmpty {
                LabeledContent("Payload") {
                    Text(payload).fontDesign(.monospaced).textSelection(.enabled).lineLimit(12)
                }
            }
            Button("Redeliver") { redeliver(d) }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(label) { Text(value).textSelection(.enabled) }
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

// MARK: - Editor

struct WebhookEditorView: View {
    @State var draft: WebhookDraft
    let save: (WebhookDraft) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                    TextField("URL", text: $draft.url, prompt: Text("https://example.com/hooks/apple"))
                        .fontDesign(.monospaced)
                    SecureField("Secret", text: $draft.secret,
                                prompt: Text(draft.isNew ? "Shared secret" : "Leave blank to keep the current secret"))
                    Toggle("Enabled", isOn: $draft.enabled)
                } footer: {
                    Text("Apple signs each delivery with the secret and never shows it again.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Events") {
                    ForEach(WebhookEventTypes.known, id: \.self) { type in
                        Toggle(WebhookEventTitle.title(type), isOn: Binding(
                            get: { draft.eventTypes.contains(type) },
                            set: { on in
                                if on { draft.eventTypes.insert(type) } else { draft.eventTypes.remove(type) }
                            }
                        ))
                        .help(type)
                    }
                }
            }
            .formStyle(.grouped)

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
                Button(draft.isNew ? "Create" : "Save") {
                    Task { await commit() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.problem != nil || isSaving)
            }
            .padding(20)
        }
        .frame(width: 480)
        .navigationTitle(draft.isNew ? "New Webhook" : "Edit Webhook")
    }

    private func commit() async {
        isSaving = true
        errorMessage = nil
        do {
            try await save(draft)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }
}
