import SwiftUI

/// Every recent reading, newest first, with a switch to leave one out of the trend (a water cut, a
/// reading after a very salty day).
struct WeighInList: View {
    @EnvironmentObject private var store: Store

    private func inFightWeek(_ w: WeighIn) -> Bool {
        var plain = w
        plain.skip = nil
        return WeightTrend.counted([plain], fightDate: store.profile?.fightDate).isEmpty
    }

    var body: some View {
        let recent = Array(store.weighIns.sorted { $0.date > $1.date }.prefix(60))
        VStack(alignment: .leading, spacing: 0) {
            if recent.isEmpty {
                Text("No weigh-ins yet.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
            }
            ForEach(recent) { w in
                row(w, fightWeek: inFightWeek(w))
                Divider()
            }
            Text("Switch off a reading taken during a water cut or after a very salty day, so it doesn't move your trend. Fight week is left out on its own.")
                .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }
        .card()
    }

    private func row(_ w: WeighIn, fightWeek: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%.1f kg", w.kg)).font(.body.monospacedDigit())
                    .strikethrough(w.skip == true || fightWeek)
                Text(w.date.formatted(date: .abbreviated, time: .shortened) + " · " + w.source.label + (fightWeek ? " · fight week" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Count this reading", isOn: Binding(get: { w.skip != true }, set: { store.setSkip(w, !$0) }))
                .labelsHidden()
                .tint(Theme.accent)
                .disabled(fightWeek)
        }
        .padding(.vertical, 8)
    }
}
