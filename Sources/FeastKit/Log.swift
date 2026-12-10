import Foundation

/// Reading the food log: days, hours, totals, and what you eat most.
enum FoodLog {
    static func day(_ entries: [Entry], _ day: Date, calendar: Calendar = .current) -> [Entry] {
        entries.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
    }

    static func totals(_ entries: [Entry]) -> Nutrients { Nutrients.sum(entries.map(\.nutrients)) }

    /// Entries by hour of the day (0–23).
    static func byHour(_ entries: [Entry], calendar: Calendar = .current) -> [Int: [Entry]] {
        Dictionary(grouping: entries) { calendar.component(.hour, from: $0.date) }
    }

    /// The hours the timeline shows: from 6:00 (or the first thing logged) to 23:00 (or later).
    static func hours(for entries: [Entry], now: Date, calendar: Calendar = .current) -> ClosedRange<Int> {
        let hs = entries.map { calendar.component(.hour, from: $0.date) }
        let first = min(hs.min() ?? 6, 6)
        let last = max(hs.max() ?? 23, 23)
        return first...last
    }

    /// Foods you log most, as (food id, count), over the last `days`.
    static func uses(_ entries: [Entry], days: Double = 60, now: Date = Date()) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        for e in entries where e.date > now.addingTimeInterval(-days * 86_400) {
            if let id = e.foodID { out[id, default: 0] += 1 }
        }
        return out
    }

    /// Recent foods, newest first, each once, with the amount you last had.
    static func recent(_ entries: [Entry], limit: Int = 20) -> [(foodID: UUID, grams: Double)] {
        var seen = Set<UUID>()
        var out: [(UUID, Double)] = []
        for e in entries.sorted(by: { $0.date > $1.date }) {
            guard let id = e.foodID, !seen.contains(id) else { continue }
            seen.insert(id)
            out.append((id, e.grams))
            if out.count == limit { break }
        }
        return out
    }

    /// The amount you usually have of a food: your last amount, else its first serving, else 100 g.
    static func usualGrams(for food: Food, entries: [Entry]) -> Double {
        if let last = entries.filter({ $0.foodID == food.id }).max(by: { $0.date < $1.date }), last.grams > 0 { return last.grams }
        return food.servings.first?.grams ?? 100
    }

    /// Whole-day totals for the last `days` days (oldest first), for Progress.
    static func daily(_ entries: [Entry], days: Int, now: Date = Date(), calendar: Calendar = .current) -> [(day: Date, total: Nutrients)] {
        let today = calendar.startOfDay(for: now)
        return (0..<days).reversed().compactMap { back in
            guard let d = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            return (d, totals(day(entries, d, calendar: calendar)))
        }
    }
}
