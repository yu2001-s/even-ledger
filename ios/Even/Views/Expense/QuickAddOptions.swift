import SwiftUI

/// Who paid: one person (tap and done) or several with amounts.
struct PayerSheet: View {
    @Binding var draft: ExpenseDraft
    var members: [Member]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(members.filter(\.active)) { member in
                        Button {
                            draft.multiplePayers = false
                            draft.payerAmounts = [:]
                            draft.payerId = member.id
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                MemberAvatar(name: member.name, size: 32, dimmed: member.isPlaceholder)
                                Text(member.isMe ? String(localized: "You") : member.name)
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                if !draft.multiplePayers, draft.payerId == member.id {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .themedRow()
                    }
                }

                Section {
                    Toggle("Several people paid", isOn: Binding(
                        get: { draft.multiplePayers },
                        set: { several in
                            draft.multiplePayers = several
                            if several, let payer = draft.payerId, let total = draft.total {
                                draft.payerAmounts = [payer: Currency.inputString(total, draft.currency)]
                            }
                        }))
                        .tint(Theme.accent)
                        .themedRow()
                    if draft.multiplePayers {
                        ForEach(members) { member in
                            HStack(spacing: 12) {
                                MemberAvatar(name: member.name, size: 28, dimmed: member.isPlaceholder)
                                Text(member.isMe ? String(localized: "You") : member.name)
                                Spacer()
                                Text(Currency.symbol(draft.currency)).foregroundStyle(Theme.secondaryText)
                                TextField("0", text: binding(member.id))
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .moneyFont()
                                    .frame(maxWidth: 110)
                            }
                            .themedRow()
                        }
                    }
                } footer: {
                    if draft.multiplePayers, let problem = draft.payerProblem(members: members) {
                        Text(problem).foregroundStyle(Theme.negative)
                    }
                }
            }
            .themedList()
            .navigationTitle("Paid by")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .themedSheet()
    }

    private func binding(_ id: String) -> Binding<String> {
        Binding(get: { draft.payerAmounts[id] ?? "" }, set: { draft.payerAmounts[id] = $0 })
    }
}

/// How the expense is shared: equally, exact amounts, percentages or shares.
struct SplitSheet: View {
    @Binding var draft: ExpenseDraft
    var members: [Member]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Split", selection: $draft.method) {
                        ForEach(SplitMethod.allCases) { method in
                            Text(method.title).tag(method)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    .themedRow()
                    .onChange(of: draft.method) { _, method in
                        draft.prepareValues(for: method, members: members)
                    }

                    ForEach(members) { member in
                        row(member)
                            .themedRow()
                    }
                } footer: {
                    Text(draft.splitStatus(members))
                        .foregroundStyle(draft.splitPreview(members).isValid ? Theme.secondaryText : Theme.negative)
                }
            }
            .themedList()
            .navigationTitle("Split")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .themedSheet()
    }

    @ViewBuilder
    private func row(_ member: Member) -> some View {
        let amount = draft.previewAmount(member.id, members: members)
        let name = member.isMe ? String(localized: "You") : member.name
        switch draft.method {
        case .equal:
            let included = draft.included.contains(member.id)
            Button {
                if included { draft.included.remove(member.id) } else { draft.included.insert(member.id) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: included ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(included ? Theme.accent : Theme.secondaryText)
                        .contentTransition(.symbolEffect(.replace))
                    MemberAvatar(name: member.name, size: 28, dimmed: member.isPlaceholder)
                    Text(name)
                    Spacer()
                    if included, let amount {
                        Text(Currency.format(amount, draft.currency))
                            .moneyFont(.body, weight: .regular)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: included)
        case .exact, .percent, .shares:
            HStack(spacing: 12) {
                MemberAvatar(name: member.name, size: 28, dimmed: member.isPlaceholder)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                    if draft.method != .exact, let amount, amount > 0 {
                        Text(Currency.format(amount, draft.currency))
                            .moneyFont(.caption, weight: .regular)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer()
                if draft.method == .exact {
                    Text(Currency.symbol(draft.currency)).foregroundStyle(Theme.secondaryText)
                }
                TextField("0", text: Binding(
                    get: { draft.values[member.id] ?? "" },
                    set: { draft.values[member.id] = $0 }))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .moneyFont()
                    .frame(maxWidth: 90)
                if draft.method == .percent {
                    Text(verbatim: "%").foregroundStyle(Theme.secondaryText)
                } else if draft.method == .shares {
                    Text("shares").font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }
}

/// The date and an optional note.
struct DetailsSheet: View {
    @Binding var draft: ExpenseDraft

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $draft.date, in: ...Date.now.addingTimeInterval(86_400 * 366),
                               displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .tint(Theme.accent)
                        .themedRow()
                }
                Section("Note") {
                    TextField("Add a note", text: $draft.note, axis: .vertical)
                        .lineLimit(1...4)
                        .themedRow()
                }
            }
            .themedList()
            .navigationTitle("Date & note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .themedSheet()
    }
}

/// The exchange rate into the group's currency: the market rate of the
/// expense's date, or one typed in so the amount matches a card statement.
struct RateSheet: View {
    @Binding var draft: ExpenseDraft

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        Text(verbatim: "1 \(draft.currency) =")
                            .foregroundStyle(Theme.secondaryText)
                        TextField(placeholder, text: Binding(
                            get: { draft.rateText ?? "" },
                            set: { text in
                                let clean = Currency.sanitizeInput(text)
                                draft.rateText = clean.isEmpty ? nil : clean
                            }))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .moneyFont()
                            .focused($focused)
                        Text(verbatim: draft.groupCurrency)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .themedRow()
                    if let converted = draft.convertedTotal, let total = draft.total {
                        HStack {
                            Text(verbatim: Currency.format(total, draft.currency))
                            Spacer()
                            Text(verbatim: "≈ \(Currency.format(converted, draft.groupCurrency))")
                                .fontWeight(.semibold)
                        }
                        .monospacedDigit()
                        .themedRow()
                    }
                } footer: {
                    if let problem = draft.rateProblem {
                        Text(problem).foregroundStyle(Theme.negative)
                    } else {
                        Text("Leave it empty to use the market rate on the expense's date, or type the rate your card used.")
                    }
                }
                if draft.rateText != nil {
                    Section {
                        Button("Use the market rate", systemImage: "arrow.uturn.backward") { draft.rateText = nil }
                            .themedRow()
                    }
                }
            }
            .themedList()
            .navigationTitle("Exchange rate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                        .disabled(draft.rateProblem != nil)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .themedSheet()
    }

    private var placeholder: String {
        draft.marketRate.map { Currency.formatRate($0) } ?? String(localized: "Market rate")
    }
}
