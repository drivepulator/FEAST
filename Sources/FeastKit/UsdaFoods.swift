import Foundation

/// The USDA food table in the app: about 7,400 foods from FoodData Central SR Legacy (public domain),
/// made by `ml/usda.py`. Works offline. Photo meals take their nutrition from here.
struct UsdaTable {
    let foods: [Food]
    /// Each name's words, worked out once so a search over the whole table stays quick.
    private let words: [[String]]

    init(foods: [Food]) {
        self.foods = foods
        words = foods.map { Self.words($0.name) }
    }

    /// Read on first use and kept. Empty if the file is missing.
    static let shared = load(from: .main)

    static func load(from bundle: Bundle) -> UsdaTable {
        guard let url = bundle.url(forResource: "usda", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return UsdaTable(foods: []) }
        return UsdaTable(foods: parse(text))
    }

    /// Lines of: FDC id, name, kcal, protein, carbs, fat, fibre, sugar, sodium (per 100 g, tab-separated).
    static func parse(_ text: String) -> [Food] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let c = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard c.count >= 9, let number = Int(c[0]), let id = id(number), !c[1].isEmpty,
                  let kcal = Double(c[2]), let protein = Double(c[3]), let carbs = Double(c[4]), let fat = Double(c[5]) else { return nil }
            return Food(id: id, name: String(c[1]),
                        per100: Nutrients(kcal: kcal, protein: protein, carbs: carbs, fat: fat,
                                          fiber: Double(c[6]), sugar: Double(c[7]), sodium: Double(c[8])),
                        source: .usda, verified: true)
        }
    }

    /// The same USDA food always gets the same id, so logs survive updates.
    static func id(_ fdcID: Int) -> UUID? { UUID(uuidString: String(format: "F00DDA7A-0000-4000-8000-%012d", fdcID)) }

    // MARK: Search

    /// Foods for a search you type: every word must start a word of the name.
    func search(_ query: String, limit: Int = 20) -> [Food] {
        let q = Self.words(query)
        guard !q.isEmpty else { return [] }
        return ranked(q, limit: limit) { w in q.allSatisfy { part in w.contains { $0.hasPrefix(part) } } }
    }

    /// Possible matches for an ingredient, best first. Any word may match, the first counts double, and
    /// restaurant chains come last. With `fatSeparately` the cooking fat is its own line on the plate, so
    /// foods whose values already include it are left out: oil is never counted twice.
    func candidates(_ query: String, fatSeparately: Bool, limit: Int = 12) -> [Food] {
        let q = Self.words(query)
        guard !q.isEmpty else { return [] }
        return ranked(q, limit: limit, skip: fatSeparately ? Self.includesCookingFat : nil) { _ in true }
    }

    private func ranked(_ q: [String], limit: Int, skip: ((String) -> Bool)? = nil, where keep: ([String]) -> Bool) -> [Food] {
        var hits: [(score: Int, index: Int)] = []
        for (i, w) in words.enumerated() {
            var score = 0
            for (n, part) in q.enumerated() {
                let s = w.contains(part) ? 3 : (w.contains(where: { $0.hasPrefix(part) }) ? 2 : 0)
                score += n == 0 ? s * 2 : s
            }
            guard score > 0, keep(w) else { continue }
            if let first = w.first, first.hasPrefix(q[0]) { score += 2 }
            let name = foods[i].name
            if Self.isChain(name) { score -= 4 }
            if let skip, skip(name) { continue }
            hits.append((score, i))
        }
        return hits.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            let x = foods[a.index].name, y = foods[b.index].name
            return x.count != y.count ? x.count < y.count : x < y
        }
        .prefix(limit).map { foods[$0.index] }
    }

    /// Lowercase words without a plural s, so "eggs" finds "Egg, whole".
    static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map { w in
            w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : String(w)
        }
    }

    /// "McDONALD'S, french fries", "Restaurant, Latino, empanadas", "Fast foods, onion rings".
    static func isChain(_ name: String) -> Bool {
        let first = name.prefix { $0 != "," }
        let letters = first.filter(\.isLetter)
        if letters.count >= 4, letters.filter(\.isUppercase).count * 10 >= letters.count * 8 { return true }
        return first == "Restaurant" || first.lowercased() == "fast foods" || first.lowercased() == "fast food"
    }

    /// True for foods whose values already have the cooking oil or butter in them.
    static func includesCookingFat(_ name: String) -> Bool {
        let n = name.lowercased()
        return isChain(name) || ["fried", "breaded", "batter", "saut", "omelet", "scrambled", "with oil", "with butter", "with fat", "fat added"]
            .contains { n.contains($0) }
    }
}
