import Foundation

/// One ingredient Gemini named: how much is on the plate and what to look up.
struct ScannedPart: Equatable {
    var name: String
    /// English words for the USDA table ("rice white cooked").
    var search: String
    var grams: Double
    /// Oil or butter that stayed in the food after frying.
    var isCookingFat: Bool
    var cooking: Cooking = .plain
    /// Gemini's own values, used only when no USDA food fits.
    var per100: Nutrients
}

struct ScannedDish: Equatable {
    var name: String
    var parts: [ScannedPart]
    var hasCookingFat: Bool { parts.contains(where: \.isCookingFat) }
}

struct ScannedMeal: Equatable {
    var name: String
    var dishes: [ScannedDish]
}

enum MealScanError: Error, Equatable {
    case badKey, dailyLimit, busy, offline, noFood, unreadable
    /// Google refused for another reason, in its words.
    case refused(String)
}

/// The two questions put to Gemini about a photographed meal, and reading its answers. No network here.
/// 1. Photo and description → dishes, their ingredients, grams, and cooking fat as a part of its own.
/// 2. For each ingredient, which of these USDA foods is it?
/// Checked on real photos before it was written; change the wording only with a new check.
enum MealScan {
    static let maxParts = 30

    // MARK: 1. Ingredients

    static let ingredientsPrompt = """
    List everything eaten in this meal so it can be weighed and logged.
    - dishes: each separate thing on the plate. parts: what the dish is made of. A plain food is a dish with one part.
    - Split mixed dishes into the ingredients that matter for calories, sauces included. Breading or batter is a part of its own (dry crumbs or flour), never in the meat's name, search or values. Skip salt, pepper, herbs and spices.
    - grams: the food as served, as a kitchen scale would show it now. Count pieces first (two egg halves are one egg, 50 g). Weights in the description win over what you see.
    - Cooking fat: if a part was fried, sauteed or stir-fried, add one separate part to that dish for the oil or butter that stayed in the food (not what was left in the pan), with isCookingFat true. Then describe the other parts without that fat. isCookingFat is false for everything else, dressings included.
    - The description tells you what the photo can't show. Trust it. Don't add foods that are neither visible nor described, except cooking fat and what a sauce or dough is made with.
    - cooking: how that part was cooked, from the description first, then from how it looks (grill marks, crust, browning). raw only if it's eaten raw. none for bread, dairy, sauces, oils and packaged food.
    - name: short, in the language of the description (English if there is none). Keep the cut or kind ("Entrecote", not "Steak").
    - search: English words for a USDA food table, main food first, with its exact cut or kind and cooked or raw as it was eaten, such as "beef rib eye steak cooked", "rice white cooked", "bread crumbs dry", "peppers sweet red raw", "chicken breast cooked roasted", "oil canola". Translate cuts to their US names (entrecote is rib eye, Israeli sinta is strip loin, pargit is chicken thigh). If the cut isn't given, judge it from shape and marbling. If the kind isn't given, use the usual shop one ("salmon Atlantic farmed cooked", regular not reduced fat). Say "lean" only if the fat was cut off, and skin or no skin for poultry. Never "fried", "sauteed", "scrambled" or "breaded" when the fat is its own part.
    - kcal100, protein100, carbs100, fat100: your best values per 100 g of the part as served.
    - If there is no food, return no dishes.
    """

    static func ingredientsRequest(model: String, jpeg: Data, description: String) -> Data {
        let d = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return body(model: model, input: [
            ["type": "text", "text": ingredientsPrompt + "\n\nDescription: " + (d.isEmpty ? "(none)" : d)],
            ["type": "image", "data": jpeg.base64EncodedString(), "mime_type": "image/jpeg"]
        ], schema: mealSchema)
    }

    static func parseMeal(_ data: Data) throws -> ScannedMeal {
        struct Part: Decodable {
            var name: String, search: String, grams: Double, isCookingFat: Bool, cooking: String?
            var kcal100: Double, protein100: Double, carbs100: Double, fat100: Double
        }
        struct Dish: Decodable { var name: String, parts: [Part] }
        struct Meal: Decodable { var name: String, dishes: [Dish] }

        let meal = try answer(Meal.self, data)
        var left = maxParts
        let dishes = meal.dishes.compactMap { d -> ScannedDish? in
            let parts = d.parts.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(left).map {
                ScannedPart(name: $0.name.trimmingCharacters(in: .whitespaces), search: $0.search, grams: Plate.clamp($0.grams),
                            isCookingFat: $0.isCookingFat, cooking: $0.cooking.flatMap(Cooking.init(rawValue:)) ?? .plain,
                            per100: plausible(Nutrients(kcal: $0.kcal100, protein: $0.protein100, carbs: $0.carbs100, fat: $0.fat100)))
            }
            left -= parts.count
            return parts.isEmpty ? nil : ScannedDish(name: d.name.isEmpty ? parts[0].name : d.name, parts: parts)
        }
        guard !dishes.isEmpty else { throw MealScanError.noFood }
        return ScannedMeal(name: meal.name.isEmpty ? dishes.map(\.name).joined(separator: ", ") : meal.name, dishes: dishes)
    }

    /// Values a real food can have: 100 g holds at most 100 g of macros, and pure fat is about 900 kcal.
    /// Calories that don't fit are worked out from the macros. More than the macros explain is allowed (alcohol).
    static func plausible(_ n: Nutrients) -> Nutrients {
        func fix(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 100) : 0 }
        var out = Nutrients(kcal: n.kcal, protein: fix(n.protein), carbs: fix(n.carbs), fat: fix(n.fat))
        let sum = out.protein + out.carbs + out.fat
        if sum > 100 {
            out.protein *= 100 / sum; out.carbs *= 100 / sum; out.fat *= 100 / sum
        }
        if !out.kcal.isFinite || out.kcal > 902 || out.kcal < out.atwaterKcal * 0.7 { out.kcal = out.atwaterKcal }
        return out
    }

    // MARK: 2. Which USDA food

    struct Question {
        var part: ScannedPart
        var dish: String
        /// The dish has a cooking-fat part, so this one is looked up without it.
        var fatSeparately: Bool
        var choices: [Food]
    }

    /// One question per part, in plate order.
    static func questions(_ meal: ScannedMeal, usda: UsdaTable) -> [Question] {
        meal.dishes.flatMap { d in
            d.parts.map { p in
                let apart = d.hasCookingFat && !p.isCookingFat
                var q = p
                if apart { q.search = withoutFrying(p.search) }
                return Question(part: q, dish: d.name, fatSeparately: apart, choices: usda.candidates(q.search, cooking: p.cooking, fatSeparately: apart))
            }
        }
    }

    /// "egg whole cooked fried" → "egg whole cooked": the oil is counted on its own line.
    static func withoutFrying(_ search: String) -> String {
        let words: Set<String> = ["pan", "deep", "stir"], starts = ["fried", "saut", "scrambled", "omelet", "breaded", "batter"]
        return search.lowercased().split { $0 == " " || $0 == "-" || $0 == "," }.map(String.init)
            .filter { w in !words.contains(w) && !starts.contains(where: { w.hasPrefix($0) }) }.joined(separator: " ")
    }

    static func matchRequest(model: String, _ questions: [Question]) -> Data {
        var text = """
        For each food pick the table entry that is the same food: first the same cut or kind, then the same cooking method, then with its fat unless it says lean. choice is its number. \
        The kcal and fat after "about" are only a guess, so don't reject an entry because they differ. A near cooking method is fine (baked for roasted). choice is -1 only if no entry is that food. \
        Where it says fat counted separately, the cooking fat is already logged: pick that food grilled, broiled, baked or roasted (for an egg, poached or boiled). \
        A different cut is not the same food: sirloin is not tenderloin, rib eye is not chuck.

        """
        for (n, q) in questions.enumerated() {
            text += "\npart \(n): \(q.part.search)"
            let how = q.part.cooking.label.map { ", " + $0.lowercased() } ?? ""
            text += q.fatSeparately ? "\(how), fat counted separately\n"
                : " (\(q.part.name), in \(q.dish))\(how), about \(values(q.part.per100)) per 100 g\n"
            for (i, f) in q.choices.enumerated() { text += "  \(i): \(f.name) [\(values(f.per100))]\n" }
        }
        return body(model: model, input: [["type": "text", "text": text]], schema: matchSchema)
    }

    private static func values(_ n: Nutrients) -> String { "\(Int(n.kcal.rounded())) kcal, \(Int(n.fat.rounded())) g fat" }

    /// Part number → the USDA food picked. Anything that wasn't offered is ignored.
    static func parseMatches(_ data: Data, _ questions: [Question]) throws -> [Int: Food] {
        struct Match: Decodable { var part: Int, choice: Int }
        struct Matches: Decodable { var matches: [Match] }
        var out: [Int: Food] = [:]
        for m in try answer(Matches.self, data).matches {
            guard questions.indices.contains(m.part), questions[m.part].choices.indices.contains(m.choice) else { continue }
            out[m.part] = questions[m.part].choices[m.choice]
        }
        return out
    }

    // MARK: Errors

    /// What a failed request means. Google answers a wrong key with 400, not 401.
    static func error(status: Int, _ data: Data) -> MealScanError {
        let text = String(data: data, encoding: .utf8) ?? ""
        if status == 401 || text.contains("API_KEY_INVALID") || text.contains("API key not valid") || text.contains("reported as leaked") { return .badKey }
        if status == 429 { return text.contains("quota_exceeded") ? .dailyLimit : .busy }
        if status == 408 || status >= 500 { return .busy }
        struct Body: Decodable { struct E: Decodable { var message: String? }; var error: E? }
        let d = JSONDecoder()
        let body = (try? d.decode(Body.self, from: data)) ?? (try? d.decode([Body].self, from: data))?.first
        let message = body?.error?.message
        return .refused(String((message ?? "Error \(status)").prefix(200)))
    }

    // MARK: Request and answer format (Gemini Interactions API)

    /// `store: false`: otherwise Google keeps the request so it can be continued later.
    private static func body(model: String, input: [[String: Any]], schema: [String: Any]) -> Data {
        let body: [String: Any] = [
            "model": model, "store": false, "input": input,
            "response_format": ["type": "text", "mime_type": "application/json", "schema": schema] as [String: Any],
            "generation_config": ["thinking_level": "low"]
        ]
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    private static func object(_ properties: [String: Any]) -> [String: Any] {
        ["type": "object", "properties": properties, "required": properties.keys.sorted(), "additionalProperties": false]
    }

    private static func list(_ item: [String: Any]) -> [String: Any] { ["type": "array", "items": item] }

    private static var mealSchema: [String: Any] {
        let text = ["type": "string"], number = ["type": "number"]
        let cooking: [String: Any] = ["type": "string", "enum": ["raw", "boiled", "steamed", "grilled", "roasted", "panFried", "stirFried", "deepFried", "stewed", "none"]]
        let part = object(["name": text, "search": text, "grams": number, "isCookingFat": ["type": "boolean"], "cooking": cooking,
                           "kcal100": number, "protein100": number, "carbs100": number, "fat100": number])
        return object(["name": text, "dishes": list(object(["name": text, "parts": list(part)]))])
    }

    private static var matchSchema: [String: Any] {
        let whole = ["type": "integer"]
        return object(["matches": list(object(["part": whole, "choice": whole]))])
    }

    private struct Envelope: Decodable {
        struct Content: Decodable { var type: String?, text: String? }
        struct Step: Decodable { var type: String?, content: [Content]? }
        var steps: [Step]?
    }

    /// The JSON Gemini wrote, out of its envelope.
    private static func answer<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        guard let steps = (try? JSONDecoder().decode(Envelope.self, from: data))?.steps else { throw MealScanError.unreadable }
        let text = steps.filter { $0.type == "model_output" }.flatMap { $0.content ?? [] }.compactMap(\.text).joined()
        guard let value = try? JSONDecoder().decode(T.self, from: Data(text.utf8)) else { throw MealScanError.unreadable }
        return value
    }
}
