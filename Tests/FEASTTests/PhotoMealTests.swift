import XCTest

/// Wraps JSON the way Gemini's Interactions API does.
private func envelope(_ json: String) -> Data {
    let body: [String: Any] = ["status": "completed", "steps": [
        ["type": "thought", "content": [["type": "text", "text": "ignore me"]]] as [String: Any],
        ["type": "model_output", "content": [["type": "text", "text": json]]] as [String: Any]
    ]]
    return try! JSONSerialization.data(withJSONObject: body)
}

private func part(_ name: String, _ search: String, _ grams: String, fat: Bool = false, _ n: (Double, Double, Double, Double) = (100, 10, 10, 2)) -> String {
    #"{"name":"\#(name)","search":"\#(search)","grams":\#(grams),"isCookingFat":\#(fat),"kcal100":\#(n.0),"protein100":\#(n.1),"carbs100":\#(n.2),"fat100":\#(n.3)}"#
}

private let schnitzelJSON = #"{"name":"Schnitzel and rice","dishes":[{"name":"Schnitzel","parts":["#
    + [part("Chicken breast", "chicken breast cooked fried", "125", (165, 31, 0, 3.6)),
       part("Breading", "bread crumbs dry", "40", (395, 13, 72, 5)),
       part("Frying oil", "oil canola", "15", fat: true, (884, 0, 0, 100))].joined(separator: ",")
    + #"]},{"name":"White rice","parts":["# + part("White rice", "rice white cooked", "200", (130, 2.7, 28, 0.3)) + "]}]}"

private let usda = UsdaTable.load(from: Bundle(for: UsdaTests.self))

final class UsdaTests: XCTestCase {
    private func food(_ name: String) -> Food? { usda.foods.first { $0.name == name } }

    func testTableLoads() throws {
        XCTAssertEqual(usda.foods.count, 7448)
        XCTAssertEqual(Set(usda.foods.map(\.id)).count, 7448)
        let chicken = try XCTUnwrap(food("Chicken, broilers or fryers, breast, meat only, cooked, roasted"))
        XCTAssertEqual(chicken.per100.fat, 3.57, accuracy: 0.001)
        XCTAssertEqual(chicken.per100.protein, 31, accuracy: 0.1)
        XCTAssertEqual(UsdaTable.load(from: Bundle(for: UsdaTests.self)).foods.first?.id, usda.foods.first?.id)
    }

    func testParseSkipsBrokenLines() {
        let t = UsdaTable.parse("1\tEgg\t143\t12.6\t0.72\t9.51\t\t\t142\nbroken\n2\tNo values\t\t\t\t\t\t\t\n")
        XCTAssertEqual(t.count, 1)
        XCTAssertNil(t[0].per100.fiber)
        XCTAssertEqual(t[0].per100.sodium, 142)
    }

    func testCandidates() {
        XCTAssertEqual(usda.candidates("oil canola", fatSeparately: false).first?.name, "Oil, canola")
        XCTAssertTrue(usda.candidates("bread crumbs dry", fatSeparately: true).contains { $0.name.hasPrefix("Bread, crumbs, dry") })
        XCTAssertEqual(usda.candidates("rice white cooked", fatSeparately: false).count, 12)
        XCTAssertTrue(usda.candidates("", fatSeparately: false).isEmpty)
        XCTAssertTrue(usda.candidates("חזה עוף", fatSeparately: false).isEmpty)
    }

    /// With the oil on its own line, nothing that already has oil in it may be offered.
    func testNoFoodWithFatWhenFatIsSeparate() {
        for q in ["chicken breast cooked fried", "egg whole scrambled", "peppers sweet red sauteed", "potatoes french fried", "empanadas beef", "onion rings"] {
            for f in usda.candidates(q, fatSeparately: true, limit: 100) {
                XCTAssertFalse(UsdaTable.includesCookingFat(f.name), f.name)
            }
        }
        XCTAssertTrue(UsdaTable.includesCookingFat("Peppers, sweet, red, sauteed"))
        XCTAssertTrue(UsdaTable.includesCookingFat("Restaurant, Latino, empanadas, beef, prepared"))
        XCTAssertFalse(UsdaTable.includesCookingFat("Chicken, broilers or fryers, breast, meat only, cooked, roasted"))
    }

    /// An entrecote was once logged as chuck: the cut decides, with its fat unless it was trimmed.
    func testSteakCuts() {
        for q in ["beef rib eye steak cooked", "beef entrecote steak cooked", "aged beef entrecote", "beef ribeye cooked"] {
            let found = usda.candidates(q, cooking: .grilled, fatSeparately: false)
            XCTAssertEqual(found.count, 12, q)
            XCTAssertTrue(found.prefix(5).allSatisfy { $0.name.lowercased().contains("rib eye") && $0.name.contains("lean and fat") }, "\(q): \(found.map(\.name))")
            XCTAssertFalse(found.contains { $0.name.contains("chuck") }, q)
        }
        XCTAssertTrue(usda.candidates("beef rib eye steak lean cooked", cooking: .grilled, fatSeparately: false)[0].name.contains("lean only"))
        XCTAssertTrue(usda.candidates("beef sirloin steak cooked grilled", cooking: .grilled, fatSeparately: true).prefix(5).allSatisfy { $0.name.contains("sirloin") })
        XCTAssertTrue(usda.search("entrecote").contains { $0.name.contains("rib eye") })
    }

    func testCookingMethod() {
        let thigh = "chicken thigh meat and skin"
        XCTAssertTrue(usda.candidates(thigh, cooking: .roasted, fatSeparately: false)[0].name.contains("roasted"))
        XCTAssertTrue(usda.candidates(thigh, cooking: .stewed, fatSeparately: false)[0].name.contains("stewed"))
        for f in usda.candidates("beef rib eye steak", cooking: .grilled, fatSeparately: false, limit: 100) {
            XCTAssertFalse(UsdaTable.words(f.name).contains("raw"), f.name)
        }
        for f in usda.candidates("salmon", cooking: .raw, fatSeparately: false, limit: 100) {
            XCTAssertFalse(UsdaTable.words(f.name).contains("cooked"), f.name)
        }
    }

    func testTypedSearchNeedsEveryWord() {
        let found = usda.search("salmon atlantic cooked")
        XCTAssertFalse(found.isEmpty)
        XCTAssertTrue(found.allSatisfy { $0.name.contains("salmon") && $0.name.contains("cooked") })
        XCTAssertTrue(usda.search("xyzzy salmon").isEmpty)
    }
}

final class MealScanTests: XCTestCase {
    func testReadsDishesAndOil() throws {
        let m = try MealScan.parseMeal(envelope(schnitzelJSON))
        XCTAssertEqual(m.name, "Schnitzel and rice")
        XCTAssertEqual(m.dishes.map(\.parts.count), [3, 1])
        XCTAssertTrue(m.dishes[0].hasCookingFat)
        XCTAssertEqual(m.dishes[0].parts[2].grams, 15)
        XCTAssertFalse(m.dishes[1].hasCookingFat)
    }

    func testHebrewNames() throws {
        let m = try MealScan.parseMeal(envelope(#"{"name":"סלט","dishes":[{"name":"סלט","parts":["# + part("תפוחי אדמה", "potato boiled", "250") + "]}]}"))
        XCTAssertEqual(m.dishes[0].parts[0].name, "תפוחי אדמה")
    }

    func testNoFoodAndUnreadable() {
        XCTAssertThrowsError(try MealScan.parseMeal(envelope(#"{"name":"","dishes":[]}"#))) { XCTAssertEqual($0 as? MealScanError, .noFood) }
        XCTAssertThrowsError(try MealScan.parseMeal(envelope(String(schnitzelJSON.prefix(200))))) { XCTAssertEqual($0 as? MealScanError, .unreadable) }
        XCTAssertThrowsError(try MealScan.parseMeal(Data("<html>".utf8))) { XCTAssertEqual($0 as? MealScanError, .unreadable) }
    }

    func testOddNumbersAreKeptInRange() throws {
        let json = #"{"name":"x","dishes":[{"name":"x","parts":["# + [part("a", "a", "0"), part("b", "b", "-5"), part("c", "c", "50000"),
            part("d", "d", "10", (5000, 10, 10, 10)), part(" ", "e", "10")].joined(separator: ",") + "]}]}"
        let p = try MealScan.parseMeal(envelope(json)).dishes[0].parts
        XCTAssertEqual(p.map(\.grams), [1, 1, 3000, 10])
        XCTAssertEqual(p[3].per100.kcal, 170)
    }

    func testPlausible() {
        XCTAssertEqual(MealScan.plausible(Nutrients(kcal: 0, protein: 25, carbs: 0, fat: 10)).kcal, 190)
        // Wine: more calories than its macros explain, and that's right.
        XCTAssertEqual(MealScan.plausible(Nutrients(kcal: 85, protein: 0.1, carbs: 2.6, fat: 0)).kcal, 85)
        let over = MealScan.plausible(Nutrients(kcal: 400, protein: 100, carbs: 100, fat: 0))
        XCTAssertEqual(over.protein + over.carbs + over.fat, 100, accuracy: 0.001)
        XCTAssertEqual(MealScan.plausible(Nutrients(kcal: 884, protein: 0, carbs: 0, fat: 100)).kcal, 884)
    }

    func testFryingWordsGoWhenOilIsSeparate() throws {
        XCTAssertEqual(MealScan.withoutFrying("egg whole cooked pan-fried"), "egg whole cooked")
        XCTAssertEqual(MealScan.withoutFrying("pancakes plain"), "pancakes plain")
        let q = MealScan.questions(try MealScan.parseMeal(envelope(schnitzelJSON)), usda: usda)
        XCTAssertEqual(q.map(\.fatSeparately), [true, true, false, false])
        XCTAssertEqual(q[0].part.search, "chicken breast cooked")
        XCTAssertEqual(q[2].choices.first?.name, "Oil, canola")
    }

    func testCookingReachesTheQuestionAndThePlate() throws {
        let steak = part("Entrecote", "beef rib eye steak cooked", "300", (271, 25, 0, 19)).dropLast() + #","cooking":"grilled"}"#
        let odd = part("Pita", "bread pita", "60").dropLast() + #","cooking":"toasted over fire"}"#
        let m = try MealScan.parseMeal(envelope(#"{"name":"x","dishes":[{"name":"x","parts":["# + steak + "," + odd + "]}]}"))
        XCTAssertEqual(m.dishes[0].parts.map(\.cooking), [.grilled, .plain])
        let q = MealScan.questions(m, usda: usda)
        let sent = String(data: MealScan.matchRequest(model: "m", q), encoding: .utf8) ?? ""
        XCTAssertTrue(sent.contains("grilled, about 271 kcal, 19 g fat per 100 g"))
        var p = Plate(m, matches: [0: q[0].choices[0]], choices: q.map(\.choices))
        XCTAssertEqual(p.items[0].cooking.label, "Grilled")
        XCTAssertEqual(p.items[0].choices, q[0].choices)
        p.swap(p.items[0].id, for: q[0].choices[1])
        XCTAssertNil(p.items[0].cooking.label)
    }

    func testMatchesOnlyWhatWasOffered() throws {
        let q = MealScan.questions(try MealScan.parseMeal(envelope(schnitzelJSON)), usda: usda)
        let got = try MealScan.parseMatches(envelope(#"{"matches":[{"part":0,"choice":1},{"part":1,"choice":-1},{"part":2,"choice":999},{"part":77,"choice":0}]}"#), q)
        XCTAssertEqual(got, [0: q[0].choices[1]])
    }

    func testRequest() throws {
        let data = MealScan.ingredientsRequest(model: "m", jpeg: Data([1, 2, 3]), description: " עוף מטוגן ")
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(o["store"] as? Bool, false)
        XCTAssertEqual(o["model"] as? String, "m")
        let input = try XCTUnwrap(o["input"] as? [[String: Any]])
        XCTAssertTrue((input[0]["text"] as? String)?.hasSuffix("Description: עוף מטוגן") == true)
        XCTAssertEqual(input[1]["data"] as? String, "AQID")
    }

    func testErrors() {
        func e(_ s: Int, _ t: String = "") -> MealScanError { MealScan.error(status: s, Data(t.utf8)) }
        XCTAssertEqual(e(400, #"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]"#), .badKey)
        XCTAssertEqual(e(401), .badKey)
        XCTAssertEqual(e(429, #"{"error":{"message":"x","code":"quota_exceeded"}}"#), .dailyLimit)
        XCTAssertEqual(e(429, #"{"error":{"message":"x","code":"too_many_requests"}}"#), .busy)
        XCTAssertEqual(e(503), .busy)
        XCTAssertEqual(e(403, #"{"error":{"message":"Project denied","code":"permission_denied"}}"#), .refused("Project denied"))
    }
}

final class PlateTests: XCTestCase {
    private func schnitzel() throws -> Plate { Plate(try MealScan.parseMeal(envelope(schnitzelJSON)), matches: [:]) }

    func testDishWeightKeepsShares() throws {
        var p = try schnitzel()
        p.setDishGrams(p.dishes[0].id, 90)
        XCTAssertEqual(p.dishes[0].items.map(\.grams), [62.5, 20, 7.5])
        XCTAssertEqual(p.dishes[1].grams, 200)
    }

    func testOilFollowsUntilEdited() throws {
        var p = try schnitzel()
        let chicken = p.dishes[0].items[0].id, oil = p.dishes[0].items[2].id
        p.setGrams(chicken, 290)
        XCTAssertEqual(p.dishes[0].items[2].grams, 30, accuracy: 0.001)
        XCTAssertEqual(p.dishes[0].items[1].grams, 40)
        p.setGrams(oil, 10)
        p.setGrams(chicken, 125)
        XCTAssertEqual(p.dishes[0].items[2].grams, 10)
        p.setDishGrams(p.dishes[0].id, 350)
        XCTAssertEqual(p.dishes[0].items[2].grams, 20, accuracy: 0.001)
    }

    func testBadWeightsAreIgnored() throws {
        var p = try schnitzel()
        let before = p
        p.setDishGrams(p.dishes[0].id, 0)
        p.setGrams(p.items[0].id, -3)
        p.setGrams(p.items[0].id, .nan)
        p.setGrams(UUID(), 100)
        XCTAssertEqual(p, before)
    }

    func testSwapRemoveAddSplit() throws {
        var p = try schnitzel()
        let turkey = Food(name: "Turkey", per100: Nutrients(kcal: 147), source: .builtin)
        p.swap(p.items[0].id, for: turkey)
        XCTAssertEqual(p.items[0].name, "Turkey")
        XCTAssertEqual(p.items[0].grams, 125)
        p.split(p.dishes[0].id)
        XCTAssertEqual(p.dishes.map(\.name), ["Turkey", "Breading", "Frying oil", "White rice"])
        p.remove(p.items[3].id)
        XCTAssertEqual(p.dishes.count, 3)
        p.add(turkey, grams: 50)
        p.add(turkey, grams: 60)
        XCTAssertEqual(p.items.suffix(2).map(\.grams), [50, 60])
        p.setGrams(p.items[3].id, 70)
        XCTAssertEqual(p.items.suffix(2).map(\.grams), [70, 60])
    }

    func testEntries() throws {
        let oil = try XCTUnwrap(usda.foods.first { $0.name == "Oil, canola" })
        let p = Plate(try MealScan.parseMeal(envelope(schnitzelJSON)), matches: [2: oil])
        let e = p.entries(at: at(13))
        XCTAssertEqual(e.count, 4)
        XCTAssertEqual(Set(e.map(\.mealID)).count, 1)
        XCTAssertEqual(e[0].mealName, "Schnitzel and rice")
        XCTAssertNil(e[0].foodID)
        XCTAssertEqual(e[2].foodID, oil.id)
        XCTAssertEqual(e[2].name, "Frying oil")
        XCTAssertEqual(FoodLog.totals(e).kcal, p.totals.kcal, accuracy: 0.001)
        XCTAssertEqual(p.totals.kcal, 125 * 1.65 + 40 * 3.95 + 15 * 8.84 + 200 * 1.3, accuracy: 0.01)

        var one = Plate()
        one.add(oil, grams: 10)
        XCTAssertNil(one.entries(at: at(13))[0].mealID)
    }
}

final class MealLogTests: XCTestCase {
    private let food = Food(name: "Rice", per100: Nutrients(kcal: 130), source: .builtin)

    private func meal() -> [Entry] {
        var p = Plate()
        p.add(food, grams: 200)
        p.add(food, grams: 100)
        return p.entries(at: at(13))
    }

    /// Logs written before photo meals existed must still load.
    func testOldEntriesLoad() throws {
        let json = #"[{"id":"7B1F4B0E-5D0C-4F0B-9C5E-0A1B2C3D4E5F","date":"2026-03-10T08:00:00Z","name":"Egg","grams":50,"nutrients":{"kcal":72,"protein":6,"carbs":0,"fat":5}}]"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let e = try d.decode([Entry].self, from: Data(json.utf8))
        XCTAssertNil(e[0].mealID)
        XCTAssertNil(e[0].mealName)
    }

    func testGroups() {
        let egg = Entry(date: at(12), food: food, grams: 50)
        let g = FoodLog.groups([egg] + meal())
        XCTAssertEqual(g.map(\.entries.count), [1, 2])
        XCTAssertNil(g[0].name)
        XCTAssertEqual(g[1].name, "Rice")
    }

    func testCopyIsItsOwnMeal() {
        let m = meal()
        let c = FoodLog.copy(m, to: at(19))
        XCTAssertEqual(c[0].mealID, c[1].mealID)
        XCTAssertNotNil(c[0].mealID)
        XCTAssertNotEqual(c[0].mealID, m[0].mealID)
    }

    func testPartsStayOutOfRecent() {
        XCTAssertTrue(FoodLog.recent(meal()).isEmpty)
        XCTAssertEqual(FoodLog.recent(meal() + [Entry(date: at(9), food: food, grams: 70)]).first?.grams, 70)
    }

    func testScaledEntry() {
        let e = Entry(date: at(8), food: food, grams: 200).scaled(toGrams: 50)
        XCTAssertEqual(e.nutrients.kcal, 65, accuracy: 0.001)
        XCTAssertEqual(e.grams, 50)
    }
}

final class GeminiMealsTests: XCTestCase {
    /// Answers requests from a list and remembers what was asked.
    private final class Fake {
        var replies: [Result<(Data, Int), Error>]
        var models: [String] = []
        var slept: [Double] = []
        init(_ r: [Result<(Data, Int), Error>]) { replies = r }

        func meals() -> GeminiMeals {
            GeminiMeals(key: "k", usda: usda, send: { r in
                let o = r.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                self.models.append(o?["model"] as? String ?? "")
                return try self.replies.removeFirst().get()
            }, sleep: { self.slept.append($0) })
        }
    }

    private let good: Result<(Data, Int), Error> = .success((envelope(schnitzelJSON), 200))
    private let picks: Result<(Data, Int), Error> = .success((envelope(#"{"matches":[{"part":2,"choice":0}]}"#), 200))
    private let busy: Result<(Data, Int), Error> = .success((Data(), 503))
    private let limit: Result<(Data, Int), Error> = .success((Data(#"{"error":{"code":"quota_exceeded"}}"#.utf8), 429))

    private func failure(_ f: Fake) async -> Error? {
        do { _ = try await f.meals().analyze(jpeg: Data(), description: ""); return nil } catch { return error }
    }

    func testBusyGoesToTheOtherModel() async throws {
        let f = Fake([busy, good, picks])
        let p = try await f.meals().analyze(jpeg: Data(), description: "")
        XCTAssertEqual(f.models, [GeminiMeals.models[0], GeminiMeals.models[1], GeminiMeals.models[0]])
        XCTAssertEqual(f.slept, [])
        XCTAssertEqual(p.items.map(\.isEstimate), [true, true, false, true])
    }

    func testGivesUpAfterFourTries() async {
        let f = Fake([busy, busy, .failure(URLError(.timedOut)), busy])
        let e = await failure(f)
        XCTAssertEqual(e as? MealScanError, .busy)
        XCTAssertEqual(f.slept, [3, 6])
    }

    func testDailyLimitIsNamed() async {
        let e = await failure(Fake([limit, busy, limit, busy]))
        XCTAssertEqual(e as? MealScanError, .dailyLimit)
    }

    func testStopsAtOnce() async {
        let key = Fake([.success((Data("API_KEY_INVALID".utf8), 400))])
        let keyError = await failure(key)
        XCTAssertEqual(keyError as? MealScanError, .badKey)
        XCTAssertEqual(key.models.count, 1)
        let offline = await failure(Fake([.failure(URLError(.notConnectedToInternet))]))
        XCTAssertEqual(offline as? MealScanError, .offline)
        let cancelled = await failure(Fake([.failure(URLError(.cancelled))]))
        XCTAssertTrue(cancelled is CancellationError)
    }

    /// The plate still opens when only the second question fails.
    func testSecondQuestionFailing() async throws {
        let p = try await Fake([good, .failure(URLError(.notConnectedToInternet))]).meals().analyze(jpeg: Data(), description: "")
        XCTAssertEqual(p.items.count, 4)
        XCTAssertTrue(p.items.allSatisfy(\.isEstimate))
    }
}
