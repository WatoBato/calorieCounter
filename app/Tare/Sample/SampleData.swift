#if DEBUG
import CalorieCore
import SwiftUI

// A made-up diary for previews, UI tests and screenshots. It ends on 14 May 2024.

extension AppModel {
    /// `-sample` starts with a full diary and `-empty` with none. `-open <name>` goes straight to a screen,
    /// `-waiting` adds a meal that waits for a usage limit, `-ai` acts as if an AI were set up, `-dark` turns the lights off, and `-follow` goes to each screen
    /// that `takePictures.sh` names.
    static func sample(arguments: [String] = ["-sample"]) -> AppModel {
        let calendar = Calendar.autoupdatingCurrent
        let now = calendar.date(from: DateComponents(year: 2024, month: 5, day: 14, hour: 19, minute: 5))!
        let folder = URL.temporaryDirectory.appending(path: "sample-\(UUID().uuidString)")
        var secrets = Secrets()
        secrets.service = "dev.transbay.tare.sample"
        secrets.deleteAll()
        UserDefaults.standard.removeObject(forKey: "showsEaten")
        let model = AppModel(folder: folder, secrets: secrets, clock: { now })
        guard arguments.contains("-sample") else { return model }
        model.fill(now: now)
        if arguments.contains("-dark") { model.changeSettings { $0.look = .dark } }
        if arguments.contains("-ai") {
            model.secrets.apiKey = "sample"
            model.changeSettings { $0.provider = .apiKey }
        }
        if arguments.contains("-waiting") { model.addWaitingMeal(now: now) }
        if arguments.contains("-follow") { Task { await model.followPictures() } }
        if let index = arguments.firstIndex(of: "-open"), index + 1 < arguments.count { model.go(to: arguments[index + 1]) }
        return model
    }

    static let sampleLunch: MealAnalysis = {
        func item(_ name: String, _ grams: Double, _ low: Double, _ high: Double, _ n: Nutrients, id: Int) -> MealItem {
            MealItem(name: name, grams: grams, gramsLow: low, gramsHigh: high, per100: n.scaled(by: 100 / grams), source: .usda(id: id, name: name))
        }
        return MealAnalysis(
            title: "Delica lunch box",
            items: [
                item("Fried shrimp cake", 120, 105, 138, Nutrients(kcal: 288, protein: 18, carbs: 18, fat: 16, fiber: 1, sugar: 2, saturatedFat: 3, sodium: 620, potassium: 190, calcium: 45, iron: 1), id: 175180),
                item("White rice", 120, 104, 140, Nutrients(kcal: 157, protein: 3, carbs: 34, fat: 1, fiber: 1, sugar: 0, saturatedFat: 0, sodium: 2, potassium: 42, calcium: 12, iron: 1), id: 168878),
                item("Hijiki salad", 95, 80, 114, Nutrients(kcal: 112, protein: 9, carbs: 10, fat: 4, fiber: 4, sugar: 6, saturatedFat: 1, sodium: 420, potassium: 310, calcium: 60, iron: 1.2), id: 170091),
                item("Green beans", 85, 74, 98, Nutrients(kcal: 63, protein: 2, carbs: 7, fat: 3, fiber: 3, sugar: 3, saturatedFat: 0.5, sodium: 138, potassium: 178, calcium: 23, iron: 0.7), id: 169141),
            ],
            confidence: 0.7,
            research: Research(
                isConfirmed: true, summary: "Delica is a Japanese deli in the Ferry Building, San Francisco.",
                facts: [ResearchFact(text: "The lunch box comes with one main, two salads and rice.", url: "https://www.example.com/menu")]),
            plantShare: 0.6)
    }()

    private func fill(now: Date) {
        let noon = calendar.date(bySettingHour: 12, minute: 35, second: 0, of: now)!
        func date(_ back: Int, hour: Int = 12, minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: calendar.date(byAdding: .day, value: -back, to: noon)!)!
        }
        func plain(_ title: String, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double, grams: Double = 250) -> MealAnalysis {
            MealAnalysis(name: title, grams: grams, per100: Nutrients(kcal: kcal, protein: p, carbs: c, fat: f, fiber: c * 0.12, sugar: c * 0.2, saturatedFat: f * 0.3, sodium: kcal * 0.9).scaled(by: 100 / grams), source: .modelEstimate)
        }
        func picture(_ name: String) -> Data? { Bundle.main.url(forResource: name, withExtension: "jpg").flatMap { try? Data(contentsOf: $0) } }

        let profile = Profile(
            sex: .male, birthDate: Day(date(365 * 34), calendar: calendar), heightCm: 178, weightKg: 78, workouts: .threeToFive, goal: .lose,
            targetWeightKg: 71, paceKgPerWeek: 0.35)
        change { diary in
            if var plan = try? GoalPlanner.plan(for: profile, on: now, calendar: calendar) {
                (plan.kcal, plan.protein, plan.carbs, plan.fat, plan.minimumKcal) = (2050, 128, 205, 80, 1700)
                diary.setPlan(plan, profile: profile, today: Day(date(90), calendar: calendar))
            }
            diary.about.settings.hasStarted = true
            for (index, kcal) in Self.sampleDays.enumerated() where kcal > 0 {
                let back = Self.sampleDays.count - index
                diary.log(LoggedMeal(date: date(back, hour: 8), calendar: calendar, origin: .describe, meal: plain("Breakfast", kcal * 0.25, kcal * 0.016, kcal * 0.025, kcal * 0.0097)))
                diary.log(LoggedMeal(date: date(back, hour: 18), calendar: calendar, origin: .photo, meal: plain("Dinner", kcal * 0.75, kcal * 0.047, kcal * 0.075, kcal * 0.0292)))
            }
            for (index, kg) in [78.0, 77.7, 77.8, 77.2, 76.9, 77.0, 76.3, 76.0, 75.6, 75.7, 75.1, 74.6].enumerated() {
                diary.log(WeightEntry(date: date((11 - index) * 8, hour: 7), kg: kg, calendar: calendar))
            }
            diary.log(Exercise(date: date(0, hour: 7), activity: .run, effort: .medium, minutes: 32, weightKg: 74.6), on: today)
            diary.setSteps(7420, on: today)
            diary.about.saved = [
                SavedFood(meal: plain("Banana", 105, 1, 27, 0, grams: 118)), SavedFood(meal: plain("Eggs on toast", 412, 21, 30, 22, grams: 190)),
                SavedFood(meal: plain("Granola, home made", 230, 6, 28, 11, grams: 50), isOwn: true),
            ]
            _ = diary.collectMilestones(now: now, calendar: calendar)
        }
        log(LoggedMeal(date: date(0, hour: 8, minute: 10), calendar: calendar, origin: .photo, meal: plain("Oats with blueberries", 344, 14, 54, 8)), photo: picture("oats"))
        log(LoggedMeal(
            id: Self.sampleLunchId, date: noon, calendar: calendar, origin: .photo, meal: Self.sampleLunch,
            request: MealRequest(note: "Shrimp cake, green beans, hijiki salad and rice", place: "Delica SF")), photo: picture("lunch"))
        log(LoggedMeal(date: date(0, hour: 15, minute: 20), calendar: calendar, origin: .barcode, meal: plain("Greek yogurt", 277, 27, 22, 9, grams: 300)))
        freshMilestones = []
    }

    static let sampleLunchId = UUID(uuidString: "0DE11CA0-0000-4000-8000-000000000001")!

    private func followPictures() async {
        var shown = ""
        while !Task.isCancelled {
            if let name = try? String(contentsOfFile: "/tmp/tareScreen", encoding: .utf8), name != shown {
                shown = name
                go(to: name)
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Closes what is open and goes to a screen.
    private func go(to name: String) {
        (cover, panel, showsMenu, menuPull, path, tab) = (nil, nil, false, 0, [:], .today)
        switch name {
        case "progress": tab = .progress
        case "you": tab = .you
        case "menu": showsMenu = true
        case "menuHalf": menuPull = 0.5
        case "camera": cover = .camera(.photo)
        case "photos": cover = .photos
        case "barcode": cover = .camera(.barcode)
        case "label": cover = .camera(.label)
        case "search": cover = .search(.recent)
        case "describe": panel = .describe
        case "exercise": panel = .exercise
        case "weight": panel = .weight
        case "meal": path[.today] = [.meal(Self.sampleLunchId)]
        case "day": path[.today] = [.day(today)]
        case "streaks": path[.today] = [.streaks]
        case "milestones": path[.today] = [.streaks, .milestones]
        case "provider": (tab, path[.you]) = (.you, [.provider])
        case "dailyGoal": (tab, path[.you]) = (.you, [.dailyGoal])
        case "weightGoal": (tab, path[.you]) = (.you, [.weightGoal])
        case "personalDetails": (tab, path[.you]) = (.you, [.personalDetails])
        case "reminders": (tab, path[.you]) = (.you, [.reminders])
        case "account": (tab, path[.you]) = (.you, [.account])
        case "export": (tab, path[.you]) = (.you, [.exportAndPrivacy])
        default: break
        }
    }

    /// Calories of the 76 days before 14 May 2024. Zero is a day with nothing logged.
    private static let sampleDays: [Double] = [
        0, 0, 0, 2010, 2160, 2020, 2000, 1880, 2020, 2270, 0, 2140, 2260, 2110, 2140, 2100, 1740, 2220, 0, 0,
        2160, 2150, 1740, 1730, 1890, 1970, 2120, 2050, 2160, 1940, 2120, 0, 2130, 1930, 2390, 2170, 2290, 1940, 1920, 1990,
        2040, 2180, 2110, 1980, 1880, 1960, 2290, 1910, 2110, 2140, 1780, 2070, 2310, 1680, 2000, 2040, 1900, 2150, 2050, 1780,
        2220, 2190, 2240, 0, 0, 1980, 2100, 2480, 1900, 2040, 1480, 1930, 2050, 1850, 2010, 1950,
    ]
}

/// The app's look around one view, for previews: `#Preview { TodayView().sampled() }`.
extension View {
    func sampled() -> some View { environment(AppModel.sample()) }
}
#endif
