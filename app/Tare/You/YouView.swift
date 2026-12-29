import ActivityKit
import CalorieCore
import SwiftUI

struct YouView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("You").titleStyle().foregroundStyle(.ink)
                RowGroup {
                    LinkRow("Daily goal", value: model.diary.about.plan.map { Double($0.kcal).whole } ?? "", to: .dailyGoal)
                    LinkRow("Weight goal", value: weightGoal, to: .weightGoal)
                }
                settings.padding(.top, 4)
                RowGroup {
                    LinkRow("Personal details", to: .personalDetails)
                    LinkRow("Account", value: model.username ?? "", to: .account)
                    LinkRow("Export and privacy", to: .exportAndPrivacy)
                }
            }
            .padding(EdgeInsets(top: 11, leading: 20, bottom: 110, trailing: 20))
        }
        .scrollIndicators(.hidden)
        .background(.group)
        // Shows today's steps and workouts right after Apple Health is turned on.
        .onChange(of: model.settings.usesHealth) { _, isOn in if isOn { model.wake() } }
    }

    private var settings: some View {
        RowGroup("Settings") {
            LinkRow("AI Provider", value: provider, to: .provider)
            AskingSwitchRow("Apple Health", isOn: model.setting(\.usesHealth), refusal: "Apple Health is not available on this device.") {
                await model.health.ask()
            }
            LinkRow("Reminders", value: model.settings.remindsMe ? String(localized: "On") : String(localized: "Off"), to: .reminders)
            SwitchRow("Add burned calories", isOn: model.setting(\.addsBurned))
            SwitchRow("Roll over calories", isOn: model.setting(\.rollsOver))
            AskingSwitchRow(
                "Live Activity", isOn: model.setting(\.showsLiveActivity),
                refusal: "Turn on Live Activities for Tare in the Settings app, then try again."
            ) { ActivityAuthorizationInfo().areActivitiesEnabled }
            MenuRow("Units", [(.metric, "kg, ml"), (.us, "lb, fl oz")], selection: model.setting(\.units))
            MenuRow("Look", [(.automatic, "Automatic"), (.light, "Light"), (.dark, "Dark")], selection: model.setting(\.look))
        }
    }

    private var weightGoal: String {
        guard let profile = model.diary.about.profile else { return "" }
        return profile.goal == .maintain ? String(localized: "Hold") : profile.targetWeightKg.asWeight(model.settings.units)
    }

    private var provider: String {
        guard model.hasProvider else { return String(localized: "Set up") }
        return model.settings.provider == .ownServer ? String(localized: "My own server") : "Claude"
    }
}
