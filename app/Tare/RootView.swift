import CalorieCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    /// Keeps the bar off the edge of a phone with a home button, where there is no safe area below it.
    @State private var foot: CGFloat = 0

    var body: some View {
        Group {
            if let problem = model.loadProblem {
                Text(problem).font(.system(size: 17)).foregroundStyle(.ink).multilineTextAlignment(.center).padding(40)
            } else if model.settings.hasStarted {
                tabs
            } else {
                StartView()
            }
        }
        .notice(isOn: model.cover == nil && model.panel == nil)
    }

    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.tab) {
            Tab(value: AppTab.today) { stack(.today) { TodayView() } }
            Tab(value: AppTab.progress) { stack(.progress) { ProgressScreen() } }
            Tab(value: AppTab.you) { stack(.you) { YouView() } }
        }
        .overlay(alignment: .bottom) {
            if isAtRoot { TabStrip().padding(.bottom, foot).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .overlay { LogMenu().safeAreaPadding(.bottom, foot) }
        .onGeometryChange(for: CGFloat.self) { max(0, 16 - $0.safeAreaInsets.bottom) } action: { foot = $0 }
        .animation(.snappy(duration: 0.25), value: isAtRoot)
        // The bar stays under the keyboard. Pushed screens have fields, which must move up.
        .ignoresSafeArea(isAtRoot ? .keyboard : [])
        .fullScreenCover(item: $model.cover) { cover in
            Group {
                switch cover {
                case .camera(let mode): CameraView(mode: mode)
                case .photos: PhotosView()
                case .search(let tab): SearchView(tab: tab)
                }
            }
            .notice(isOn: true)
        }
        .sheet(item: $model.panel) { panel in
            Group {
                switch panel {
                case .describe: DescribeView()
                case .exercise: ExerciseView()
                case .water: WaterView()
                case .weight: WeightView()
                }
            }
            .notice(isOn: true)
        }
    }

    private var isAtRoot: Bool { model.path[model.tab, default: []].isEmpty }

    private func stack(_ tab: AppTab, @ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: Binding { model.path[tab, default: []] } set: { model.path[tab] = $0 }) {
            root()
                .toolbarVisibility(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { route in screen(route) }
        }
        .toolbarVisibility(.hidden, for: .tabBar)
    }

    @ViewBuilder private func screen(_ route: Route) -> some View {
        switch route {
        case .meal(let id): MealScreen(id: id)
        case .day(let day): DayView(day: day)
        case .streaks: StreaksView()
        case .milestones: MilestonesView()
        case .dailyGoal: DailyGoalView()
        case .weightGoal: WeightGoalView()
        case .personalDetails: PersonalDetailsView()
        case .reminders: RemindersView()
        case .exportAndPrivacy: ExportView()
        case .account: AccountView()
        case .provider: ProviderView()
        }
    }
}

extension View {
    /// Shows `model.notice` as an alert. A cover needs its own, since the root can't show one over it.
    fileprivate func notice(isOn: Bool) -> some View { modifier(NoticeAlert(isOn: isOn)) }
}

private struct NoticeAlert: ViewModifier {
    let isOn: Bool
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert(model.notice ?? "", isPresented: Binding { isOn && model.notice != nil } set: { if !$0 { model.notice = nil } }) { Button("OK") {} }
    }
}
