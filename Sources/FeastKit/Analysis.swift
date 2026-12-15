import Foundation

/// The targets shown on one day, kept so past days are judged by the goal you had then.
struct DayTarget: Codable, Equatable {
    var day: Date
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double

    init(day: Date, kcal: Double, protein: Double, carbs: Double, fat: Double) {
        self.day = day; self.kcal = kcal; self.protein = protein; self.carbs = carbs; self.fat = fat
    }

    init(day: Date, _ t: DayTargets) { self.init(day: day, kcal: t.kcal, protein: t.protein, carbs: t.carbs, fat: t.fat) }
}

/// One thing food is counted in.
enum Nutrient: String, CaseIterable, Identifiable, Hashable {
    case kcal, protein, carbs, fat, fiber, sugar, sodium
    var id: String { rawValue }

    var name: String {
        switch self {
        case .kcal: return "Calories"
        case .protein: return "Protein"
        case .carbs: return "Carbs"
        case .fat: return "Fat"
        case .fiber: return "Fibre"
        case .sugar: return "Sugar"
        case .sodium: return "Sodium"
        }
    }

    var unit: String { self == .kcal ? "kcal" : self == .sodium ? "mg" : "g" }

    func amount(_ n: Nutrients) -> Double {
        switch self {
        case .kcal: return n.kcal
        case .protein: return n.protein
        case .carbs: return n.carbs
        case .fat: return n.fat
        case .fiber: return n.fiber ?? 0
        case .sugar: return n.sugar ?? 0
        case .sodium: return n.sodium ?? 0
        }
    }

    /// Nil for sugar and sodium, which are shown without a target.
    func target(_ t: DayTarget?) -> Double? {
        guard let t else { return nil }
        switch self {
        case .kcal: return t.kcal
        case .protein: return t.protein
        case .carbs: return t.carbs
        case .fat: return t.fat
        case .fiber: return Targets.fibre(kcal: t.kcal)
        case .sugar, .sodium: return nil
        }
    }

    /// Protein and fibre are a minimum; the rest is a number to land near.
    var isMinimum: Bool { self == .protein || self == .fiber }

    /// Within 10 % of the target (for a minimum: anything from 10 % under).
    func isHit(_ amount: Double, target: Double) -> Bool {
        guard target > 0 else { return false }
        return amount >= target * 0.9 && (isMinimum || amount <= target * 1.1)
    }
}

/// Everything known about one day.
struct DayRecord: Identifiable, Equatable {
    var day: Date
    var eaten: Nutrients = .zero
    /// Food was logged.
    var logged = false
    /// Logged, over, and not marked as missing something: the days averages are made from.
    var counts = false
    var weighed = false
    var target: DayTarget?
    var water: Double = 0
    var waterTarget: Double?
    var sessions: [TrainingSession] = []
    var id: Date { day }

    var trainingHours: Double { sessions.map(\.minutes).reduce(0, +) / 60 }
    var load: TrainingLoad { TrainingLoad.of(sessions) }
}

/// One dot or bar on a chart: a day, or the average of a week or month.
struct ChartPoint: Identifiable, Equatable {
    var day: Date
    var value: Double
    /// The range around the value, when there is one.
    var low: Double?
    var high: Double?
    var target: Double?
    /// The scale's own reading, on weight charts.
    var raw: Double?
    /// A day that doesn't count in averages (today, or marked as missing something).
    var partial = false
    var id: Date { day }
}

/// How far back a chart goes.
enum Span: String, CaseIterable, Identifiable {
    case week = "1W", month = "1M", quarter = "3M", half = "6M", year = "1Y", all = "All"
    var id: String { rawValue }
    var days: Int? {
        switch self {
        case .week: return 7
        case .month: return 30
        case .quarter: return 90
        case .half: return 182
        case .year: return 365
        case .all: return nil
        }
    }
}

/// What one bar or dot stands for.
enum Bin: String, CaseIterable, Identifiable {
    case day = "Daily", week = "Weekly", month = "Monthly"
    var id: String { rawValue }
    var component: Calendar.Component { self == .day ? .day : self == .week ? .weekOfYear : .month }
    /// What reads well for a range.
    static func usual(_ s: Span) -> Bin {
        switch s {
        case .week, .month, .quarter: return .day
        case .half, .year, .all: return .week
        }
    }
}

/// The maths behind Progress. Averages only use days that are over and fully logged, so this
/// morning's breakfast never reads as a 400 kcal day.
enum Analysis {
    static let maxDays = 730

    // MARK: Days

    /// One record per day, oldest first, from the first thing logged to today.
    static func records(entries: [Entry], water: [WaterEntry], weighIns: [WeighIn], incomplete: Set<Date>, now: Date,
                        calendar: Calendar = .current, target: (Date) -> DayTarget?, waterTarget: (Date) -> Double?,
                        sessions: (Date) -> [TrainingSession]) -> [DayRecord] {
        let today = calendar.startOfDay(for: now)
        var food: [Date: Nutrients] = [:]
        for e in entries { let d = calendar.startOfDay(for: e.date); food[d] = (food[d] ?? .zero) + e.nutrients }
        var drunk: [Date: Double] = [:]
        for w in water { drunk[calendar.startOfDay(for: w.date), default: 0] += w.ml }
        let weighed = Set(weighIns.map { calendar.startOfDay(for: $0.date) })
        let skipped = Set(incomplete.map { calendar.startOfDay(for: $0) })

        guard let oldest = ([food.keys.min(), drunk.keys.min(), weighed.min()].compactMap { $0 }).min(),
              let limit = calendar.date(byAdding: .day, value: -(maxDays - 1), to: today) else { return [] }
        var out: [DayRecord] = []
        var day = max(oldest, limit)
        while day <= today {
            let n = food[day] ?? .zero
            let logged = n.kcal > 0
            out.append(DayRecord(day: day, eaten: n, logged: logged, counts: logged && day < today && !skipped.contains(day),
                                 weighed: weighed.contains(day), target: target(day), water: drunk[day] ?? 0,
                                 waterTarget: waterTarget(day), sessions: sessions(day)))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    /// The last `days` items up to `end` (all of them for nil). `back` skips that many whole periods.
    static func last(_ days: Int?, of records: [DayRecord], back: Int = 0) -> [DayRecord] {
        guard let days else { return back == 0 ? records : [] }
        return Array(records.dropLast(days * back).suffix(days))
    }

    // MARK: Series

    static func series(_ n: Nutrient, _ records: [DayRecord]) -> [ChartPoint] {
        records.filter(\.logged).map {
            ChartPoint(day: $0.day, value: n.amount($0.eaten), target: n.target($0.target), partial: !$0.counts)
        }
    }

    static func series(_ trend: [WeightTrend.Point]) -> [ChartPoint] {
        trend.map { ChartPoint(day: $0.day, value: $0.trend, raw: $0.raw) }
    }

    /// Your whole burn (training included) day by day, each from the three weeks before it, with its range.
    static func burn(profile: Profile, records: [DayRecord], weighIns: [WeighIn], incomplete: Set<Date>,
                     cycleStarts: [Date] = [], calendar: Calendar = .current) -> [ChartPoint] {
        var kcal: [Date: Double] = [:], training: [Date: Double] = [:]
        for r in records {
            kcal[r.day] = r.eaten.kcal
            training[r.day] = Energy.training(r.sessions, bodyWeight: profile.bodyWeight)
        }
        return records.dropFirst(13).compactMap { r in
            guard let e = Adaptive.estimate(profile: profile, kcal: kcal, weighIns: weighIns, incompleteDays: incomplete,
                                            trainingKcal: { training[$0] ?? 0 }, cycleStarts: cycleStarts, now: r.day,
                                            calendar: calendar) else { return nil }
            return ChartPoint(day: r.day, value: e.observedBurn, low: e.observedBurn - e.margin, high: e.observedBurn + e.margin)
        }
    }

    /// Averages per week or month; days that don't count are left out.
    static func binned(_ points: [ChartPoint], by bin: Bin, calendar: Calendar = .current) -> [ChartPoint] {
        guard bin != .day else { return points }
        let groups = Dictionary(grouping: points.filter { !$0.partial }) { calendar.dateInterval(of: bin.component, for: $0.day)?.start ?? $0.day }
        return groups.map { start, p in
            ChartPoint(day: start, value: mean(p.map(\.value)) ?? 0, low: mean(p.compactMap(\.low)), high: mean(p.compactMap(\.high)),
                       target: mean(p.compactMap(\.target)), raw: mean(p.compactMap(\.raw)))
        }
        .sorted { $0.day < $1.day }
    }

    static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    /// The average of the points that count.
    static func average(_ points: [ChartPoint]) -> Double? { mean(points.filter { !$0.partial }.map(\.value)) }

    /// How a line moved over the last 3, 7, 14, 30 and 90 days. Spans it doesn't reach back to are left out.
    static func changes(_ points: [ChartPoint], spans: [Int] = [3, 7, 14, 30, 90], calendar: Calendar = .current) -> [(days: Int, change: Double)] {
        guard let last = points.last else { return [] }
        return spans.compactMap { n in
            guard let day = calendar.date(byAdding: .day, value: -n, to: last.day),
                  let then = points.last(where: { $0.day <= day }), day.timeIntervalSince(then.day) <= 2 * 86_400 else { return nil }
            return (n, last.value - then.value)
        }
    }

    // MARK: Against targets

    struct Score: Equatable {
        var average: Double
        /// The average target on the same days.
        var target: Double?
        var hit: Int
        var days: Int
    }

    static func score(_ n: Nutrient, _ records: [DayRecord]) -> Score? {
        let r = records.filter(\.counts)
        guard let avg = mean(r.map { n.amount($0.eaten) }) else { return nil }
        let hit = r.filter { d in n.target(d.target).map { n.isHit(n.amount(d.eaten), target: $0) } ?? false }.count
        return Score(average: avg, target: mean(r.compactMap { n.target($0.target) }), hit: hit, days: r.count)
    }

    /// Rest days against days with training.
    static func split(_ n: Nutrient, _ records: [DayRecord]) -> (training: Score, rest: Score)? {
        guard let t = score(n, records.filter { $0.load != .rest }), let r = score(n, records.filter { $0.load == .rest }) else { return nil }
        return (t, r)
    }

    // MARK: Where it came from

    struct Contributor: Identifiable, Equatable {
        var id: String
        var name: String
        var amount: Double
        /// Of everything eaten in the range, 0–1.
        var share: Double
        var times: Int
    }

    /// The foods that gave the most of something, largest first.
    static func contributors(_ entries: [Entry], _ n: Nutrient, limit: Int = 8) -> [Contributor] {
        var out: [String: Contributor] = [:]
        var total = 0.0
        for e in entries {
            let a = n.amount(e.nutrients)
            guard a > 0 else { continue }
            total += a
            let key = e.foodID?.uuidString ?? e.name.lowercased()
            var c = out[key] ?? Contributor(id: key, name: e.name, amount: 0, share: 0, times: 0)
            c.amount += a
            c.times += 1
            out[key] = c
        }
        guard total > 0 else { return [] }
        // Under half a percent rounds to 0 %: not worth a row.
        return out.values.filter { $0.amount / total >= 0.005 }.sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }.prefix(limit).map {
            var c = $0
            c.share = c.amount / total
            return c
        }
    }

    // MARK: Weight

    /// Trend change over the last 14 days, in kg a week.
    static func perWeek(_ points: [WeightTrend.Point]) -> Double? {
        guard let last = points.last, points.count >= 8 else { return nil }
        let back = points[max(0, points.count - 15)]
        let days = last.day.timeIntervalSince(back.day) / 86_400
        return days >= 7 ? (last.trend - back.trend) / days * 7 : nil
    }

    /// Where your weight lands on fight day if the trend keeps its pace. Nil with no fight in the next 16 weeks.
    /// While weight moves steadily an exponential average runs (1 − α) / α days behind it (9 here, less in
    /// its first weeks), so that much is added: without it a cut looks half a kilo worse than it is.
    static func onFightDay(_ points: [WeightTrend.Point], fight: Date?, now: Date) -> Double? {
        guard let fight, let last = points.last, let pace = perWeek(points) else { return nil }
        let weeks = fight.timeIntervalSince(last.day) / (7 * 86_400)
        guard fight > now, weeks <= 16 else { return nil }
        let a = WeightTrend.alpha
        let behind = (1 - a) / a * (1 - pow(1 - a, Double(points.count - 1)))
        return last.trend + pace * (weeks + behind / 7)
    }

    // MARK: Findings

    struct Finding: Identifiable, Equatable {
        enum Topic: String { case weight, fight, carbs, protein, weekend, logging }
        var topic: Topic
        var title: String
        var detail: String
        var good: Bool
        var id: String { topic.rawValue }
    }

    /// What stands out in the last four weeks, most useful first. Each needs enough days behind it, so a
    /// new log says nothing rather than guessing.
    static func findings(records: [DayRecord], trend: [WeightTrend.Point], profile p: Profile, now: Date,
                         calendar: Calendar = .current) -> [Finding] {
        var out: [Finding] = []
        let month = last(28, of: records)
        let counted = month.filter(\.counts)

        if let end = onFightDay(trend, fight: p.fightDate, now: now), let want = p.weighInTarget, want > 0, let fight = p.fightDate {
            let over = end - want
            let day = fight.formatted(.dateTime.day().month(.abbreviated))
            out.append(Finding(topic: .fight, title: String(format: "On pace for %.1f kg on %@", end, day),
                               detail: over > 0.3 ? String(format: "%.1f kg over your %.1f kg target, before any water cut.", over, want)
                                                  : String(format: "That makes your %.1f kg target.", want),
                               good: over <= 0.3))
        }
        if p.goal != .maintain, let pace = perWeek(trend), let kg = trend.last?.trend, kg > 0 {
            let rate = pace / kg, want = p.goal == .cut ? -p.weeklyRate : p.weeklyRate
            let onPlan = abs(rate - want) < 0.0025
            let wrongWay = rate * want < 0
            // "Faster" means further in the direction you chose, whether that's down or up.
            let title = onPlan ? "Weight is moving as planned" : wrongWay ? "Weight is going the wrong way"
                : abs(rate) > abs(want) ? "\(p.goal == .cut ? "Losing" : "Gaining") faster than planned"
                : "\(p.goal == .cut ? "Losing" : "Gaining") slower than planned"
            out.append(Finding(topic: .weight, title: title,
                               detail: String(format: "%+.2f kg a week over the last two weeks. The plan is %+.2f.", pace, want * kg).replacingOccurrences(of: "-", with: "−"), good: onPlan))
        }
        let hard = counted.filter { $0.load != .rest && $0.load != .light }
        if hard.count >= 4, let s = score(.carbs, hard), let want = s.target, want > 0, s.average < 0.85 * want {
            out.append(Finding(topic: .carbs, title: "Low on carbs on training days",
                               detail: "\(Int(s.average.rounded())) g on average against \(Int(want.rounded())) g, over \(s.days) training days.", good: false))
        }
        let two = last(14, of: records)
        if let s = score(.protein, two), s.days >= 5 {
            let good = s.hit * 5 >= s.days * 4
            out.append(Finding(topic: .protein, title: "Protein hit on \(s.hit) of \(s.days) days",
                               detail: "\(Int(s.average.rounded())) g on average\(s.target.map { " against \(Int($0.rounded())) g" } ?? "").", good: good))
        }
        func over(_ r: [DayRecord]) -> Double? { mean(r.compactMap { d in d.target.map { d.eaten.kcal - $0.kcal } }) }
        let weekend = counted.filter { calendar.isDateInWeekend($0.day) }, week = counted.filter { !calendar.isDateInWeekend($0.day) }
        if weekend.count >= 4, week.count >= 8, let a = over(weekend), let b = over(week), a - b > 250, a > 150 {
            out.append(Finding(topic: .weekend, title: "Weekends run high",
                               detail: "\(Int(a.rounded()).formatted()) kcal over target on average; \(Int(abs(b).rounded()).formatted()) \(b >= 0 ? "over" : "under") on weekdays.", good: false))
        }
        let done = two.dropLast()
        let loggedDays = done.filter(\.logged).count
        if done.count >= 13, loggedDays > 0, loggedDays < 10 {
            out.append(Finding(topic: .logging, title: "Food logged on \(loggedDays) of the last \(done.count) days",
                               detail: "Averages and your burn get closer to the truth with every full day.", good: false))
        }
        // Problems first, in the order above.
        return out.filter { !$0.good } + out.filter(\.good)
    }
}
