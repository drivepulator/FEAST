import Foundation

/// The shared file the family apps (FIGHT, LIFT, FEAST) read and write in their common App Group.
/// Each app owns one entry and only ever rewrites its own. FIGHT (Sources/App/FamilyLink.swift) and
/// LIFT (Sources/LiftKit/FamilyLink.swift) have the same format; keep all three in step.
struct FamilyFile: Codable, Hashable {
    var version = 1
    var apps: [String: FamilyEntry] = [:]
}

struct FamilyEntry: Codable, Hashable {
    var app: String
    var updated: Date
    /// 0–100, the readiness FIGHT and LIFT share.
    var readiness: Int?
    var check: FamilyCheck?
    var fightDate: Date?
    /// The last few weeks of sessions, newest last.
    var sessions: [FamilySession] = []
    /// The latest weigh-in typed into this app (kg) and when it was taken. Readings imported from
    /// Apple Health or from another app are never sent, so nothing echoes back and forth.
    var bodyWeight: Double?
    var bodyWeightDate: Date?
    /// Sessions planned for the next 7 days (LIFT's plan, with the kickboxing schedule it knows).
    var upcoming: [FamilyPlannedSession]?
}

struct FamilyCheck: Codable, Hashable {
    var date: Date
    var sleepHours: Double?
    var soreness: Int?
    var legsSore: Bool?
    var restingHR: Int?
    var hrv: Double?
}

struct FamilySession: Codable, Hashable {
    enum Kind: String, Codable { case gym, kickboxing, sparring }
    var date: Date
    var minutes: Double
    var kind: Kind
    var rpe: Double
    var averageHR: Int?
    /// Legs were trained hard (gym leg day, sparring).
    var legs: Bool
    /// Training load in the shared TRIMP / session-RPE units, when the app worked it out.
    var load: Double?
    /// Hard by the sending app's own rule (it has the full data); the other apps use it as sent.
    var hard: Bool?
}

/// A session that hasn't happened yet.
struct FamilyPlannedSession: Codable, Hashable {
    enum Intensity: String, Codable { case easy, moderate, hard }
    var date: Date
    var minutes: Double
    var kind: FamilySession.Kind
    var intensity: Intensity
}

enum FamilyLink {
    static let groupID = "group.com.shon.family"
    static let fileName = "family.json"
    static let lift = "lift"
    static let fight = "fight"
    static let feast = "feast"

    /// FEAST's own entry: only the latest weigh-in typed into FEAST.
    static func entry(weighIns: [WeighIn], fightDate: Date?, now: Date = Date()) -> FamilyEntry {
        var e = FamilyEntry(app: feast, updated: now, fightDate: fightDate)
        if let own = BodyWeight.latestOwn(weighIns) {
            e.bodyWeight = own.kg
            e.bodyWeightDate = own.date
        }
        return e
    }

    /// Replaces our entry and keeps everyone else's.
    static func merged(_ file: FamilyFile?, with entry: FamilyEntry) -> FamilyFile {
        var f = file ?? FamilyFile()
        f.apps[entry.app] = entry
        return f
    }

    /// Training on one day: what FIGHT and LIFT logged, plus what LIFT has planned and isn't done yet.
    /// A planned session within 3 hours of a logged one of the same kind counts as done.
    static func training(on day: Date, file: FamilyFile?, calendar: Calendar = .current) -> [TrainingSession] {
        guard let file else { return [] }
        var out: [TrainingSession] = []
        for (app, e) in file.apps where app != feast {
            let from = app == lift ? "LIFT" : app == fight ? "FIGHT" : app.uppercased()
            for s in e.sessions where calendar.isDate(s.date, inSameDayAs: day) {
                out.append(TrainingSession(start: s.date, minutes: s.minutes, kind: kind(s.kind),
                                           intensity: (s.hard ?? (s.rpe >= 8)) ? .hard : (s.rpe <= 4 ? .easy : .moderate),
                                           done: true, from: from))
            }
        }
        for (app, e) in file.apps where app != feast {
            let from = app == lift ? "LIFT" : app == fight ? "FIGHT" : app.uppercased()
            for p in e.upcoming ?? [] where calendar.isDate(p.date, inSameDayAs: day) {
                let k = kind(p.kind)
                let already = out.contains { $0.done && kindGroup($0.kind) == kindGroup(k) && abs($0.start.timeIntervalSince(p.date)) < 3 * 3600 }
                guard !already else { continue }
                out.append(TrainingSession(start: p.date, minutes: p.minutes, kind: k,
                                           intensity: TrainingSession.Intensity(rawValue: p.intensity.rawValue) ?? .moderate,
                                           done: false, from: from))
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    private static func kind(_ k: FamilySession.Kind) -> TrainingSession.Kind {
        switch k {
        case .gym: return .gym
        case .kickboxing: return .kickboxing
        case .sparring: return .sparring
        }
    }

    private static func kindGroup(_ k: TrainingSession.Kind) -> Int {
        switch k {
        case .gym: return 0
        case .kickboxing, .sparring: return 1
        case .cardio: return 2
        }
    }

    /// Weigh-ins typed into FIGHT or LIFT, to add to FEAST's list.
    static func weighIns(_ file: FamilyFile?) -> [WeighIn] {
        guard let file else { return [] }
        return file.apps.filter { $0.key != feast }.values.compactMap { e in
            guard let kg = e.bodyWeight, let d = e.bodyWeightDate else { return nil }
            return WeighIn(date: d, kg: kg, source: .family)
        }
    }

    /// The fight date FIGHT or LIFT knows about, if it's still ahead.
    static func fightDate(_ file: FamilyFile?, now: Date = Date()) -> Date? {
        guard let file else { return nil }
        return file.apps.filter { $0.key != feast }.values.compactMap(\.fightDate).filter { $0 > now }.min()
    }
}
