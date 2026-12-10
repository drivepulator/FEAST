import Foundation

/// One planned meal: when, what kind, and how much protein, carbs and fat.
struct PlannedMeal: Equatable, Identifiable {
    enum Kind: String {
        case breakfast, meal, preTraining, snack, during, postTraining, beforeBed

        var name: String {
            switch self {
            case .breakfast: return "Breakfast"
            case .meal: return "Meal"
            case .preTraining: return "Pre-training meal"
            case .snack: return "Pre-training snack"
            case .during: return "During training"
            case .postTraining: return "Post-training meal"
            case .beforeBed: return "Before bed"
            }
        }

        var symbol: String {
            switch self {
            case .breakfast: return "sunrise.fill"
            case .meal: return "fork.knife"
            case .preTraining: return "bolt.fill"
            case .snack: return "bolt"
            case .during: return "drop.fill"
            case .postTraining: return "arrow.triangle.2.circlepath"
            case .beforeBed: return "moon.fill"
            }
        }
    }

    var kind: Kind
    var time: Date
    var protein: Double
    var carbs: Double
    var fat: Double
    /// Keep fat and fibre low: it's close to training and they slow digestion.
    var lowFatFibre: Bool
    /// What to eat and why, in a line.
    var detail: String
    /// Something was logged within 45 minutes of it.
    var done = false

    var id: String { "\(kind.rawValue)-\(Int(time.timeIntervalSince1970))" }
    var kcal: Double { 4 * protein + 4 * carbs + 9 * fat }
}

/// The day's meals, timed around training. ACSM / Academy / Dietitians of Canada (Thomas 2016) unless noted.
///
/// - Before: a meal 2–3 h out with about 1 g carbs per kg for each hour before (1–4 g/kg in 1–4 h),
///   low fat and fibre. Under 2 h from waking or the last session: a small carb snack 45 min before.
/// - During: sessions over an hour, 30 g carbs an hour (the low end of 30–60 g; Jeukendrup 2014).
/// - After: within an hour, 0.3 g/kg protein (Moore 2015) and 1 g/kg carbs; 1.2 g/kg and low fat when the
///   next session is under 8 h away (Burke 2017). When two sessions are close, that meal is also the next one's pre-meal.
/// - Through the day: protein spread over meals 3–5 h apart (Areta 2013; Schoenfeld and Aragon 2018).
/// - Before bed: protein (Res 2012; Snijders 2015).
enum MealPlan {
    static let window: TimeInterval = 45 * 60

    // MARK: When

    struct Slot: Equatable {
        var kind: PlannedMeal.Kind
        var time: Date
        /// Training-driven carbs (g), before sharing out the rest.
        var fixedCarbs: Double = 0
        var lowFatFibre = false
        var detail = ""
    }

    static func slots(day: Date, sessions: [TrainingSession], bodyWeight kg: Double,
                      wakeHour: Int, bedHour: Int, calendar: Calendar = .current) -> [Slot] {
        guard let wake = calendar.date(bySettingHour: wakeHour, minute: 0, second: 0, of: day),
              let bed = calendar.date(bySettingHour: bedHour, minute: 0, second: 0, of: day) else { return [] }
        let hour: TimeInterval = 3600
        let training = sessions.filter { calendar.isDate($0.start, inSameDayAs: day) }.sorted { $0.start < $1.start }
        var out: [Slot] = []

        for (i, s) in training.enumerated() {
            let prev = i > 0 ? training[i - 1] : nil
            let next = i + 1 < training.count ? training[i + 1] : nil
            let earliest = prev.map { $0.end.addingTimeInterval(30 * 60) } ?? wake
            let room = s.start.timeIntervalSince(earliest) / hour

            if prev != nil && room < 3.5 {
                // The meal after the last session is this one's pre-meal too (made "refuel" below).
            } else if room >= 2 {
                let before = min(3, (room * 2).rounded(.down) / 2)
                out.append(Slot(kind: .preTraining, time: s.start.addingTimeInterval(-before * hour),
                                fixedCarbs: before * kg, lowFatFibre: true,
                                detail: "Carbs to fuel \(s.kind.name.lowercased()), some protein, low fat and fibre so it settles. Rice, bread, oats, fruit; chicken or yoghurt."))
            } else {
                out.append(Slot(kind: .snack, time: s.start.addingTimeInterval(-45 * 60),
                                fixedCarbs: 0.3 * kg, lowFatFibre: true,
                                detail: "Only if you're hungry: something light with carbs, like a banana, dates or rice cakes. Water."))
            }
            if s.minutes > 60 {
                out.append(Slot(kind: .during, time: s.start, fixedCarbs: (30 * s.minutes / 60).rounded(), lowFatFibre: true,
                                detail: "Over an hour: about 30 g of carbs an hour as a sports drink, gel or banana, and water."))
            }
            // Straight into another session: that one's post-meal covers both.
            if let n = next, n.start < s.end.addingTimeInterval(45 * 60) { continue }
            let refuel = next.map { $0.start.timeIntervalSince(s.end) < 8 * hour } ?? false
            out.append(Slot(kind: .postTraining, time: s.end.addingTimeInterval(30 * 60),
                            fixedCarbs: (refuel ? 1.2 : 1.0) * kg, lowFatFibre: refuel,
                            detail: refuel ? "Another session today: refuel fast with easy carbs and protein, low fat."
                                           : "Protein to repair and carbs to refill, within an hour. A full meal is fine."))
        }

        // Breakfast, unless a training meal is already close to waking.
        let breakfast = wake.addingTimeInterval(30 * 60)
        if !out.contains(where: { $0.kind != .during && abs($0.time.timeIntervalSince(breakfast)) < 1.5 * hour })
            && !training.contains(where: { $0.start <= breakfast && $0.end > breakfast }) {
            out.append(Slot(kind: .breakfast, time: breakfast, detail: "Protein and carbs to start the day: eggs, yoghurt, oats, bread, fruit."))
        }
        // Protein before bed, unless the post-training meal is already late.
        let lastBite = bed.addingTimeInterval(-hour)
        if !out.contains(where: { $0.time > lastBite.addingTimeInterval(-1.5 * hour) })
            && !training.contains(where: { $0.end > lastBite.addingTimeInterval(-30 * 60) }) {
            out.append(Slot(kind: .beforeBed, time: lastBite,
                            detail: "Slow protein for overnight recovery: cottage cheese, yoghurt, a casein shake."))
        }

        // Fill long gaps with meals 3–5 h apart (never in the middle of training).
        out.sort { $0.time < $1.time }
        var meals: [Slot] = []
        for (a, b) in zip(out, out.dropFirst()) {
            let gap = b.time.timeIntervalSince(a.time) / hour
            guard gap > 5, !training.contains(where: { $0.start > a.time && $0.start < b.time }) else { continue }
            let n = Int(gap / 4)
            for k in 1...max(1, n) {
                meals.append(Slot(kind: .meal, time: round15(a.time.addingTimeInterval(gap * hour * Double(k) / Double(max(1, n) + 1)), calendar),
                                  detail: "A normal meal: protein, carbs and vegetables."))
            }
        }
        return (out + meals).sorted { $0.time < $1.time }
    }

    private static func round15(_ d: Date, _ calendar: Calendar) -> Date {
        let m = calendar.component(.minute, from: d)
        let rounded = Int((Double(m) / 15).rounded()) * 15
        let base = calendar.date(bySettingHour: calendar.component(.hour, from: d), minute: 0, second: 0, of: d) ?? d
        return base.addingTimeInterval(Double(rounded) * 60)
    }

    // MARK: How much

    /// Shares the day's macros over the slots: training carbs first, the rest by weight.
    static func fill(_ slots: [Slot], protein: Double, carbs: Double, fat: Double) -> [PlannedMeal] {
        guard !slots.isEmpty else { return [] }
        let hasMeals = slots.contains { $0.kind == .breakfast || $0.kind == .meal }
        let fixed = slots.map(\.fixedCarbs).reduce(0, +)
        // Training carbs come first, but leave a fifth for the ordinary meals when there are some.
        let cap = hasMeals ? 0.8 * carbs : carbs
        let scale = fixed > cap && fixed > 0 ? cap / fixed : 1
        let leftover = max(0, carbs - fixed * scale)
        let cw = slots.map { carbWeight($0, hasMeals) }.reduce(0, +)
        let pw = slots.map(proteinWeight).reduce(0, +)
        let fw = slots.map(fatWeight).reduce(0, +)
        return slots.map { s in
            PlannedMeal(kind: s.kind, time: s.time,
                        protein: pw > 0 ? protein * proteinWeight(s) / pw : 0,
                        carbs: s.fixedCarbs * scale + (cw > 0 ? leftover * carbWeight(s, hasMeals) / cw : 0),
                        fat: fw > 0 ? fat * fatWeight(s) / fw : 0,
                        lowFatFibre: s.lowFatFibre, detail: s.detail)
        }
    }

    private static func proteinWeight(_ s: Slot) -> Double {
        switch s.kind {
        case .breakfast, .meal, .postTraining, .beforeBed: return 1
        case .preTraining: return 0.75
        case .snack, .during: return 0
        }
    }

    /// Share of the carbs left after training carbs: ordinary meals, or the post-training meals on a
    /// day that has no ordinary meal.
    private static func carbWeight(_ s: Slot, _ hasMeals: Bool) -> Double {
        switch s.kind {
        case .breakfast, .meal: return 1
        case .postTraining: return hasMeals ? 0 : 1
        case .beforeBed: return 0.3
        case .preTraining, .snack, .during: return 0
        }
    }

    private static func fatWeight(_ s: Slot) -> Double {
        switch s.kind {
        case .breakfast, .meal: return 1
        case .beforeBed: return 0.8
        case .postTraining: return s.lowFatFibre ? 0.2 : 0.5
        case .preTraining: return 0.2
        case .snack, .during: return 0
        }
    }

    // MARK: The day as it goes

    /// The whole day's plan. Meals with something logged near them are marked done; the meals still
    /// ahead share whatever is left of the targets after what you've eaten.
    static func day(_ day: Date, now: Date, sessions: [TrainingSession], targets: DayTargets, entries: [Entry],
                    bodyWeight kg: Double, wakeHour: Int, bedHour: Int, calendar: Calendar = .current) -> [PlannedMeal] {
        let s = slots(day: day, sessions: sessions, bodyWeight: kg, wakeHour: wakeHour, bedHour: bedHour, calendar: calendar)
        var plan = fill(s, protein: targets.protein, carbs: targets.carbs, fat: targets.fat)
        let eaten = FoodLog.totals(entries)
        for i in plan.indices {
            plan[i].done = entries.contains { abs($0.date.timeIntervalSince(plan[i].time)) <= window }
        }
        // Still ahead: not done and not more than 45 min past.
        let ahead = plan.indices.filter { !plan[$0].done && plan[$0].time.addingTimeInterval(window) >= now }
        guard !ahead.isEmpty, !entries.isEmpty else { return plan }
        let rest = fill(ahead.map { s[$0] }, protein: max(0, targets.protein - eaten.protein),
                        carbs: max(0, targets.carbs - eaten.carbs), fat: max(0, targets.fat - eaten.fat))
        for (i, m) in zip(ahead, rest) { plan[i] = m }
        return plan
    }

    /// The meal to show on the coach card: the first one ahead that isn't done.
    static func next(_ plan: [PlannedMeal], now: Date) -> PlannedMeal? {
        plan.first { !$0.done && $0.time.addingTimeInterval(window) >= now }
    }
}
