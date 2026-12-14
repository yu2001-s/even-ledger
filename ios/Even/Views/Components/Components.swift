import SwiftUI

// MARK: Icons and avatars

struct CategoryIcon: View {
    var category: ExpenseCategory
    var size: CGFloat = 40

    var body: some View {
        Text(category.emoji)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(Theme.fill, in: .circle)
            .accessibilityHidden(true)
    }
}

struct MemberAvatar: View {
    var name: String
    var size: CGFloat = 32
    var dimmed = false

    private var initials: String {
        let words = name.split(separator: " ").filter { !$0.isEmpty }
        if words.count >= 2, let first = words[0].first, let second = words[1].first,
           first.isASCII, second.isASCII {
            return String([first, second]).uppercased()
        }
        return name.first.map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(dimmed ? Theme.secondaryText : Theme.text)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [Color(hex: 0x4A4A50), Color(hex: 0x323236)], startPoint: .top, endPoint: .bottom),
                in: .circle)
            .accessibilityHidden(true)
    }
}

struct GroupBadge: View {
    var emoji: String?
    var size: CGFloat = 44
    var personal = false

    var body: some View {
        Text(personal ? "📒" : emoji?.isEmpty == false ? emoji! : "👥")
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(Theme.fill, in: .circle)
            .accessibilityHidden(true)
    }
}

// MARK: Balances

enum BalanceTone {
    case owed, owes, settled

    init(_ amount: Decimal) {
        self = amount > 0 ? .owed : amount < 0 ? .owes : .settled
    }

    var color: Color {
        switch self {
        case .owed: Theme.positive
        case .owes: Theme.negative
        case .settled: Theme.secondaryText
        }
    }
}

/// A group row's balance: "you're owed NT$1,200" / "you owe NT$350" /
/// "settled up"; a second currency gets its own line.
struct MyBalanceLabel: View {
    var balance: [Money]
    var alignment: HorizontalAlignment = .trailing

    var body: some View {
        let nonzero = balance.filter { $0.amount != 0 }
        if nonzero.isEmpty {
            Text("settled up")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        } else {
            VStack(alignment: alignment, spacing: 2) {
                ForEach(nonzero, id: \.currency) { money in
                    let tone = BalanceTone(money.amount)
                    VStack(alignment: alignment, spacing: 0) {
                        Text(tone == .owed ? "you're owed" : "you owe")
                            .font(.caption)
                        Text(Currency.format(abs(money.amount), money.currency))
                            .moneyFont(.subheadline)
                    }
                    .foregroundStyle(tone.color)
                }
            }
        }
    }
}

/// A member's balance: "gets back NT$500" / "owes NT$500".
struct MemberBalanceText: View {
    var balance: [Money]

    var body: some View {
        let nonzero = balance.filter { $0.amount != 0 }
        if nonzero.isEmpty {
            Text("settled up").foregroundStyle(Theme.secondaryText)
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(nonzero, id: \.currency) { money in
                    let amount = Currency.format(abs(money.amount), money.currency)
                    Group {
                        if money.amount > 0 {
                            Text("gets back \(amount)")
                        } else {
                            Text("owes \(amount)")
                        }
                    }
                    .foregroundStyle(BalanceTone(money.amount).color)
                    .monospacedDigit()
                }
            }
        }
    }
}

// MARK: Attribution

/// Who did something; agents get a sparkle badge: "✨ Claude for Alice".
struct AttributionLabel: View {
    var attribution: Attribution

    var body: some View {
        if attribution.isAgent {
            AgentBadge(agentName: attribution.agentName, userName: attribution.userName)
        } else {
            Text(attribution.userName)
        }
    }
}

struct AgentBadge: View {
    var agentName: String?
    var userName: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let agent = agentName?.isEmpty == false ? agentName! : String(localized: "Agent")
        HStack(spacing: 3) {
            Image(systemName: "sparkles")
            Text("\(agent) for \(userName)")
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Theme.agent)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Theme.agent.opacity(0.16), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Chips

/// A capsule that opens an option: "Paid by you ▾".
struct OptionChip: View {
    var symbol: String
    var text: String
    var warning = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: warning ? "exclamationmark.circle.fill" : symbol)
                    .font(.footnote.weight(.semibold))
                Text(text)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(warning ? Theme.negative : Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.fill, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Lays children out in centered rows that wrap.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var alignment: HorizontalAlignment = .center

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = alignment == .center ? bounds.minX + (bounds.width - row.width) / 2 : bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

// MARK: Misc

struct CopyButton: View {
    var text: String
    var label: LocalizedStringKey = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
    }
}

extension View {
    /// Shows `message` in an alert while it is non-nil.
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert(
            "Something went wrong",
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: { if !$0 { message.wrappedValue = nil } }),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(message.wrappedValue ?? "") })
    }
}

enum DayTitle {
    /// "Today", "Yesterday", "Tuesday, October 20" or with the year when not this year.
    static func string(for date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
        return date.formatted(.dateTime.year().month(.wide).day())
    }

    /// "Today", "Yesterday" or "Oct 20".
    static func short(for date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.year().month(.abbreviated).day())
    }
}

/// Lets a long URL wrap after its dots, dashes and slashes when displayed.
func wrappable(_ text: String) -> String {
    var result = ""
    for character in text {
        result.append(character)
        if ".-/".contains(character) { result.append("\u{200B}") }
    }
    return result
}

extension Decimal {
    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }
}
