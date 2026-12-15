import SwiftUI

/// Made-up data for screenshots (`.github/workflows/screens.yml`): launch a Debug build with `-demo YES`,
/// and `-screen weight`, `-scroll bottom` or `-days 5` to choose what it shows. A Release build has none of this.
enum Demo {
    #if DEBUG
    private static let args = UserDefaults.standard
    static let isOn = args.bool(forKey: "demo")
    static let screen: String? = isOn ? args.string(forKey: "screen") : nil
    static let anchor: UnitPoint? = isOn && args.string(forKey: "scroll") == "bottom" ? .bottom : nil
    static let openNutrient: Nutrient? = screen == "nutrition" ? .protein : nil
    static let tab: AppNav.Tab = screen == nil || screen == "today" ? .today : .progress
    static let showsPlate = screen == "plate"
    static let span = Span(rawValue: args.string(forKey: "span") ?? "") ?? .month
    /// As if a finger were on the chart ten days ago.
    static let touched: Date? = isOn && args.bool(forKey: "touch") ? Date().addingTimeInterval(-10 * 86_400) : nil

    static var route: [ProgressRoute] {
        switch screen {
        case "weight": return [.metric(.weight)]
        case "burn": return [.metric(.burn)]
        case "calories": return [.metric(.nutrient(.kcal))]
        case "carbs": return [.metric(.nutrient(.carbs))]
        case "training": return [.metric(.training)]
        case "nutrition": return [.nutrition]
        default: return []
        }
    }

    /// A store in a temporary folder, filled with twelve weeks of a cut (or `-days`).
    @MainActor static func store() -> Store? {
        guard isOn else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("demo", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        let files = dir.appendingPathComponent("FEAST", isDirectory: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        func write<T: Encodable>(_ v: T, _ name: String) { try? e.encode(v).write(to: files.appendingPathComponent(name)) }

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = args.integer(forKey: "days") > 0 ? args.integer(forKey: "days") : 84
        var seed: UInt64 = 7
        /// The same "random" numbers every run, between -1 and 1.
        func noise() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(UInt64(1) << 31) * 2 - 1
        }
        func day(_ back: Int) -> Date { cal.date(byAdding: .day, value: -back, to: today) ?? today }

        var p = Profile()
        p.name = "Demo Fighter"
        p.age = 27; p.heightCm = 180; p.bodyWeight = 78.4; p.goal = .cut; p.weeklyRate = 0.006
        p.fightDate = cal.date(byAdding: .day, value: 40, to: today)
        p.weighInTarget = 75
        p.createdAt = day(days)
        p.lastCheckIn = day(3)
        p.schedule = [WeeklySession(weekday: 1, hour: 19), WeeklySession(weekday: 2, hour: 18, kind: .gym),
                      WeeklySession(weekday: 3, hour: 19), WeeklySession(weekday: 5, hour: 18, kind: .sparring, intensity: .hard),
                      WeeklySession(weekday: 6, hour: 9, minutes: 45, kind: .cardio)]
        if days > 30 { p.learnedBaseline = 2360 }
        write(p, "profile.json")

        func food(_ name: String) -> Food { BuiltinFoods.all.first { $0.name.lowercased().contains(name) } ?? BuiltinFoods.all[0] }
        let oats = food("oat"), egg = food("egg"), chicken = food("chicken"), rice = food("rice"), salmon = food("salmon")
        let bread = food("bread"), banana = food("banana"), yogurt = food("yogurt"), oil = food("olive oil"), potato = food("potato")
        var entries: [Entry] = []
        var weighIns: [WeighIn] = []
        for back in (0..<days).reversed() {
            let d = day(back)
            func at(_ h: Double, _ f: Food, _ g: Double) { entries.append(Entry(date: d.addingTimeInterval(h * 3600), food: f, grams: (g * (1 + 0.15 * noise())).rounded())) }
            // Some days never get logged.
            if back == 0 || back % 17 != 5 {
                at(7.5, oats, 80); at(7.5, yogurt, 200); at(7.6, banana, 120)
                if back > 0 {
                    at(13, chicken, 150); at(13, rice, 300); at(13, oil, 12)
                    at(16.5, bread, 80); at(16.5, egg, 110)
                    if back % 3 == 0 { at(21, salmon, 190) } else { at(21, chicken, 120) }
                    at(21, potato, 330); at(21, oil, 10)
                    if cal.isDateInWeekend(d) { at(22, bread, 150); at(22, oil, 14) }
                }
            }
            if back % 5 != 3 {
                weighIns.append(WeighIn(date: d.addingTimeInterval(7 * 3600), kg: 78.3 + 0.058 * Double(back) + 0.55 * noise(), source: .manual))
            }
        }
        write(entries, "entries.json")
        write(weighIns, "weighins.json")
        write((0..<min(days, 30)).flatMap { b in (0..<4).map { WaterEntry(date: day(b).addingTimeInterval(Double(8 + $0 * 3) * 3600), ml: 500 + 150 * noise()) } }, "water.json")
        if days > 30 {
            write([CheckIn(date: day(24), observed: 2420, before: 2180, after: 2300, accepted: true, loggedDays: 20, windowDays: 21, weeklyChange: -0.42),
                   CheckIn(date: day(17), observed: 2350, before: 2300, after: 2300, accepted: false, loggedDays: 20, windowDays: 21, weeklyChange: -0.4),
                   CheckIn(date: day(3), observed: 2420, before: 2300, after: 2360, accepted: true, loggedDays: 20, windowDays: 21, weeklyChange: -0.41)], "checkins.json")
        }
        return Store(directory: dir)
    }

    /// A photographed meal, as it looks before logging.
    struct PlateScreen: View {
        @State private var plate: Plate = {
            func food(_ q: String, _ c: Cooking) -> [Food] { UsdaTable.shared.candidates(q, cooking: c, fatSeparately: true) }
            let steak = ScannedPart(name: "Entrecote", search: "beef rib eye steak cooked", grams: 300, isCookingFat: false, cooking: .panFried, per100: Nutrients(kcal: 271, protein: 25, fat: 19))
            let butter = ScannedPart(name: "Butter", search: "butter salted", grams: 10, isCookingFat: true, per100: Nutrients(kcal: 717, fat: 81))
            let sauce = ScannedPart(name: "House pepper sauce", search: "", grams: 40, isCookingFat: false, per100: Nutrients(kcal: 180, protein: 2, carbs: 6, fat: 16))
            let rice = ScannedPart(name: "White rice", search: "rice white cooked", grams: 200, isCookingFat: false, cooking: .boiled, per100: Nutrients(kcal: 130, protein: 2.7, carbs: 28))
            let choices = [food(steak.search, .panFried), food(butter.search, .plain), [], food(rice.search, .boiled)]
            var matches: [Int: Food] = [:]
            for (n, c) in choices.enumerated() { matches[n] = c.first }
            return Plate(ScannedMeal(name: "Entrecote and rice", dishes: [ScannedDish(name: "Entrecote", parts: [steak, butter, sauce]), ScannedDish(name: "White rice", parts: [rice])]),
                         matches: matches, choices: choices)
        }()

        var body: some View {
            NavigationStack {
                PlateView(plate: $plate, at: Date(), addPhoto: {}, done: {})
                    .navigationTitle("Your plate").navigationBarTitleDisplayMode(.inline)
            }
        }
    }
    #else
    static let anchor: UnitPoint? = nil
    static let openNutrient: Nutrient? = nil
    static let span: Span = .month
    static let touched: Date? = nil
    static let tab: AppNav.Tab = .today
    static let route: [ProgressRoute] = []
    #endif
}
