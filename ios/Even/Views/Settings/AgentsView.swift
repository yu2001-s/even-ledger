import SwiftUI

/// Connected agents (OAuth grants) and personal access tokens, plus the
/// connector URL to paste into Claude, ChatGPT or another agent.
struct AgentsView: View {
    @Environment(LedgerStore.self) private var ledger
    @State private var info: AgentsInfo?
    @State private var connecting = false
    @State private var creatingToken = false
    @State private var revokeGrant: AgentGrant?
    @State private var revokeToken: AccessToken?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        TintedTile(color: Theme.agent, size: 46) {
                            Image(systemName: "sparkles")
                                .font(.title2.weight(.semibold))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your agent is a first-class user").font(.headline)
                            Text("Everything you can do here, your agent can do too — and the app shows what it did for you.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Connector URL")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                        Text(verbatim: wrappable(AppConfig.mcpURL.absoluteString))
                            .font(.footnote.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                        CopyButton(text: AppConfig.mcpURL.absoluteString, label: "Copy URL")
                            .foregroundStyle(Theme.text)
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.fill, in: .rect(cornerRadius: 14, style: .continuous))
                }
                .padding(.vertical, 6)
                .themedRow()
            } footer: {
                Text("In Claude: Settings → Connectors → Add custom connector, and paste this URL. When it asks you to approve, finish in this app.")
            }

            Section {
                Button {
                    connecting = true
                } label: {
                    Label("Connect an agent with a code", systemImage: "link.badge.plus")
                        .foregroundStyle(Theme.accent)
                }
                .themedRow()
            } footer: {
                Text("If the approval page shows a code, enter it here. Scanning its QR code with the Camera works too.")
            }

            Section("Connected agents") {
                if let info {
                    if info.grants.isEmpty {
                        Text("No agents connected yet.")
                            .foregroundStyle(Theme.secondaryText)
                            .themedRow()
                    }
                    ForEach(info.grants) { grant in
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(Theme.agent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(grant.clientName)
                                Text("Connected \(grant.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Button("Disconnect", role: .destructive) { revokeGrant = grant }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Theme.negative)
                                .font(.subheadline)
                        }
                        .themedRow()
                    }
                } else {
                    ProgressView()
                        .themedRow()
                }
            }

            Section {
                if let info {
                    ForEach(info.tokens) { token in
                        HStack(spacing: 12) {
                            Image(systemName: "key.fill")
                                .foregroundStyle(Theme.highlight)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(token.label)
                                Group {
                                    if let used = token.lastUsedAt {
                                        Text("Last used \(used.formatted(.relative(presentation: .named)))")
                                    } else {
                                        Text("Never used")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Button("Revoke", role: .destructive) { revokeToken = token }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Theme.negative)
                                .font(.subheadline)
                        }
                        .themedRow()
                    }
                }
                Button {
                    creatingToken = true
                } label: {
                    Label("Create access token", systemImage: "plus")
                        .foregroundStyle(Theme.accent)
                }
                .themedRow()
            } header: {
                Text("Access tokens")
            } footer: {
                Text("For agents and scripts that can't sign in with OAuth. Send it as a Bearer token to the connector URL or the API.")
            }
        }
        .themedList()
        .navigationTitle("Agents")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $connecting, onDismiss: { Task { await load() } }) {
            ConnectAgentSheet(ref: nil)
        }
        .sheet(isPresented: $creatingToken, onDismiss: { Task { await load() } }) {
            CreateTokenSheet()
        }
        .confirmationDialog(
            "Disconnect \(revokeGrant?.clientName ?? "")?",
            isPresented: Binding(get: { revokeGrant != nil }, set: { if !$0 { revokeGrant = nil } }),
            titleVisibility: .visible
        ) {
            Button("Disconnect", role: .destructive) {
                guard let grant = revokeGrant else { return }
                Task {
                    do { try await ledger.revokeGrant(grant.id) } catch { self.error = error.localizedDescription }
                    await load()
                }
            }
        } message: {
            Text("The agent loses access right away. What it already did stays.")
        }
        .confirmationDialog(
            "Revoke \(revokeToken?.label ?? "")?",
            isPresented: Binding(get: { revokeToken != nil }, set: { if !$0 { revokeToken = nil } }),
            titleVisibility: .visible
        ) {
            Button("Revoke", role: .destructive) {
                guard let token = revokeToken else { return }
                Task {
                    do { try await ledger.revokeToken(token.id) } catch { self.error = error.localizedDescription }
                    await load()
                }
            }
        } message: {
            Text("Anything using this token stops working right away.")
        }
        .errorAlert($error)
    }

    private func load() async {
        do { info = try await ledger.agents() } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

/// Creates a personal access token and shows it once.
struct CreateTokenSheet: View {
    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var created: CreatedToken?
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let created {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Copy this token now. You won't see it again.", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.negative)
                            Text(created.token)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.fill, in: .rect(cornerRadius: 12, style: .continuous))
                            CopyButton(text: created.token, label: "Copy token")
                                .onAccent()
                                .buttonStyle(.glassProminent)
                                .tint(Theme.accent)
                        }
                        .padding(.vertical, 4)
                        .themedRow()
                    }
                    Section {
                        LabeledContent("Connector URL") {
                            Text(verbatim: wrappable(AppConfig.mcpURL.absoluteString))
                                .font(.caption.monospaced())
                                .multilineTextAlignment(.trailing)
                        }
                        .themedRow()
                        LabeledContent("Header") {
                            Text(verbatim: "Authorization: Bearer …")
                                .font(.caption.monospaced())
                        }
                        .themedRow()
                    } header: {
                        Text("How to use it")
                    } footer: {
                        Text("Anything holding this token can act as you in Even. Revoke it in Agents when you no longer need it.")
                    }
                } else {
                    Section {
                        TextField("Name, such as “Home server agent”", text: $label)
                            .themedRow()
                    } footer: {
                        Text("The name shows next to everything this token does.")
                    }
                }
            }
            .themedList()
            .navigationTitle("Access token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if created == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) {
                            Task { await create() }
                        } label: {
                            if saving { ProgressView() } else { Text("Create") }
                        }
                        .disabled(label.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", role: .confirm) { dismiss() }
                    }
                }
            }
            .interactiveDismissDisabled(created != nil)
            .errorAlert($error)
        }
        .themedSheet()
    }

    private func create() async {
        saving = true
        defer { saving = false }
        do {
            created = try await ledger.createToken(label: label.trimmingCharacters(in: .whitespaces))
        } catch {
            self.error = error.localizedDescription
        }
    }
}
