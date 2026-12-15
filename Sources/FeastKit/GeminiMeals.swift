import Foundation

/// Turns a photo and a description into a plate. A protocol, so another provider can take Gemini's place.
protocol MealAnalyzing {
    func analyze(jpeg: Data, description: String) async throws -> Plate
}

/// Asks Google's Gemini API with your own key. Sends the photo, the description and, for the second
/// question, ingredient names. Nothing else about you.
struct GeminiMeals: MealAnalyzing {
    typealias Transport = (URLRequest) async throws -> (Data, Int)

    /// Both free. They are often busy at different times, so a busy one hands over to the other.
    static let models = ["gemini-3.5-flash-lite", "gemini-3.1-flash-lite"]
    /// Seconds to wait before each try.
    static let waits: [Double] = [0, 0, 3, 6]

    let key: String
    let usda: UsdaTable
    var send: Transport = GeminiMeals.urlSession
    var sleep: (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    func analyze(jpeg: Data, description: String) async throws -> Plate {
        let meal = try await ask({ MealScan.ingredientsRequest(model: $0, jpeg: jpeg, description: description) }, MealScan.parseMeal)
        let questions = MealScan.questions(meal, usda: usda)
        var matches: [Int: Food] = [:]
        do {
            matches = try await ask({ MealScan.matchRequest(model: $0, questions) }, { try MealScan.parseMatches($0, questions) })
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Without the second answer every part keeps Gemini's own values, marked as estimates:
            // better than a wrong food picked by name.
        }
        return Plate(meal, matches: matches, choices: questions.map(\.choices))
    }

    /// Checks a key without using any of the free limit.
    func checkKey() async throws {
        var r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1")!)
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        _ = try await once(r)
    }

    private func ask<T>(_ body: (String) -> Data, _ read: (Data) throws -> T) async throws -> T {
        var last = MealScanError.busy
        for (n, wait) in Self.waits.enumerated() {
            if wait > 0 { try await sleep(wait) }
            try Task.checkCancellation()
            do {
                return try read(await once(request(body(Self.models[n % Self.models.count]))))
            } catch let e as MealScanError where e == .busy || e == .dailyLimit {
                // The day's limit counts per model, so the other may still have room. Once seen, it's the better explanation.
                if last != .dailyLimit { last = e }
            }
        }
        throw last
    }

    private func request(_ body: Data) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!)
        r.httpMethod = "POST"
        r.timeoutInterval = 15
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        r.httpBody = body
        return r
    }

    private func once(_ r: URLRequest) async throws -> Data {
        do {
            let (data, status) = try await send(r)
            guard status == 200 else { throw MealScan.error(status: status, data) }
            return data
        } catch let e as URLError {
            switch e.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw MealScanError.busy
            default: throw MealScanError.offline
            }
        }
    }

    /// Nothing is cached on the phone.
    private static let session = URLSession(configuration: .ephemeral)

    static func urlSession(_ r: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: r)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
