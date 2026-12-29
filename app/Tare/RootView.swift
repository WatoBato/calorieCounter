import CalorieCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.settings.hasStarted { tabs } else { StartView() }
    }

    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.tab) {
            Tab(value: AppTab.today) { stack(.today) { TodayView() } }
            Tab(value: AppTab.progress) { stack(.progress) { ProgressScreen() } }
            Tab(value: AppTab.you) { stack(.you) { YouView() } }
        }
        .overlay(alignment: .bottom) {
            if isAtRoot { TabStrip().transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .overlay { LogMenu() }
        .animation(.snappy(duration: 0.25), value: isAtRoot)
        .ignoresSafeArea(.keyboard)
        .fullScreenCover(item: $model.cover) { cover in
            switch cover {
            case .camera(let mode): CameraView(mode: mode)
            case .photos: PhotosView()
            case .search(let tab): SearchView(tab: tab)
            }
        }
        .sheet(item: $model.panel) { panel in
            switch panel {
            case .describe: DescribeView()
            case .exercise: ExerciseView()
            case .water: WaterView()
            case .weight: WeightView()
            }
        }
        .alert(model.notice ?? "", isPresented: Binding { model.notice != nil } set: { if !$0 { model.notice = nil } }) { Button("OK") {} }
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
        case .provider: ProviderView()
        }
    }
}
