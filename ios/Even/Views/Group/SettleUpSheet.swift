import SwiftUI

/// Suggested transfers with one-tap "Mark paid" (and undo), everyone's
/// balance, and a way to record any other payment.
struct SettleUpSheet: View {
    var group: LedgerGroup

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var recording: Set<String> = []
    @State private var toast: Toast?
    @State private var error: String?

    struct Toast: Equatable {
        var payment: Expense
        var message: String
    }

    private var current: LedgerGroup { ledger.details[group.id] ?? group }

    var body: some View {
        NavigationStack {
            List {
                let settlements = sorted(current.settlements)
                if settlements.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("All settled up", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(Theme.accent)
                        } description: {
                            Text("Nobody in \(current.name) owes anything right now.")
                        }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(settlements) { settlement in
                            SettlementRow(
                                settlement: settlement, group: current,
                                recording: recording.contains(settlement.id)
                            ) {
                                Task { await markPaid(settlement) }
                            }
                            .themedRow()
                        }
                    } header: {
                        Text("Suggested payments")
                    } footer: {
                        Text(current.simplifyDebts
                             ? "Even simplifies debts so the group needs as few payments as possible."
                             : "Each pair of people settles directly.")
                    }
                }

                Section("Balances") {
                    ForEach(current.activeMembers) { member in
                        HStack(spacing: 12) {
                            MemberAvatar(name: member.name, size: 30, dimmed: member.isPlaceholder)
                            Text(member.isMe ? String(localized: "You") : member.name)
                            Spacer()
                            MemberBalanceText(balance: current.balance(of: member.id))
                                .font(.subheadline)
                        }
                        .themedRow()
                    }
                }

                Section {
                    NavigationLink {
                        RecordPaymentView(group: current, suggestion: nil) { dismiss() }
                    } label: {
                        Label("Record a different payment", systemImage: "square.and.pencil")
                    }
                    .themedRow()
                }
            }
            .themedList()
            .navigationTitle("Settle up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    UndoToast(message: toast.message) {
                        Task { await undo(toast) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: toast)
            .task(id: toast) {
                guard toast != nil else { return }
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { toast = nil }
            }
            .errorAlert($error)
        }
        .presentationDetents([.medium, .large])
        .themedSheet()
    }

    /// Payments involving me first, then the largest.
    private func sorted(_ settlements: [Settlement]) -> [Settlement] {
        let me = current.myMemberId
        return settlements.sorted { left, right in
            let l = left.fromMemberId == me || left.toMemberId == me
            let r = right.fromMemberId == me || right.toMemberId == me
            if l != r { return l }
            return left.amount > right.amount
        }
    }

    private func markPaid(_ settlement: Settlement) async {
        recording.insert(settlement.id)
        defer { recording.remove(settlement.id) }
        do {
            let payment = try await ledger.recordPayment(groupId: current.id, body: PaymentBody(
                fromMemberId: settlement.fromMemberId, toMemberId: settlement.toMemberId,
                amount: Currency.apiString(settlement.amount, settlement.currency),
                currency: settlement.currency, date: APIDate.string(from: .now), note: nil))
            let title = PaymentTitle.string(from: settlement.fromMemberId, to: settlement.toMemberId, in: current)
            toast = Toast(payment: payment, message: "\(title) · \(Currency.format(settlement.amount, settlement.currency))")
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func undo(_ toast: Toast) async {
        self.toast = nil
        do { try await ledger.deleteExpense(toast.payment) } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct SettlementRow: View {
    var settlement: Settlement
    var group: LedgerGroup
    var recording: Bool
    var onMarkPaid: () -> Void

    var body: some View {
        let from = group.member(settlement.fromMemberId)
        let to = group.member(settlement.toMemberId)
        HStack(spacing: 12) {
            // The other person when I'm involved, otherwise whoever pays.
            MemberAvatar(
                name: group.memberName(from?.isMe == true ? settlement.toMemberId : settlement.fromMemberId),
                size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if from?.isMe == true {
                        Text("You pay \(group.memberName(settlement.toMemberId))")
                    } else if to?.isMe == true {
                        Text("\(group.memberName(settlement.fromMemberId)) pays you")
                    } else {
                        Text("\(group.memberName(settlement.fromMemberId)) pays \(group.memberName(settlement.toMemberId))")
                    }
                }
                .lineLimit(2)
                Text(Currency.format(settlement.amount, settlement.currency))
                    .moneyFont(.headline)
                    .foregroundStyle(from?.isMe == true ? Theme.negative : to?.isMe == true ? Theme.positive : Theme.text)
            }
            Spacer(minLength: 8)
            Button(action: onMarkPaid) {
                Group {
                    if recording {
                        ProgressView().tint(Theme.onAccent)
                    } else {
                        Text("Mark paid")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .onAccent()
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .disabled(recording)
        }
        .padding(.vertical, 2)
    }
}

/// "Dad paid you back · ¥4,200   Undo" for a few seconds after marking paid.
private struct UndoToast: View {
    var message: String
    var onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.highlight)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.background)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("Undo", action: onUndo)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.highlight)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Theme.text, in: .capsule)
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .sensoryFeedback(.success, trigger: message)
    }
}

/// Records one member paying another back, for amounts other than the suggestions.
struct RecordPaymentView: View {
    var group: LedgerGroup
    var suggestion: Settlement?
    var onDone: () -> Void

    @Environment(LedgerStore.self) private var ledger
    @State private var fromId: String?
    @State private var toId: String?
    @State private var amountText = ""
    @State private var currency = "TWD"
    @State private var date = Date()
    @State private var note = ""
    @State private var saving = false
    @State private var error: String?
    @State private var prepared = false

    private var amount: Decimal? { Currency.parseInput(amountText) }

    private var canSave: Bool {
        guard !saving, let fromId, let toId, fromId != toId, let amount, amount > 0 else { return false }
        return Currency.fitsMinorUnit(amount, currency)
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 16) {
                    HStack(spacing: 18) {
                        avatar(fromId)
                        Image(systemName: "arrow.right")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                        avatar(toId)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Currency.symbol(currency))
                            .moneyFont(size: 26, weight: .semibold)
                            .foregroundStyle(Theme.secondaryText)
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .moneyFont(size: 48)
                            .multilineTextAlignment(.center)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)

            Section {
                Picker("From", selection: $fromId) {
                    ForEach(group.activeMembers) { member in
                        Text(name(member)).tag(Optional(member.id))
                    }
                }
                .themedRow()
                Picker("To", selection: $toId) {
                    ForEach(group.activeMembers) { member in
                        Text(name(member)).tag(Optional(member.id))
                    }
                }
                .themedRow()
                Picker("Currency", selection: $currency) {
                    ForEach(currencies, id: \.self) { code in
                        Text(verbatim: code).tag(code)
                    }
                }
                .themedRow()
                DatePicker("Date", selection: $date, displayedComponents: .date)
                    .themedRow()
                TextField("Note (optional)", text: $note)
                    .themedRow()
            } footer: {
                if fromId != nil, fromId == toId {
                    Text("Choose two different people.").foregroundStyle(Theme.negative)
                } else if currency != group.defaultCurrency {
                    Text("Balances count it in \(group.defaultCurrency), at the market rate on its date.")
                } else {
                    Text("This records money that changed hands outside Even, like cash or a bank transfer.")
                }
            }
        }
        .themedList()
        .tint(Theme.accent)
        .navigationTitle("Record payment")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark", role: .confirm) {
                    Task { await save() }
                }
                .disabled(!canSave)
            }
        }
        .onAppear(perform: prepare)
        .errorAlert($error)
    }

    private var currencies: [String] {
        var codes = Currency.common
        for code in [currency, group.defaultCurrency] where !codes.contains(code) { codes.insert(code, at: 0) }
        return codes
    }

    private func name(_ member: Member) -> String {
        member.isMe ? String(localized: "You") : member.name
    }

    private func avatar(_ id: String?) -> some View {
        let member = id.flatMap { group.member($0) }
        let label = member.map(name) ?? "?"
        return VStack(spacing: 6) {
            MemberAvatar(name: member?.name ?? "?", size: 52)
            Text(label).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .frame(width: 96)
    }

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        if let suggestion {
            fromId = suggestion.fromMemberId
            toId = suggestion.toMemberId
            currency = suggestion.currency
            amountText = Currency.inputString(suggestion.amount, suggestion.currency)
        } else {
            currency = group.defaultCurrency
            fromId = group.myMemberId ?? group.activeMembers.first?.id
            toId = group.activeMembers.first { $0.id != fromId }?.id
        }
    }

    private func save() async {
        guard let fromId, let toId, let amount else { return }
        saving = true
        defer { saving = false }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await ledger.recordPayment(groupId: group.id, body: PaymentBody(
                fromMemberId: fromId, toMemberId: toId,
                amount: Currency.apiString(amount, currency), currency: currency,
                date: APIDate.string(from: date), note: trimmed.isEmpty ? nil : trimmed))
            onDone()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
