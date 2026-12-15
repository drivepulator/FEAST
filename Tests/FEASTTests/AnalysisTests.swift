import XCTest

final class AnalysisTests: XCTestCase {
    private let now = at(12, day: 31)

    private func eaten(_ kcal: Double, day: Int, protein: Double = 0, carbs: Double = 0) -> Entry {
        Entry(date: at(13, day: day), name: "Day", nutrients: Nutrients(kcal: kcal, protein: protein, carbs: carbs))
    }

    private func target(_ d: Date) -> DayTarget { DayTarget(day: d, kcal: 2500, protein: 160, carbs: 300, fat: 70) }

    private func records(_ e: [Entry], incomplete: Set<Date> = [], sessions: @escaping (Date) -> [TrainingSession] = { _ in [] }) -> [DayRecord] {
        Analysis.records(entries: e, water: [], weighIns: [], incomplete: incomplete, now: now, calendar: utc,
                         target: { self.target($0) }, waterTarget: { _ in nil }, sessions: sessions)
    }

    private func line(_ values: [Double], from day: Int = 1) -> [ChartPoint] {
        values.enumerated().map { ChartPoint(day: at(0, day: day + $0.offset), value: $0.element) }
    }

    // MARK: Days

    func testTodayAndMarkedDaysStayOutOfAverages() throws {
        let r = records([eaten(2400, day: 28), eaten(900, day: 29), eaten(2600, day: 30), eaten(300, day: 31)], incomplete: [at(9, day: 29)])
        XCTAssertEqual(r.map(\.counts), [true, false, true, false])
        XCTAssertEqual(try XCTUnwrap(Analysis.average(Analysis.series(.kcal, r))), 2500, accuracy: 0.001)
        XCTAssertEqual(Analysis.score(.kcal, r)?.days, 2)
    }

    func testRecordsHaveEveryDayToToday() {
        let r = records([eaten(2400, day: 20)])
        XCTAssertEqual(r.count, 12)
        XCTAssertEqual(r.first?.day, at(0, day: 20))
        XCTAssertEqual(r.last?.day, at(0, day: 31))
        XCTAssertFalse(r[5].logged)
        XCTAssertTrue(records([]).isEmpty)
    }

    func testPeriodBefore() {
        let r = records((11...31).map { eaten(Double($0), day: $0) })
        XCTAssertEqual(Analysis.last(7, of: r).map(\.eaten.kcal), [25, 26, 27, 28, 29, 30, 31])
        XCTAssertEqual(Analysis.last(7, of: r, back: 1).map(\.eaten.kcal), [18, 19, 20, 21, 22, 23, 24])
        XCTAssertTrue(Analysis.last(7, of: r, back: 5).isEmpty)
    }

    // MARK: Targets

    func testHit() {
        XCTAssertTrue(Nutrient.protein.isHit(250, target: 160))
        XCTAssertFalse(Nutrient.protein.isHit(140, target: 160))
        XCTAssertTrue(Nutrient.kcal.isHit(2700, target: 2500))
        XCTAssertFalse(Nutrient.kcal.isHit(2800, target: 2500))
        XCTAssertFalse(Nutrient.kcal.isHit(0, target: 0))
        XCTAssertNil(Nutrient.sodium.target(target(now)))
    }

    func testTrainingAndRestDays() throws {
        let r = records([eaten(3000, day: 28), eaten(2000, day: 29), eaten(3200, day: 30)]) { d in
            utc.component(.day, from: d) == 29 ? [] : [session(d.addingTimeInterval(18 * 3600), 90)]
        }
        let s = try XCTUnwrap(Analysis.split(.kcal, r))
        XCTAssertEqual(s.training.average, 3100)
        XCTAssertEqual(s.training.days, 2)
        XCTAssertEqual(s.rest.average, 2000)
        XCTAssertNil(Analysis.split(.kcal, records([eaten(2000, day: 30)])))
    }

    // MARK: Lines

    func testChanges() {
        let c = Analysis.changes(line((0..<20).map { 80 - 0.1 * Double($0) }), calendar: utc)
        XCTAssertEqual(c.map(\.days), [3, 7, 14])
        XCTAssertEqual(c[1].change, -0.7, accuracy: 0.0001)
        XCTAssertTrue(Analysis.changes([], calendar: utc).isEmpty)
    }

    func testWeeksAreAveragesOfDaysThatCount() {
        // 9 March 2026 is a Monday; the Gregorian week here starts on Sunday the 8th.
        var p = line([2000, 2200, 2400], from: 9) + line([3000], from: 16)
        p[2].partial = true
        let w = Analysis.binned(p, by: .week, calendar: utc)
        XCTAssertEqual(w.map(\.value), [2100, 3000])
        XCTAssertEqual(Analysis.binned(p, by: .day, calendar: utc), p)
    }

    func testContributors() {
        let rice = Food(name: "Rice", per100: Nutrients(kcal: 130, carbs: 28), source: .builtin)
        let oil = Food(name: "Oil", per100: Nutrients(kcal: 884, fat: 100), source: .builtin)
        let e = [Entry(date: now, food: rice, grams: 200), Entry(date: now, food: rice, grams: 100), Entry(date: now, food: oil, grams: 10)]
        let c = Analysis.contributors(e, .kcal)
        XCTAssertEqual(c.map(\.name), ["Rice", "Oil"])
        XCTAssertEqual(c[0].times, 2)
        XCTAssertEqual(c[0].amount, 390, accuracy: 0.001)
        XCTAssertEqual(c.map(\.share).reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertEqual(Analysis.contributors(e, .fat).map(\.name), ["Oil"])
        XCTAssertTrue(Analysis.contributors(e, .protein).isEmpty)
    }

    // MARK: Burn

    private let p = Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80)

    private func weighIns(_ kg: (Int) -> Double) -> [WeighIn] {
        (10...30).map { WeighIn(date: at(7, day: $0), kg: kg($0), source: .manual) }
    }

    private func estimate(_ w: [WeighIn], days: [Int] = Array(10...30)) -> Adaptive.Estimate? {
        Adaptive.estimate(profile: p, entries: days.map { eaten($0 % 2 == 0 ? 2400 : 2600, day: $0) }, weighIns: w,
                          incompleteDays: [], trainingKcal: { _ in 0 }, now: now, calendar: utc)
    }

    func testMarginComesFromNoiseAndMissingDays() throws {
        let clean = try XCTUnwrap(estimate(weighIns { 80 - 0.05 * Double($0) }))
        XCTAssertEqual(clean.margin, 0, accuracy: 1)
        let noisy = try XCTUnwrap(estimate(weighIns { 80 - 0.05 * Double($0) + ($0 % 2 == 0 ? 0.5 : -0.5) }))
        // Half a kilo of scale noise: standard error about 0.018 kg a day, times the energy in a kilo, times 2.1.
        XCTAssertEqual(noisy.margin, 2.1 * 0.0189 * Energy.kcalPerKg(p), accuracy: 15)
        let gaps = try XCTUnwrap(estimate(weighIns { 80 - 0.05 * Double($0) }, days: Array(10...24)))
        XCTAssertGreaterThan(gaps.margin, 20)
    }

    func testBurnSeriesMatchesTheCheckIn() throws {
        let w = weighIns { 80 - 0.05 * Double($0) }
        let r = records((10...31).map { eaten($0 % 2 == 0 ? 2400 : 2600, day: $0) })
        let line = Analysis.burn(profile: p, records: r, weighIns: w, incomplete: [], calendar: utc)
        XCTAssertEqual(try XCTUnwrap(line.last).value, try XCTUnwrap(estimate(w)).observedBurn)
        XCTAssertEqual(line.last?.day, at(0, day: 31))
        XCTAssertTrue(Analysis.burn(profile: p, records: Array(r.prefix(10)), weighIns: w, incomplete: [], calendar: utc).isEmpty)
    }

    // MARK: Findings

    private func trend(perDay: Double) -> [WeightTrend.Point] {
        (10...30).map { WeightTrend.Point(day: at(0, day: $0), trend: 80 + perDay * Double($0 - 30), raw: nil) }
    }

    private func titles(_ r: [DayRecord], _ t: [WeightTrend.Point], _ p: Profile) -> [String] {
        Analysis.findings(records: r, trend: t, profile: p, now: now, calendar: utc).map(\.title)
    }

    func testANewLogSaysNothing() {
        XCTAssertTrue(titles(records([eaten(2000, day: 30), eaten(500, day: 31)]), [], p).isEmpty)
    }

    func testWeightPaceInWords() {
        var cut = p
        cut.goal = .cut
        cut.weeklyRate = 0.005
        XCTAssertEqual(titles([], trend(perDay: -0.4 / 7), cut), ["Weight is moving as planned"])
        XCTAssertEqual(titles([], trend(perDay: -1.0 / 7), cut), ["Losing faster than planned"])
        XCTAssertEqual(titles([], trend(perDay: -0.1 / 7), cut), ["Losing slower than planned"])
        XCTAssertEqual(titles([], trend(perDay: 0.3 / 7), cut), ["Weight is going the wrong way"])
        XCTAssertTrue(titles([], trend(perDay: 0), p).isEmpty)
    }

    func testFightDayPace() throws {
        var f = p
        f.weighInTarget = 78
        f.fightDate = at(0, day: 30).addingTimeInterval(28 * 86_400)
        // Losing exactly 0.05 kg a day to 80 kg on the 30th: 28 days later it's 78.6, though the trend itself lags.
        let scale = (0...60).map { WeighIn(date: at(7, day: 30).addingTimeInterval(Double($0 - 60) * 86_400), kg: 83 - 0.05 * Double($0), source: .manual) }
        let line = WeightTrend.daily(scale, calendar: utc)
        XCTAssertEqual(try XCTUnwrap(line.last).trend, 80.45, accuracy: 0.02)
        let end = try XCTUnwrap(Analysis.onFightDay(line, fight: f.fightDate, now: now))
        XCTAssertEqual(end, 78.6, accuracy: 0.03)
        let finding = try XCTUnwrap(Analysis.findings(records: [], trend: line, profile: f, now: now, calendar: utc).first)
        XCTAssertEqual(finding.topic, .fight)
        XCTAssertFalse(finding.good)
        XCTAssertNil(Analysis.onFightDay(trend(perDay: -0.05), fight: at(0, day: 5), now: now))
        XCTAssertNil(Analysis.onFightDay(trend(perDay: -0.05), fight: now.addingTimeInterval(200 * 86_400), now: now))
    }

    func testLowCarbsOnTrainingDays() {
        let r = records((20...31).map { eaten(2400, day: $0, protein: 160, carbs: 200) }) { [session($0.addingTimeInterval(18 * 3600), 75, .kickboxing)] }
        XCTAssertEqual(titles(r, [], p).first, "Low on carbs on training days")
        XCTAssertTrue(titles(r, [], p).contains("Protein hit on 11 of 11 days"))
    }

    // MARK: Past targets

    func testTargetsSurviveSaving() throws {
        let t = target(at(0, day: 12))
        let e = JSONEncoder(), d = JSONDecoder()
        e.dateEncodingStrategy = .iso8601
        d.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try d.decode([DayTarget].self, from: e.encode([t])), [t])
    }
}
