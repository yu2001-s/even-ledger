import SwiftUI

/// Approves an agent's connection request: opened from `/connect/<id>` (the
/// QR code or "Open in Even" button on the approval page), or by typing the
/// code that page shows.
struct ConnectAgentSheet: View {
    var ref: String?

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var request: AgentConnectRequest?
    @State private var loading = false
    @State private var working = false
    @State private var outcome: Outcome?
    @State private var problem: String?
    @FocusState private var codeFocused: Bool

    enum Outcome { case approved, denied }

    var body: some View {
        NavigationStack {
            Group {
                if let outcome, let request {
                    finished(outcome, request)
                } else if let request {
                    approval(request)
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    codeEntry
                }
            }
            .foregroundStyle(Theme.text)
            .background(Theme.background)
            .navigationTitle("Connect an agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
            .task {
                if let ref { await load(ref) }
            }
        }
        .interactiveDismissDisabled(working)
        .themedSheet()
    }

    // MARK: Code entry

    private var codeEntry: some View {
        Form {
            Section {
                TextField("XXXX-XXXX", text: $code)
                    .font(.system(.title2, design: .monospaced).weight(.semibold))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($codeFocused)
                    .onChange(of: code) { _, new in
                        let formatted = Self.format(new)
                        if formatted != new { code = formatted }
                    }
                    .onSubmit { Task { await lookUp() } }
                    .themedRow()
                Button("Continue") { Task { await lookUp() } }
                    .foregroundStyle(Theme.accent)
                    .disabled(Self.normalized(code).count != 8)
                    .themedRow()
            } header: {
                Text("Code from the approval page")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(Theme.negative)
                } else {
                    Text("Start connecting Even in your agent. Its approval page shows an 8-character code.")
                }
            }
        }
        .themedList()
        .onAppear { codeFocused = true }
    }

    static func normalized(_ text: String) -> String {
        String(text.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
    }

    /// `K7QM3XPD` → `K7QM-3XPD`.
    static func format(_ text: String) -> String {
        let clean = normalized(text)
        guard clean.count > 4 else { return clean }
        return "\(clean.prefix(4))-\(clean.dropFirst(4))"
    }

    private func lookUp() async {
        let clean = Self.normalized(code)
        guard clean.count == 8 else { return }
        await load(Self.format(clean))
    }

    // MARK: Approval

    private func approval(_ request: AgentConnectRequest) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                TintedTile(color: Theme.agent, size: 76, circle: true) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 34, weight: .semibold))
                }
                .padding(.top, 8)

                VStack(spacing: 8) {
                    Text("\(request.clientName) wants to use Even as you")
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                    if let domain = request.clientDomain, !domain.isEmpty {
                        Label("Published by \(domain)", systemImage: "checkmark.seal.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                    } else {
                        Label("This agent named itself; the name isn't verified.", systemImage: "questionmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(Theme.negative)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("It will be able to").font(.headline)
                    permission("eye", "See your groups, balances, expenses and ledger")
                    permission("plus.circle", "Add, edit and delete expenses and payments")
                    permission("person.3", "Create groups, add people and make invite links")
                    Divider()
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "arrow.up.forward.app")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 24)
                        Text("Access will be sent to **\(request.redirectHost)**.")
                            .font(.subheadline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Theme.surface, in: .rect(cornerRadius: 20, style: .continuous))

                if request.redirectIsLoopback == true {
                    warning("desktopcomputer",
                            "Access goes to a program on a computer, such as Claude Code. Approve only if you just started it.")
                }
                warning("exclamationmark.shield",
                        "Only approve if you started connecting this agent yourself just now. Never approve a request someone else sent you.")

                if request.expiresAt > .now {
                    HStack(spacing: 4) {
                        Text("Expires in")
                        Text(timerInterval: Date.now...request.expiresAt, countsDown: true)
                            .monospacedDigit()
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                }

                if let problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(Theme.negative)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    Task { await decide(request, approve: true) }
                } label: {
                    Group {
                        if working { ProgressView().tint(Theme.onAccent) } else { ProminentLabel(title: "Approve") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                Button {
                    Task { await decide(request, approve: false) }
                } label: {
                    Text("Deny")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .controlSize(.large)
            .disabled(working || !request.isPending)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    private func permission(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            Text(text).font(.subheadline)
        }
    }

    private func warning(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.negative)
            Text(text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Theme.highlight.opacity(0.22), in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func finished(_ outcome: Outcome, _ request: AgentConnectRequest) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: outcome == .approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(outcome == .approved ? Theme.accent : Theme.secondaryText)
                .symbolEffect(.bounce, value: outcome == .approved)
            Text(outcome == .approved ? "Connected" : "Denied")
                .font(.title.weight(.bold))
            Text(outcome == .approved
                 ? "Go back to \(request.clientName). It continues on its own."
                 : "\(request.clientName) didn't get access.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 32)
            Spacer()
            Button {
                dismiss()
            } label: {
                ProminentLabel(title: "Done")
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .sensoryFeedback(outcome == .approved ? .success : .warning, trigger: outcome)
    }

    // MARK: Loading

    private func load(_ ref: String) async {
        loading = true
        problem = nil
        defer { loading = false }
        do {
            let loaded = try await ledger.connectRequest(ref)
            if loaded.isPending {
                request = loaded
            } else {
                problem = loaded.status == "approved"
                    ? String(localized: "This request was already approved.")
                    : String(localized: "This request is no longer waiting for approval. Start connecting again from your agent.")
            }
        } catch let error as APIError where error.status == 404 {
            problem = String(localized: "No request matches. It may have expired: start connecting again from your agent.")
        } catch {
            problem = error.localizedDescription
        }
    }

    private func decide(_ request: AgentConnectRequest, approve: Bool) async {
        working = true
        problem = nil
        defer { working = false }
        do {
            if approve {
                try await ledger.approveConnect(request.id)
                outcome = .approved
            } else {
                try await ledger.denyConnect(request.id)
                outcome = .denied
            }
        } catch {
            problem = error.localizedDescription
        }
    }
}
