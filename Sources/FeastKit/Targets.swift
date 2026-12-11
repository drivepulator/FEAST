import Foundation

/// A day's targets and how each was worked out.
struct DayTargets: Equatable {
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var burn: Double
    var trainingKcal: Double
    var load: TrainingLoad
    /// Lines for "How this was set".
    var reasons: [String]
    /// Something to act on: carbs below what training needs, or too little energy left over.
    var warnings: [String]
}

/// The carb bands of the ACSM / Academy of Nutrition and Dietetics / Dietitians of Canada joint position (2016).
enum TrainingLoad: String, Codable, CaseIterable {
    case rest, light, moderate, high, veryHigh

    var name: String {
        switch self {
        case .rest: return "Rest day"
        case .light: return "Light day"
        case .moderate: return "Training day"
        case .high: return "Big training day"
        case .veryHigh: return "Very big day"
        }
    }

    /// Carbs in g per kg of body weight per day.
    var carbBand: ClosedRange<Double> {
        switch self {
        case .rest, .light: return 3...5
        case .moderate: return 5...7
        case .high: return 6...10
        case .veryHigh: return 8...12
        }
    }

    /// Light: low intensity or under 45 min. Moderate: about an hour. High: 1–3 h of moderate to hard.
    /// Very high: over 3 h, or two hard sessions adding up past 4 h.
    static func of(_ sessions: [TrainingSession]) -> TrainingLoad {
        let hard = sessions.filter { $0.intensity != .easy }.map(\.minutes).reduce(0, +)
        let all = sessions.map(\.minutes).reduce(0, +)
        if all == 0 { return .rest }
        if hard < 45 { return .light }
        if hard <= 75 { return .moderate }
        if all <= 180 { return .high }
        return .veryHigh
    }
}

enum Targets {
    /// Protein, g per kg of body weight. Maintaining or gaining: 1.6–2.2 (Morton 2018), FEAST uses 1.8.
    /// Cutting: 2.3–3.1 g per kg of fat-free mass (Helms 2014), FEAST uses 2.6.
    static func protein(_ p: Profile) -> Double {
        switch p.goal {
        case .cut: return 2.6 * Energy.fatFreeMass(p)
        case .maintain, .gain: return 1.8 * p.bodyWeight
        }
    }

    /// The daily change in energy for your goal: the weekly rate × body weight × energy per kg, ÷ 7.
    static func goalAdjustment(_ p: Profile) -> Double {
        switch p.goal {
        case .maintain: return 0
        // Cutting: 0.5–1 % a week (Garthe 2011, Helms 2014).
        case .cut: return -min(max(p.weeklyRate, 0.0025), 0.01) * p.bodyWeight * Energy.kcalPerKg(p) / 7
        // Gaining: 0.25–0.5 % a week (Iraki 2019).
        case .gain: return min(max(p.weeklyRate, 0.0025), 0.005) * p.bodyWeight * Energy.kcalPerKg(p) / 7
        }
    }

    /// Energy availability floor: 30 kcal per kg of fat-free mass after training (IOC REDs consensus 2023).
    static let energyAvailabilityFloor = 30.0

    static func day(_ p: Profile, sessions: [TrainingSession]) -> DayTargets {
        var reasons: [String] = []
        var warnings: [String] = []
        let bf = Energy.bodyFat(p)
        let ffm = Energy.fatFreeMass(p)
        let resting = Energy.resting(p)
        let baseline = Energy.baseline(p)
        let training = Energy.training(sessions, bodyWeight: p.bodyWeight)
        let burn = baseline + training
        if p.learnedBaseline != nil {
            reasons.append("Your burn outside training: \(Int(baseline)) kcal, learned at your weekly check-ins from what you logged and how your weight moved (the formula said \(Int(Energy.formulaBaseline(p)))).")
        } else {
            reasons.append("Resting burn \(Int(resting)) kcal (\(bf.measured ? "Cunningham, from your body fat" : "Mifflin–St Jeor")), × \(p.lifestyle.pal) for \(p.lifestyle.name.lowercased()) = \(Int(baseline)) kcal. Weekly check-ins replace this with your real number.")
        }
        if training > 0 { reasons.append("Training adds \(Int(training)) kcal today.") }

        var kcal = burn + goalAdjustment(p)
        if p.goal != .maintain {
            reasons.append("\(p.goal == .cut ? "Losing" : "Gaining") \(String(format: "%.2g", p.weeklyRate * 100)) % a week: \(Int(goalAdjustment(p))) kcal a day.")
        }
        // Never below the energy-availability floor.
        let floor = Self.energyAvailabilityFloor * ffm + training
        if kcal < floor {
            kcal = floor
            warnings.append("Raised to \(Int(floor)) kcal so you keep at least 30 kcal per kg of lean mass after training. Lower than that harms health and performance (REDs).")
        }

        let protein = protein(p)
        reasons.append(p.goal == .cut ? "Protein 2.6 g per kg of lean mass while cutting." : "Protein 1.8 g per kg.")

        let load = TrainingLoad.of(sessions)
        let band = load.carbBand
        let carbPerKg: Double
        switch p.goal {
        case .cut: carbPerKg = band.lowerBound
        case .maintain: carbPerKg = (band.lowerBound + band.upperBound) / 2
        case .gain: carbPerKg = band.upperBound
        }
        var carbs = carbPerKg * p.bodyWeight
        // Fat: what's left, at least 20 % of calories (ACSM 2016).
        let fatFloor = 0.2 * kcal / 9
        var fat = (kcal - 4 * protein - 4 * carbs) / 9
        if fat < fatFloor {
            fat = fatFloor
            carbs = max(0, (kcal - 4 * protein - 9 * fat) / 4)
        }
        reasons.append("\(load.name): carbs \(Int(band.lowerBound))–\(Int(band.upperBound)) g per kg (ACSM 2016); you get \(String(format: "%.1f", carbs / p.bodyWeight)).")
        if carbs / p.bodyWeight < band.lowerBound - 0.25 {
            warnings.append("Carbs are below what today's training needs. A slower cut would fix it.")
        }
        return DayTargets(kcal: kcal.rounded(), protein: protein.rounded(), carbs: carbs.rounded(), fat: fat.rounded(),
                          burn: burn.rounded(), trainingKcal: training.rounded(), load: load, reasons: reasons, warnings: warnings)
    }
}

// MARK: - Water and fibre

extension Targets {
    /// Drinks a day (ml). EFSA (2010) adequate total water: 2.5 L men, 2.0 L women, about 80 % of it from
    /// drinks; plus 0.5 L for each hour of training, the low end of typical sweat rates (ACSM 2007).
    static func water(_ p: Profile, sessions: [TrainingSession]) -> Double {
        let base = (p.sex == .male ? 2500.0 : 2000.0) * 0.8
        let training = sessions.map(\.minutes).reduce(0, +) / 60 * 500
        return (base + training).rounded()
    }

    /// Fibre (g): 14 g per 1,000 kcal (Institute of Medicine 2005).
    static func fibre(kcal: Double) -> Double { (kcal / 1000 * 14).rounded() }
}
