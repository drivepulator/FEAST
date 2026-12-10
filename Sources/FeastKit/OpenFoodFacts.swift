import Foundation

/// Open Food Facts (free, open data, no account). FEAST asks it for one product by barcode, or
/// searches by name. This file only builds the requests and reads the answers; the app does the networking.
enum OpenFoodFacts {
    static let host = "https://world.openfoodfacts.org"
    /// Open Food Facts asks apps to name themselves.
    static let userAgent = "FEAST-iOS/1.0"
    static let fields = "code,product_name,product_name_he,product_name_en,generic_name,brands,nutriments,serving_quantity,serving_size,quantity,product_quantity_unit"

    static func productURL(_ barcode: String) -> URL? {
        URL(string: "\(host)/api/v2/product/\(barcode).json?fields=\(fields)")
    }

    static func searchURL(_ text: String, pageSize: Int = 24) -> URL? {
        var c = URLComponents(string: "\(host)/cgi/search.pl")
        c?.queryItems = [
            .init(name: "search_terms", value: text),
            .init(name: "search_simple", value: "1"),
            .init(name: "action", value: "process"),
            .init(name: "json", value: "1"),
            .init(name: "page_size", value: String(pageSize)),
            .init(name: "fields", value: fields)
        ]
        return c?.url
    }

    // MARK: Reading answers

    private struct ProductResponse: Decodable {
        let status: Int?
        let product: Product?
    }

    private struct SearchResponse: Decodable {
        let products: [Product]?
    }

    /// The fields FEAST uses. Open Food Facts sends numbers either as numbers or as strings.
    struct Product: Decodable {
        var code: String?
        var product_name: String?
        var product_name_he: String?
        var product_name_en: String?
        var generic_name: String?
        var brands: String?
        var nutriments: [String: Flexible]?
        var serving_quantity: Flexible?
        var serving_size: String?
        var quantity: String?
        var product_quantity_unit: String?
    }

    /// A JSON value that may be a number or a numeric string.
    struct Flexible: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { value = d }
            else if let s = try? c.decode(String.self) { value = Double(s.replacingOccurrences(of: ",", with: ".")) }
            else { value = nil }
        }
    }

    /// The product for a barcode answer, or nil when Open Food Facts doesn't have it (or has no calories for it).
    static func food(fromProductJSON data: Data) -> Food? {
        guard let r = try? JSONDecoder().decode(ProductResponse.self, from: data), r.status != 0,
              let p = r.product else { return nil }
        return food(from: p)
    }

    static func foods(fromSearchJSON data: Data) -> [Food] {
        guard let r = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return [] }
        return (r.products ?? []).compactMap(food(from:))
    }

    static func food(from p: Product) -> Food? {
        let n = p.nutriments ?? [:]
        func v(_ key: String) -> Double? { n[key]?.value }
        var kcal = v("energy-kcal_100g")
        if kcal == nil, let kj = v("energy-kj_100g") ?? v("energy_100g") { kcal = Nutrients.kcal(fromKJ: kj) }
        guard let kcal else { return nil }
        // Sodium comes in grams; salt is 2.5 × sodium.
        let sodiumG = v("sodium_100g") ?? v("salt_100g").map { $0 / 2.5 }
        let per100 = Nutrients(kcal: kcal, protein: v("proteins_100g") ?? 0, carbs: v("carbohydrates_100g") ?? 0,
                               fat: v("fat_100g") ?? 0, fiber: v("fiber_100g"), sugar: v("sugars_100g"),
                               sodium: sodiumG.map { $0 * 1000 })

        let he = clean(p.product_name_he)
        let en = clean(p.product_name_en) ?? clean(p.product_name)
        guard let name = en ?? he ?? clean(p.generic_name) else { return nil }
        var servings: [Serving] = []
        if let g = p.serving_quantity?.value, g > 0 {
            servings.append(Serving(name: servingName(p.serving_size, grams: g), grams: g))
        }
        if let pack = packageGrams(p.quantity), !servings.contains(where: { abs($0.grams - pack) < 0.5 }) {
            servings.append(Serving(name: "Whole pack (\(Int(pack.rounded())) g)", grams: pack))
        }
        let drink = (p.product_quantity_unit ?? "").lowercased() == "ml" || (p.quantity ?? "").lowercased().contains("ml")
        return Food(name: name, nameHe: he == name ? nil : he, brand: firstBrand(p.brands), barcode: p.code,
                    per100: per100, servings: servings, source: .openFoodFacts, isDrink: drink)
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func firstBrand(_ s: String?) -> String? {
        clean(s?.split(separator: ",").first.map(String.init))
    }

    private static func servingName(_ size: String?, grams: Double) -> String {
        let g = Int(grams.rounded())
        guard let s = clean(size) else { return "1 serving (\(g) g)" }
        return s.contains(String(g)) ? "1 serving · \(s)" : "1 serving · \(s) (\(g) g)"
    }

    /// "45 g", "1 kg", "330 ml" → grams. Nil for anything else ("6 x 30 g" is left out on purpose).
    static func packageGrams(_ q: String?) -> Double? {
        guard let q = clean(q)?.lowercased(), !q.contains("x"), !q.contains("×") else { return nil }
        let scanner = Scanner(string: q.replacingOccurrences(of: ",", with: "."))
        guard let number = scanner.scanDouble() else { return nil }
        let unit = q.filter(\.isLetter)
        switch unit {
        case "g", "gr", "גרם", "ml", "מל": return number
        case "kg", "l", "קג", "ליטר": return number * 1000
        default: return nil
        }
    }
}
