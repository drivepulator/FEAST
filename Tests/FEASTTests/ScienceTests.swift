import XCTest

/// Fixed time zone so day and hour logic is the same on every machine.
let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

func at(_ hour: Int, _ minute: Int = 0, day: Int = 10) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
}

func session(_ start: Date, _ minutes: Double, _ kind: TrainingSession.Kind = .gym,
             _ intensity: TrainingSession.Intensity = .moderate, done: Bool = false) -> TrainingSession {
    TrainingSession(start: start, minutes: minutes, kind: kind, intensity: intensity, done: done, from: "test")
}

final class EnergyTests: XCTestCase {
    func testMifflin() {
        XCTAssertEqual(Energy.mifflin(Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80)), 1780)
        XCTAssertEqual(Energy.mifflin(Profile(sex: .female, age: 25, heightCm: 165, bodyWeight: 60)), 1345.25)
    }

    func testCunninghamWhenBodyFatKnown() {
        let p = Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80, bodyFatPercent: 12.5)
        XCTAssertEqual(Energy.fatFreeMass(p), 70)
        XCTAssertEqual(Energy.resting(p), 500 + 22 * 70)
        XCTAssertTrue(Energy.bodyFat(p).measured)
    }

    func testDeurenbergEstimate() {
        let p = Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80)
        let bmi = 80 / (1.8 * 1.8)
        XCTAssertEqual(Energy.bodyFat(p).percent, 1.2 * bmi + 0.23 * 30 - 10.8 - 5.4, accuracy: 0.001)
        XCTAssertFalse(Energy.bodyFat(p).measured)
    }

    /// Forbes / Hall: a leaner person loses more lean tissue per kg, so a kg holds less energy.
    func testEnergyPerKg() {
        let p = Profile(bodyWeight: 80, bodyFatPercent: 15)
        let share = 12 / 22.4
        XCTAssertEqual(Energy.kcalPerKg(p), 9400 * share + 1800 * (1 - share), accuracy: 0.01)
        XCTAssertLessThan(Energy.kcalPerKg(p), Energy.kcalPerKg(Profile(bodyWeight: 80, bodyFatPercent: 30)))
    }

    /// Net of resting energy: (MET − 1) × kg × hours; a watch's number wins.
    func testTrainingEnergy() {
        let s = session(at(18), 60, .gym, .hard)
        XCTAssertEqual(s.netKcal(bodyWeight: 80), 5 * 80, accuracy: 0.01)
        var watch = s
        watch.activeKcal = 612
        XCTAssertEqual(watch.netKcal(bodyWeight: 80), 612)
        XCTAssertEqual(Energy.training([s, watch], bodyWeight: 80), 1012, accuracy: 0.01)
    }
}

final class TargetsTests: XCTestCase {
    func testMaintainRestDay() {
        let p = Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80)
        let t = Targets.day(p, sessions: [])
        XCTAssertEqual(t.kcal, 2492) // 1780 × 1.4
        XCTAssertEqual(t.protein, 144) // 1.8 g/kg
        XCTAssertEqual(t.carbs, 320) // 4 g/kg, middle of 3–5
        XCTAssertEqual(t.fat, 71)
        XCTAssertEqual(t.load, .rest)
        XCTAssertTrue(t.warnings.isEmpty)
    }

    func testTrainingRaisesCaloriesAndCarbs() {
        let p = Profile(sex: .male, age: 30, heightCm: 180, bodyWeight: 80)
        let rest = Targets.day(p, sessions: [])
        let train = Targets.day(p, sessions: [session(at(18), 90, .kickboxing, .hard)])
        XCTAssertEqual(train.load, .high)
        XCTAssertGreaterThan(train.kcal, rest.kcal)
        XCTAssertGreaterThan(train.carbs, rest.carbs)
        XCTAssertEqual(train.protein, rest.protein)
    }

    /// A steep cut on a heavier, higher-fat person drops below 30 kcal/kg lean mass: raised to the floor.
    func testEnergyAvailabilityFloorAndFatFloor() {
        let p = Profile(sex: .female, age: 30, heightCm: 170, bodyWeight: 100, bodyFatPercent: 40,
                        goal: .cut, weeklyRate: 0.01)
        let t = Targets.day(p, sessions: [])
        XCTAssertEqual(t.kcal, 1800) // 30 × 60 kg lean mass
        XCTAssertFalse(t.warnings.isEmpty)
        XCTAssertEqual(t.protein, 156) // 2.6 × 60
        XCTAssertEqual(t.fat, 40) // 20 % of 1800 kcal
        XCTAssertEqual(t.carbs, 204)
    }

    func testFatNeverUnderTwentyPercent() {
        for goal in Goal.allCases {
            for minutes in [0.0, 60, 150, 240] {
                let p = Profile(sex: .male, age: 22, heightCm: 172, bodyWeight: 68, goal: goal)
                let sessions = minutes > 0 ? [session(at(17), minutes, .sparring, .hard)] : []
                let t = Targets.day(p, sessions: sessions)
                XCTAssertGreaterThanOrEqual(t.fat * 9, 0.2 * t.kcal - 9, "\(goal) \(minutes)")
                XCTAssertEqual(4 * t.protein + 4 * t.carbs + 9 * t.fat, t.kcal, accuracy: 15, "\(goal) \(minutes)")
            }
        }
    }

    func testRateClamps() {
        let fast = Profile(bodyWeight: 80, bodyFatPercent: 15, goal: .gain, weeklyRate: 0.02)
        var capped = fast
        capped.weeklyRate = 0.005
        XCTAssertEqual(Targets.goalAdjustment(fast), Targets.goalAdjustment(capped), accuracy: 0.001)
        let cut = Profile(bodyWeight: 80, bodyFatPercent: 15, goal: .cut, weeklyRate: 0.005)
        XCTAssertEqual(Targets.goalAdjustment(cut), -0.005 * 80 * Energy.kcalPerKg(cut) / 7, accuracy: 0.001)
    }

    func testLoadBands() {
        XCTAssertEqual(TrainingLoad.of([]), .rest)
        XCTAssertEqual(TrainingLoad.of([session(at(9), 120, .cardio, .easy)]), .light)
        XCTAssertEqual(TrainingLoad.of([session(at(9), 30)]), .light)
        XCTAssertEqual(TrainingLoad.of([session(at(9), 60)]), .moderate)
        XCTAssertEqual(TrainingLoad.of([session(at(9), 90)]), .high)
        XCTAssertEqual(TrainingLoad.of([session(at(9), 120), session(at(17), 90)]), .veryHigh)
    }
}
