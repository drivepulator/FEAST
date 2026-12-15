import SwiftUI

@main
struct FeastApp: App {
    #if DEBUG
    @StateObject private var store = Demo.store() ?? Store()
    #else
    @StateObject private var store = Store()
    #endif
    @StateObject private var health = Health.shared

    var body: some Scene {
        WindowGroup {
            root
                .environmentObject(store)
                .environmentObject(health)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        if Demo.showsPlate { Demo.PlateScreen() } else { RootView() }
        #else
        RootView()
        #endif
    }
}

/// Where you are in the app. Same shape as FIGHT and LIFT: two tabs, a round button between them, You as a sheet.
@MainActor
final class AppNav: ObservableObject {
    enum Tab { case today, progress }
    @Published var tab: Tab = Demo.tab
    @Published var showingYou = false
    /// The log sheet, opened by + (at now) or by tapping an hour on the timeline.
    @Published var logAt: LogTime?
}

/// When a new log entry goes: now, or a tapped hour.
struct LogTime: Identifiable, Equatable {
    let date: Date
    var id: Date { date }
    static var now: LogTime { LogTime(date: Date()) }
}

struct RootView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var health: Health
    @Environment(\.scenePhase) private var phase
    @StateObject private var nav = AppNav()

    var body: some View {
        Group {
            if store.isSetUp {
                // Both screens stay alive, so switching never loses your place (same as FIGHT and LIFT).
                ZStack {
                    TodayView()
                        .opacity(nav.tab == .today ? 1 : 0)
                        .allowsHitTesting(nav.tab == .today)
                        .accessibilityHidden(nav.tab != .today)
                    ProgressTab()
                        .opacity(nav.tab == .progress ? 1 : 0)
                        .allowsHitTesting(nav.tab == .progress)
                        .accessibilityHidden(nav.tab != .progress)
                }
                .contentMargins(.bottom, FamilyTheme.tabBarHeight + 16, for: .scrollContent)
                .contentMargins(.bottom, FamilyTheme.tabBarHeight, for: .scrollIndicators)
                .overlay(alignment: .bottom) { FeastTabBar() }
                .sheet(isPresented: $nav.showingYou) { YouView() }
                .sheet(item: $nav.logAt) { t in
                    LogSheet(at: t.date)
                        .presentationDragIndicator(.visible)
                }
            } else {
                OnboardingView()
            }
        }
        .task { await refresh() }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await refresh() } }
        }
        .background(Theme.canvas.ignoresSafeArea())
        .environmentObject(nav)
    }

    private func refresh() async {
        store.syncFamily()
        store.addWeighIns(await health.bodyWeights())
        if store.profile?.sex == .female { store.cycleStarts = await health.cycleStarts() }
        store.publishWidget()
    }
}

/// Today · + · Progress: the shared family tab bar in green.
struct FeastTabBar: View {
    @EnvironmentObject private var nav: AppNav

    var body: some View {
        FamilyTabBar<AppNav.Tab>(left: .init(tab: .today, title: "Today", icon: "fork.knife"),
                                 right: .init(tab: .progress, title: "Progress", icon: "chart.bar.fill"),
                                 selection: $nav.tab, startLabel: "Log food", startIcon: "plus") {
            nav.tab = .today
            nav.logAt = .now
        }
    }
}

/// Your initials in the top corner: opens You (profile and settings). Same as FIGHT and LIFT.
struct AvatarButton: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var nav: AppNav

    private var initials: String {
        let parts = (store.profile?.name ?? "").split(separator: " ").prefix(2)
        return parts.compactMap { $0.first }.map { String($0) }.joined().uppercased()
    }

    var body: some View {
        Button {
            nav.showingYou = true
        } label: {
            Group {
                if initials.isEmpty {
                    Image(systemName: "person.fill").font(.caption.weight(.bold))
                } else {
                    Text(initials).font(.caption.weight(.bold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Theme.accent, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("You and settings")
    }
}

extension View {
    /// The family toolbar: your initials, top right.
    func familyToolbar() -> some View {
        toolbar { ToolbarItem(placement: .topBarTrailing) { AvatarButton() } }
    }
}
