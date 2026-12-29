import Foundation

/// The numbers of a printed report: averages against the goals, and each day.
public struct DiaryReport: Sendable {
    public struct Row: Identifiable, Sendable {
        public let day: Day
        /// Nil when no food was logged.
        public let eaten: Nutrients?
        public let waterMl: Double
        public let kg: Double?

        public var id: Int { day.number }
    }

    public let first: Day
    public let last: Day
    public let daysLogged: Int
    public let daysOnGoal: Int
    /// Average of the days with food. Nil when there are none.
    public let eaten: Nutrients?
    /// Average goal of the same days.
    public let goal: Nutrients?
    /// Average of the days with water, and their goal.
    public let waterMl: Double?
    public let waterGoalMl: Double?
    /// Weigh-ins, oldest first.
    public let weights: [WeightEntry]
    /// Days with something logged, oldest first.
    public let rows: [Row]

    /// Covers the `count` days before `today`. A day that is still open would pull the averages down.
    public init(_ diary: Diary, days count: Int, today: Day, calendar: Calendar) {
        let (first, last) = (today.adding(-count), today.adding(-1))
        self.first = first
        self.last = last
        weights = diary.about.weights.filter { $0.day >= first && $0.day <= last }
        let kilograms = Dictionary(weights.map { ($0.day, $0.kg) }) { $1 }
        let days = diary.intake.days(from: first, through: last)
        rows = days.compactMap { day in
            let (water, kg) = (diary[day.day].waterMl, kilograms[day.day])
            guard day.hasFood || water > 0 || kg != nil else { return nil }
            return Row(day: day.day, eaten: day.hasFood ? day.total : nil, waterMl: water, kg: kg)
        }

        let withFood = rows.filter { $0.eaten != nil }
        daysLogged = withFood.count
        let onGoal = diary.daysOnGoal(calendar: calendar)
        daysOnGoal = withFood.filter { onGoal.contains($0.day) }.count
        eaten = Self.average(withFood.compactMap(\.eaten))
        goal = Self.average(withFood.compactMap { row in
            diary.plan(on: row.day).map { plan in
                Nutrients(
                    kcal: diary.budget(on: row.day, calendar: calendar)?.calories.goal ?? Double(plan.kcal), protein: Double(plan.protein),
                    carbs: Double(plan.carbs), fat: Double(plan.fat), fiber: Double(plan.fiber), sugar: Double(plan.sugarLimit),
                    sodium: Double(plan.sodiumLimit))
            }
        })
        let withWater = rows.filter { $0.waterMl > 0 }
        waterMl = Self.average(withWater.map(\.waterMl))
        waterGoalMl = Self.average(withWater.compactMap { diary.plan(on: $0.day).map { Double($0.waterMl) } })
    }

    private static func average(_ foods: [Nutrients]) -> Nutrients? {
        foods.isEmpty ? nil : foods.reduce(.zero, +).scaled(by: 1 / Double(foods.count))
    }

    private static func average(_ numbers: [Double]) -> Double? { numbers.isEmpty ? nil : numbers.reduce(0, +) / Double(numbers.count) }
}

extension Diary {
    /// Everything but the pictures.
    public func json() throws -> Data {
        struct Everything: Encodable {
            struct OneDay: Encodable {
                var date: String
                var log: DayRecord
            }
            var about: About
            var days: [OneDay]
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Everything(about: about, days: days.keys.sorted().map { .init(date: $0.iso, log: self[$0]) }))
    }

    /// A line for each food, drink, workout, step count and weigh-in, with the nutrients as eaten.
    public func csv(calendar: Calendar) -> String {
        var lines = [
            "Date,Time,Type,Meal,Name,Amount,Unit,Calories,Protein (g),Carbs (g),Fat (g),Fiber (g),Sugar (g),Saturated fat (g),Trans fat (g),"
                + "Cholesterol (mg),Sodium (mg),Potassium (mg),Calcium (mg),Iron (mg),Vitamin D (µg)"
        ]
        /// A name can come from a public list. One that starts like a formula must stay text in a spreadsheet.
        func text(_ text: String) -> String {
            let plain = text.first.map { "=+-@".contains($0) } == true ? "'" + text : text
            return "\"\(plain.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        func number(_ number: Double?) -> String { number.map { String(($0 * 100).rounded() / 100) } ?? "" }
        func add(
            _ day: Day, _ date: Date?, _ type: String, meal: String = "", name: String = "", _ amount: Double?, _ unit: String,
            _ numbers: [Double?] = []
        ) {
            let time = date.map { calendar.dateComponents([.hour, .minute], from: $0) }.map { String(format: "%02d:%02d", $0.hour!, $0.minute!) }
            let nutrients = (numbers + Array(repeating: nil, count: 14 - numbers.count)).map(number)
            lines.append(([day.iso, time ?? "", type, text(meal), text(name), number(amount), unit] + nutrients).joined(separator: ","))
        }
        for day in days.keys.sorted() {
            let record = self[day]
            for logged in record.meals {
                let share = logged.meal.servings * logged.meal.shareEaten
                for item in logged.meal.items {
                    let n = item.nutrients.scaled(by: share)
                    add(day, logged.date, "Food", meal: logged.meal.title, name: item.name, item.grams * share, "g", [
                        n.kcal, n.protein, n.carbs, n.fat, n.fiber, n.sugar, n.saturatedFat, n.transFat, n.cholesterol, n.sodium, n.potassium,
                        n.calcium, n.iron, n.vitaminD,
                    ])
                }
            }
            for drink in record.water { add(day, drink.date, "Water", drink.ml, "ml") }
            for exercise in record.exercises { add(day, exercise.date, "Exercise", name: exercise.name, exercise.minutes, "min", [exercise.kcal]) }
            if let steps = record.steps { add(day, nil, "Steps", Double(steps), "steps") }
        }
        for weight in about.weights { add(weight.day, weight.date, "Weight", weight.kg, "kg") }
        // Excel reads accents wrong without the mark at the start.
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}

extension StreakTracker.Day {
    /// Such as "2024-05-14".
    var iso: String { Date(timeIntervalSince1970: Double(number) * 86_400).formatted(.iso8601.year().month().day()) }
}
