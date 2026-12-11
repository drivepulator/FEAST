import Foundation

/// "200 g rice, 2 eggs, chicken breast 150g" → foods and amounts, matched against your foods and the
/// basics. Works in English and Hebrew, offline, with no model: every line is shown to check before it's added.
enum Describe {
    struct Line: Equatable {
        var text: String
        /// What to search for, without the amount.
        var name: String
        var grams: Double?
        /// A count of servings ("2 eggs").
        var count: Double?
    }

    private static let gramUnits: Set<String> = ["g", "gr", "gram", "grams", "gm", "ג", "גר", "גרם", "גרמים", "ml", "מל", "מ\"ל"]
    private static let kiloUnits: Set<String> = ["kg", "kilo", "קג", "ק\"ג", "קילו", "l", "liter", "litre", "ליטר"]
    private static let numberWords: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "half": 0.5,
        "אחד": 1, "אחת": 1, "שתיים": 2, "שניים": 2, "שני": 2, "שתי": 2, "שלוש": 3, "שלושה": 3, "ארבע": 4, "ארבעה": 4, "חצי": 0.5
    ]

    /// Splits on commas, semicolons, new lines, "+", " and ", " with " and " עם " between items.
    static func lines(_ text: String) -> [Line] {
        // Decimal commas ("1,5 kg") aren't separators.
        var t = text.lowercased().replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)
        for sep in [";", "\n", "+", " and ", " with ", " עם "] { t = t.replacingOccurrences(of: sep, with: ",") }
        return t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map(parse)
    }

    static func parse(_ raw: String) -> Line {
        // "200g" → "200 g", "2x" → "2 x"
        var spaced = ""
        var prev: Character?
        for ch in raw {
            if let p = prev, (p.isNumber && ch.isLetter) || (p.isLetter && ch.isNumber) { spaced.append(" ") }
            spaced.append(ch)
            prev = ch
        }
        var words = spaced.split(separator: " ").map(String.init)
        var grams: Double?
        var count: Double?
        var i = 0
        while i < words.count {
            let w = words[i].replacingOccurrences(of: ",", with: ".")
            let value = Double(w) ?? numberWords[w]
            guard let v = value else { i += 1; continue }
            let next = i + 1 < words.count ? words[i + 1] : ""
            if gramUnits.contains(next) {
                grams = v; words.removeSubrange(i...(i + 1)); continue
            }
            if kiloUnits.contains(next) {
                grams = v * 1000; words.removeSubrange(i...(i + 1)); continue
            }
            if next == "x" || next == "×" { words.remove(at: i + 1) }
            count = v
            words.remove(at: i)
        }
        words.removeAll { $0 == "x" || $0 == "×" || $0 == "of" || $0 == "של" }
        return Line(text: raw, name: words.joined(separator: " "), grams: grams, count: count)
    }

    /// The best food for a line and how much: grams if given, else servings × the food's first serving
    /// (100 g when it has none), else the amount you usually have.
    static func match(_ line: Line, foods: [Food], uses: [UUID: Int] = [:], entries: [Entry] = []) -> (food: Food, grams: Double)? {
        let query = singular(line.name)
        guard let f = FoodSearch.search(foods, query: query, uses: uses, limit: 1).first
                ?? FoodSearch.search(foods, query: line.name, uses: uses, limit: 1).first else { return nil }
        if let g = line.grams { return (f, g) }
        if let c = line.count { return (f, c * (f.servings.first?.grams ?? 100)) }
        return (f, FoodLog.usualGrams(for: f, entries: entries))
    }

    /// "eggs" → "egg", "bananas" → "banana" (English plurals only; Hebrew search matches word starts).
    static func singular(_ s: String) -> String {
        s.split(separator: " ").map { w -> String in
            let w = String(w)
            if w.hasSuffix("ies"), w.count > 4 { return String(w.dropLast(3)) + "y" }
            if w.hasSuffix("oes"), w.count > 4 { return String(w.dropLast(2)) }
            if w.hasSuffix("s"), !["ss", "us", "is"].contains(where: w.hasSuffix), w.count > 3 { return String(w.dropLast()) }
            return w
        }.joined(separator: " ")
    }
}

/// What the phone's image classifier (Vision) saw in a food photo, turned into things to search for.
/// The classifier names foods ("pizza", "banana", "salad") but can't weigh them: you set the amount.
enum PhotoLabels {
    /// Labels that aren't a food you could log.
    static let generic: Set<String> = [
        "food", "dish", "meal", "cuisine", "produce", "fruit", "vegetable", "vegetables", "tableware", "plate", "bowl",
        "dishware", "utensil", "fork", "spoon", "knife", "cup", "glass", "table", "structure", "indoor", "outdoor",
        "people", "person", "hand", "container", "kitchen", "restaurant", "box", "paper", "wood", "textile",
        "baked goods", "snack", "dessert", "beverage", "drink", "ingredient", "liquid", "recipe", "breakfast",
        "lunch", "dinner", "brunch", "document", "screenshot", "material", "jar", "bottle", "can", "packaged goods"
    ]

    /// The likely foods, best first: confident enough, not generic, at most `limit`.
    static func queries(_ labels: [(identifier: String, confidence: Float)], minConfidence: Float = 0.1, limit: Int = 5) -> [String] {
        var out: [String] = []
        for l in labels.sorted(by: { $0.confidence > $1.confidence }) where l.confidence >= minConfidence {
            let name = l.identifier.replacingOccurrences(of: "_", with: " ").lowercased()
            guard !generic.contains(name), !out.contains(name) else { continue }
            out.append(name)
            if out.count == limit { break }
        }
        return out
    }
}
