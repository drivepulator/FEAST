import Foundation

/// Reads a nutrition table from the text recognised in a label photo.
///
/// Israeli labels must show values per 100 g (or 100 ml), and the per-100 g column comes first.
/// Each row is a nutrient name and its numbers. The parser finds each row by its name in Hebrew or
/// English and takes its first number. If the names weren't recognised (for example, the phone can't
/// read Hebrew), it falls back to the order of the rows on an Israeli label. Either way the app shows
/// every value for you to check before it's saved.
enum LabelParser {
    struct Result: Equatable {
        var per100 = Nutrients()
        /// Which values were found, by name.
        var found: Set<Field> = []
        /// True when the values came from the row order, not the row names.
        var byOrder = false
        /// A serving size printed on the label, in grams.
        var servingGrams: Double?

        var isComplete: Bool { found.isSuperset(of: [.kcal, .protein, .carbs, .fat]) }
    }

    enum Field: String, CaseIterable {
        case kcal, protein, carbs, sugar, fat, fiber, sodium
    }

    /// Row names. Longer, more specific names are checked first (sugars before carbs, saturated fat
    /// before fat) so "מתוכן סוכרים" never reads as carbs.
    static let names: [(Field?, [String])] = [
        (nil, ["רווי", "טראנס", "saturat", "trans", "כולסטרול", "cholesterol", "polyol", "רב-כהלי", "כהלים"]),
        (.sugar, ["סוכרים", "סוכר", "sugar"]),
        (.fiber, ["סיבים", "fibre", "fiber"]),
        (.sodium, ["נתרן", "sodium"]),
        (.kcal, ["אנרגיה", "קלוריות", "energy", "calories", "kcal"]),
        (.protein, ["חלבונים", "חלבון", "protein"]),
        (.carbs, ["פחמימות", "פחמימה", "carbohydrate", "carbs"]),
        (.fat, ["שומנים", "שומן", "fat"])
    ]

    /// The row order on Israeli labels, used only when no row names were recognised.
    static let israeliOrder: [Field] = [.kcal, .protein, .carbs, .sugar, .fat]

    static func parse(lines raw: [String]) -> Result {
        var r = Result()
        let lines = raw.map { $0.lowercased() }
        var unnamed: [Double] = []

        for line in lines {
            if r.servingGrams == nil, let g = servingSize(line) { r.servingGrams = g }
            let nums = numbers(in: line)
            guard let field = match(line) else {
                // A row with a number and no name, if it's not a header like "100 g".
                if nums.count >= 1, !isHeader(line) { unnamed.append(nums[0]) }
                continue
            }
            guard let f = field, !r.found.contains(f), let value = pick(field: f, line: line, numbers: nums) else { continue }
            set(f, value, in: &r)
            r.found.insert(f)
        }

        // Nothing named: assume the Israeli row order.
        if r.found.isEmpty, unnamed.count >= 4 {
            r.byOrder = true
            for (f, v) in zip(israeliOrder, unnamed) { set(f, v, in: &r) }
            r.found = Set(israeliOrder.prefix(unnamed.count))
        }
        return r
    }

    // MARK: Pieces

    /// The nutrient a line names: `.some(nil)` for a row to skip (saturated fat), nil for no name at all.
    static func match(_ line: String) -> Field?? {
        for (field, keys) in names where keys.contains(where: { line.contains($0) }) { return .some(field) }
        return nil
    }

    private static func pick(field: Field, line: String, numbers: [Double]) -> Double? {
        guard !numbers.isEmpty else { return nil }
        if field == .kcal {
            // "1500 kJ / 359 kcal": take the kcal figure. kJ is about 4.18 times kcal.
            if numbers.count >= 2 {
                let a = numbers[0], b = numbers[1]
                if a > 0, b > 0, abs(a / b - 4.184) < 0.25 { return b }
                if a > 0, b > 0, abs(b / a - 4.184) < 0.25 { return a }
            }
            if line.contains("kj") || line.contains("קילוג'ול") || line.contains("קג'") { return Nutrients.kcal(fromKJ: numbers[0]) }
        }
        return numbers[0]
    }

    private static func set(_ f: Field, _ v: Double, in r: inout Result) {
        switch f {
        case .kcal: r.per100.kcal = v
        case .protein: r.per100.protein = v
        case .carbs: r.per100.carbs = v
        case .sugar: r.per100.sugar = v
        case .fat: r.per100.fat = v
        case .fiber: r.per100.fiber = v
        case .sodium: r.per100.sodium = v
        }
    }

    /// Numbers in a line: "2,5" and "2.5" both read as 2.5; "<0.5" as 0.5.
    static func numbers(in line: String) -> [Double] {
        var out: [Double] = []
        var current = ""
        func flush() {
            var s = current
            if s.last == "." || s.last == "," { s.removeLast() }
            // "1,500" is a thousands separator (three digits after the comma), "2,5" a decimal comma.
            if let i = s.firstIndex(of: ","), s.distance(from: i, to: s.endIndex) == 4 { s.remove(at: i) }
            if !s.isEmpty, let d = Double(s.replacingOccurrences(of: ",", with: ".")) { out.append(d) }
            current = ""
        }
        for ch in line {
            if ch.isASCII && ch.isNumber { current.append(ch) }
            else if (ch == "." || ch == ","), !current.isEmpty, !current.contains(".") , !current.contains(",") { current.append(ch) }
            else { flush() }
        }
        flush()
        return out.filter { $0.isFinite }
    }

    /// Lines like "ל-100 גרם", "per 100 g", "100 מ\"ל".
    private static func isHeader(_ line: String) -> Bool {
        let n = numbers(in: line)
        return n == [100] || line.contains("100 g") || line.contains("100 גרם") || line.contains("100 מ")
    }

    /// "מנה = 30 גרם", "serving size 30 g", "גודל מנה: 25 גרם".
    static func servingSize(_ line: String) -> Double? {
        guard line.contains("מנה") || line.contains("serving") else { return nil }
        guard line.contains("גרם") || line.contains(" g") || line.contains("g)") || line.contains("מ\"ל") || line.contains("ml") else { return nil }
        return numbers(in: line).first { $0 > 0 && $0 < 2000 && $0 != 100 }
    }
}
