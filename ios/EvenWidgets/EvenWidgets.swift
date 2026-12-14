import AppIntents
import SwiftUI
import WidgetKit

@main
struct EvenWidgets: WidgetBundle {
    var body: some Widget {
        SpendingWidget()
        AddExpenseWidget()
        AddExpenseControl()
    }
}

// MARK: Look

/// The app's dark palette, kept here so the extension stays small.
private enum Palette {
    static let background = Color(red: 0.067, green: 0.067, blue: 0.075)
    static let fill = Color(red: 0.165, green: 0.165, blue: 0.18)
    static let text = Color(red: 0.96, green: 0.96, blue: 0.97)
    static let secondary = Color(red: 0.557, green: 0.557, blue: 0.584)
    static let accent = Color(red: 0.976, green: 0.729, blue: 0.169)
    static let positive = Color(red: 0.353, green: 0.816, blue: 0.557)
    static let negative = Color(red: 1, green: 0.455, blue: 0.4)
}

// MARK: Timeline

struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
}

/// Reads what the app last wrote. The app reloads the timelines whenever its
/// data changes, so an hourly refresh is only a fallback.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview ? .placeholder : WidgetSnapshot.load() ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = SnapshotEntry(date: .now, snapshot: WidgetSnapshot.load() ?? .placeholder)
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }
}

// MARK: Spending

/// This month's spending: amount and week bars at home-screen sizes, a line
/// or two on the Lock Screen. The medium size adds the current group's
/// balance and an add button.
struct SpendingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.even.spending", provider: SnapshotProvider()) { entry in
            SpendingView(snapshot: entry.snapshot)
                .containerBackground(Palette.background, for: .widget)
        }
        .configurationDisplayName("Spending")
        .description("This month's spending and your balance in the current group.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

private struct SpendingView: View {
    var snapshot: WidgetSnapshot
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Text("Spent \(snapshot.monthSpent)")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("Spent this month")
                    .font(.caption2)
                    .widgetAccentable()
                Text(snapshot.monthSpent)
                    .font(.headline)
                    .monospacedDigit()
                if let line = snapshot.balance.first {
                    Text(line.owedToMe ? "Owed \(line.text)" : "You owe \(line.text)")
                        .font(.caption2)
                }
            }
            .widgetURL(URL(string: "even://stats"))
        case .systemMedium:
            HStack(spacing: 16) {
                summary
                Divider().overlay(Palette.fill)
                VStack(alignment: .leading, spacing: 6) {
                    Text(snapshot.groupName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                    if snapshot.balance.isEmpty {
                        Text("Settled up")
                            .font(.headline)
                            .foregroundStyle(Palette.text)
                    }
                    ForEach(snapshot.balance, id: \.self) { line in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(line.owedToMe ? "You're owed" : "You owe")
                                .font(.caption2)
                                .foregroundStyle(Palette.secondary)
                            Text(line.text)
                                .font(.headline)
                                .monospacedDigit()
                                .foregroundStyle(line.owedToMe ? Palette.positive : Palette.negative)
                                .minimumScaleFactor(0.6)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Link(destination: URL(string: "even://add")!) {
                        Label("Add", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Palette.accent, in: .capsule)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .widgetURL(URL(string: "even://overview"))
        default:
            summary
                .widgetURL(URL(string: "even://stats"))
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Spent this month")
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.secondary)
            Text(snapshot.monthSpent)
                .font(.system(size: 26, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Palette.text)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Spacer(minLength: 0)
            WeekBars(values: snapshot.week)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WeekBars: View {
    var values: [Double]

    var body: some View {
        let peak = max(values.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                Capsule()
                    .fill(value > 0 ? Palette.accent.opacity(index == values.count - 1 ? 1 : 0.75) : Palette.fill)
                    .frame(width: 6, height: value > 0 ? max(6, 34 * value / peak) : 6)
            }
        }
        .frame(height: 34, alignment: .bottom)
    }
}

// MARK: Add

/// One tap to Quick Add, from the Home Screen or the Lock Screen.
struct AddExpenseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.even.add", provider: SnapshotProvider()) { entry in
            AddView(snapshot: entry.snapshot)
                .containerBackground(Palette.background, for: .widget)
                .widgetURL(URL(string: "even://add"))
        }
        .configurationDisplayName("Add expense")
        .description("Log an expense in one tap.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

private struct AddView: View {
    var snapshot: WidgetSnapshot
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
            }
            .accessibilityLabel("Add expense")
        } else {
            VStack(alignment: .leading) {
                Image(systemName: "plus")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.black)
                    .frame(width: 46, height: 46)
                    .background(Palette.accent, in: .circle)
                Spacer()
                Text("Add expense")
                    .font(.headline)
                    .foregroundStyle(Palette.text)
                Text(snapshot.groupName)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Control Center, Lock Screen and Action button: open Quick Add.
struct AddExpenseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.even.add.control") {
            ControlWidgetButton(action: AddExpenseIntent()) {
                Label("Add expense", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Add expense")
        .description("Open Even ready to log an expense.")
    }
}
