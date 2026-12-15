import Foundation

// MARK: - Weight trend

/// Body weight with the day-to-day noise (water, salt, glycogen, food in the gut) smoothed out.
/// An exponentially weighted moving average of daily weight, 10 % weight on each new day (Walker,
/// The Hacker's Diet, 2005). Days without a reading are filled by a straight line between readings.
enum WeightTrend {
    static let alpha = 0.1

    struct Point: Equatable, Identifiable {
        var day: Date
        var trend: Double
        /// The day's own reading (the average if there were several), nil on filled-in days.
        var raw: Double?
        var id: Date { day }
    }

    /// Readings that count: not marked as a water cut, and not from fight week (7 days before the
    /// fight to 2 days after), when weight swings from water and food restriction, not tissue.
    static func counted(_ w: [WeighIn], fightDate: Date? = nil) -> [WeighIn] {
        w.filter { r in
            guard r.skip != true else { return false }
            if let f = fightDate, r.date > f.addingTimeInterval(-7 * 86_400), r.date < f.addingTimeInterval(2 * 86_400) { return false }
            return true
        }
    }

    /// One point per day from the first reading to the last.
    static func daily(_ w: [WeighIn], calendar: Calendar = .current) -> [Point] {
        let byDay = Dictionary(grouping: w) { calendar.startOfDay(for: $0.date) }
            .mapValues { $0.map(\.kg).reduce(0, +) / Double($0.count) }
        let days = byDay.keys.sorted()
        guard let first = days.first, let last = days.last else { return [] }
        var out: [Point] = []
        var trend = byDay[first]!
        var day = first
        var prevDay = first, prevKg = trend
        var nextIndex = 0
        while day <= last {
            let raw = byDay[day]
            let kg: Double
            if let raw {
                kg = raw
                prevDay = day; prevKg = raw
                nextIndex = (days.firstIndex(of: day) ?? nextIndex) + 1
            } else {
                // Straight line to the next reading.
                let nd = days[min(nextIndex, days.count - 1)]
                let nk = byDay[nd]!
                let span = nd.timeIntervalSince(prevDay)
                kg = span > 0 ? prevKg + (nk - prevKg) * day.timeIntervalSince(prevDay) / span : prevKg
            }
            if day != first { trend += alpha * (kg - trend) }
            out.append(Point(day: day, trend: trend, raw: raw))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    /// The latest trend weight.
    static func current(_ w: [WeighIn], calendar: Calendar = .current) -> Double? {
        daily(w, calendar: calendar).last?.trend
    }
}

// MARK: - Learning your real burn

/// One weekly check-in: what your log and weight say you burn, and what FEAST changed.
struct CheckIn: Codable, Hashable, Identifiable {
    var id = UUID()
    var date: Date
    /// What the last weeks say you burn outside training (kcal a day).
    var observed: Double
    /// The number in use before, and after if you accepted.
    var before: Double
    var after: Double
    var accepted: Bool
    var loggedDays: Int
    var windowDays: Int
    /// Trend weight change over the window, kg a week.
    var weeklyChange: Double
}

/// The weekly check-in. Energy balance: what you burned = what you ate − the energy stored in the
/// weight you gained (or + the energy in the weight you lost). The energy in a kg of weight change
/// comes from your body fat (Forbes 2000 / Hall 2007, as in `Energy.kcalPerKg`). Training is taken
/// out, so FEAST learns your burn outside training and still adds each day's sessions on top.
///
/// It only uses what you logged and what you weighed, never whether you hit your targets.
enum Adaptive {
    static let windowDays = 21
    /// Days in the window with food logged (and not marked incomplete) before it says anything.
    static let minLoggedDays = 14
    static let minWeighIns = 4

    struct Estimate: Equatable {
        var observedBaseline: Double
        var observedBurn: Double
        var intake: Double
        var training: Double
        var weeklyChange: Double
        var loggedDays: Int
        var windowDays: Int
        /// The window was one full menstrual cycle, start to start.
        var cycleAligned: Bool
        /// Half the width of the 95 % range around the burn: how far scale noise and days that weren't
        /// logged could have moved it. Food logged wrongly isn't in it.
        var margin: Double
    }

    /// The window to learn from: the last 21 days up to yesterday; for someone with cycle data, one
    /// whole cycle (start to start), so the water a cycle phase holds is the same at both ends.
    static func window(now: Date, cycleStarts: [Date], calendar: Calendar = .current) -> (start: Date, end: Date, cycle: Bool) {
        let today = calendar.startOfDay(for: now)
        let starts = cycleStarts.map { calendar.startOfDay(for: $0) }.filter { $0 < today }.sorted()
        if starts.count >= 2 {
            let a = starts[starts.count - 2], b = starts[starts.count - 1]
            let len = b.timeIntervalSince(a) / 86_400
            if len >= 21, len <= 40, today.timeIntervalSince(b) <= 14 * 86_400 { return (a, b, true) }
        }
        let end = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let start = calendar.date(byAdding: .day, value: -windowDays, to: today) ?? today
        return (start, end, false)
    }

    static func estimate(profile p: Profile, entries: [Entry], weighIns: [WeighIn], incompleteDays: Set<Date>,
                         trainingKcal: (Date) -> Double, cycleStarts: [Date] = [], now: Date,
                         calendar: Calendar = .current) -> Estimate? {
        estimate(profile: p, kcal: FoodLog.kcalByDay(entries, calendar: calendar), weighIns: weighIns, incompleteDays: incompleteDays,
                 trainingKcal: trainingKcal, cycleStarts: cycleStarts, now: now, calendar: calendar)
    }

    /// The same from daily calories, so a whole history can be worked out without rereading the log each time.
    static func estimate(profile p: Profile, kcal: [Date: Double], weighIns: [WeighIn], incompleteDays: Set<Date>,
                         trainingKcal: (Date) -> Double, cycleStarts: [Date] = [], now: Date,
                         calendar: Calendar = .current) -> Estimate? {
        let w = window(now: now, cycleStarts: cycleStarts, calendar: calendar)
        var days: [Date] = []
        var d = w.start
        while d <= w.end {
            days.append(d)
            guard let n = calendar.date(byAdding: .day, value: 1, to: d) else { break }
            d = n
        }
        guard days.count >= 14 else { return nil }

        // Intake: the average of fully logged days.
        let incomplete = Set(incompleteDays.map { calendar.startOfDay(for: $0) })
        let logged = days.compactMap { day -> Double? in
            guard !incomplete.contains(day) else { return nil }
            return kcal[day].flatMap { $0 > 0 ? $0 : nil }
        }
        let needed = w.cycle ? Int((Double(days.count) * 2 / 3).rounded(.up)) : minLoggedDays
        guard logged.count >= needed else { return nil }
        let intake = logged.reduce(0, +) / Double(logged.count)

        // Weight: the slope of a straight line through the window's readings. Unlike the smoothed trend
        // (which lags), a fitted line isn't biased when the readings start partway in.
        let counted = WeightTrend.counted(weighIns, fightDate: p.fightDate)
        let inWindow = counted.filter { $0.date >= w.start && $0.date < w.end.addingTimeInterval(86_400) }
        guard inWindow.count >= minWeighIns, let slope = slopePerDay(inWindow) else { return nil }
        let stored = slope * Energy.kcalPerKg(p)

        let training = days.map(trainingKcal).reduce(0, +) / Double(days.count)
        let burn = intake - stored
        return Estimate(observedBaseline: (burn - training).rounded(), observedBurn: burn.rounded(), intake: intake.rounded(),
                        training: training.rounded(), weeklyChange: slope * 7, loggedDays: logged.count,
                        windowDays: days.count, cycleAligned: w.cycle,
                        margin: margin(inWindow, slope: slope, kcalPerKg: Energy.kcalPerKg(p), logged: logged, days: days.count).rounded())
    }

    /// The 95 % margin of the burn (kcal a day): the standard error of the fitted weight slope, plus the
    /// standard error of mean intake from the days that weren't logged (none when every day was).
    static func margin(_ w: [WeighIn], slope: Double, kcalPerKg: Double, logged: [Double], days: Int) -> Double {
        guard w.count > 2, let first = w.map(\.date).min() else { return 0 }
        let xs = w.map { $0.date.timeIntervalSince(first) / 86_400 }, ys = w.map(\.kg)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let sxx = xs.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
        var left = 0.0
        for (x, y) in zip(xs, ys) {
            let miss = y - my - slope * (x - mx)
            left += miss * miss
        }
        let free = w.count - 2
        let weight: Double = sxx > 0 ? (left / Double(free) / sxx).squareRoot() * kcalPerKg : 0

        var food = 0.0
        if logged.count > 1, logged.count < days {
            let m = logged.reduce(0, +) / Double(logged.count)
            let variance = logged.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(logged.count - 1)
            food = (variance / Double(logged.count) * (1 - Double(logged.count) / Double(days))).squareRoot()
        }
        // Student's t for 95 %, by degrees of freedom: few weigh-ins mean a much wider range.
        let t: [Double] = [12.71, 4.30, 3.18, 2.78, 2.57, 2.45, 2.36, 2.31, 2.26, 2.23]
        return (free <= t.count ? t[free - 1] : 2.1) * (weight * weight + food * food).squareRoot()
    }

    /// Least-squares slope (kg a day); nil unless the readings span at least 13 days.
    static func slopePerDay(_ w: [WeighIn]) -> Double? {
        guard let first = w.map(\.date).min(), let last = w.map(\.date).max(),
              last.timeIntervalSince(first) >= 13 * 86_400 else { return nil }
        let xs = w.map { $0.date.timeIntervalSince(first) / 86_400 }, ys = w.map(\.kg)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let den = xs.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
        guard den > 0 else { return nil }
        return zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / den
    }

    /// The number to move to at a check-in: halfway from the current number to what was observed, so
    /// one odd week never swings targets far. The observed number is held within 75–135 % of the formula
    /// as a guard against a missed meal or a mis-scanned label being read as a change in metabolism.
    static func proposal(current: Double, observed: Double, formula: Double) -> Double {
        let held = min(max(observed, 0.75 * formula), 1.35 * formula)
        return (current + 0.5 * (held - current)).rounded()
    }

    /// A check-in is due a week after the last one (or two weeks after you started).
    static func isDue(lastCheckIn: Date?, startedAt: Date, now: Date) -> Bool {
        if let last = lastCheckIn { return now.timeIntervalSince(last) >= 7 * 86_400 - 3600 }
        return now.timeIntervalSince(startedAt) >= 14 * 86_400
    }
}
