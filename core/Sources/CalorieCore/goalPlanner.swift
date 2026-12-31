import Foundation

/// What we ask a person before we plan their day.
public struct Profile: Codable, Equatable, Sendable {
    /// Only picks the resting burn equation and the calorie minimum.
    public enum Sex: String, CaseIterable, Codable, Sendable { case female, male, unspecified }
    /// Workouts a week.
    public enum Workouts: String, CaseIterable, Codable, Sendable { case zeroToTwo, threeToFive, sixOrMore }
    public enum Goal: String, CaseIterable, Codable, Sendable { case lose, maintain, gain }
    /// Pescatarian, vegetarian and vegan change which foods to pick, not the macro split.
    public enum Diet: String, CaseIterable, Codable, Sendable {
        case balanced, highProtein, lowCarb, keto, pescatarian, vegetarian, vegan
    }

    public var sex: Sex
    /// A wall-calendar day, so travel can't change a person's age.
    public var birthDate: StreakTracker.Day
    public var heightCm: Double
    public var weightKg: Double
    public var workouts: Workouts
    public var goal: Goal
    /// Not used when the goal is to maintain.
    public var targetWeightKg: Double
    /// Weight to lose or gain each week, always positive. Not used when the goal is to maintain.
    public var paceKgPerWeek: Double
    public var diet: Diet

    public init(
        sex: Sex, birthDate: StreakTracker.Day, heightCm: Double, weightKg: Double, workouts: Workouts, goal: Goal,
        targetWeightKg: Double, paceKgPerWeek: Double, diet: Diet = .balanced
    ) {
        self.sex = sex
        self.birthDate = birthDate
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.workouts = workouts
        self.goal = goal
        self.targetWeightKg = targetWeightKg
        self.paceKgPerWeek = paceKgPerWeek
        self.diet = diet
    }
}

/// Daily targets. Protein, carbs, fat, fiber and sugar in grams; sodium in milligrams.
public struct GoalPlan: Codable, Equatable, Sendable {
    /// The goal we planned for. `maintain` for people under 18, unless they are overweight and want to lose.
    public var goal: Profile.Goal
    public var kcal: Int
    public var protein: Int
    public var carbs: Int
    public var fat: Int
    public var fiber: Int
    /// All sugars, as labels list them, not only added sugar.
    public var sugarLimit: Int
    public var sodiumLimit: Int
    /// The least we suggest for this person, usual workouts included. Calories set by hand may be lower, down to `leastKcal`.
    public var minimumKcal: Int
    /// What the body burns at rest.
    public var restingKcal: Int
    /// What holds weight steady.
    public var maintenanceKcal: Int
    /// Daily workout burn already counted in `kcal`.
    public var exerciseKcal: Int
    public var bmi: Double
    /// Expected change: below zero for loss. 0 when the goal is to maintain, unless the calorie minimum adds weight.
    public var weeklyChangeKg: Double
    /// A straight-line guess. Real loss slows as weight falls. `nil` when the goal is to maintain.
    public var goalDate: Date?
    public var notes: [PlanNote]
}

/// Why a plan differs from what the person asked for.
public enum PlanNote: Codable, Equatable, Sendable {
    case lossSlowed(kgPerWeek: Double)
    case gainSlowed(kgPerWeek: Double)
    case raisedToMinimum(kcal: Int)
    case raisedToRestingBurn(kcal: Int)
    /// The calorie minimum is more than this person burns, or more than their pace needs.
    case minimumAddsWeight(kgPerWeek: Double)
    case proteinCapped(grams: Int)
    /// Holds the weight of someone under 18.
    case underEighteen
    /// Under 18 and overweight for their age, so they may lose weight, slowly.
    case stillGrowing
    case underweight
    case ketoCare

    public var text: String {
        switch self {
        case .lossSlowed(let pace):
            "We slowed this to \(weekly(pace)). Faster loss is hard to keep off and costs muscle."
        case .gainSlowed(let pace):
            "We slowed this to \(weekly(pace)), about 500 extra kcal a day."
        case .raisedToMinimum(let kcal):
            "We suggest \(kcal) kcal a day to start with. You can set any number in Daily goal."
        case .raisedToRestingBurn(let kcal):
            "We raised this to \(kcal) kcal a day, so what is left after workouts covers what your body burns at rest."
        case .minimumAddsWeight(let pace):
            "At that many calories you may gain about \(weekly(pace))."
        case .proteinCapped(let grams):
            "We held protein to \(grams) g so it stays within the advised share of your calories."
        case .underEighteen:
            "You are still growing, so this plan holds your weight. Ask a doctor before you try to change it."
        case .stillGrowing:
            "You are still growing, so this plan goes slowly and keeps your calories up. A doctor can help you with it."
        case .underweight:
            "Your weight is low for your height. Please talk to a clinician."
        case .ketoCare:
            "Ask a clinician before you start keto if you are pregnant, have diabetes or take blood pressure medicine."
        }
    }
}

/// Why we will not make a plan.
public enum PlanRefusal: Error, Equatable, Sendable {
    public enum Field: String, Sendable { case age, height, weight, targetWeight, pace }

    case badInput(Field)
    /// Asked to lose, but BMI is already under 18.5.
    case alreadyUnderweight
    case targetUnderweight(lowestKg: Double)
    /// A loss target at or above today's weight, or a gain target at or below it.
    case targetDoesNotFitGoal
    /// The calorie minimum leaves no real deficit.
    case noSafeDeficit

    public var reason: String {
        switch self {
        case .badInput(let field):
            switch field {
            case .age: "Check your birth date. We can plan for ages 10 to 110."
            case .height: "Check your height."
            case .weight: "Check your weight."
            case .targetWeight: "Check your target weight."
            case .pace: "Pick a weekly pace of 0.01 kg (0.03 lb) or more."
            }
        case .alreadyUnderweight:
            "Your weight is already low for your height, so we can't plan weight loss. Please talk to a clinician."
        case .targetUnderweight(let lowest):
            // Rounded up, so the weight we show is always one we accept.
            "That target is too low for your height. The lowest we can plan for is \(bothUnits(lowest, rule: .up))."
        case .targetDoesNotFitGoal:
            "Your target weight does not match your goal. Change one of them."
        case .noSafeDeficit:
            "You already burn close to the least we suggest eating, so we can't cut calories safely. Try to hold your weight, move more, or talk to a clinician."
        }
    }
}

public enum GoalPlanner {
    // CDC and NHS: 18.5 is the bottom of the healthy BMI range for adults.
    static let lowestHealthyBmi = 18.5
    // WHO growth reference 2007, BMI for age: thinness is 2 SD under the median. Ages 10 to 17, the higher of the girls'
    // and boys' values.
    static let lowestTeenBmi = [13.7, 14.1, 14.5, 14.9, 15.5, 16.0, 16.5, 16.9]
    // The same reference: overweight is 1 SD over the median. Ages 12 to 17, the higher of the girls' and boys' values at the
    // next birthday, rounded up, as the line rises through the year.
    static let teenOverweightBmi = [21.8, 22.8, 23.6, 24.2, 24.6, 25.0]
    // Barlow 2007, doi 10.1542/peds.2007-2329C, has children hold their weight and lets heavier teens from 12 lose up to 2 lb a
    // week. Half of that is our own choice.
    static let fastestTeenLossKg = 0.5
    // Hall 2008, doi 10.1038/sj.ijo.0803720: the common rule is 32.2 MJ per kg, about 7,700 kcal. It is only an average.
    static let kcalPerKg = IntakeHistory.kcalPerKg
    // NHS "Lose weight": 0.5 to 1 kg a week. CDC: 1 to 2 lb. We also stop at 1% of body weight, so small people get a gentler cap.
    static let fastestLossKg = 1.0
    static let fastestLossShare = 0.01
    // NHS "Healthy ways to gain weight": 300 to 500 extra kcal a day.
    static let largestSurplus = 500.0
    // Our own choice: 11 kcal a day. Much less is lost when we round to whole calories.
    static let slowestPaceKg = 0.01
    // Loucks 2011, doi 10.1080/02640414.2011.588958, ties harm to eating under 30 kcal per kg of lean mass after exercise.
    // By Cunningham 1980 (500 + 22 x lean kg) that is 0.91 to 0.99 x resting burn at 45 to 60 kg lean. We use 1, then
    // add the workouts.
    static let restingFloor = 1.0
    // Our own choice: we suggest no less than this, but someone who burns little more still gets a plan that loses weight.
    static let leastSuggested = 1800.0
    static let gentleDeficit = 250.0
    // Our own choice: a smaller deficit is lost in the error of the resting burn equation.
    static let smallestDeficit = 50.0

    /// Lowest weight at this height that we accept as a loss target.
    public static func lowestTargetKg(heightCm: Double) -> Double {
        lowestHealthyBmi * heightCm * heightCm / 10_000
    }

    public static func plan(for profile: Profile, on today: Date, calendar: Calendar) throws(PlanRefusal) -> GoalPlan {
        // The caller's calendar may be Islamic, with shorter years, so only its time zone counts here.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .gmt
        let age = gregorian.dateComponents(
            [.year], from: profile.birthDate.noon(in: gregorian),
            to: StreakTracker.Day(today, calendar: calendar).noon(in: gregorian)
        ).year ?? -1
        guard (10...110).contains(age) else { throw .badInput(.age) }
        guard (100...250).contains(profile.heightCm) else { throw .badInput(.height) }
        guard (20...400).contains(profile.weightKg) else { throw .badInput(.weight) }

        // Under 18 we skip diets that cut a macro, and only plan a loss for teens who are overweight for their age.
        let isMinor = age < 18
        let isHeavyTeen = (12..<18).contains(age) && BodyMassIndex(kg: profile.weightKg, cm: profile.heightCm).value >= teenOverweightBmi[age - 12]
        let goal = isMinor && !(isHeavyTeen && profile.goal == .lose) ? .maintain : profile.goal
        let cutsMacro = [.highProtein, .lowCarb, .keto].contains(profile.diet)
        let diet = isMinor && cutsMacro ? .balanced : profile.diet
        let weight = profile.weightKg
        let bmi = BodyMassIndex(kg: weight, cm: profile.heightCm)
        if goal != .maintain { try checkTarget(profile, goal: goal) }

        var notes: [PlanNote] = []
        if isMinor ? bmi.value < lowestTeenBmi[age - 10] : bmi.band == .underweight { notes.append(.underweight) }
        if isMinor { notes.append(isHeavyTeen ? .stillGrowing : .underEighteen) }

        let resting = restingBurn(profile, age: age)
        let maintenance = resting * activityFactor(profile.workouts)
        let exercise = maintenance - resting * activityFactor(.zeroToTwo)
        let wanted: Double
        var slowed: PlanNote?
        switch goal {
        case .maintain:
            wanted = maintenance.rounded()
        case .lose:
            let pace = min(profile.paceKgPerWeek, isMinor ? fastestTeenLossKg : fastestLossKg, fastestLossShare * weight)
            if hundredths(pace) < hundredths(profile.paceKgPerWeek) { slowed = .lossSlowed(kgPerWeek: pace) }
            wanted = (maintenance - pace * kcalPerKg / 7).rounded(.up)
        case .gain:
            let pace = min(profile.paceKgPerWeek, largestSurplus * 7 / kcalPerKg)
            if hundredths(pace) < hundredths(profile.paceKgPerWeek) { slowed = .gainSlowed(kgPerWeek: pace) }
            wanted = (maintenance + pace * kcalPerKg / 7).rounded(.down)
        }

        // Harvard Health "Calorie counting made easy": 1,200 kcal for women and 1,500 for men unless a professional
        // supervises. The 2013 AHA/ACC/TOS guideline (doi 10.1161/01.cir.0000437739.71477.ee) starts its ranges there too.
        let leastForSex = profile.sex == .male ? 1500.0 : 1200.0
        let forBody = (resting * restingFloor + exercise).rounded(.up)
        let floor = max(leastForSex, forBody, min(leastSuggested, (maintenance - gentleDeficit).rounded(.up)))
        if goal == .lose && maintenance - floor < smallestDeficit { throw .noSafeDeficit }
        let kcal = max(wanted, floor)
        let weeklyChange = goal == .maintain && kcal == wanted ? 0 : (kcal - maintenance) * 7 / kcalPerKg
        if kcal > wanted {
            notes.append(floor == forBody ? .raisedToRestingBurn(kcal: Int(kcal)) : .raisedToMinimum(kcal: Int(kcal)))
            if hundredths(weeklyChange) > 0 { notes.append(.minimumAddsWeight(kgPerWeek: weeklyChange)) }
        } else if let slowed {
            notes.append(slowed)
        }

        let macros = splitMacros(
            kcal: kcal, weightKg: min(weight, 25 * profile.heightCm * profile.heightCm / 10_000), goal: goal, diet: diet,
            isMinor: isMinor)
        if macros.proteinCapped { notes.append(.proteinCapped(grams: macros.protein)) }
        if diet == .keto { notes.append(.ketoCare) }

        // National Academies DRI: 14 g fiber per 1,000 kcal. Keto has little room for it, so stop at the 25 g WHO asks of adults.
        let fiber = 14 * kcal / 1000
        // EU regulation 1169/2011, annex XIII: 90 g of total sugars in a 2,000 kcal day. Added sugar advice is far
        // stricter, but food data rarely splits added sugar out.
        let sugar = 45 * kcal / 1000

        var goalDate: Date?
        if goal != .maintain {
            let days = ((profile.targetWeightKg - weight) / weeklyChange * 7).rounded(.up)
            goalDate = calendar.date(byAdding: .day, value: Int(days), to: today)
        }

        return GoalPlan(
            goal: goal, kcal: Int(kcal), protein: macros.protein, carbs: macros.carbs, fat: macros.fat,
            fiber: Int((diet == .keto ? min(fiber, 25) : fiber).rounded()),
            sugarLimit: min(Int(sugar.rounded()), macros.carbs),
            // Dietary Guidelines for Americans 2025-2030: under 2,300 mg from age 14, under 1,800 mg at 9 to 13.
            sodiumLimit: age < 14 ? 1800 : 2300,
            minimumKcal: Int(floor), restingKcal: Int(resting.rounded()), maintenanceKcal: Int(maintenance.rounded()),
            exerciseKcal: Int(exercise.rounded()), bmi: bmi.value, weeklyChangeKg: weeklyChange, goalDate: goalDate, notes: notes)
    }

    private static func checkTarget(_ profile: Profile, goal: Profile.Goal) throws(PlanRefusal) {
        let target = profile.targetWeightKg
        guard (20...400).contains(target) else { throw .badInput(.targetWeight) }
        guard profile.paceKgPerWeek >= slowestPaceKg && profile.paceKgPerWeek.isFinite else { throw .badInput(.pace) }
        let lowest = lowestTargetKg(heightCm: profile.heightCm)
        if goal == .lose {
            if profile.weightKg < lowest { throw .alreadyUnderweight }
            if target >= profile.weightKg { throw .targetDoesNotFitGoal }
            if target < lowest { throw .targetUnderweight(lowestKg: lowest) }
        } else if target <= profile.weightKg {
            throw .targetDoesNotFitGoal
        }
    }

    /// kcal a day at rest.
    static func restingBurn(_ profile: Profile, age: Int) -> Double {
        let female: Double, male: Double
        if age < 18 {
            // Mifflin-St Jeor measured ages 19 to 78 only. For ages 10 to 18 FAO/WHO/UNU 2004, table 5.2, uses Schofield.
            female = 13.384 * profile.weightKg + 692.6
            male = 17.686 * profile.weightKg + 658.2
        } else {
            // Mifflin-St Jeor 1990, doi 10.1093/ajcn/51.2.241.
            let shared = 10 * profile.weightKg + 6.25 * profile.heightCm - 5 * Double(age)
            female = shared - 161
            male = shared + 5
        }
        switch profile.sex {
        case .female: return female
        case .male: return male
        case .unspecified: return (female + male) / 2
        }
    }

    /// The usual light, moderate and heavy factors, as in Kansas State University's "Physical Activity and Controlling Weight".
    /// We skip its 1.2: FAO/WHO/UNU 2004, table 5.3, starts even sedentary lives at 1.4.
    static func activityFactor(_ workouts: Profile.Workouts) -> Double {
        switch workouts {
        case .zeroToTwo: 1.375
        case .threeToFive: 1.55
        case .sixOrMore: 1.725
        }
    }

    /// `weightKg` stops at BMI 25, so body fat does not inflate the protein target.
    private static func splitMacros(
        kcal: Double, weightKg: Double, goal: Profile.Goal, diet: Profile.Diet, isMinor: Bool
    ) -> (protein: Int, carbs: Int, fat: Int, proteinCapped: Bool) {
        // Dietary Guidelines for Americans 2025-2030: 1.2 to 1.6 g per kg. ISSN 2017, doi 10.1186/s12970-017-0177-8:
        // 1.4 to 2.0 g per kg for people who train.
        let gramsPerKg: Double = switch diet {
        case .highProtein: 2.0
        case .lowCarb, .keto: 1.6
        default: goal == .maintain ? 1.2 : 1.6
        }
        // National Academies ranges: protein 10 to 35% of energy (30% under 18), fat 20 to 35%.
        let mostProtein = (isMinor ? 0.30 : 0.35) * kcal / 4
        let wantedProtein = max(gramsPerKg * weightKg, 0.10 * kcal / 4)
        let protein = min(wantedProtein, mostProtein).rounded()

        // Feinman 2015, doi 10.1016/j.nut.2014.06.011: low carb is under 26% of energy or 130 g; keto is 20 to 50 g.
        let carbs: Double, fat: Double
        switch diet {
        case .lowCarb, .keto:
            carbs = diet == .keto ? 50 : min(130, 0.25 * kcal / 4).rounded()
            fat = ((kcal - 4 * protein - 4 * carbs) / 9).rounded()
        default:
            fat = ((diet == .highProtein ? 0.25 : 0.30) * kcal / 9).rounded()
            carbs = ((kcal - 4 * protein - 9 * fat) / 4).rounded()
        }
        return (Int(protein), Int(carbs), Int(fat), wantedProtein > mostProtein)
    }
}

public enum BodyUnits {
    static let kgPerPound = 0.45359237
    static let cmPerInch = 2.54

    public static func kilograms(pounds: Double) -> Double { pounds * kgPerPound }
    public static func pounds(kilograms: Double) -> Double { kilograms / kgPerPound }
    public static func centimeters(feet: Int, inches: Double) -> Double { (Double(feet) * 12 + inches) * cmPerInch }

    /// Rounds to the nearest inch first, so it never gives 5 ft 12 in.
    public static func feetAndInches(centimeters: Double) -> (feet: Int, inches: Int) {
        let inches = Int((centimeters / cmPerInch).rounded())
        return (inches / 12, inches % 12)
    }
}

private func hundredths(_ number: Double) -> Double { (number * 100).rounded() / 100 }

private func weekly(_ kilograms: Double) -> String {
    "\(hundredths(kilograms)) kg (\(hundredths(BodyUnits.pounds(kilograms: kilograms))) lb) a week"
}

private func bothUnits(_ kilograms: Double, rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> String {
    let kg = (kilograms * 10).rounded(rule) / 10
    let lb = (BodyUnits.pounds(kilograms: kilograms) * 10).rounded(rule) / 10
    return "\(kg) kg (\(lb) lb)"
}
