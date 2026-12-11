import Foundation
import HealthKit

/// Apple Health: FEAST writes what you eat and drink and your weigh-ins, and reads body weight.
@MainActor
final class Health: ObservableObject {
    static let shared = Health()

    private let store = HKHealthStore()
    private static let onKey = "feast.health.on"
    @Published private(set) var isOn = UserDefaults.standard.bool(forKey: onKey)

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private let energy = HKQuantityType(.dietaryEnergyConsumed)
    private let protein = HKQuantityType(.dietaryProtein)
    private let carbs = HKQuantityType(.dietaryCarbohydrates)
    private let fat = HKQuantityType(.dietaryFatTotal)
    private let waterType = HKQuantityType(.dietaryWater)
    private let bodyMass = HKQuantityType(.bodyMass)
    private let flow = HKCategoryType(.menstrualFlow)

    func connect() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [energy, protein, carbs, fat, waterType, bodyMass],
                                                 read: [bodyMass, flow])
            isOn = true
            UserDefaults.standard.set(true, forKey: Self.onKey)
            return true
        } catch {
            return false
        }
    }

    func disconnect() {
        isOn = false
        UserDefaults.standard.set(false, forKey: Self.onKey)
    }

    func save(_ e: Entry) {
        guard isOn else { return }
        let n = e.nutrients
        let items: [(HKQuantityType, HKUnit, Double, String)] = [
            (energy, .kilocalorie(), n.kcal, "kcal"), (protein, .gram(), n.protein, "p"),
            (carbs, .gram(), n.carbs, "c"), (fat, .gram(), n.fat, "f")
        ]
        let samples = items.filter { $0.2 > 0 }.map { t, u, v, k in
            HKQuantitySample(type: t, quantity: HKQuantity(unit: u, doubleValue: v), start: e.date, end: e.date,
                             metadata: [HKMetadataKeyFoodType: e.name,
                                        HKMetadataKeySyncIdentifier: "\(e.id.uuidString)-\(k)",
                                        // A newer version replaces the older sample, so edits follow.
                                        HKMetadataKeySyncVersion: Int(Date().timeIntervalSince1970)])
        }
        guard !samples.isEmpty else { return }
        store.save(samples) { _, _ in }
    }

    func delete(_ e: Entry) {
        guard isOn else { return }
        let ids = ["kcal", "p", "c", "f"].map { "\(e.id.uuidString)-\($0)" }
        let pred = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ids)
        for t in [energy, protein, carbs, fat] { store.deleteObjects(of: t, predicate: pred) { _, _, _ in } }
    }

    func save(_ w: WaterEntry) {
        guard isOn else { return }
        store.save(HKQuantitySample(type: waterType, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: w.ml),
                                    start: w.date, end: w.date)) { _, _ in }
    }

    func saveWeight(_ kg: Double) {
        guard isOn else { return }
        store.save(HKQuantitySample(type: bodyMass, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg),
                                    start: Date(), end: Date())) { _, _ in }
    }

    /// Weigh-ins from other apps and scales (FEAST's own are left out, they're already in the list).
    func bodyWeights(days: Int = 60) async -> [WeighIn] {
        guard isOn else { return [] }
        let start = Date().addingTimeInterval(-Double(days) * 86_400)
        let pred = HKQuery.predicateForSamples(withStart: start, end: Date())
        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: bodyMass, predicate: pred, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, _ in
                let own = Bundle.main.bundleIdentifier ?? ""
                let out = (s as? [HKQuantitySample] ?? [])
                    .filter { $0.sourceRevision.source.bundleIdentifier != own }
                    .map { WeighIn(date: $0.endDate, kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo)), source: .health) }
                cont.resume(returning: out)
            }
            store.execute(q)
        }
    }

    /// Cycle start dates (days marked as a cycle start in Apple Health), to line up the weekly check-in
    /// with whole cycles. Read only; nothing about it is written or shared.
    func cycleStarts(days: Int = 120) async -> [Date] {
        guard isOn else { return [] }
        let start = Date().addingTimeInterval(-Double(days) * 86_400)
        let pred = HKQuery.predicateForSamples(withStart: start, end: Date())
        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: flow, predicate: pred, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, s, _ in
                let starts = (s as? [HKCategorySample] ?? [])
                    .filter { ($0.metadata?[HKMetadataKeyMenstrualCycleStart] as? Bool) == true }
                    .map(\.startDate)
                cont.resume(returning: starts.sorted())
            }
            store.execute(q)
        }
    }
}
