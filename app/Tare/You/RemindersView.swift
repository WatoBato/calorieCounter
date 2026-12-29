import CalorieCore
import SwiftUI

struct RemindersView: View {
    @Environment(AppModel.self) private var model

    private var times: [Int] { model.settings.reminderTimes }

    var body: some View {
        SettingsPage("Reminders") {
            RowGroup {
                AskingSwitchRow(
                    "Reminders", isOn: model.setting(\.remindsMe), refusal: "Turn on notifications for Tare in the Settings app, then try again."
                ) { await Notices.ask() }
            }
            if model.settings.remindsMe {
                RowGroup {
                    ForEach(times.indices, id: \.self) { index in row(index) }
                    Button(action: add) {
                        HStack(spacing: 10) {
                            Icon(.plus, size: 20)
                            Text("Add a time")
                            Spacer()
                        }
                        .font(.system(size: 17)).foregroundStyle(.ink).frame(minHeight: 54).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.25), value: model.settings.remindsMe)
        // Not while the user is still changing them, so that no row moves away under the finger.
        .onDisappear { model.changeSettings { $0.reminderTimes = Set($0.reminderTimes).sorted() } }
    }

    private func row(_ index: Int) -> some View {
        HStack {
            DatePicker("Time", selection: time(index), displayedComponents: .hourAndMinute).labelsHidden()
            Spacer()
            Button { model.changeSettings { $0.reminderTimes.remove(at: index) } } label: {
                Icon(.close, size: 18).foregroundStyle(.muted).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .frame(minHeight: 54)
    }

    /// Reads zero for a row that was just deleted and is still on its way out.
    private func time(_ index: Int) -> Binding<Date> {
        Binding {
            let minutes = times.indices.contains(index) ? times[index] : 0
            return model.calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: model.now) ?? model.now
        } set: { date in
            let parts = model.calendar.dateComponents([.hour, .minute], from: date)
            model.changeSettings { $0.reminderTimes[index] = parts.hour! * 60 + parts.minute! }
        }
    }

    /// An hour after the last one, or at noon.
    private func add() { model.changeSettings { $0.reminderTimes.append((($0.reminderTimes.max() ?? 11 * 60) + 60) % (24 * 60)) } }
}
