import XCTest

private func eaten(_ kcal: Double, _ date: Date) -> Entry {
    Entry(date: date, name: "Day", nutrients: Nutrients(kcal: kcal))
}

private func weigh(_ kg: Double, _ date: Date, skip: Bool? = nil) -> WeighIn {
    WeighIn(date: date, kg: kg, source: .manual, skip: skip)
}

final class WeightTrendTests: XCTestCase {
    func testDailyFillsGapsAndSmooths() {
        let points = WeightTrend.daily([weigh(80, at(8, day: 10)), weigh(82, at(8, day: 12))], calendar: utc)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].trend, 80, accuracy: 0.0001)
        XCTAssertNil(points[1].raw)
        XCTAssertEqual(points[1].trend, 80.1, accuracy: 0.0001)
        XCTAssertEqual(points[2].trend, 80.29, accuracy: 0.0001)
        XCTAssertEqual(points[2].raw, 82)
    }

    func testCountedLeavesOutFightWeekAndSkipped() {
        let fight = at(12, day: 20)
        let w = [weigh(80, at(8, day: 13)), weigh(78, at(8, day: 14)), weigh(76, at(8, day: 22)),
                 weigh(79, at(8, day: 23)), weigh(77, at(8, day: 5), skip: true)]
        XCTAssertEqual(WeightTrend.counted(w, fightDate: fight).map(\.kg), [80, 79])
        XCTAssertEqual(WeightTrend.counted(w).count, 4)
    }
}

final class AdaptiveTests: XCTestCase {
    private let now = at(12, day: 31)
    private let p = Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80)

    private func month(kcal: Double, kgPerWeek: Double, loggedDays: Int = 21) -> ([Entry], [WeighIn]) {
        let entries = (10..<(10 + loggedDays)).map { eaten(kcal, at(12, day: $0)) }
        let weighIns = stride(from: 10, through: 30, by: 3).map { d in weigh(80 + kgPerWeek / 7 * Double(d - 10), at(7, day: d)) }
        return (entries, weighIns)
    }

    func testStableWeightMeansBurnEqualsIntake() throws {
        let (e, w) = month(kcal: 2500, kgPerWeek: 0)
        let est = try XCTUnwrap(Adaptive.estimate(profile: p, entries: e, weighIns: w, incompleteDays: [],
                                                  trainingKcal: { _ in 300 }, now: now, calendar: utc))
        XCTAssertEqual(est.observedBurn, 2500, accuracy: 1)
        XCTAssertEqual(est.observedBaseline, 2200, accuracy: 1)
        XCTAssertEqual(est.loggedDays, 21)
        XCTAssertEqual(est.windowDays, 21)
        XCTAssertFalse(est.cycleAligned)
    }

    func testLosingWeightMeansBurnAboveIntake() throws {
        let (e, w) = month(kcal: 2000, kgPerWeek: -0.5)
        let est = try XCTUnwrap(Adaptive.estimate(profile: p, entries: e, weighIns: w, incompleteDays: [],
                                                  trainingKcal: { _ in 0 }, now: now, calendar: utc))
        XCTAssertEqual(est.weeklyChange, -0.5, accuracy: 0.001)
        XCTAssertEqual(est.observedBurn, 2000 + 0.5 / 7 * Energy.kcalPerKg(p), accuracy: 1)
    }

    func testNeedsEnoughLoggedDays() {
        let (e, w) = month(kcal: 2500, kgPerWeek: 0, loggedDays: 10)
        XCTAssertNil(Adaptive.estimate(profile: p, entries: e, weighIns: w, incompleteDays: [],
                                       trainingKcal: { _ in 0 }, now: now, calendar: utc))
        let (all, w2) = month(kcal: 2500, kgPerWeek: 0)
        let incomplete = Set((10..<18).map { utc.startOfDay(for: at(12, day: $0)) })
        XCTAssertNil(Adaptive.estimate(profile: p, entries: all, weighIns: w2, incompleteDays: incomplete,
                                       trainingKcal: { _ in 0 }, now: now, calendar: utc))
    }

    func testNeedsWeighIns() {
        let (e, _) = month(kcal: 2500, kgPerWeek: 0)
        let few = [weigh(80, at(7, day: 10)), weigh(80, at(7, day: 25)), weigh(80, at(7, day: 30))]
        XCTAssertNil(Adaptive.estimate(profile: p, entries: e, weighIns: few, incompleteDays: [],
                                       trainingKcal: { _ in 0 }, now: now, calendar: utc))
    }

    func testCycleWindow() {
        let w = Adaptive.window(now: now, cycleStarts: [at(9, day: 2), at(9, day: 30)], calendar: utc)
        XCTAssertTrue(w.cycle)
        XCTAssertEqual(w.start, utc.startOfDay(for: at(0, day: 2)))
        XCTAssertEqual(w.end, utc.startOfDay(for: at(0, day: 30)))
        // Too short a cycle: back to the last 21 days.
        let plain = Adaptive.window(now: now, cycleStarts: [at(9, day: 20), at(9, day: 30)], calendar: utc)
        XCTAssertFalse(plain.cycle)
        XCTAssertEqual(plain.start, utc.startOfDay(for: at(0, day: 10)))
    }

    func testProposalMovesHalfwayAndIsHeld() {
        XCTAssertEqual(Adaptive.proposal(current: 2000, observed: 2400, formula: 2000), 2200)
        XCTAssertEqual(Adaptive.proposal(current: 2000, observed: 3500, formula: 2000), 2350)
        XCTAssertEqual(Adaptive.proposal(current: 2000, observed: 1000, formula: 2000), 1750)
    }

    func testIsDue() {
        XCTAssertFalse(Adaptive.isDue(lastCheckIn: nil, startedAt: now.addingTimeInterval(-13 * 86_400), now: now))
        XCTAssertTrue(Adaptive.isDue(lastCheckIn: nil, startedAt: now.addingTimeInterval(-14 * 86_400), now: now))
        XCTAssertTrue(Adaptive.isDue(lastCheckIn: now.addingTimeInterval(-7 * 86_400), startedAt: .distantPast, now: now))
        XCTAssertFalse(Adaptive.isDue(lastCheckIn: now.addingTimeInterval(-6 * 86_400), startedAt: .distantPast, now: now))
    }

    func testSlopeNeedsTwoWeeks() {
        XCTAssertNil(Adaptive.slopePerDay([weigh(80, at(7, day: 10)), weigh(79, at(7, day: 20))]))
        XCTAssertEqual(Adaptive.slopePerDay([weigh(80, at(7, day: 10)), weigh(79, at(7, day: 24))]) ?? 0, -1.0 / 14, accuracy: 0.0001)
    }

    func testLearnedBurnReplacesFormula() {
        var learned = p
        learned.learnedBaseline = Energy.formulaBaseline(p) + 300
        let a = Targets.day(p, sessions: []), b = Targets.day(learned, sessions: [])
        XCTAssertEqual(b.burn - a.burn, 300, accuracy: 0.5)
        XCTAssertEqual(b.kcal - a.kcal, 300, accuracy: 0.5)
    }
}

final class ShortcutTests: XCTestCase {
    private let oats = Food(name: "Oats", per100: Nutrients(kcal: 380), source: .builtin)
    private let eggs = Food(name: "Eggs", per100: Nutrients(kcal: 143), source: .builtin)
    private let rice = Food(name: "Rice", per100: Nutrients(kcal: 130), source: .builtin)

    func testGoTosNeedTwoDaysNearThatTime() {
        let entries = [
            Entry(date: at(8, day: 17), food: oats, grams: 60), Entry(date: at(8, day: 18), food: oats, grams: 60),
            Entry(date: at(8, day: 19), food: oats, grams: 80),
            Entry(date: at(8, day: 19), food: eggs, grams: 100),
            Entry(date: at(19, day: 17), food: rice, grams: 200), Entry(date: at(19, day: 18), food: rice, grams: 200)
        ]
        let g = FoodLog.goTos(entries, around: at(8, 30, day: 20), now: at(8, 30, day: 20), calendar: utc)
        XCTAssertEqual(g.map(\.foodID), [oats.id])
        XCTAssertEqual(g.first?.grams, 80)
    }

    func testMealsGroupWithin45Minutes() {
        let e = [at(8), at(8, 30), at(9, 10), at(13)].map { eaten(100, $0) }
        XCTAssertEqual(FoodLog.meals(e).map(\.count), [3, 1])
    }

    func testCopyKeepsGapsWithNewIDs() {
        let items = [eaten(100, at(8)), eaten(200, at(8, 20))]
        let c = FoodLog.copy(items, to: at(12, day: 11))
        XCTAssertEqual(c.map(\.date), [at(12, day: 11), at(12, 20, day: 11)])
        XCTAssertTrue(Set(c.map(\.id)).isDisjoint(with: items.map(\.id)))
        let meal = SavedMeal(name: "Breakfast", items: items)
        XCTAssertEqual(meal.totals.kcal, 300)
        XCTAssertEqual(meal.entries(at: at(7, day: 12)).map(\.date), [at(7, day: 12), at(7, 20, day: 12)])
    }

    func testCopyableYesterdayAndLastWeek() {
        let e = [eaten(100, at(8, day: 19)), eaten(100, at(13, day: 19)), eaten(100, at(8, day: 13)), eaten(100, at(8, day: 15))]
        let c = FoodLog.copyable(e, now: at(12, day: 20), calendar: utc)
        XCTAssertEqual(c.count, 3)
        XCTAssertEqual(c.prefix(2).map(\.label), ["Yesterday", "Yesterday"])
        XCTAssertTrue(c[2].label.hasPrefix("Last "))
    }
}

final class DescribeTests: XCTestCase {
    func testEnglishLines() {
        let l = Describe.lines("200g rice, 2 eggs and chicken breast 150 g")
        XCTAssertEqual(l.map(\.name), ["rice", "eggs", "chicken breast"])
        XCTAssertEqual(l.map(\.grams), [200, nil, 150])
        XCTAssertEqual(l.map(\.count), [nil, 2, nil])
    }

    func testDecimalCommaAndKilos() {
        let l = Describe.lines("1,5 kg potatoes")
        XCTAssertEqual(l.count, 1)
        XCTAssertEqual(l.first?.grams ?? 0, 1500, accuracy: 0.001)
        XCTAssertEqual(l.first?.name, "potatoes")
    }

    func testHebrew() {
        let l = Describe.lines("200 גרם אורז עם שתי ביצים")
        XCTAssertEqual(l.map(\.name), ["אורז", "ביצים"])
        XCTAssertEqual(l.first?.grams, 200)
        XCTAssertEqual(l.last?.count, 2)
    }

    func testTimes() {
        XCTAssertEqual(Describe.parse("2x banana").count, 2)
        XCTAssertEqual(Describe.parse("2 x banana").name, "banana")
        XCTAssertEqual(Describe.parse("half an avocado").name, "avocado")
    }

    func testSingular() {
        XCTAssertEqual(Describe.singular("eggs"), "egg")
        XCTAssertEqual(Describe.singular("berries"), "berry")
        XCTAssertEqual(Describe.singular("tomatoes"), "tomato")
        XCTAssertEqual(Describe.singular("hummus"), "hummus")
        XCTAssertEqual(Describe.singular("couscous"), "couscous")
    }

    func testMatchUsesServingsOrGrams() throws {
        let eggs = try XCTUnwrap(Describe.match(Describe.parse("2 eggs"), foods: BuiltinFoods.all))
        XCTAssertTrue(eggs.food.name.hasPrefix("Egg"))
        XCTAssertEqual(eggs.grams, 2 * (eggs.food.servings.first?.grams ?? 100))
        let rice = try XCTUnwrap(Describe.match(Describe.parse("200 גרם אורז"), foods: BuiltinFoods.all))
        XCTAssertTrue((rice.food.nameHe ?? "").contains("אורז"))
        XCTAssertEqual(rice.grams, 200)
    }

    func testPhotoLabels() {
        let q = PhotoLabels.queries([("food", 0.9), ("pizza", 0.6), ("salad", 0.05), ("hot_dog", 0.3), ("pizza", 0.2)])
        XCTAssertEqual(q, ["pizza", "hot dog"])
    }
}

final class DrinkAndFibreTests: XCTestCase {
    func testWater() {
        let man = Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80)
        XCTAssertEqual(Targets.water(man, sessions: [session(at(18), 60)]), 2500)
        let woman = Profile(sex: .female, age: 30, heightCm: 165, bodyWeight: 60)
        XCTAssertEqual(Targets.water(woman, sessions: []), 1600)
    }

    func testFibre() {
        XCTAssertEqual(Targets.fibre(kcal: 2500), 35)
    }
}
