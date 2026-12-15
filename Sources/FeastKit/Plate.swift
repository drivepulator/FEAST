import Foundation

/// One food on the plate, before it's logged.
struct PlateItem: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var food: Food
    var grams: Double
    var isCookingFat = false
    /// You set this fat's weight yourself, so it no longer follows the food it was cooked with.
    var fatEdited = false
    var cooking: Cooking = .plain
    /// Other foods it could be, offered first when you change it.
    var choices: [Food] = []

    var nutrients: Nutrients { food.per100.scaled(toGrams: grams) }
    var isEstimate: Bool { food.source == .estimate }
}

/// A dish and what it's made of. Its weight is the whole dish as a scale shows it, oil included.
struct PlateDish: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var items: [PlateItem]

    var grams: Double { items.map(\.grams).reduce(0, +) }
    var nutrients: Nutrients { Nutrients.sum(items.map(\.nutrients)) }
}

/// Everything about to be logged. Weights can be set for a whole dish (its parts keep their shares) or
/// part by part (the cooking fat follows the rest of its dish until you set it yourself).
struct Plate: Equatable {
    var name = ""
    var dishes: [PlateDish] = []

    static let gramsRange: ClosedRange<Double> = 1...3000
    static func clamp(_ g: Double) -> Double { g.isFinite ? min(max(g, gramsRange.lowerBound), gramsRange.upperBound) : gramsRange.lowerBound }

    var isEmpty: Bool { dishes.isEmpty }
    var items: [PlateItem] { dishes.flatMap(\.items) }
    var totals: Nutrients { Nutrients.sum(items.map(\.nutrients)) }

    init() {}

    /// What Gemini saw, with a USDA food for each part it found one for (by part number, in plate order).
    init(_ meal: ScannedMeal, matches: [Int: Food], choices: [[Food]] = []) {
        name = meal.name
        var n = 0
        for d in meal.dishes {
            var dish = PlateDish(name: d.name, items: [])
            for p in d.parts {
                let food = matches[n] ?? Food(name: p.name, per100: p.per100, source: .estimate)
                dish.items.append(PlateItem(name: p.name, food: food, grams: p.grams, isCookingFat: p.isCookingFat,
                                            cooking: p.cooking, choices: choices.indices.contains(n) ? choices[n] : []))
                n += 1
            }
            dishes.append(dish)
        }
    }

    // MARK: Weights

    /// The whole dish's weight: every part keeps its share. Zero or less is ignored.
    mutating func setDishGrams(_ id: UUID, _ grams: Double) {
        guard grams > 0, grams.isFinite, let d = dishes.firstIndex(where: { $0.id == id }), dishes[d].grams > 0 else { return }
        let factor = min(grams, Self.gramsRange.upperBound) / dishes[d].grams
        for i in dishes[d].items.indices { dishes[d].items[i].grams *= factor }
    }

    /// One part's weight. Zero or less is ignored.
    mutating func setGrams(_ id: UUID, _ grams: Double) {
        guard grams > 0, grams.isFinite, let (d, i) = find(id) else { return }
        let new = min(grams, Self.gramsRange.upperBound)
        if dishes[d].items[i].isCookingFat {
            dishes[d].items[i].grams = new
            dishes[d].items[i].fatEdited = true
            return
        }
        let before = cooked(dishes[d])
        dishes[d].items[i].grams = new
        guard before > 0 else { return }
        let factor = cooked(dishes[d]) / before
        for f in dishes[d].items.indices where dishes[d].items[f].isCookingFat && !dishes[d].items[f].fatEdited {
            dishes[d].items[f].grams *= factor
        }
    }

    /// The dish without its cooking fat.
    private func cooked(_ d: PlateDish) -> Double { d.items.filter { !$0.isCookingFat }.map(\.grams).reduce(0, +) }

    // MARK: Foods

    /// Another food in the same amount.
    mutating func swap(_ id: UUID, for food: Food) {
        guard let (d, i) = find(id) else { return }
        dishes[d].items[i].food = food
        dishes[d].items[i].name = food.displayName
        // The new food's name says how it's cooked.
        dishes[d].items[i].cooking = .plain
        if dishes[d].items.count == 1 { dishes[d].name = food.displayName }
    }

    mutating func add(_ food: Food, grams: Double) {
        dishes.append(PlateDish(name: food.displayName, items: [PlateItem(name: food.displayName, food: food, grams: Self.clamp(grams))]))
        if name.isEmpty { name = food.displayName }
    }

    /// Adds another photo's plate to this one.
    mutating func add(_ other: Plate) {
        dishes += other.dishes
        name = [name, other.name].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// A dish left with nothing goes too.
    mutating func remove(_ id: UUID) {
        guard let (d, i) = find(id) else { return }
        dishes[d].items.remove(at: i)
        if dishes[d].items.isEmpty { dishes.remove(at: d) }
    }

    mutating func removeDish(_ id: UUID) { dishes.removeAll { $0.id == id } }

    /// Turns a dish into separate foods.
    mutating func split(_ id: UUID) {
        guard let d = dishes.firstIndex(where: { $0.id == id }), dishes[d].items.count > 1 else { return }
        let parts = dishes[d].items.map { PlateDish(name: $0.name, items: [$0]) }
        dishes.replaceSubrange(d...d, with: parts)
    }

    private func find(_ id: UUID) -> (Int, Int)? {
        for (d, dish) in dishes.enumerated() {
            if let i = dish.items.firstIndex(where: { $0.id == id }) { return (d, i) }
        }
        return nil
    }

    // MARK: Logging

    /// One entry per food, sharing a meal id when there's more than one. Estimates carry no food id:
    /// they aren't saved to your foods.
    func entries(at date: Date, mealID: UUID = UUID()) -> [Entry] {
        let all = items
        return all.map { i in
            var e = Entry(date: date, food: i.food, grams: i.grams)
            e.name = i.name
            if i.isEstimate { e.foodID = nil }
            if all.count > 1 {
                e.mealID = mealID
                e.mealName = name.isEmpty ? dishes.map(\.name).joined(separator: ", ") : name
            }
            return e
        }
    }
}
