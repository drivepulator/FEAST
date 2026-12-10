import XCTest

final class FamilyLinkTests: XCTestCase {
    func file() -> FamilyFile {
        var f = FamilyFile()
        f.apps[FamilyLink.lift] = FamilyEntry(
            app: FamilyLink.lift, updated: at(8),
            sessions: [FamilySession(date: at(9), minutes: 60, kind: .gym, rpe: 7, legs: false)],
            bodyWeight: 80.4, bodyWeightDate: at(7),
            upcoming: [FamilyPlannedSession(date: at(10), minutes: 60, kind: .gym, intensity: .moderate),
                       FamilyPlannedSession(date: at(18), minutes: 90, kind: .kickboxing, intensity: .hard),
                       FamilyPlannedSession(date: at(9, day: 11), minutes: 60, kind: .gym, intensity: .moderate)])
        f.apps[FamilyLink.feast] = FamilyEntry(app: FamilyLink.feast, updated: at(8), bodyWeight: 99, bodyWeightDate: at(7))
        return f
    }

    /// Logged sessions count; a plan already done (same kind within 3 h) is dropped; other days are left out.
    func testTrainingMergesLoggedAndPlanned() {
        let t = FamilyLink.training(on: at(12), file: file(), calendar: utc)
        XCTAssertEqual(t.count, 2)
        XCTAssertEqual(t[0].kind, .gym)
        XCTAssertTrue(t[0].done)
        XCTAssertEqual(t[0].from, "LIFT")
        XCTAssertEqual(t[0].intensity, .moderate)
        XCTAssertEqual(t[1].kind, .kickboxing)
        XCTAssertFalse(t[1].done)
        XCTAssertEqual(t[1].intensity, .hard)
    }

    func testFightLogReplacesPlannedFightSession() {
        var f = file()
        f.apps[FamilyLink.fight] = FamilyEntry(app: FamilyLink.fight, updated: at(20),
                                               sessions: [FamilySession(date: at(19), minutes: 60, kind: .sparring, rpe: 9, legs: true)])
        let t = FamilyLink.training(on: at(12), file: f, calendar: utc)
        XCTAssertEqual(t.map(\.kind), [.gym, .sparring])
        XCTAssertEqual(t[1].from, "FIGHT")
        XCTAssertEqual(t[1].intensity, .hard)
        XCTAssertTrue(t.allSatisfy(\.done))
    }

    func testWeighInsAndFightDate() {
        var f = file()
        f.apps[FamilyLink.fight] = FamilyEntry(app: FamilyLink.fight, updated: at(8), fightDate: at(20, day: 30))
        let w = FamilyLink.weighIns(f)
        XCTAssertEqual(w.map(\.kg), [80.4]) // FEAST's own entry is not read back
        XCTAssertEqual(w.first?.source, .family)
        XCTAssertEqual(FamilyLink.fightDate(f, now: at(8)), at(20, day: 30))
        XCTAssertNil(FamilyLink.fightDate(f, now: at(8, day: 31)))
        XCTAssertTrue(FamilyLink.training(on: at(12), file: nil).isEmpty)
    }

    /// FEAST shares only weights typed into FEAST, never ones it read from Health or the other apps.
    func testOwnEntry() {
        let w = [WeighIn(date: at(7), kg: 79, source: .manual),
                 WeighIn(date: at(9), kg: 78, source: .health),
                 WeighIn(date: at(10), kg: 80.4, source: .family)]
        let e = FamilyLink.entry(weighIns: w, fightDate: nil, now: at(11))
        XCTAssertEqual(e.app, "feast")
        XCTAssertEqual(e.bodyWeight, 79)
        XCTAssertTrue(e.sessions.isEmpty)
        let merged = FamilyLink.merged(file(), with: e)
        XCTAssertEqual(merged.apps["feast"]?.bodyWeight, 79)
        XCTAssertEqual(merged.apps["lift"]?.bodyWeight, 80.4)
    }

    /// Files written before `upcoming` existed still read, and the new field survives a round trip.
    func testContractCompatibility() throws {
        let old = #"{"version":1,"apps":{"fight":{"app":"fight","updated":0,"sessions":[]}}}"#
        let f = try JSONDecoder().decode(FamilyFile.self, from: Data(old.utf8))
        XCTAssertNil(f.apps["fight"]?.upcoming)
        let back = try JSONDecoder().decode(FamilyFile.self, from: JSONEncoder().encode(file()))
        XCTAssertEqual(back, file())
    }
}

final class FoodLogTests: XCTestCase {
    let a = Food(name: "Oats", per100: Nutrients(kcal: 380, protein: 13, carbs: 67, fat: 7), servings: [Serving(name: "1 cup", grams: 80)], source: .builtin)
    let b = Food(name: "Banana", per100: Nutrients(kcal: 89, protein: 1.1, carbs: 23, fat: 0.3), source: .builtin)

    func testDayTotalsAndHours() {
        let entries = [Entry(date: at(4, 30), food: a, grams: 50), Entry(date: at(8), food: b, grams: 120),
                       Entry(date: at(8, day: 11), food: b, grams: 100)]
        let today = FoodLog.day(entries, at(12), calendar: utc)
        XCTAssertEqual(today.count, 2)
        XCTAssertEqual(FoodLog.totals(today).kcal, 190 + 106.8, accuracy: 0.01)
        XCTAssertEqual(FoodLog.hours(for: today, now: at(12), calendar: utc), 4...23)
        XCTAssertEqual(FoodLog.hours(for: [], now: at(12), calendar: utc), 6...23)
        XCTAssertEqual(FoodLog.byHour(today, calendar: utc)[8]?.count, 1)
    }

    func testRecentAndUsual() {
        let entries = [Entry(date: at(8), food: a, grams: 50), Entry(date: at(9), food: b, grams: 120),
                       Entry(date: at(10), food: a, grams: 70)]
        let r = FoodLog.recent(entries)
        XCTAssertEqual(r.map(\.foodID), [a.id, b.id])
        XCTAssertEqual(r.first?.grams, 70)
        XCTAssertEqual(FoodLog.usualGrams(for: a, entries: entries), 70)
        XCTAssertEqual(FoodLog.usualGrams(for: a, entries: []), 80)
        XCTAssertEqual(FoodLog.usualGrams(for: b, entries: []), 100)
        XCTAssertEqual(FoodLog.uses(entries, now: at(12))[a.id], 2)
    }

    /// Editing a food later never changes what was logged.
    func testEntryKeepsItsNutrients() {
        var food = a
        let e = Entry(date: at(8), food: food, grams: 100)
        food.per100.kcal = 999
        XCTAssertEqual(e.nutrients.kcal, 380)
        let quick = Entry(date: at(8), name: "Shawarma", nutrients: Nutrients(kcal: 700, protein: 40, carbs: 60, fat: 30))
        XCTAssertNil(quick.foodID)
        XCTAssertEqual(quick.grams, 0)
    }
}

final class BodyWeightTests: XCTestCase {
    func testMergeOnePerSourcePerDay() {
        let old = [WeighIn(date: at(7), kg: 80, source: .manual)]
        let merged = BodyWeight.merge(old, [WeighIn(date: at(8), kg: 79.6, source: .manual),
                                            WeighIn(date: at(8), kg: 79.8, source: .health),
                                            WeighIn(date: at(9), kg: 4, source: .health)], calendar: utc)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first { $0.source == .manual }?.kg, 79.6)
        XCTAssertEqual(merged.first { $0.source == .manual }?.id, old[0].id)
    }

    func testTrend() {
        let w = [WeighIn(date: at(7, day: 1), kg: 80, source: .manual),
                 WeighIn(date: at(7, day: 8), kg: 79.5, source: .manual),
                 WeighIn(date: at(7, day: 15), kg: 79, source: .manual)]
        XCTAssertEqual(BodyWeight.weeklyRate(w, now: at(8, day: 15))!, -0.5 / 79.5, accuracy: 0.0001)
        XCTAssertNil(BodyWeight.weeklyRate(Array(w.prefix(2)), now: at(8, day: 15)))
        XCTAssertEqual(BodyWeight.current(w, now: at(8, day: 15)), 79)
        XCTAssertEqual(BodyWeight.latestOwn(w)?.kg, 79)
    }
}
