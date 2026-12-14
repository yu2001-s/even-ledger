import SwiftUI

/// What tapping an expense opens: the Quick Add editor for expenses, a small
/// summary with Delete for payments.
struct ExpenseSheet: View {
    var expense: Expense

    @Environment(LedgerStore.self) private var ledger

    var body: some View {
        if expense.isPayment, let group = ledger.details[expense.groupId] {
            PaymentSheet(payment: expense, group: group)
        } else {
            QuickAddView(editing: expense)
        }
    }
}

/// Opens an expense known only by ID, such as from the activity feed.
struct ExpenseLoaderSheet: View {
    var expenseId: String

    @Environment(LedgerStore.self) private var ledger
    @State private var expense: Expense?
    @State private var failed: String?

    var body: some View {
        Group {
            if let expense {
                ExpenseSheet(expense: expense)
            } else if let failed {
                ContentUnavailableView(
                    "Couldn't open this expense", systemImage: "exclamationmark.triangle",
                    description: Text(failed))
            } else {
                ProgressView()
            }
        }
        .themedSheet()
        .task {
            do {
                let loaded = try await ledger.expense(expenseId)
                if ledger.details[loaded.groupId] == nil { _ = try? await ledger.refreshGroup(loaded.groupId) }
                expense = loaded
            } catch {
                failed = error.localizedDescription
            }
        }
    }
}

/// A recorded payment: who paid whom, and a way to delete it.
struct PaymentSheet: View {
    var payment: Expense
    var group: LedgerGroup

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                CategoryIcon(category: .payment, size: 56)
                    .padding(.top, 8)
                if let from = payment.paidBy.first?.memberId, let to = payment.split.lines.first?.memberId {
                    Text(PaymentTitle.string(from: from, to: to, in: group))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
                Text(Currency.format(payment.amount, payment.currency))
                    .moneyFont(size: 40)
                if let converted = payment.converted {
                    Text(verbatim: "≈ \(converted.formatted)")
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                }
                Text(payment.day.formatted(date: .long, time: .omitted))
                    .foregroundStyle(Theme.secondaryText)
                if let note = payment.note, !note.isEmpty {
                    Text(note)
                        .foregroundStyle(Theme.secondaryText)
                }
                HStack(spacing: 5) {
                    Text("Recorded by")
                    AttributionLabel(attribution: payment.createdBy)
                }
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Delete payment", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    .foregroundStyle(Theme.negative)
                    .padding(.bottom, 12)
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .background(Theme.background)
            .navigationTitle("Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
            .confirmationDialog("Delete this payment?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        do {
                            try await ledger.deleteExpense(payment)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
            } message: {
                Text("Balances update for everyone in the group.")
            }
            .errorAlert($error)
        }
        .presentationDetents([.medium])
        .themedSheet()
    }
}
