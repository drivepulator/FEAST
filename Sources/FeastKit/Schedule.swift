import Foundation

/// One session in your usual training week. Weekday 1 = Monday … 7 = Sunday, the same as LIFT.
struct WeeklySession: Codable, Hashable, Identifiable {
    var id = UUID()
    var weekday: Int
    var hour: Int
    var minute: Int = 0
    var minutes: Double = 90
    var kind: TrainingSession.Kind = .kickboxing
    var intensity: TrainingSession.Intensity = .moderate

    var timeText: String { String(format: "%02d:%02d", hour, minute) }
}

/// Your training week: what FEAST plans food around when FIGHT and LIFT haven't said otherwise.
enum Schedule {
    static let from = "Your week"

    /// 1 = Monday … 7 = Sunday.
    static func weekday(_ date: Date, calendar: Calendar = .current) -> Int {
        let w = calendar.component(.weekday, from: date) // 1 = Sunday
        return w == 1 ? 7 : w - 1
    }

    static func weekdayName(_ d: Int) -> String {
        ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][(d - 1 + 7) % 7]
    }

    static func weekdayShort(_ d: Int) -> String {
        ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][(d - 1 + 7) % 7]
    }

    /// The sessions of your week that fall on `day`, as planned sessions.
    static func sessions(on day: Date, week: [WeeklySession], calendar: Calendar = .current) -> [TrainingSession] {
        let wd = weekday(day, calendar: calendar)
        return week.filter { $0.weekday == wd }.compactMap { w in
            guard let start = calendar.date(bySettingHour: w.hour, minute: w.minute, second: 0, of: day) else { return nil }
            return TrainingSession(start: start, minutes: w.minutes, kind: w.kind, intensity: w.intensity, done: false, from: from)
        }
        .sorted { $0.start < $1.start }
    }

    /// Your week plus what FIGHT and LIFT know. Their sessions (logged or planned) win: one of yours is
    /// dropped when theirs is the same kind of training within 3 hours, so nothing counts twice.
    static func merged(own: [TrainingSession], family: [TrainingSession]) -> [TrainingSession] {
        let kept = own.filter { o in
            !family.contains { $0.kind.group == o.kind.group && abs($0.start.timeIntervalSince(o.start)) < 3 * 3600 }
        }
        return (family + kept).sorted { $0.start < $1.start }
    }

    /// A starting week from LIFT's shared plan (it knows your kickboxing classes and gym days).
    static func week(fromUpcoming upcoming: [FamilyPlannedSession], calendar: Calendar = .current) -> [WeeklySession] {
        var out: [WeeklySession] = []
        for p in upcoming.sorted(by: { $0.date < $1.date }) {
            let wd = weekday(p.date, calendar: calendar)
            let kind: TrainingSession.Kind = p.kind == .gym ? .gym : p.kind == .sparring ? .sparring : .kickboxing
            let hour = calendar.component(.hour, from: p.date), minute = calendar.component(.minute, from: p.date)
            guard !out.contains(where: { $0.weekday == wd && $0.kind.group == kind.group && $0.hour == hour }) else { continue }
            out.append(WeeklySession(weekday: wd, hour: hour, minute: minute, minutes: p.minutes, kind: kind,
                                     intensity: TrainingSession.Intensity(rawValue: p.intensity.rawValue) ?? .moderate))
        }
        return sorted(out)
    }

    static func sorted(_ week: [WeeklySession]) -> [WeeklySession] {
        week.sorted { ($0.weekday, $0.hour, $0.minute) < ($1.weekday, $1.hour, $1.minute) }
    }

    /// "5 sessions · 7 h · 3 fight", for the week editor and the Why screen.
    struct Summary: Equatable {
        var sessions: Int
        var hours: Double
        var fightSessions: Int
        var fightHours: Double
        var hardSessions: Int
        var trainingDays: Int
    }

    static func summary(_ week: [WeeklySession]) -> Summary {
        let fight = week.filter { $0.kind.group == 1 }
        return Summary(sessions: week.count, hours: week.map(\.minutes).reduce(0, +) / 60,
                       fightSessions: fight.count, fightHours: fight.map(\.minutes).reduce(0, +) / 60,
                       hardSessions: week.filter { $0.intensity == .hard }.count,
                       trainingDays: Set(week.map(\.weekday)).count)
    }
}
