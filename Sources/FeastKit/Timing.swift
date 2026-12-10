import Foundation

/// What to eat next, around training. ACSM / Academy / Dietitians of Canada (2016) unless noted.
struct MealAdvice: Equatable {
    enum Kind: String { case preTraining, during, postTraining, meal, beforeBed, doneForToday }
    var kind: Kind
    var title: String
    var detail: String
    var protein: Double
    var carbs: Double
    /// Keep fat and fibre low (close to training: they slow digestion).
    var lowFatFibre: Bool
}

enum Timing {
    /// - 1 to 4 h before a session: about 1 g carbs per kg for each hour left (1–4 g/kg in 1–4 h), low fat and fibre.
    /// - Under 1 h: only a small, easy carb snack if hungry.
    /// - Within 2 h after: 0.3 g/kg protein (Moore 2015); and when the next session is under 8 h away,
    ///   1–1.2 g/kg carbs an hour (Burke 2017), here the first hour's worth.
    /// - Otherwise: a regular meal, about 0.4 g/kg protein (Schoenfeld and Aragon 2018) and an even share of the carbs left.
    static func next(now: Date, sessions: [TrainingSession], targets: DayTargets, eaten: Nutrients,
                     bodyWeight kg: Double, lastProteinMeal: Date?, bedHour: Int = 23,
                     calendar: Calendar = .current) -> MealAdvice {
        let carbsLeft = max(0, targets.carbs - eaten.carbs)
        let proteinLeft = max(0, targets.protein - eaten.protein)

        // In a session right now.
        if let s = sessions.first(where: { $0.start <= now && $0.end > now }) {
            let long = s.minutes > 60
            return MealAdvice(kind: .during, title: "During \(s.kind.name.lowercased())",
                              detail: long ? "Over an hour: 30–60 g of carbs per hour, as a drink, gel or banana, plus water."
                                           : "Under an hour: water is enough.",
                              protein: 0, carbs: long ? 30 : 0, lowFatFibre: true)
        }

        // Just finished one.
        if let s = sessions.filter({ $0.end <= now && now.timeIntervalSince($0.end) < 2 * 3600 }).max(by: { $0.end < $1.end }),
           lastProteinMeal.map({ $0 < s.end }) ?? true {
            let nextSoon = sessions.contains { $0.start > now && $0.start.timeIntervalSince(s.end) < 8 * 3600 }
            let protein = 0.3 * kg
            let carbs = nextSoon ? 1.0 * kg : min(carbsLeft, 1.0 * kg)
            return MealAdvice(kind: .postTraining, title: "After \(s.kind.name.lowercased())",
                              detail: nextSoon ? "Another session within 8 hours: refuel fast with carbs now and again each hour."
                                               : "Protein to repair, carbs to refill.",
                              protein: protein.rounded(), carbs: carbs.rounded(), lowFatFibre: nextSoon)
        }

        // A session coming up today.
        if let s = sessions.filter({ $0.start > now && calendar.isDate($0.start, inSameDayAs: now) }).min(by: { $0.start < $1.start }) {
            let hours = s.start.timeIntervalSince(now) / 3600
            if hours < 1 {
                return MealAdvice(kind: .preTraining, title: "\(s.kind.name) in \(Int(hours * 60)) min",
                                  detail: "Only if you're hungry: a small, easy carb snack, like a banana or rice cakes. Water.",
                                  protein: 0, carbs: (0.3 * kg).rounded(), lowFatFibre: true)
            }
            if hours <= 4 {
                let carbs = min(max(carbsLeft, 1 * kg), hours.rounded(.down) * kg)
                return MealAdvice(kind: .preTraining, title: "\(s.kind.name) in \(Int(hours.rounded(.down))) h",
                                  detail: "Eat now: carbs to fuel the session, some protein, low fat and fibre so it settles.",
                                  protein: (0.3 * kg).rounded(), carbs: carbs.rounded(), lowFatFibre: true)
            }
        }

        let hour = calendar.component(.hour, from: now)
        if proteinLeft < 10 && carbsLeft < 20 {
            return MealAdvice(kind: .doneForToday, title: "Targets hit", detail: "You're done for today. Water if thirsty.",
                              protein: 0, carbs: 0, lowFatFibre: false)
        }
        if hour >= bedHour - 2 {
            return MealAdvice(kind: .beforeBed, title: "Before bed",
                              detail: "30–40 g of slow protein (cottage cheese, yoghurt, casein) helps overnight recovery (Res 2012).",
                              protein: min(proteinLeft, 40).rounded(), carbs: 0, lowFatFibre: false)
        }
        let mealsLeft = max(1, Double((bedHour - hour) / 4))
        return MealAdvice(kind: .meal, title: "Next meal",
                          detail: "A normal meal: protein, carbs, vegetables.",
                          protein: min(proteinLeft, (0.4 * kg).rounded()), carbs: (carbsLeft / mealsLeft).rounded(), lowFatFibre: false)
    }
}
