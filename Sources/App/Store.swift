import Foundation
import SwiftUI

/// All of the user's data, saved as JSON in Application Support. No account, no server.
@MainActor
final class Store: ObservableObject {
    @Published private(set) var profile: Profile?
    /// Your foods: everything scanned, photographed or typed in, plus Open Food Facts results you used.
    @Published private(set) var foods: [Food] = []
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var water: [WaterEntry] = []
    @Published private(set) var weighIns: [WeighIn] = []
    /// The shared family file (FIGHT's and LIFT's entries), nil without the App Group.
    @Published private(set) var family: FamilyFile?

    private let dir: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("FEAST", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        profile = read("profile.json")
        foods = read("foods.json") ?? []
        entries = read("entries.json") ?? []
        water = read("water.json") ?? []
        weighIns = read("weighins.json") ?? []
    }

    var isSetUp: Bool { profile != nil }

    // MARK: Profile

    func saveProfile(_ p: Profile) {
        profile = p
        write(p, "profile.json")
        publishFamily()
    }

    // MARK: Foods

    /// Your foods and the built-in basics, yours first (a food you corrected wins over the original).
    var allFoods: [Food] {
        let mine = Set(foods.map(\.id))
        return foods + BuiltinFoods.all.filter { !mine.contains($0.id) }
    }

    func food(_ id: UUID?) -> Food? {
        guard let id else { return nil }
        return foods.first { $0.id == id } ?? BuiltinFoods.all.first { $0.id == id }
    }

    func food(barcode: String) -> Food? {
        let keys = Set(Barcode.lookupKeys(barcode))
        return foods.first { $0.barcode.map(keys.contains) ?? false }
    }

    /// Saves a food (new or changed). A food with the same barcode is replaced.
    @discardableResult
    func saveFood(_ f: Food) -> Food {
        if let i = foods.firstIndex(where: { $0.id == f.id || ($0.barcode != nil && $0.barcode == f.barcode) }) {
            var g = f
            g.id = foods[i].id
            foods[i] = g
            write(foods, "foods.json")
            return g
        }
        foods.append(f)
        write(foods, "foods.json")
        return f
    }

    func deleteFood(_ f: Food) {
        foods.removeAll { $0.id == f.id }
        write(foods, "foods.json")
    }

    // MARK: Log

    func log(_ e: Entry) {
        entries.append(e)
        entries.sort { $0.date < $1.date }
        write(entries, "entries.json")
        Health.shared.save(e)
    }

    func update(_ e: Entry) {
        guard let i = entries.firstIndex(where: { $0.id == e.id }) else { return }
        entries[i] = e
        write(entries, "entries.json")
    }

    func delete(_ e: Entry) {
        entries.removeAll { $0.id == e.id }
        write(entries, "entries.json")
        Health.shared.delete(e)
    }

    func addWater(_ ml: Double, at date: Date = Date()) {
        let w = WaterEntry(date: date, ml: ml)
        water.append(w)
        write(water, "water.json")
        Health.shared.save(w)
    }

    func undoWater() {
        guard let last = water.filter({ Calendar.current.isDateInToday($0.date) }).max(by: { $0.date < $1.date }) else { return }
        water.removeAll { $0.id == last.id }
        write(water, "water.json")
    }

    func water(on day: Date) -> Double {
        water.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.map(\.ml).reduce(0, +)
    }

    // MARK: Body weight

    func addWeighIns(_ new: [WeighIn]) {
        guard !new.isEmpty else { return }
        let merged = BodyWeight.merge(weighIns, new)
        guard merged != weighIns else { return }
        weighIns = merged
        write(weighIns, "weighins.json")
        if var p = profile, let now = BodyWeight.current(weighIns) {
            let rounded = (now * 10).rounded() / 10
            if abs(rounded - p.bodyWeight) >= 0.1 { p.bodyWeight = rounded; saveProfile(p) }
        }
    }

    func logWeight(_ kg: Double) {
        addWeighIns([WeighIn(date: Date(), kg: (kg * 10).rounded() / 10, source: .manual)])
        publishFamily()
        Health.shared.saveWeight(kg)
    }

    // MARK: Today

    /// The day's training: your week, with what FIGHT and LIFT logged or planned taking its place.
    func training(on day: Date) -> [TrainingSession] {
        Schedule.merged(own: Schedule.sessions(on: day, week: profile?.week ?? []),
                        family: FamilyLink.training(on: day, file: family))
    }

    func targets(on day: Date) -> DayTargets? {
        guard let p = profile else { return nil }
        return Targets.day(p, sessions: training(on: day))
    }

    /// Today's meals, timed around training, re-shared as you eat.
    func mealPlan(on day: Date, now: Date = Date()) -> [PlannedMeal] {
        guard let p = profile, let t = targets(on: day) else { return [] }
        return MealPlan.day(day, now: now, sessions: training(on: day), targets: t,
                            entries: FoodLog.day(entries, day), bodyWeight: p.bodyWeight,
                            wakeHour: p.wake, bedHour: p.bed)
    }

    /// LIFT's shared week (it knows your kickboxing classes and gym days), to start your week from.
    var liftWeek: [WeeklySession] {
        Schedule.week(fromUpcoming: family?.apps[FamilyLink.lift]?.upcoming ?? [])
    }

    // MARK: Family

    func syncFamily() {
        guard FamilyLinkIO.isAvailable else { return }
        family = FamilyLinkIO.read()
        addWeighIns(FamilyLink.weighIns(family))
        if var p = profile, let d = FamilyLink.fightDate(family), p.fightDate.map({ abs($0.timeIntervalSince(d)) > 3600 }) ?? true {
            p.fightDate = d
            saveProfile(p)
        }
        publishFamily()
    }

    private func publishFamily() {
        guard FamilyLinkIO.isAvailable, profile != nil else { return }
        FamilyLinkIO.write(FamilyLink.entry(weighIns: weighIns, fightDate: profile?.fightDate))
    }

    func resetAll() {
        for f in ["profile.json", "foods.json", "entries.json", "water.json", "weighins.json"] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
        profile = nil
        foods = []
        entries = []
        water = []
        weighIns = []
    }

    // MARK: Files

    private func read<T: Decodable>(_ name: String) -> T? {
        let url = dir.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            // Keep a damaged file aside so nothing overwrites it.
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            try? FileManager.default.copyItem(at: url, to: dir.appendingPathComponent(name.replacingOccurrences(of: ".json", with: ".damaged-\(stamp).json")))
            return nil
        }
    }

    private func write<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
