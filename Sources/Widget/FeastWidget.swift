import WidgetKit
import SwiftUI

private let accent = Color(red: 34 / 255.0, green: 197 / 255.0, blue: 94 / 255.0)
private let background = Color(red: 30 / 255.0, green: 30 / 255.0, blue: 30 / 255.0)

@main
struct FeastWidgets: WidgetBundle {
    var body: some Widget {
        FeastNextMealWidget()
    }
}

struct MealEntry: TimelineEntry {
    let date: Date
    let snapshot: MealsSnapshot?
}

struct MealProvider: TimelineProvider {
    func placeholder(in context: Context) -> MealEntry { MealEntry(date: Date(), snapshot: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (MealEntry) -> Void) {
        completion(MealEntry(date: Date(), snapshot: context.isPreview ? .placeholder : (MealsSnapshotIO.read() ?? .placeholder)))
    }

    /// An entry now and one as each meal's window closes, so the widget moves on to the next meal by itself.
    func getTimeline(in context: Context, completion: @escaping (Timeline<MealEntry>) -> Void) {
        let now = Date()
        let snap = MealsSnapshotIO.read()
        let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
        var dates = [now]
        for m in snap?.meals ?? [] {
            let end = m.time.addingTimeInterval(45 * 60 + 60)
            if end > now, end < midnight { dates.append(end) }
        }
        dates.append(midnight)
        let entries = dates.sorted().map { MealEntry(date: $0, snapshot: snap) }
        completion(Timeline(entries: entries, policy: .after(midnight.addingTimeInterval(60))))
    }
}

struct FeastNextMealWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FeastNextMeal", provider: MealProvider()) { entry in
            MealWidgetView(entry: entry)
                .containerBackground(for: .widget) { background }
        }
        .configurationDisplayName("Next meal")
        .description("Your next meal, timed around training, and today's calories.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct MealWidgetView: View {
    let entry: MealEntry
    @Environment(\.widgetFamily) private var family

    private var next: MealsSnapshot.Meal? { entry.snapshot?.next(at: entry.date) }
    private var today: MealsSnapshot? {
        guard let s = entry.snapshot, Calendar.current.isDate(s.made, inSameDayAs: entry.date) else { return nil }
        return s
    }

    private func macros(_ m: MealsSnapshot.Meal) -> String {
        "P \(Int(m.protein)) · C \(Int(m.carbs)) · F \(Int(m.fat))"
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            if let m = next {
                Text("\(m.time.formatted(date: .omitted, time: .shortened)) \(m.title)")
            } else {
                Text("Open FEAST")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let m = next {
                    Text(m.time.formatted(date: .omitted, time: .shortened)).font(.headline)
                    Text(m.title).font(.caption).lineLimit(1)
                    Text(macros(m)).font(.caption2).lineLimit(1)
                } else {
                    Text("FEAST").font(.headline)
                    Text(today == nil ? "Open to plan today" : "Done for today").font(.caption)
                }
            }
        case .systemMedium:
            HStack(spacing: 16) {
                meal
                Divider().overlay(Color.white.opacity(0.2))
                calories.frame(width: 96)
            }
        default:
            meal
        }
    }

    private var meal: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: next?.symbol ?? "fork.knife").foregroundStyle(accent)
                Text("NEXT MEAL").font(.caption2.weight(.heavy)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let m = next {
                Text(m.time.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(m.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                Text(macros(m)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                if m.lowFat {
                    Text("Light: low fat and fibre").font(.caption2).foregroundStyle(accent).lineLimit(1)
                }
            } else {
                Text(today == nil ? "Open FEAST to plan today." : "That's all for today.")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var calories: some View {
        let target = today?.kcalTarget ?? 0
        let eaten = today?.kcalEaten ?? 0
        return VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: target > 0 ? min(eaten / target, 1) : 0)
                    .stroke(accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(target > 0 ? "\(Int(max(target - eaten, 0)))" : "–")
                        .font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text("kcal left").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
        }
    }
}
