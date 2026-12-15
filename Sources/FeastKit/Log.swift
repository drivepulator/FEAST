import Foundation

/// Reading the food log: days, hours, totals, and what you eat most.
enum FoodLog {
    static func day(_ entries: [Entry], _ day: Date, calendar: Calendar = .current) -> [Entry] {
        entries.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
    }

    static func totals(_ entries: [Entry]) -> Nutrients { Nutrients.sum(entries.map(\.nutrients)) }

    /// Calories per day (keyed by start of day) for the whole log, in one pass.
    static func kcalByDay(_ entries: [Entry], calendar: Calendar = .current) -> [Date: Double] {
        var out: [Date: Double] = [:]
        for e in entries { out[calendar.startOfDay(for: e.date), default: 0] += e.nutrients.kcal }
        return out
    }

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
    /// Parts of a photographed meal are left out (no "frying oil"); the whole meal is offered instead.
    static func recent(_ entries: [Entry], limit: Int = 20) -> [(foodID: UUID, grams: Double)] {
        var seen = Set<UUID>()
        var out: [(UUID, Double)] = []
        for e in entries.sorted(by: { $0.date > $1.date }) {
            guard e.mealID == nil, let id = e.foodID, !seen.contains(id) else { continue }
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

    // MARK: Shortcuts

    /// Foods you usually have around this time of day: logged on at least two earlier days within
    /// 90 minutes of `time`, over the last six weeks. Most days first, with your last amount.
    static func goTos(_ entries: [Entry], around time: Date, now: Date = Date(), limit: Int = 5,
                      calendar: Calendar = .current) -> [(foodID: UUID, grams: Double)] {
        let today = calendar.startOfDay(for: now)
        let minute = { (d: Date) -> Int in calendar.component(.hour, from: d) * 60 + calendar.component(.minute, from: d) }
        let target = minute(time)
        var days: [UUID: Set<Date>] = [:]
        var last: [UUID: (Date, Double)] = [:]
        for e in entries where e.date < today && e.date > today.addingTimeInterval(-42 * 86_400) {
            guard e.mealID == nil, let id = e.foodID, abs(minute(e.date) - target) <= 90 else { continue }
            days[id, default: []].insert(calendar.startOfDay(for: e.date))
            if (last[id]?.0 ?? .distantPast) < e.date { last[id] = (e.date, e.grams) }
        }
        return days.filter { $0.value.count >= 2 }
            .sorted { a, b in a.value.count != b.value.count ? a.value.count > b.value.count : (last[a.key]?.0 ?? .distantPast) > (last[b.key]?.0 ?? .distantPast) }
            .prefix(limit)
            .compactMap { id, _ in last[id].map { (id, $0.1) } }
    }

    /// A day's entries grouped into meals: anything logged within 45 minutes of the one before.
    static func meals(_ entries: [Entry]) -> [[Entry]] {
        var out: [[Entry]] = []
        for e in entries.sorted(by: { $0.date < $1.date }) {
            if let last = out.last?.last, e.date.timeIntervalSince(last.date) <= 45 * 60 {
                out[out.count - 1].append(e)
            } else {
                out.append([e])
            }
        }
        return out
    }

    /// What the timeline shows as one row: a photographed meal's parts together, anything else alone.
    struct Group: Identifiable {
        var id: UUID
        var name: String?
        var entries: [Entry]
    }

    static func groups(_ entries: [Entry]) -> [Group] {
        var out: [Group] = []
        for e in entries {
            if let m = e.mealID, let i = out.firstIndex(where: { $0.id == m }) {
                out[i].entries.append(e)
            } else {
                out.append(Group(id: e.mealID ?? e.id, name: e.mealID == nil ? nil : e.mealName ?? "Meal", entries: [e]))
            }
        }
        return out
    }

    /// Fresh copies of `items` starting at `date`, keeping the gaps between them.
    static func copy(_ items: [Entry], to date: Date) -> [Entry] {
        guard let first = items.map(\.date).min() else { return [] }
        // A copied photo meal is a meal of its own, so deleting one leaves the other.
        var meals: [UUID: UUID] = [:]
        return items.map { e in
            var c = e
            c.id = UUID()
            if let m = e.mealID {
                let new = meals[m] ?? UUID()
                meals[m] = new
                c.mealID = new
            }
            c.date = date.addingTimeInterval(e.date.timeIntervalSince(first))
            return c
        }
    }

    /// Meals worth copying: yesterday's and the same weekday last week's (training weeks repeat).
    static func copyable(_ entries: [Entry], now: Date = Date(), calendar: Calendar = .current) -> [(label: String, meal: [Entry])] {
        var out: [(String, [Entry])] = []
        for (back, label) in [(1, "Yesterday"), (7, "Last \(now.formatted(.dateTime.weekday(.wide)))")] {
            guard let d = calendar.date(byAdding: .day, value: -back, to: now) else { continue }
            for m in meals(day(entries, d, calendar: calendar)) { out.append((label, m)) }
        }
        return out
    }
}
