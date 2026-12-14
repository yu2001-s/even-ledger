import SwiftUI

/// Adds or edits an expense. The common path is amount → description →
/// Save; payer, split, date and note sit behind chips.
struct QuickAddView: View {
    var editing: Expense?

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("lastGroupId") private var lastGroupId = ""

    @State private var groupId: String?
    @State private var draft = ExpenseDraft()
    @State private var configuredFor: String?
    @State private var saving = false
    @State private var error: String?
    @State private var option: Option?
    @State private var pickingCategory = false
    @State private var confirmDelete = false
    @FocusState private var focus: Field?

    enum Field { case amount, description }

    enum Option: String, Identifiable {
        case payer, split, details, rate
        var id: Self { self }
    }

    /// What the market rate depends on.
    private struct RateKey: Equatable {
        var from: String
        var to: String
        var day: String
    }

    /// A new expense, starting in `groupId`.
    init(groupId: String?) {
        editing = nil
        _groupId = State(initialValue: groupId)
    }

    init(editing expense: Expense) {
        editing = expense
        _groupId = State(initialValue: expense.groupId)
    }

    private var group: LedgerGroup? { groupId.flatMap { ledger.details[$0] } }
    private var isPersonal: Bool { group?.isPersonal ?? false }

    /// Active members, plus anyone who has left but is part of the expense being edited.
    private var members: [Member] {
        guard let group else { return [] }
        var ids = Set<String>()
        if let editing, editing.groupId == group.id {
            ids.formUnion(editing.paidBy.map(\.memberId))
            ids.formUnion(editing.split.lines.map(\.memberId))
        }
        return group.members.filter { $0.active || ids.contains($0.id) }
    }

    private var canSave: Bool {
        !saving && group != nil && draft.canSave(personal: isPersonal, members: members)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    groupChip
                    amountField
                    descriptionField
                    categoryChip
                    if group != nil { optionChips }
                    if let editing { editFooter(editing) }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.background)
            .safeAreaInset(edge: .bottom) { saveBar }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm) {
                        Task { await save() }
                    }
                    .disabled(!canSave)
                }
            }
            .sheet(item: $option) { option in
                switch option {
                case .payer: PayerSheet(draft: $draft, members: members)
                case .split: SplitSheet(draft: $draft, members: members)
                case .details: DetailsSheet(draft: $draft)
                case .rate: RateSheet(draft: $draft)
                }
            }
            .confirmationDialog("Delete this expense?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await delete() } }
            } message: {
                Text("Balances update for everyone in the group.")
            }
            .task(id: groupId) { await prepareGroup() }
            .task(id: rateKey) { await fetchMarketRate() }
            .task {
                guard editing == nil else { return }
                try? await Task.sleep(for: .milliseconds(350))
                focus = .amount
            }
            .interactiveDismissDisabled(editing == nil && !draft.amountText.isEmpty)
            .errorAlert($error)
        }
        .themedSheet()
    }

    private var title: LocalizedStringKey {
        if editing != nil { return "Edit expense" }
        return isPersonal ? "Log spending" : "New expense"
    }

    // MARK: Group

    @ViewBuilder
    private var groupChip: some View {
        let label = HStack(spacing: 6) {
            if let group {
                GroupBadge(emoji: group.emoji, size: 22, personal: group.isPersonal)
                Text(group.isPersonal ? String(localized: "My ledger") : group.name)
                    .lineLimit(1)
            } else {
                ProgressView().controlSize(.small)
            }
            if editing == nil {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Theme.text)
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .background(Theme.fill, in: .capsule)

        if editing == nil {
            Menu {
                Picker("Group", selection: $groupId) {
                    if let personal = ledger.personalGroup {
                        Label("My ledger", systemImage: "book.closed").tag(Optional(personal.id))
                    }
                    ForEach(ledger.sharedGroups) { group in
                        Text(verbatim: "\(group.emoji ?? "👥") \(group.name)").tag(Optional(group.id))
                    }
                }
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Group")
        } else {
            label
        }
    }

    // MARK: Amount and description

    private var amountField: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Menu {
                    Picker("Currency", selection: Binding(get: { draft.currency }, set: { draft.setCurrency($0) })) {
                        ForEach(currencyChoices, id: \.self) { code in
                            Text(verbatim: "\(code) · \(Currency.name(code))").tag(code)
                        }
                    }
                } label: {
                    Text(Currency.symbol(draft.currency))
                        .moneyFont(size: 30, weight: .semibold)
                        .foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Currency")
                TextField("0", text: Binding(
                    get: { draft.amountText },
                    set: { draft.amountText = Currency.sanitizeInput($0) }))
                    .keyboardType(.decimalPad)
                    .moneyFont(size: amountFontSize)
                    .foregroundStyle(Theme.text)
                    .fixedSize()
                    .focused($focus, equals: .amount)
                    .accessibilityLabel("Amount")
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .onTapGesture { focus = .amount }
            if let problem = draft.amountProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Theme.negative)
            }
            if group != nil, draft.needsRate { conversionLine }
        }
    }

    /// "≈ NT$447 · 1 CNY = 4.4712 TWD": what the expense counts as in the group. Tap to type a rate.
    private var conversionLine: some View {
        Button {
            option = .rate
        } label: {
            HStack(spacing: 4) {
                if let rate = draft.rate {
                    if let converted = draft.convertedTotal {
                        Text(verbatim: "≈ \(Currency.format(converted, draft.groupCurrency)) ·")
                    }
                    Text(verbatim: "1 \(draft.currency) = \(Currency.formatRate(rate)) \(draft.groupCurrency)")
                    if draft.customRate != nil { Text("(your rate)") }
                } else if let problem = draft.rateProblem {
                    Text(problem).foregroundStyle(Theme.negative)
                } else {
                    Text("Converted to \(draft.groupCurrency) at the day's rate")
                }
                Image(systemName: "pencil")
                    .font(.caption2.weight(.semibold))
            }
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)
            .monospacedDigit()
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Change the exchange rate"))
    }

    private var amountFontSize: CGFloat {
        switch draft.amountText.count {
        case 0...6: 60
        case 7...9: 48
        default: 38
        }
    }

    private var currencyChoices: [String] {
        var codes = Currency.common
        if !codes.contains(draft.currency) { codes.insert(draft.currency, at: 0) }
        return codes
    }

    private var descriptionField: some View {
        TextField(
            isPersonal ? "What did you spend on?" : "What was it for?",
            text: Binding(get: { draft.description }, set: { draft.describe($0) }))
            .font(.title3)
            .multilineTextAlignment(.center)
            .focused($focus, equals: .description)
            .submitLabel(.done)
            .onSubmit { if canSave { Task { await save() } } }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .foregroundStyle(Theme.text)
            .background(Theme.fill, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private var categoryChip: some View {
        let category = draft.category
        return Button {
            pickingCategory = true
        } label: {
            HStack(spacing: 6) {
                Text(category.emoji)
                Text(category.title)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .opacity(0.6)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.fill, in: .capsule)
            .contentShape(.capsule)
            .animation(.snappy, value: category)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Category: \(String(localized: category.title))"))
        .popover(isPresented: $pickingCategory) {
            CategoryGrid(selection: category) { picked in
                draft.category = picked
                draft.categoryChosen = true
                pickingCategory = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: Options

    private var optionChips: some View {
        FlowLayout(spacing: 8) {
            if !isPersonal {
                OptionChip(
                    symbol: "creditcard", text: payerSummary,
                    warning: draft.payerProblem(members: members) != nil && draft.hasValidAmount
                ) { option = .payer }
                OptionChip(
                    symbol: "person.2", text: splitSummary,
                    warning: draft.hasValidAmount && !draft.splitPreview(members).isValid
                ) { option = .split }
            }
            OptionChip(symbol: draft.note.isEmpty ? "calendar" : "note.text", text: dateSummary) {
                option = .details
            }
        }
    }

    private var payerSummary: String {
        if draft.multiplePayers {
            let count = members.filter { (Currency.parseInput(draft.payerAmounts[$0.id] ?? "") ?? 0) > 0 }.count
            return String(localized: "\(count) people paid")
        }
        guard let id = draft.payerId, let member = group?.member(id) else { return String(localized: "Paid by") }
        return member.isMe ? String(localized: "Paid by you") : String(localized: "Paid by \(member.name)")
    }

    private var splitSummary: String {
        switch draft.method {
        case .equal: String(localized: "Split equally · \(draft.splitMembers(members).count)")
        case .exact: String(localized: "Split by amounts")
        case .percent: String(localized: "Split by percent")
        case .shares: String(localized: "Split by shares")
        }
    }

    private var dateSummary: String {
        let day = DayTitle.short(for: draft.date)
        return draft.note.isEmpty ? day : String(localized: "\(day) · Note")
    }

    // MARK: Editing

    private func editFooter(_ expense: Expense) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 5) {
                Text("Added by")
                AttributionLabel(attribution: expense.createdBy)
                Text(verbatim: "·")
                Text(expense.createdAt.formatted(date: .abbreviated, time: .omitted))
            }
            if let updatedBy = expense.updatedBy {
                HStack(spacing: 5) {
                    Text("Edited by")
                    AttributionLabel(attribution: updatedBy)
                }
            }
            Button("Delete expense", systemImage: "trash", role: .destructive) { confirmDelete = true }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.negative)
                .padding(.top, 8)
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
        .padding(.top, 12)
    }

    // MARK: Save bar

    private var saveBar: some View {
        Button {
            Task { await save() }
        } label: {
            Group {
                if saving {
                    ProgressView().tint(Theme.onAccent)
                } else {
                    ProminentLabel(title: editing == nil ? "Save" : "Save changes")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.accent)
        .controlSize(.large)
        .disabled(!canSave)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    // MARK: Loading

    private var rateKey: RateKey? {
        guard group != nil, draft.needsRate else { return nil }
        return RateKey(from: draft.currency, to: draft.groupCurrency, day: APIDate.string(from: draft.date))
    }

    /// The market rate for the preview. Without one the server still converts when saving.
    private func fetchMarketRate() async {
        guard let key = rateKey, let date = APIDate.date(from: key.day) else { return }
        let rate = try? await ledger.marketRate(from: key.from, to: key.to, on: date)
        guard !Task.isCancelled, rateKey == key else { return }
        draft.marketRate = rate
    }

    private func prepareGroup() async {
        if groupId == nil {
            if ledger.groups.isEmpty { try? await ledger.refreshAll() }
            groupId = ledger.personalGroup?.id ?? ledger.sharedGroups.first?.id
            return
        }
        guard let id = groupId else { return }
        if ledger.details[id] == nil {
            do { try await ledger.refreshGroup(id) } catch { self.error = error.localizedDescription }
        }
        configure()
    }

    private func configure() {
        guard let group, configuredFor != group.id else { return }
        let first = configuredFor == nil
        configuredFor = group.id
        if first, let editing, editing.groupId == group.id {
            draft = ExpenseDraft(editing: editing, in: group)
        } else {
            draft.reset(for: group, keepCurrency: !first && !draft.amountText.isEmpty)
        }
    }

    // MARK: Actions

    private func save() async {
        guard let group, canSave else { return }
        saving = true
        defer { saving = false }
        do {
            try await ledger.saveExpense(
                groupId: group.id, editing: editing?.id,
                body: draft.body(personal: group.isPersonal, members: members))
            if editing == nil { lastGroupId = group.id }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() async {
        guard let editing else { return }
        do {
            try await ledger.deleteExpense(editing)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Every category as a tile, for the category chip's popover.
struct CategoryGrid: View {
    var selection: ExpenseCategory
    var onPick: (ExpenseCategory) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(70), spacing: 8), count: 4), spacing: 14) {
            ForEach(ExpenseCategory.pickable) { category in
                Button {
                    onPick(category)
                } label: {
                    VStack(spacing: 5) {
                        CategoryIcon(category: category, size: 44)
                            .overlay {
                                if category == selection {
                                    Circle()
                                        .strokeBorder(Theme.accent, lineWidth: 2)
                                        .padding(-3)
                                }
                            }
                        Text(category.title)
                            .font(.caption2)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(width: 70)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(category == selection ? .isSelected : [])
            }
        }
        .padding(16)
        .presentationBackground(Theme.surface)
        .sensoryFeedback(.selection, trigger: selection)
    }
}
