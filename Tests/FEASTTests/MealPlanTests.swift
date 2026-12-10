import XCTest

final class ScheduleTests: XCTestCase {
    func testWeekToDays() {
        // 10 March 2026 is a Tuesday (2).
        XCTAssertEqual(Schedule.weekday(at(12), calendar: utc), 2)
        let week = [WeeklySession(weekday: 2, hour: 19, minutes: 90, kind: .kickboxing, intensity: .hard),
                    WeeklySession(weekday: 2, hour: 7, minute: 30, minutes: 60, kind: .gym),
                    WeeklySession(weekday: 4, hour: 19)]
        let today = Schedule.sessions(on: at(12), week: week, calendar: utc)
        XCTAssertEqual(today.map(\.kind), [.gym, .kickboxing])
        XCTAssertEqual(today[0].start, at(7, 30))
        XCTAssertFalse(today[0].done)
        XCTAssertEqual(today[1].from, Schedule.from)
        XCTAssertTrue(Schedule.sessions(on: at(12, day: 11), week: week, calendar: utc).isEmpty)
    }

    /// FIGHT and LIFT win over your week for the same kind of training within 3 hours.
    func testMergeWithFamily() {
        let own = [session(at(7), 60, .gym), session(at(19), 90, .kickboxing)]
        let family = [session(at(19, 30), 85, .sparring, .hard, done: true)]
        let merged = Schedule.merged(own: own, family: family)
        XCTAssertEqual(merged.map(\.kind), [.gym, .sparring])
        XCTAssertTrue(merged[1].done)
    }

    func testWeekFromLift() {
        let up = [FamilyPlannedSession(date: at(19), minutes: 75, kind: .kickboxing, intensity: .hard),
                  FamilyPlannedSession(date: at(8), minutes: 60, kind: .gym, intensity: .moderate),
                  FamilyPlannedSession(date: at(19, day: 12), minutes: 90, kind: .sparring, intensity: .hard)]
        let w = Schedule.week(fromUpcoming: up, calendar: utc)
        XCTAssertEqual(w.map(\.kind), [.gym, .kickboxing, .sparring])
        XCTAssertEqual(w.map(\.weekday), [2, 2, 4])
        XCTAssertEqual(w[1].minutes, 75)
        let s = Schedule.summary(w)
        XCTAssertEqual(s.fightSessions, 2)
        XCTAssertEqual(s.fightHours, 2.75, accuracy: 0.001)
        XCTAssertEqual(s.hardSessions, 2)
        XCTAssertEqual(s.trainingDays, 2)
    }

    /// Profiles saved before the training week existed still load.
    func testOldProfileLoads() throws {
        let data = try JSONEncoder().encode(Profile())
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        dict.removeValue(forKey: "schedule")
        let p = try JSONDecoder().decode(Profile.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertTrue(p.week.isEmpty)
        XCTAssertEqual(p.wake, 7)
        XCTAssertEqual(p.bed, 23)
    }
}

final class MealPlanTests: XCTestCase {
    let kg = 80.0

    func plan(_ sessions: [TrainingSession], protein: Double = 144, carbs: Double = 640, fat: Double = 80) -> [PlannedMeal] {
        let s = MealPlan.slots(day: at(12), sessions: sessions, bodyWeight: kg, wakeHour: 7, bedHour: 23, calendar: utc)
        return MealPlan.fill(s, protein: protein, carbs: carbs, fat: fat)
    }

    func assertTotals(_ p: [PlannedMeal], protein: Double = 144, carbs: Double = 640, fat: Double = 80,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.map(\.protein).reduce(0, +), protein, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(p.map(\.carbs).reduce(0, +), carbs, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(p.map(\.fat).reduce(0, +), fat, accuracy: 0.01, file: file, line: line)
    }

    /// No training: breakfast, three meals 3–4 h apart, protein before bed.
    func testRestDay() {
        let p = plan([], carbs: 320)
        XCTAssertEqual(p.map(\.kind), [.breakfast, .meal, .meal, .meal, .beforeBed])
        XCTAssertEqual(p.map(\.time), [at(7, 30), at(11), at(14, 45), at(18, 15), at(22)])
        assertTotals(p, carbs: 320)
    }

    /// Evening class: a pre-meal 3 h out with 3 g/kg carbs, carbs during, refuel after, meals spread before.
    func testEveningSession() {
        let p = plan([session(at(19), 90, .kickboxing, .hard)])
        XCTAssertEqual(p.map(\.kind), [.breakfast, .meal, .meal, .preTraining, .during, .postTraining])
        let pre = p[3], during = p[4], post = p[5]
        XCTAssertEqual(pre.time, at(16))
        XCTAssertEqual(pre.carbs, 240) // 3 g/kg, 3 h before
        XCTAssertTrue(pre.lowFatFibre)
        XCTAssertEqual(during.carbs, 45) // 30 g an hour for 90 min
        XCTAssertEqual(during.protein, 0)
        XCTAssertEqual(post.time, at(21))
        XCTAssertGreaterThanOrEqual(post.protein, 0.3 * kg)
        XCTAssertEqual(post.carbs, 80) // 1 g/kg
        XCTAssertFalse(post.lowFatFibre)
        XCTAssertLessThan(pre.fat, p[0].fat)
        assertTotals(p)
    }

    /// Early session right after waking: a small snack before, and the post-meal is breakfast.
    func testMorningSession() {
        let p = plan([session(at(7, 30), 60, .gym)])
        XCTAssertEqual(p.first?.kind, .snack)
        XCTAssertEqual(p.first?.time, at(6, 45))
        XCTAssertEqual(p.first?.protein, 0)
        XCTAssertFalse(p.contains { $0.kind == .breakfast })
        XCTAssertEqual(p.first { $0.kind == .postTraining }?.time, at(9))
        XCTAssertEqual(p.last?.kind, .beforeBed)
        assertTotals(p)
    }

    /// Two sessions in a day: the meal after the first is a fast, low-fat refuel with more carbs.
    func testTwoADay() {
        let p = plan([session(at(10), 60, .sparring, .hard), session(at(17), 90, .kickboxing, .moderate)], carbs: 700)
        XCTAssertEqual(p.map(\.kind), [.preTraining, .postTraining, .preTraining, .during, .postTraining, .beforeBed])
        XCTAssertEqual(p[0].time, at(7))
        XCTAssertTrue(p[1].lowFatFibre)
        XCTAssertFalse(p[4].lowFatFibre)
        XCTAssertEqual(p[2].time, at(14))
        assertTotals(p, carbs: 700)
    }

    /// Gym straight into kickboxing: one meal after both, no pre-meal squeezed in between.
    func testBackToBack() {
        let p = plan([session(at(17), 60, .gym), session(at(18, 15), 90, .kickboxing)])
        XCTAssertEqual(p.filter { $0.kind == .postTraining }.map(\.time), [at(20, 15)])
        XCTAssertEqual(p.filter { $0.kind == .preTraining }.map(\.time), [at(14)])
        assertTotals(p)
    }

    /// As you eat, the meals still ahead share what's left; logged meals are marked done.
    func testPlanFollowsWhatYouAte() {
        let t = DayTargets(kcal: 2600, protein: 144, carbs: 320, fat: 80, burn: 2600, trainingKcal: 0, load: .rest, reasons: [], warnings: [])
        let big = Entry(date: at(7, 40), name: "Big breakfast", nutrients: Nutrients(kcal: 900, protein: 60, carbs: 100, fat: 30))
        let p = MealPlan.day(at(12), now: at(9), sessions: [], targets: t, entries: [big], bodyWeight: kg,
                             wakeHour: 7, bedHour: 23, calendar: utc)
        XCTAssertTrue(p[0].done)
        let ahead = p.filter { !$0.done }
        XCTAssertEqual(ahead.map(\.protein).reduce(0, +), 84, accuracy: 0.01)
        XCTAssertEqual(ahead.map(\.carbs).reduce(0, +), 220, accuracy: 0.01)
        XCTAssertEqual(MealPlan.next(p, now: at(9))?.time, at(11))
        XCTAssertNil(MealPlan.next(p, now: at(23)))
    }
}
