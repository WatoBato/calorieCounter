import Foundation

/// A workout in plain English, such as "45 minutes of hard tennis", read without AI.
public struct ExerciseText: Hashable, Sendable {
    public private(set) var activity: Exercise.Activity?
    public private(set) var effort: Exercise.Effort?
    public private(set) var minutes: Double?
    /// How far a run went.
    public private(set) var meters: Double?
    /// False when a word was not understood, when the activity or the time is missing, or when the text names two.
    public private(set) var isSure = true

    public init(_ text: String) {
        var reader = Reader(text)
        var metersPerHour: Double?
        while !reader.isAtEnd {
            if let found = reader.minutes() {
                note(found, in: \.minutes)
            } else if let found = reader.speed() {
                metersPerHour = found
            } else if let found = reader.meters() {
                note(found, in: \.meters)
            } else if let (phrase, found) = reader.activity() {
                note(found, in: \.activity)
                if phrase.hasPrefix("jog") { note(.low, in: \.effort) }
            } else if let found = reader.effort() {
                note(found, in: \.effort)
            } else if !reader.skipSmallWord() {
                isSure = false
            }
        }
        minutes = minutes.flatMap { $0 > 0 && $0 <= 1440 ? $0 : nil }
        if let metersPerHour, metersPerHour > 0 {
            if let minutes { meters = metersPerHour * minutes / 60 } else if let meters { minutes = (meters / metersPerHour * 60).rounded() }
        }
        if activity == nil || minutes == nil || (meters != nil && activity != .run) { isSure = false }
        if activity != .run { meters = nil }
        // A run without a time: 6 mph, the pace of medium effort.
        if let meters, minutes == nil { minutes = (meters / Reader.mile * 10).rounded() }
    }

    /// Keeps the first when the text names two.
    private mutating func note<Value: Equatable>(_ value: Value, in path: WritableKeyPath<Self, Value?>) {
        if let known = self[keyPath: path] { if known != value { isSure = false } } else { self[keyPath: path] = value }
    }
}

extension Exercise {
    /// The effort that comes closest to a run of this distance and time.
    public static func runEffort(meters: Double, minutes: Double) -> Effort {
        let met = runLevel(meters: meters, minutes: minutes).met
        func distance(_ effort: Effort) -> Double { abs(Activity.run.level(effort).met - met) }
        return Effort.allCases.min { distance($0) < distance($1) } ?? .medium
    }
}

/// Goes through the words from left to right. Each function takes the words it understands, or none.
private struct Reader {
    static let mile = 1609.344
    private let words: [String]
    private var index = 0

    init(_ text: String) {
        let plain = text.lowercased().replacing(/['’]/, with: "").replacing(/½|1\/2/, with: " half ")
        words = plain.matches(of: /[0-9]+(?:[.,][0-9]+)?|\p{L}+/).map { String($0.output) }
    }

    var isAtEnd: Bool { index == words.count }

    /// "45 min", "1 h 20", "an hour and a half".
    mutating func minutes() -> Double? {
        attempt { reader in
            if reader.take("hour and a half") { return 90 }
            guard let count = reader.count() else { return nil }
            if reader.take(anyOf: Self.minuteWords) { return count }
            guard reader.take(anyOf: Self.hourWords) else { return nil }
            return count * 60 + (reader.fraction(Self.endings) ?? 0) * 60 + (reader.minutesAfterHours() ?? 0)
        }
    }

    /// The 20 in "1 h 20". In "1 h 5 km" there is none.
    private mutating func minutesAfterHours() -> Double? {
        attempt { reader in
            _ = reader.take("and")
            guard let count = reader.number(), count < 60 else { return nil }
            if reader.take(anyOf: Self.minuteWords) || reader.take("m") { return count }
            return reader.isAtEnd || Self.meters[reader.words[reader.index]] == nil ? count : nil
        }
    }

    mutating func speed() -> Double? {
        attempt { reader in
            guard let count = reader.count() else { return nil }
            if reader.take("mph") { return count * Self.mile }
            if reader.take(anyOf: ["kmh", "kph"]) { return count * 1000 }
            guard let unit = reader.next(in: Self.meters), reader.take(anyOf: ["h", "per hour", "an hour"]) else { return nil }
            return count * unit
        }
    }

    mutating func meters() -> Double? {
        attempt { reader in
            guard let count = reader.count(), let unit = reader.next(in: Self.meters) else { return nil }
            return count * unit
        }
    }

    mutating func activity() -> (phrase: String, activity: Exercise.Activity)? {
        for (activity, phrases) in Self.activities {
            if let phrase = phrases.first(where: { take($0) }) { return (phrase, activity) }
        }
        return nil
    }

    mutating func effort() -> Exercise.Effort? { next(in: Self.efforts) }

    /// Passes one word. False when it could change what the text means.
    mutating func skipSmallWord() -> Bool {
        defer { index += 1 }
        return Self.smallWords.contains(words[index])
    }

    /// "45", "forty five", "1 and a half", "half an", "an".
    private mutating func count() -> Double? {
        if let part = fraction(Self.parts) { return part }
        guard let number = number() else { return nil }
        return number + (fraction(Self.endings) ?? 0)
    }

    private mutating func number() -> Double? {
        guard !isAtEnd else { return nil }
        if let number = Double(words[index].replacing(",", with: ".")) {
            index += 1
            return number
        }
        if let ten = next(in: Self.tens) { return ten + (next(in: Self.ones) ?? 0) }
        return next(in: Self.ones)
    }

    private mutating func fraction(_ choices: [(String, Double)]) -> Double? {
        choices.first { take($0.0) }?.1
    }

    private mutating func next<Value>(in table: [String: Value]) -> Value? {
        guard !isAtEnd, let value = table[words[index]] else { return nil }
        index += 1
        return value
    }

    private mutating func take(anyOf phrases: [String]) -> Bool { phrases.contains { take($0) } }

    private mutating func take(_ phrase: String) -> Bool {
        let wanted = phrase.split(separator: " ")
        guard words[index...].prefix(wanted.count).elementsEqual(wanted, by: ==) else { return false }
        index += wanted.count
        return true
    }

    private mutating func attempt<Value>(_ read: (inout Reader) -> Value?) -> Value? {
        var copy = self
        guard let value = read(&copy) else { return nil }
        self = copy
        return value
    }

    private static let minuteWords = ["min", "mins", "minute", "minutes"]
    private static let hourWords = ["h", "hr", "hrs", "hour", "hours"]
    private static let parts = [
        ("half an", 0.5), ("half a", 0.5), ("a half", 0.5), ("half", 0.5), ("three quarters of an", 0.75), ("a quarter of an", 0.25),
        ("an", 1), ("a", 1),
    ]
    private static let endings = [("and a half", 0.5), ("and a quarter", 0.25), ("half", 0.5)]
    private static let ones = Dictionary(uniqueKeysWithValues: zip([
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
        "sixteen", "seventeen", "eighteen", "nineteen",
    ], (1...19).map(Double.init)))
    private static let tens: [String: Double] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let meters: [String: Double] = [
        "k": 1000, "km": 1000, "kms": 1000, "kilometer": 1000, "kilometers": 1000, "kilometre": 1000, "kilometres": 1000,
        "mi": mile, "mile": mile, "miles": mile,
    ]
    private static let efforts: [String: Exercise.Effort] = [
        "low": .low, "easy": .low, "light": .low, "lightly": .low, "gentle": .low, "gently": .low, "slow": .low, "slowly": .low,
        "relaxed": .low, "leisurely": .low,
        "medium": .medium, "moderate": .medium, "moderately": .medium, "normal": .medium, "steady": .medium,
        "high": .high, "hard": .high, "intense": .high, "intensely": .high, "vigorous": .high, "vigorously": .high, "strenuous": .high,
        "tough": .high, "heavy": .high, "fast": .high, "brisk": .high, "briskly": .high, "power": .high,
    ]
    private static let activities: [(Exercise.Activity, [String])] = [
        (.hiit, ["hiit", "high intensity interval training", "interval training"]),
        (.run, ["run", "ran", "running", "jog", "jogged", "jogging"]),
        (.weightLifting, [
            "weight lifting", "weight training", "strength training", "weights", "lifting", "lifted", "weightlifting", "powerlifting",
        ]),
        (.walking, ["walk", "walked", "walking", "stroll"]),
        (.cycling, ["bike ride", "rode my bike", "rode a bike", "bike", "biked", "biking", "cycled", "cycling"]),
        (.swimming, ["swim", "swam", "swimming"]),
        (.yoga, ["yoga"]),
        (.rowing, ["rowing machine", "rowing", "rowed"]),
        (.hiking, ["hike", "hiked", "hiking"]),
        (.dancing, ["dance", "danced", "dancing"]),
        (.soccer, ["soccer", "football"]),
        (.basketball, ["basketball"]),
        (.tennis, ["tennis"]),
        (.stairs, ["climbing stairs", "climbed stairs", "stair climbing", "stair climber", "stairs"]),
    ]
    private static let smallWords: Set = [
        "a", "about", "an", "and", "around", "at", "class", "did", "effort", "exercise", "for", "going", "had", "i", "in", "intensity", "ive",
        "just", "long", "morning", "my", "of", "on", "pace", "played", "playing", "pretty", "really", "session", "some", "the", "this", "today",
        "very", "went", "with", "workout",
    ]
}
