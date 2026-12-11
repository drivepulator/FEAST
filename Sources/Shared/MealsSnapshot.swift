import Foundation

/// What the home-screen and lock-screen widgets show: today's planned meals, written by the app into
/// the shared App Group folder. The widget moves to the next meal by itself as the day goes.
struct MealsSnapshot: Codable, Hashable {
    struct Meal: Codable, Hashable {
        var time: Date
        var title: String
        var symbol: String
        var protein: Double
        var carbs: Double
        var fat: Double
        var lowFat: Bool
        var done: Bool
    }

    var made: Date
    var meals: [Meal]
    var kcalTarget: Double
    var kcalEaten: Double

    /// The next meal still to come at `date`, if the snapshot is from that day.
    func next(at date: Date, calendar: Calendar = .current) -> Meal? {
        guard calendar.isDate(made, inSameDayAs: date) else { return nil }
        return meals.first { !$0.done && $0.time.addingTimeInterval(45 * 60) >= date }
    }

    static let placeholder = MealsSnapshot(
        made: Date(),
        meals: [Meal(time: Date().addingTimeInterval(2 * 3600), title: "Pre-training meal", symbol: "bolt.fill",
                     protein: 30, carbs: 160, fat: 8, lowFat: true, done: false)],
        kcalTarget: 2900, kcalEaten: 1250)
}

enum MealsSnapshotIO {
    static let groupID = "group.com.shon.family"
    static let fileName = "feast-today.json"

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?.appendingPathComponent(fileName)
    }

    static func read() -> MealsSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(MealsSnapshot.self, from: data)
    }

    /// Writes the file. Returns true when it changed, so the app reloads the widgets only then.
    @discardableResult
    static func write(_ s: MealsSnapshot) -> Bool {
        guard let url else { return false }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(s) else { return false }
        if (try? Data(contentsOf: url)) == data { return false }
        try? data.write(to: url, options: .atomic)
        return true
    }
}
