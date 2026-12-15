import Foundation
import SwiftUI
import WidgetKit

/// All of the user's data, saved as JSON in Application Support. No account, no server.
@MainActor
final class Store: ObservableObject {
    @Published private(set) var profile: Profile?
    /// Your foods: everything scanned, photographed or typed in, plus Open Food Facts results you used.
    @Published private(set) var foods: [Food] = []
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var water: [WaterEntry] = []
    @Published private(set) var weighIns: [WeighIn] = []
    @Published private(set) var savedMeals: [SavedMeal] = []
    /// Weekly check-ins, oldest first.
    @Published private(set) var checkIns: [CheckIn] = []
    /// Days you said weren't fully logged (start of day): left out when FEAST learns your burn.
    @Published private(set) var incompleteDays: Set<Date> = []
    /// The targets you were shown each day (start of day), so a new goal doesn't rewrite how past days went.
    @Published private(set) var pastTargets: [Date: DayTarget] = [:]
    /// Menstrual cycle start dates from Apple Health, for female users who track them.
    @Published var cycleStarts: [Date] = []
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
        savedMeals = read("meals.json") ?? []
        checkIns = read("checkins.json") ?? []
        incompleteDays = Set((read("days.json") as [Date]?) ?? [])
        pastTargets = Dictionary(((read("targets.json") as [DayTarget]?) ?? []).map { ($0.day, $0) }, uniquingKeysWith: { _, b in b })
    }

    var isSetUp: Bool { profile != nil }

    // MARK: Profile

    func saveProfile(_ p: Profile) {
        profile = p
        write(p, "profile.json")
        publishFamily()
        publishWidget()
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
        publishWidget()
    }

    /// Several at once (a saved or copied meal).
    func log(_ list: [Entry]) {
        guard !list.isEmpty else { return }
        entries.append(contentsOf: list)
        entries.sort { $0.date < $1.date }
        write(entries, "entries.json")
        list.forEach { Health.shared.save($0) }
        publishWidget()
    }

    /// A plate from a photo. Its USDA foods join your foods, so their amounts can be changed later.
    func log(_ plate: Plate, at date: Date) {
        let known = Set(foods.map(\.id))
        var seen = Set<UUID>()
        for f in plate.items.map(\.food) where f.source == .usda && !known.contains(f.id) && seen.insert(f.id).inserted { saveFood(f) }
        log(plate.entries(at: date))
    }

    func update(_ e: Entry) {
        guard let i = entries.firstIndex(where: { $0.id == e.id }) else { return }
        entries[i] = e
        write(entries, "entries.json")
        Health.shared.save(e)
        publishWidget()
    }

    func delete(_ e: Entry) {
        entries.removeAll { $0.id == e.id }
        write(entries, "entries.json")
        Health.shared.delete(e)
        publishWidget()
    }

    // MARK: Saved meals

    func saveMeal(name: String, items: [Entry]) {
        guard !items.isEmpty else { return }
        savedMeals.append(SavedMeal(name: name.isEmpty ? items.map(\.name).joined(separator: ", ") : name, items: items))
        write(savedMeals, "meals.json")
    }

    func deleteMeal(_ m: SavedMeal) {
        savedMeals.removeAll { $0.id == m.id }
        write(savedMeals, "meals.json")
    }

    // MARK: Learning your burn

    func isIncomplete(_ day: Date) -> Bool { incompleteDays.contains(Calendar.current.startOfDay(for: day)) }

    func setIncomplete(_ day: Date, _ on: Bool) {
        let d = Calendar.current.startOfDay(for: day)
        if on { incompleteDays.insert(d) } else { incompleteDays.remove(d) }
        write(Array(incompleteDays).sorted(), "days.json")
    }

    /// Readings that count toward the trend (no water cuts, no fight week).
    var countedWeighIns: [WeighIn] { WeightTrend.counted(weighIns, fightDate: profile?.fightDate) }

    var weightTrend: [WeightTrend.Point] { WeightTrend.daily(countedWeighIns) }

    /// What the last weeks say you burn, when there's enough logged.
    func estimate(now: Date = Date()) -> Adaptive.Estimate? {
        guard let p = profile else { return nil }
        return Adaptive.estimate(profile: p, entries: entries, weighIns: weighIns, incompleteDays: incompleteDays,
                                 trainingKcal: { day in Energy.training(self.training(on: day), bodyWeight: p.bodyWeight) },
                                 cycleStarts: p.sex == .female ? cycleStarts : [], now: now)
    }

    /// The check-in to show on Today, if one is due and there's enough data.
    func dueCheckIn(now: Date = Date()) -> (estimate: Adaptive.Estimate, proposal: Double, current: Double)? {
        guard let p = profile, Adaptive.isDue(lastCheckIn: p.lastCheckIn, startedAt: p.createdAt, now: now),
              let e = estimate(now: now) else { return nil }
        let current = Energy.baseline(p)
        return (e, Adaptive.proposal(current: current, observed: e.observedBaseline, formula: Energy.formulaBaseline(p)), current)
    }

    func answerCheckIn(accept: Bool, now: Date = Date()) {
        guard var p = profile, let due = dueCheckIn(now: now) else { return }
        let after = accept ? due.proposal : due.current
        checkIns.append(CheckIn(date: now, observed: due.estimate.observedBaseline, before: due.current, after: after,
                                accepted: accept, loggedDays: due.estimate.loggedDays, windowDays: due.estimate.windowDays,
                                weeklyChange: due.estimate.weeklyChange))
        write(checkIns, "checkins.json")
        if accept { p.learnedBaseline = after }
        p.lastCheckIn = now
        saveProfile(p)
    }

    /// Back to the formula (keeps the check-in history).
    func resetLearnedBurn() {
        guard var p = profile else { return }
        p.learnedBaseline = nil
        saveProfile(p)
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
        if var p = profile, let now = WeightTrend.current(countedWeighIns) ?? BodyWeight.current(weighIns) {
            let rounded = (now * 10).rounded() / 10
            if abs(rounded - p.bodyWeight) >= 0.1 { p.bodyWeight = rounded; saveProfile(p) }
        }
    }

    /// Marks a reading as a water cut (or not), so it's left out of the trend.
    func setSkip(_ w: WeighIn, _ skip: Bool) {
        guard let i = weighIns.firstIndex(where: { $0.id == w.id }) else { return }
        weighIns[i].skip = skip ? true : nil
        write(weighIns, "weighins.json")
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

    /// Keeps today's targets as they are now, and any day since the app was last open.
    private func rememberTargets(now: Date = Date()) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let first = pastTargets.keys.max() ?? entries.first.map { cal.startOfDay(for: $0.date) } ?? today
        var day = max(min(first, today), cal.date(byAdding: .day, value: -730, to: today) ?? today)
        var all = pastTargets
        while day <= today {
            if day == today || all[day] == nil, let t = targets(on: day) { all[day] = DayTarget(day: day, t) }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        guard all != pastTargets else { return }
        pastTargets = all
        write(all.values.sorted { $0.day < $1.day }, "targets.json")
    }

    /// Every day from the first thing logged (at most two years back) to today, for Progress.
    func records(now: Date = Date()) -> [DayRecord] {
        Analysis.records(entries: entries, water: water, weighIns: weighIns, incomplete: incompleteDays, now: now,
                         target: { day in self.pastTargets[day] ?? self.targets(on: day).map { DayTarget(day: day, $0) } },
                         waterTarget: { self.waterTarget(on: $0) }, sessions: { self.training(on: $0) })
    }

    /// Drinks to aim for today (ml).
    func waterTarget(on day: Date) -> Double? {
        guard let p = profile else { return nil }
        return Targets.water(p, sessions: training(on: day))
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
        publishWidget()
    }

    /// Today's meal plan for the widgets; reloads them only when something changed.
    func publishWidget() {
        rememberTargets()
        guard let t = targets(on: Date()) else { return }
        let meals = mealPlan(on: Date()).map {
            MealsSnapshot.Meal(time: $0.time, title: $0.kind.name, symbol: $0.kind.symbol, protein: $0.protein.rounded(),
                               carbs: $0.carbs.rounded(), fat: $0.fat.rounded(), lowFat: $0.lowFatFibre, done: $0.done)
        }
        let eaten = FoodLog.totals(FoodLog.day(entries, Date())).kcal
        if MealsSnapshotIO.write(MealsSnapshot(made: Date(), meals: meals, kcalTarget: t.kcal, kcalEaten: eaten.rounded())) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func publishFamily() {
        guard FamilyLinkIO.isAvailable, profile != nil else { return }
        FamilyLinkIO.write(FamilyLink.entry(weighIns: weighIns, fightDate: profile?.fightDate))
    }

    func resetAll() {
        PhotoMealAccess.remove()
        for f in ["profile.json", "foods.json", "entries.json", "water.json", "weighins.json", "meals.json", "checkins.json", "days.json", "targets.json"] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
        profile = nil
        foods = []
        entries = []
        water = []
        weighIns = []
        savedMeals = []
        checkIns = []
        incompleteDays = []
        pastTargets = [:]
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
