import Foundation

/// Finds foods: your own first (offline, instant), then Open Food Facts over the network.
/// Nothing about you is sent: only the barcode or the words you searched.
enum FoodLookup {
    enum Outcome {
        case found(Food)
        /// Not in any database: photograph the label.
        case notFound(String)
        case offline(String)
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 8
        c.httpAdditionalHeaders = ["User-Agent": OpenFoodFacts.userAgent]
        return URLSession(configuration: c)
    }()

    @MainActor
    static func barcode(_ raw: String, store: Store) async -> Outcome {
        guard let code = Barcode.normalized(raw) else { return .notFound(raw) }
        if let mine = store.food(barcode: code) { return .found(mine) }
        var reachedServer = false
        for key in Barcode.lookupKeys(code) {
            guard let url = OpenFoodFacts.productURL(key) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                reachedServer = true
                guard (response as? HTTPURLResponse)?.statusCode != 404 else { continue }
                if var f = OpenFoodFacts.food(fromProductJSON: data) {
                    f.barcode = code
                    return .found(f)
                }
            } catch {
                continue
            }
        }
        return reachedServer ? .notFound(code) : .offline(code)
    }

    /// Open Food Facts search (it understands Hebrew too). Empty on any error.
    static func search(_ text: String) async -> [Food] {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2, let url = OpenFoodFacts.searchURL(t) else { return [] }
        guard let (data, _) = try? await session.data(from: url) else { return [] }
        return OpenFoodFacts.foods(fromSearchJSON: data)
    }
}
