import CalorieCore
import SwiftUI

struct ExportView: View {
    @Environment(AppModel.self) private var model
    @State private var days = 30
    @State private var report = ReportState.making
    @State private var hasFiles = false
    @State private var asksToDelete = false

    private enum ReportState { case making, ready, empty }

    var body: some View {
        SettingsPage("Export and privacy") {
            PillPicker([(7, "7 days"), (30, "30 days"), (90, "90 days")], selection: $days)
            if report == .empty {
                Text("Nothing was logged in the \(days) days before today.").font(.system(size: 15)).foregroundStyle(.muted).frame(height: 56)
            } else {
                ShareLink(item: ExportFile.report) {
                    Text("Share report").font(.system(size: 17, weight: .semibold)).foregroundStyle(.onInk)
                        .frame(maxWidth: .infinity).frame(height: 56).background(.ink, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain).disabled(report == .making)
            }
            RowGroup("All data") {
                file("JSON", ExportFile.json)
                file("CSV", ExportFile.csv)
            }
            .disabled(!hasFiles)
            RowGroup("What leaves this phone") {
                line("Photos and notes go to the AI you picked. For a routine they pass through a relay, which deletes them within a day.")
                line("A barcode goes to Open Food Facts.")
                line("Transbay Accounts gets your sign-in and your diary, unless you turn that off in Account. Photos stay here.")
                line("With Apple Health on, food, water and weight go there.")
                line("Your phone's backup holds the diary and photos, not the keys.")
            }
            Text("Nothing else leaves it. No tracking.").smallStyle().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
            RowGroup {
                Button { asksToDelete = true } label: { ValueRow("Delete everything") { if model.isDeletingCopy { TurningRing() } } }.buttonStyle(.plain)
            }
            .disabled(model.isDeletingCopy)
            sources
        }
        .task(id: days) { makeReport() }
        .task { await makeFiles() }
        .onDisappear { try? FileManager.default.removeItem(at: ExportFile.folder) }
        .alert("Delete everything?", isPresented: $asksToDelete) {
            Button("Delete", role: .destructive) { Task { await model.deleteEverything() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.hasCopy, model.username != nil {
                Text("Your diary, photos and keys will be gone from this phone, and the copy from your account. This can't be undone.")
            } else if model.hasCopy {
                Text("Your diary, photos and keys will be gone from this phone. This can't be undone. To delete the copy in your account too, sign in first.")
            } else {
                Text("Your diary, photos and keys will be gone from this phone. This can't be undone.")
            }
        }
    }

    private func file(_ title: LocalizedStringKey, _ url: URL) -> some View {
        ShareLink(item: url) { ValueRow(title) { Icon(.share, size: 20) } }.buttonStyle(.plain)
    }

    private func line(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 15)).foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("""
                Food data: [USDA FoodData Central](https://fdc.nal.usda.gov) and [Open Food Facts](https://world.openfoodfacts.org), \
                under the [ODbL](https://opendatacommons.org/licenses/odbl/1-0/). \
                Exercise: [2024 Compendium of Physical Activities](https://pacompendium.com).
                """)
            Text("Tare \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
        }
        .smallStyle().tint(.ink)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
    }

    private func makeReport() {
        report = .making
        let numbers = DiaryReport(model.diary, days: days, today: model.today, calendar: model.calendar)
        guard !numbers.rows.isEmpty else {
            report = .empty
            return
        }
        let profile = model.diary.about.profile
        let pages = ReportPages(
            report: numbers, units: model.settings.units, goalKg: profile?.goal == .maintain ? nil : profile?.targetWeightKg,
            calendar: model.calendar)
        do {
            try ExportFile.makeFolder()
            try pages.write(to: ExportFile.report)
            report = .ready
        } catch { model.notice = ExportFile.problem }
    }

    private func makeFiles() async {
        do {
            try await ExportFile.write(model.diary, calendar: model.calendar)
            hasFiles = true
        } catch {
            // Leaving the screen deletes the folder, also while a file is on its way in.
            if !Task.isCancelled { model.notice = ExportFile.problem }
        }
    }
}

/// Files to share. They are made when the screen opens and deleted when it closes.
private nonisolated enum ExportFile {
    static let folder = URL.temporaryDirectory.appending(path: "export", directoryHint: .isDirectory)
    static let report = folder.appending(path: "Tare report.pdf")
    static let json = folder.appending(path: "Tare diary.json")
    static let csv = folder.appending(path: "Tare diary.csv")
    static let problem = String(localized: "The files could not be made. Your phone may be out of space.")

    static func makeFolder() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    @concurrent static func write(_ diary: Diary, calendar: Calendar) async throws {
        try makeFolder()
        try diary.json().write(to: json, options: .atomic)
        try Data(diary.csv(calendar: calendar).utf8).write(to: csv, options: .atomic)
    }
}
