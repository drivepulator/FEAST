import Foundation

/// Energy and macros. Stored per 100 g (or 100 ml) on a food, and as totals on a logged entry.
struct Nutrients: Codable, Hashable {
    var kcal: Double = 0
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0
    /// Optional extras; nil when the label or database doesn't say.
    var fiber: Double?
    var sugar: Double?
    /// Milligrams.
    var sodium: Double?

    static let zero = Nutrients()

    /// The amount in `grams` of a food whose values are per 100 g.
    func scaled(toGrams grams: Double) -> Nutrients {
        let f = grams / 100
        return Nutrients(kcal: kcal * f, protein: protein * f, carbs: carbs * f, fat: fat * f,
                         fiber: fiber.map { $0 * f }, sugar: sugar.map { $0 * f }, sodium: sodium.map { $0 * f })
    }

    static func + (a: Nutrients, b: Nutrients) -> Nutrients {
        func add(_ x: Double?, _ y: Double?) -> Double? { x == nil && y == nil ? nil : (x ?? 0) + (y ?? 0) }
        return Nutrients(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat,
                         fiber: add(a.fiber, b.fiber), sugar: add(a.sugar, b.sugar), sodium: add(a.sodium, b.sodium))
    }

    static func sum(_ list: [Nutrients]) -> Nutrients { list.reduce(.zero, +) }

    /// Energy worked out from the macros with the Atwater factors: 4 kcal per g of protein and carbs, 9 per g of fat.
    var atwaterKcal: Double { 4 * protein + 4 * carbs + 9 * fat }

    /// Labels and databases sometimes carry a typo. True when the stated calories are within 20 %
    /// (or 15 kcal) of the macros' energy.
    var isConsistent: Bool {
        let a = atwaterKcal
        guard kcal > 0 || a > 0 else { return true }
        return abs(kcal - a) <= max(15, 0.2 * max(kcal, a))
    }

    static func kcal(fromKJ kj: Double) -> Double { kj / 4.184 }
}

extension Double {
    /// Nutrition numbers as people read them: whole numbers, one decimal under 10 g.
    var macro: String {
        let r = (self * 10).rounded() / 10
        if r >= 10 || r == r.rounded() { return String(Int(r.rounded())) }
        return String(format: "%.1f", r)
    }

    /// One decimal at most, for editing: "12.5", "359".
    var plain: String {
        let r = (self * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }
}
