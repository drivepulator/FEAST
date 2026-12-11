import Foundation

/// A training session FEAST plans food around: done (from FIGHT, LIFT or Apple Health) or planned.
struct TrainingSession: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case gym, kickboxing, sparring, cardio
        var name: String {
            switch self {
            case .gym: return "Gym"
            case .kickboxing: return "Kickboxing"
            case .sparring: return "Sparring"
            case .cardio: return "Cardio"
            }
        }
        var symbol: String {
            switch self {
            case .gym: return "dumbbell.fill"
            case .kickboxing: return "figure.kickboxing"
            case .sparring: return "figure.boxing"
            case .cardio: return "figure.run"
            }
        }
        /// Sessions in the same group are the same thing seen by two apps (kickboxing and sparring are one group).
        var group: Int {
            switch self {
            case .gym: return 0
            case .kickboxing, .sparring: return 1
            case .cardio: return 2
            }
        }
    }
    enum Intensity: String, Codable, CaseIterable {
        case easy, moderate, hard
        var name: String {
            switch self {
            case .easy: return "Light"
            case .moderate: return "Moderate"
            case .hard: return "Hard"
            }
        }
        var detail: String {
            switch self {
            case .easy: return "Technique, drills, mobility"
            case .moderate: return "Pads, bag, a normal class"
            case .hard: return "Sparring, conditioning, heavy lifting"
            }
        }
    }

    var start: Date
    var minutes: Double
    var kind: Kind
    var intensity: Intensity
    /// Done (true) or still planned.
    var done: Bool
    /// "LIFT", "FIGHT", "Your week".
    var from: String
    /// Measured energy when a watch recorded it (kcal, active only).
    var activeKcal: Double?

    var id: String { "\(from)-\(start.timeIntervalSince1970)" }
    var end: Date { start.addingTimeInterval(minutes * 60) }

    /// Metabolic equivalents from the Compendium of Physical Activities (Ainsworth 2011; Herrmann 2024 update).
    /// Boxing sparring 7.8, martial arts at a moderate pace 10.3 / slower 5.3, resistance training
    /// vigorous 6.0 / moderate 3.5, running about 8 / easy cycling 6.8, walking 3.5.
    var met: Double {
        switch (kind, intensity) {
        case (.sparring, _): return intensity == .easy ? 7.8 : 10.3
        case (.kickboxing, .easy): return 5.3
        case (.kickboxing, _): return intensity == .hard ? 10.3 : 7.8
        case (.gym, .easy): return 3.5
        case (.gym, _): return intensity == .hard ? 6.0 : 5.0
        case (.cardio, .easy): return 3.5
        case (.cardio, .moderate): return 6.8
        case (.cardio, .hard): return 8.0
        }
    }

    /// Energy on top of resting burn: a watch's active energy if there is one, else (MET − 1) × kg × hours.
    /// Subtracting 1 MET keeps resting energy from being counted twice.
    func netKcal(bodyWeight: Double) -> Double {
        if let a = activeKcal, a > 0 { return a }
        return max(0, met - 1) * bodyWeight * minutes / 60
    }
}

/// How much energy you use. Every formula here is published; see docs/ARCHITECTURE.md for sources.
enum Energy {
    /// Mifflin–St Jeor (1990): 10 × kg + 6.25 × cm − 5 × age + 5 (men) or − 161 (women).
    static func mifflin(_ p: Profile) -> Double {
        10 * p.bodyWeight + 6.25 * p.heightCm - 5 * Double(p.age) + (p.sex == .male ? 5 : -161)
    }

    /// Cunningham (1980): 500 + 22 × fat-free mass. Closer for lean, trained people (Tinsley 2019).
    static func cunningham(fatFreeMass: Double) -> Double { 500 + 22 * fatFreeMass }

    /// Body fat % you entered, or an estimate from BMI (Deurenberg 1991:
    /// 1.2 × BMI + 0.23 × age − 10.8 × sex − 5.4, sex 1 for men). The estimate is marked as one on screen.
    static func bodyFat(_ p: Profile) -> (percent: Double, measured: Bool) {
        if let bf = p.bodyFatPercent, bf > 2, bf < 60 { return (bf, true) }
        let m = p.heightCm / 100
        let bmi = p.bodyWeight / (m * m)
        let est = 1.2 * bmi + 0.23 * Double(p.age) - 10.8 * (p.sex == .male ? 1 : 0) - 5.4
        return (min(max(est, p.sex == .male ? 6 : 12), 50), false)
    }

    static func fatFreeMass(_ p: Profile) -> Double {
        p.bodyWeight * (1 - bodyFat(p).percent / 100)
    }

    /// Resting burn: Cunningham when body fat was measured, otherwise Mifflin–St Jeor.
    static func resting(_ p: Profile) -> Double {
        bodyFat(p).measured ? cunningham(fatFreeMass: fatFreeMass(p)) : mifflin(p)
    }

    /// Daily burn without training from the formula: resting × your lifestyle's activity level.
    static func formulaBaseline(_ p: Profile) -> Double { resting(p) * p.lifestyle.pal }

    /// Daily burn without training: what your check-ins learned, else the formula.
    static func baseline(_ p: Profile) -> Double { p.learnedBaseline ?? formulaBaseline(p) }

    static func training(_ sessions: [TrainingSession], bodyWeight: Double) -> Double {
        sessions.map { $0.netKcal(bodyWeight: bodyWeight) }.reduce(0, +)
    }

    /// Energy in a kilogram of weight change. Forbes (2000) / Hall (2007): the fat share of a change is
    /// F / (F + 10.4), with F your fat mass in kg; fat holds 9,400 kcal per kg and lean tissue 1,800.
    static func kcalPerKg(_ p: Profile) -> Double {
        let fat = p.bodyWeight * bodyFat(p).percent / 100
        let share = fat / (fat + 10.4)
        return 9_400 * share + 1_800 * (1 - share)
    }
}
