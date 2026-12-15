import Foundation

// MARK: - Foods

/// A named portion: "1 bar" = 45 g.
struct Serving: Codable, Hashable, Identifiable {
    var name: String
    var grams: Double
    var id: String { name }
}

/// A food or product. Values are per 100 g (or 100 ml for drinks, which FEAST treats as grams).
struct Food: Codable, Hashable, Identifiable {
    enum Source: String, Codable {
        /// The built-in basics (USDA FoodData Central values).
        case builtin
        /// Open Food Facts, by barcode or search.
        case openFoodFacts
        /// Read from a photo of the nutrition label.
        case label
        /// Typed in by you.
        case manual
        /// The USDA table in the app (`UsdaTable`).
        case usda
        /// Worked out from a photo, when no food in the table fits. Never saved to your foods.
        case estimate

        var label: String {
            switch self {
            case .builtin: return "USDA FoodData Central"
            case .openFoodFacts: return "Open Food Facts"
            case .label: return "Your label photo"
            case .manual: return "Added by you"
            case .usda: return "USDA FoodData Central"
            case .estimate: return "Estimate"
            }
        }
    }

    var id = UUID()
    var name: String
    /// The Hebrew name when there is one (search matches both).
    var nameHe: String?
    var brand: String?
    var barcode: String?
    var per100: Nutrients
    var servings: [Serving] = []
    var source: Source
    /// Set when you corrected or confirmed the values yourself.
    var verified = false
    var isDrink = false

    var unit: String { isDrink ? "ml" : "g" }
    var displayName: String {
        guard let brand, !brand.isEmpty, !name.localizedCaseInsensitiveContains(brand) else { return name }
        return "\(name) · \(brand)"
    }
}

// MARK: - Saved meals

/// A meal you eat often, logged in one tap. Its items are stored as they were logged.
struct SavedMeal: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var items: [Entry]

    var totals: Nutrients { Nutrients.sum(items.map(\.nutrients)) }

    /// New entries at `date`, keeping the gaps between the items.
    func entries(at date: Date) -> [Entry] { FoodLog.copy(items, to: date) }
}

// MARK: - The log

/// One thing eaten, with its nutrients worked out when it was logged (so editing a food later
/// never changes what you ate last week).
struct Entry: Codable, Hashable, Identifiable {
    var id = UUID()
    var date: Date
    var foodID: UUID?
    var name: String
    var grams: Double
    var nutrients: Nutrients
    /// Set on the parts of a meal logged from a photo: they share an id and show as one meal.
    /// Optional, so older logs still load.
    var mealID: UUID?
    var mealName: String?

    init(id: UUID = UUID(), date: Date, food: Food, grams: Double) {
        self.id = id
        self.date = date
        foodID = food.id
        name = food.displayName
        self.grams = grams
        nutrients = food.per100.scaled(toGrams: grams)
    }

    /// Quick add: calories and macros only.
    init(id: UUID = UUID(), date: Date, name: String, nutrients: Nutrients) {
        self.id = id
        self.date = date
        foodID = nil
        self.name = name
        grams = 0
        self.nutrients = nutrients
    }

    /// The same thing in another amount, when its food isn't saved (an estimate from a photo).
    func scaled(toGrams g: Double) -> Entry {
        guard grams > 0, g > 0 else { return self }
        var e = self
        e.nutrients = nutrients.scaled(toGrams: g / grams * 100)
        e.grams = g
        return e
    }
}

struct WaterEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    var date: Date
    var ml: Double
}

// MARK: - You

enum Sex: String, Codable, CaseIterable, Identifiable {
    case male, female
    var id: String { rawValue }
    var name: String { self == .male ? "Male" : "Female" }
}

/// Daily movement outside training. Physical activity levels from FAO/WHO/UNU (2004), at the
/// low end of each band because training is counted separately, session by session.
enum Lifestyle: String, Codable, CaseIterable, Identifiable {
    case seated, onFeet, physical
    var id: String { rawValue }
    var name: String {
        switch self {
        case .seated: return "Mostly sitting"
        case .onFeet: return "On my feet"
        case .physical: return "Physical work"
        }
    }
    var detail: String {
        switch self {
        case .seated: return "Desk job or study, little walking"
        case .onFeet: return "Teaching, retail, lots of walking"
        case .physical: return "Building, warehouse, farm work"
        }
    }
    /// Physical activity level without training (FAO/WHO/UNU 2004: sedentary 1.40–1.69,
    /// active 1.70–1.99, vigorous 2.00–2.40).
    var pal: Double {
        switch self {
        case .seated: return 1.4
        case .onFeet: return 1.7
        case .physical: return 2.0
        }
    }
}

enum Goal: String, Codable, CaseIterable, Identifiable {
    case cut, maintain, gain
    var id: String { rawValue }
    var name: String {
        switch self {
        case .cut: return "Lose weight"
        case .maintain: return "Stay the same"
        case .gain: return "Gain muscle"
        }
    }
    var detail: String {
        switch self {
        case .cut: return "Slowly, keeping muscle and training quality"
        case .maintain: return "Fuel training, weight steady"
        case .gain: return "A small surplus, slow gain"
        }
    }
}

struct Profile: Codable, Equatable {
    var name = ""
    var sex: Sex = .male
    var age = 25
    var heightCm: Double = 175
    var bodyWeight: Double = 75
    /// Optional; makes the resting burn and protein more exact.
    var bodyFatPercent: Double?
    var lifestyle: Lifestyle = .seated
    var goal: Goal = .maintain
    /// Weekly change as a fraction of body weight when cutting or gaining (0.005 = 0.5 %).
    var weeklyRate: Double = 0.005
    var fightDate: Date?
    var weighInTarget: Double?
    var createdAt = Date()
    /// Your usual training week (kickboxing, sparring, gym, runs). Optional so older profiles still load.
    var schedule: [WeeklySession]?
    /// When you usually get up and go to bed (hour of the day), for meal times.
    var wakeHour: Int?
    var bedHour: Int?
    /// Your burn outside training (kcal a day), learned from your log and weight at weekly check-ins.
    /// Nil until the first check-in is accepted; the formula is used until then.
    var learnedBaseline: Double?
    var lastCheckIn: Date?

    var week: [WeeklySession] { schedule ?? [] }
    var wake: Int { min(max(wakeHour ?? 7, 4), 11) }
    var bed: Int { min(max(bedHour ?? 23, 20), 23) }
}

// MARK: - Body weight

/// One body-weight reading.
struct WeighIn: Codable, Hashable, Identifiable {
    enum Source: String, Codable {
        /// Typed into FEAST.
        case manual
        case health
        /// From FIGHT or LIFT through the family file.
        case family
        var label: String {
            switch self {
            case .manual: return "you"
            case .health: return "Apple Health"
            case .family: return "FIGHT or LIFT"
            }
        }
    }
    var id = UUID()
    var date: Date
    var kg: Double
    var source: Source
    /// Set on a reading that isn't fat or muscle (water loading, a weight cut): left out of the trend.
    var skip: Bool?
}

enum BodyWeight {
    /// Adds readings, one per source per day, newest kept. Returns the merged, sorted list.
    static func merge(_ old: [WeighIn], _ new: [WeighIn], calendar: Calendar = .current) -> [WeighIn] {
        var out = old
        for w in new where w.kg > 25 && w.kg < 300 {
            if let i = out.firstIndex(where: { $0.source == w.source && calendar.isDate($0.date, inSameDayAs: w.date) }) {
                if w.date >= out[i].date { out[i] = WeighIn(id: out[i].id, date: w.date, kg: w.kg, source: w.source, skip: out[i].skip) }
            } else {
                out.append(w)
            }
        }
        return Array(out.sorted { $0.date < $1.date }.suffix(800))
    }

    /// Smoothed current weight: the average of the last 7 days of readings.
    static func current(_ w: [WeighIn], now: Date = Date()) -> Double? {
        guard let last = w.filter({ $0.date <= now }).max(by: { $0.date < $1.date }) else { return nil }
        let week = w.filter { $0.date > last.date.addingTimeInterval(-7 * 86_400) && $0.date <= now }
        return week.isEmpty ? last.kg : week.map(\.kg).reduce(0, +) / Double(week.count)
    }

    /// Change per week as a fraction of body weight, from a straight-line fit over `days`.
    static func weeklyRate(_ w: [WeighIn], days: Double = 21, now: Date = Date()) -> Double? {
        let pts = w.filter { $0.date > now.addingTimeInterval(-days * 86_400) && $0.date <= now }
        guard pts.count >= 3, let first = pts.first?.date, let last = pts.last?.date,
              last.timeIntervalSince(first) >= 6 * 86_400 else { return nil }
        let xs = pts.map { $0.date.timeIntervalSince(first) / (7 * 86_400) }
        let ys = pts.map(\.kg)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let den = xs.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
        guard den > 0 else { return nil }
        let slope = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / den
        return slope / my
    }

    /// The latest reading typed into FEAST: the one it shares with FIGHT and LIFT.
    static func latestOwn(_ w: [WeighIn]) -> WeighIn? {
        w.filter { $0.source == .manual }.max { $0.date < $1.date }
    }
}
