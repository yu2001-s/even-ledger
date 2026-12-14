import SwiftUI
import UIKit

/// Even's look: a quiet dark interface of near-black and graphite cards,
/// white type, and one amber accent saved for the add button, charts and
/// selection. Money direction is the only other color: green for money
/// coming to you, coral for money you owe. The app always runs dark.
enum Theme {
    /// The add button, chart bars, selection and the selected tab.
    static let accent = Color("AccentColor")
    /// Text and symbols on `accent`.
    static let onAccent = Color(hex: 0x1A1405)
    static let background = Color(hex: 0x111113)
    /// Cards and list rows.
    static let surface = Color(hex: 0x1D1D20)
    /// Chips, inputs, avatar and icon circles, secondary buttons.
    static let fill = Color(hex: 0x2A2A2E)
    static let separator = Color(hex: 0x2E2E33)
    static let text = Color(hex: 0xF5F5F7)
    static let secondaryText = Color(hex: 0x8E8E95)
    /// "You're owed".
    static let positive = Color(hex: 0x5AD08E)
    /// "You owe".
    static let negative = Color(hex: 0xFF7466)
    /// Small emphasis: the personal ledger, the current month in charts.
    static let highlight = accent
    /// Agent attributions.
    static let agent = Color(hex: 0xB7A4FF)

    /// Positive for money coming to you, negative for money you owe.
    static func amountColor(_ amount: Decimal) -> Color {
        amount > 0 ? positive : amount < 0 ? negative : secondaryText
    }

    /// Opacity of a tinted tile's background.
    static func tintOpacity(_ colorScheme: ColorScheme) -> Double { 0.2 }

    @MainActor
    static func applyAppearance() {
        let title = UIColor(hex: 0xF5F5F7)
        let navigation = UINavigationBar.appearance()
        navigation.largeTitleTextAttributes = [.foregroundColor: title]
        navigation.titleTextAttributes = [.foregroundColor: title]
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
    }
}

extension View {
    /// Money in SF Pro with tabular digits.
    func moneyFont(_ style: Font.TextStyle = .body, weight: Font.Weight = .semibold) -> some View {
        font(.system(style, weight: weight)).monospacedDigit()
    }

    func moneyFont(size: CGFloat, weight: Font.Weight = .bold) -> some View {
        font(.system(size: size, weight: weight)).monospacedDigit()
    }

    /// A list or form on the dark background with card rows.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background)
            .listRowBackground(Theme.surface)
            .listSectionSpacing(16)
    }

    /// A sheet on the dark background.
    func themedSheet() -> some View {
        presentationBackground(Theme.background)
    }

    /// A list row on the card color.
    func themedRow() -> some View {
        listRowBackground(Theme.surface)
            .listRowSeparatorTint(Theme.separator)
    }

    /// Label styling for prominent (accent) buttons.
    func onAccent() -> some View {
        foregroundStyle(Theme.onAccent)
    }

    /// A rounded graphite card, the building block of every screen.
    func card(padding: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: .rect(cornerRadius: 26, style: .continuous))
    }
}

/// A faint tile of `color` with its content drawn in that color.
struct TintedTile<Content: View>: View {
    var color: Color
    var size: CGFloat
    var circle = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background {
                shape.fill(Theme.fill)
                    .overlay(shape.fill(color.opacity(0.18)))
            }
    }

    private var shape: AnyShape {
        circle ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// A full-width prominent button label: dark text on amber.
struct ProminentLabel: View {
    var title: LocalizedStringKey
    var systemImage: String?

    var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.headline)
        .onAccent()
        .frame(maxWidth: .infinity)
    }
}

/// A card's small gray heading, with an optional trailing action: "Debts   See all ›".
struct CardHeader<Trailing: View>: View {
    var title: LocalizedStringKey
    var trailing: Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.headline.weight(.medium))
                .foregroundStyle(Theme.secondaryText)
            Spacer()
            trailing
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.title = title
        self.trailing = EmptyView()
    }
}
