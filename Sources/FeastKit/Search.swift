import Foundation

/// Food search in English and Hebrew. Matching ignores case, accents, Hebrew vowel marks and
/// final-letter forms (ם/מ, ן/נ, ך/כ, ף/פ, ץ/צ), so "חומוס", "חוּמוּס" and "hummus" all work.
enum FoodSearch {
    static func normalize(_ s: String) -> String {
        var out = ""
        for scalar in s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars {
            switch scalar.value {
            case 0x0591...0x05C7: continue // Hebrew points and cantillation
            case 0x05DA: out.unicodeScalars.append("\u{05DB}") // ך → כ
            case 0x05DD: out.unicodeScalars.append("\u{05DE}") // ם → מ
            case 0x05DF: out.unicodeScalars.append("\u{05E0}") // ן → נ
            case 0x05E3: out.unicodeScalars.append("\u{05E4}") // ף → פ
            case 0x05E5: out.unicodeScalars.append("\u{05E6}") // ץ → צ
            case 0x05F3, 0x05F4, 0x0027, 0x0022: continue // geresh, gershayim, quotes
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out.lowercased()
    }

    static func words(_ s: String) -> [String] {
        normalize(s).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// 0 = no match. Higher is better: every query word must start a word of the name.
    static func score(_ food: Food, query: String) -> Int {
        let q = words(query)
        guard !q.isEmpty else { return 0 }
        var best = 0
        for name in [food.name, food.nameHe, food.brand].compactMap({ $0 }) {
            let w = words(name)
            var s = 0
            var all = true
            for part in q {
                if w.contains(part) { s += 3 }
                else if w.contains(where: { $0.hasPrefix(part) }) { s += 2 }
                else if part.count >= 3, w.contains(where: { $0.contains(part) }) { s += 1 }
                else { all = false; break }
            }
            if all {
                if w.first.map({ $0.hasPrefix(q[0]) }) == true { s += 2 }
                best = max(best, s)
            }
        }
        return best
    }

    /// Foods that match, best first; ties go to the ones you log most.
    static func search(_ foods: [Food], query: String, uses: [UUID: Int] = [:], limit: Int = 40) -> [Food] {
        foods.compactMap { f -> (Food, Int)? in
            let s = score(f, query: query)
            return s > 0 ? (f, s) : nil
        }
        .sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            let ua = uses[a.0.id] ?? 0, ub = uses[b.0.id] ?? 0
            if ua != ub { return ua > ub }
            return a.0.name.count < b.0.name.count
        }
        .prefix(limit)
        .map(\.0)
    }

    /// True when the text is mostly Hebrew (Open Food Facts search works better with Hebrew text as typed).
    static func isHebrew(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x05D0...0x05EA).contains($0.value) }
    }
}
