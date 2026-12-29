import Foundation

public struct Food: Sendable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    /// "sr", "foundation" or "survey": which USDA FoodData Central set the row came from.
    public let source: String
    public let per100: Nutrients
    public let portionName: String?
    public let portionGrams: Double?

    public var sourceUrl: URL { URL(string: "https://fdc.nal.usda.gov/food-details/\(id)/nutrients")! }
}

/// USDA foods bundled with the app, with offline text search.
///
/// A row scores high when it holds the words of the query, holds few other words,
/// and is cooked the way the query says. All per-row work is done once, at load.
public final class FoodDatabase: Sendable {
    public let foods: [Food]
    private let rows: [Row]
    private let postings: [String: [Posting]]
    /// Words used outside brand names. "Taco" is one, "whopper" is not.
    private let plainWords: Set<String>
    private let indexById: [Int: Int]

    private struct Row {
        var cooking: Cooking
        /// Total cost of all words in the name. A query refunds the words it asks for.
        var cost = 0.0
        /// Brand or origin words. Empty for plain foods.
        var brand: Set<String> = []
        var isForBabies = false
    }

    private struct Posting {
        let index: Int
        let weight: Double
        let cost: Double
        /// "Without cheese" holds the word, not the cheese.
        var isDenied: Bool { weight <= IndexedName.deniedWeight }
    }

    private struct Match {
        var weight = 0.0
        var cost = 0.0
        var brandWords = 0
        var hasRareBrandWord = false
        var hasMethodWord = false
        var hasDeniedWord = false
    }

    public static let bundled: FoodDatabase = {
        guard let url = Bundle.module.url(forResource: "foods", withExtension: "json"),
              let data = try? Data(contentsOf: url), let database = try? FoodDatabase(json: data)
        else { fatalError("foods.json is missing from the CalorieCore bundle") }
        return database
    }()

    public convenience init(json: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let rows = root["foods"] as? [[Any]]
        else { throw CocoaError(.fileReadCorruptFile) }
        self.init(foods: rows.compactMap(FoodDatabase.food(from:)))
    }

    public init(foods: [Food]) {
        self.foods = foods
        var rows: [Row] = []
        var postings: [String: [Posting]] = [:]
        var plainWords: Set<String> = []
        rows.reserveCapacity(foods.count)
        for (index, food) in foods.enumerated() {
            let name = IndexedName(food.name)
            var row = Row(cooking: name.cooking, brand: name.brand)
            // Meat, fish, grain and dried beans are rarely eaten raw; fruit, leaves and nuts are.
            let isStaple = food.per100.fat < 40 && (food.per100.protein >= 6 || food.per100.kcal >= 300)
            if row.cooking.contains(.raw), isStaple { row.cooking.insert(.needsCooking) }
            row.isForBabies = name.words.keys.contains(where: Vocabulary.babies.contains)
            plainWords.formUnion(name.words.keys.filter { !name.brand.contains($0) })
            for (word, entry) in name.words {
                row.cost += entry.cost
                postings[word, default: []].append(Posting(index: index, weight: entry.weight, cost: entry.cost))
            }
            for word in name.methodWords { postings[word, default: []].append(Posting(index: index, weight: 1, cost: 0)) }
            rows.append(row)
        }
        self.rows = rows
        self.postings = postings
        self.plainWords = plainWords
        indexById = Dictionary(foods.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func food(id: Int) -> Food? { indexById[id].map { foods[$0] } }

    public func search(_ query: String, limit: Int = 10) -> [Food] {
        rankedSearch(query, limit: limit).map(\.food)
    }

    /// The best hit scores the share of the query it holds: 1 when it has every word, less when a word is missing.
    /// The rest are relative to it.
    public func rankedSearch(_ query: String, limit: Int = 10) -> [(food: Food, score: Double)] {
        guard limit > 0 else { return [] }
        let query = SearchQuery(query)
        var matched: [Int: Match] = [:]
        // "Cold" alone does not find "cold brew".
        guard query.words.keys.contains(where: { postings[$0] != nil && !Vocabulary.vague.contains($0) })
            || query.words.keys.allSatisfy(Vocabulary.vague.contains)
        else { return [] }
        var totalWeight = 0.0
        var rarities: [String: Double] = [:]
        // Sorted, because sums of decimals depend on their order and dictionaries change theirs on each launch.
        for (word, importance) in query.words.sorted(by: { $0.key < $1.key }) {
            let hits = postings[word] ?? []
            let rarity = log(1 + Double(foods.count) / Double(max(1, hits.count))).squareRoot() * importance
            rarities[word] = rarity
            if hits.isEmpty { continue }
            totalWeight += rarity
            for hit in hits {
                var entry = matched[hit.index] ?? Match()
                entry.weight += rarity * hit.weight
                entry.cost += hit.cost
                if rows[hit.index].brand.contains(word) {
                    entry.brandWords += 1
                    if !plainWords.contains(word) { entry.hasRareBrandWord = true }
                }
                matched[hit.index] = entry
            }
        }
        guard totalWeight > 0 else { return [] }
        for word in query.methodWords {
            for hit in postings[word] ?? [] { matched[hit.index]?.hasMethodWord = true }
        }
        for word in query.denied {
            for hit in postings[word] ?? [] {
                if hit.isDenied { matched[hit.index]?.cost += hit.cost + 1 } else { matched[hit.index]?.hasDeniedWord = true }
            }
        }

        let pool = limit + 10
        var best: [(index: Int, score: Double)] = []
        for (index, match) in matched {
            let row = rows[index]
            let coverage = match.weight / totalWeight
            var score = coverage * coverage / (1 + 0.25 * max(0, row.cost - match.cost))
            score *= row.cooking.fit(to: query.cooking) * (match.hasMethodWord ? 1.1 : 1)
            if !row.brand.isEmpty, match.brandWords < 2, !match.hasRareBrandWord { score *= 0.4 }
            if row.isForBabies, !query.isForBabies { score *= 0.2 }
            if match.hasDeniedWord { score *= 0.2 }
            if best.count == pool, let last = best.last, (last.score, -last.index) >= (score, -index) { continue }
            let place = best.firstIndex { ($0.score, -$0.index) < (score, -index) } ?? best.count
            best.insert((index, score), at: place)
            if best.count > pool { best.removeLast() }
        }
        if let phrase = query.phrase {
            for place in best.indices where foods[best[place].index].name.lowercased().contains(phrase) { best[place].score *= 1.1 }
            best.sort { ($0.score, -$0.index) > ($1.score, -$1.index) }
        }
        guard let top = best.first, top.score > 0 else { return [] }
        let asked = rarities.filter { !Vocabulary.vague.contains($0.key) }
        let held = asked.filter { word, _ in postings[word]?.contains { $0.index == top.index && !$0.isDenied } == true }
        let share = asked.isEmpty ? 1 : held.values.reduce(0, +) / asked.values.reduce(0, +)
        return best.prefix(limit).map { (foods[$0.index], $0.score / top.score * share) }
    }

    private static func food(from row: [Any]) -> Food? {
        guard row.count == 5, let id = (row[0] as? NSNumber)?.intValue, let name = row[1] as? String,
              let source = row[2] as? String, let values = row[3] as? [Any], values.count == 14
        else { return nil }
        let numbers = values.map { ($0 as? NSNumber)?.doubleValue }
        guard let kcal = numbers[0], let protein = numbers[1], let carbs = numbers[2], let fat = numbers[3] else { return nil }
        let portion = row[4] as? [Any]
        return Food(
            id: id, name: name, source: source,
            per100: Nutrients(
                kcal: kcal, protein: protein, carbs: carbs, fat: fat, fiber: numbers[4], sugar: numbers[5],
                saturatedFat: numbers[6], transFat: numbers[7], cholesterol: numbers[8], sodium: numbers[9],
                potassium: numbers[10], calcium: numbers[11], iron: numbers[12], vitaminD: numbers[13]),
            portionName: portion?.first as? String, portionGrams: (portion?.last as? NSNumber)?.doubleValue)
    }
}

/// How a food is cooked. "Roasted", "baked" and "grilled" are one family; frying is apart.
private struct Cooking: OptionSet {
    let rawValue: Int
    static let raw = Cooking(rawValue: 1)
    /// Dry goods, mixes and frozen food sold to be cooked.
    static let uncooked = Cooking(rawValue: 2)
    static let cooked = Cooking(rawValue: 4)
    static let dryHeat = Cooking(rawValue: 8)
    static let wetHeat = Cooking(rawValue: 16)
    static let pan = Cooking(rawValue: 32)
    static let fried = Cooking(rawValue: 64)
    static let needsCooking = Cooking(rawValue: 128)

    static let methods: Cooking = [.dryHeat, .wetHeat, .pan, .fried]
    static let anyHeat: Cooking = [.cooked, .dryHeat, .wetHeat, .pan, .fried]

    /// 1 when a row (self) is cooked as the query asks, less when it is not.
    func fit(to query: Cooking) -> Double {
        let isUncooked = !isDisjoint(with: [.raw, .uncooked])
        if query.contains(.raw) { return contains(.raw) ? 1 : isDisjoint(with: .anyHeat) ? 0.8 : 0.4 }
        if query.contains(.uncooked) { return isUncooked ? 1 : 0.5 }
        guard !query.isDisjoint(with: .anyHeat) else {
            if contains(.uncooked) { return 0.4 }
            if contains(.needsCooking) { return 0.6 }
            return contains(.fried) ? 0.75 : isDisjoint(with: .methods) ? 1 : 0.93
        }
        if isUncooked { return 0.2 }
        if isDisjoint(with: .anyHeat) { return 0.7 }
        let asked = query.intersection(.methods), used = intersection(.methods)
        if asked.isEmpty { return used == .fried ? 0.7 : 1 }
        if !asked.isDisjoint(with: used) { return 1 }
        if used.isEmpty { return 0.9 }
        let frying: Cooking = [.pan, .fried]
        if !asked.isDisjoint(with: frying), !used.isDisjoint(with: frying) { return 0.85 }
        return asked.isDisjoint(with: frying) && used.isDisjoint(with: frying) ? 0.85 : 0.6
    }
}

/// A USDA name split into words, each with a weight when asked for and a cost when not.
private struct IndexedName {
    static let deniedWeight = 0.1
    var words: [String: (weight: Double, cost: Double)] = [:]
    var brand: Set<String> = []
    var cooking: Cooking = []
    var methodWords: Set<String> = []

    init(_ name: String) {
        var text = Substring(name)
        if let note = text.range(of: "(Includes foods for USDA") { text = text[..<note.lowerBound] }
        var segment = 0
        var isInBrackets = false
        var start = text.startIndex
        var parts: [(text: Substring, segment: Int, isInBrackets: Bool)] = []
        func closePart(at end: String.Index) {
            if start < end { parts.append((text[start..<end], segment, isInBrackets)) }
            start = end < text.endIndex ? text.utf8.index(after: end) : end
        }
        for index in text.utf8.indices {
            switch text.utf8[index] {
            case UInt8(ascii: "("): closePart(at: index); isInBrackets = true
            case UInt8(ascii: ")"): closePart(at: index); isInBrackets = false
            case UInt8(ascii: ","), UInt8(ascii: ";"): if !isInBrackets { closePart(at: index); segment += 1 }
            default: break
            }
        }
        closePart(at: text.endIndex)

        var isRestaurant = false
        for (position, part) in parts.enumerated() {
            let isBrandNote = part.isInBrackets && Vocabulary.isBrandNote(part.text)
            let tokens = Vocabulary.tokens(in: part.text)
            cooking.formUnion(tokens.cooking)
            methodWords.formUnion(tokens.methodWords)
            brand.formUnion(isBrandNote ? tokens.words : Vocabulary.brandWords(in: part.text))
            if position == 0 { isRestaurant = part.text == "Restaurant" }
            for word in tokens.words where words[word] == nil {
                var weight = 1.0
                var cost = Vocabulary.cost(of: word)
                if tokens.denied.contains(word) {
                    (weight, cost) = (Self.deniedWeight, 0.15)
                } else if part.isInBrackets {
                    (weight, cost) = (0.85, cost * 0.15)
                } else if isRestaurant, position < 2 {
                    cost = 0.1
                } else if position == 0 {
                    // A leading word names the food: "Fat, chicken" is fat, "Vodka and lemonade" is not lemonade.
                    // Alone it is often only the shelf the food sits on: "Bread, naan".
                    let isAlone = tokens.words.count == 1 && segment > 0
                    cost = max(cost, 1) * (isAlone ? 0.5 : word == tokens.words[0] ? 1.5 : 1)
                } else if part.segment > 2 {
                    (weight, cost) = (0.92, cost * 0.6)
                }
                words[word] = (weight, cost)
            }
        }
        // "Unprepared" beats "roasted"; "cooked" beats "raw" and "dry".
        if cooking.contains(.uncooked), !cooking.contains(.raw), !cooking.isDisjoint(with: .anyHeat), !Vocabulary.isSoldUncooked(name) {
            cooking.remove(.uncooked)
        }
    }
}

private struct SearchQuery {
    /// Each word with its importance. In English the food comes last: "tuna salad", "kung pao chicken".
    var words: [String: Double] = [:]
    /// Words after "no" or "without".
    var denied: Set<String>
    var cooking: Cooking
    var methodWords: [String]
    var isForBabies: Bool
    /// The query as typed, when it has more than one word.
    var phrase: String?

    init(_ text: String) {
        let text = text.replacingOccurrences(of: Vocabulary.count, with: " ", options: [.regularExpression, .caseInsensitive])
        let tokens = Vocabulary.tokens(in: text, isQuery: true)
        denied = tokens.denied
        cooking = tokens.cooking
        methodWords = tokens.methodWords
        isForBabies = tokens.words.contains(where: Vocabulary.babies.contains)
        let named = tokens.words.filter { !tokens.denied.contains($0) && !Vocabulary.vague.contains($0) }
        if named.count == 1, let usual = Vocabulary.plainFoods[named[0]] {
            for word in usual where !denied.contains(word) { words[word] = 1 }
            return
        }
        // "Waffles with syrup" is mostly waffles.
        let dish = (text.range(of: " (with|without|no) ", options: [.regularExpression, .caseInsensitive])
            .map { Vocabulary.tokens(in: text[..<$0.lowerBound], isQuery: true).words } ?? tokens.words)
            .filter { !tokens.denied.contains($0) }
        // "Fried" alone still finds fried food.
        if tokens.words.isEmpty { for word in tokens.methodWords { words[word] = 1 } }
        for word in tokens.words where !denied.contains(word) {
            words[word] = Vocabulary.vague.contains(word) ? 0.3 : dish.contains(word) ? 1 : 0.5
        }
        let main = text.contains(",") ? dish.first : dish.last { !Vocabulary.vague.contains($0) }
        if let main { words[main] = 1.3 }
        if words.count > 1 { phrase = text.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespaces) }
    }
}

private enum Vocabulary {
    static let babies: Set<String> = ["babyfood", "infant", "toddler"]

    /// How much, not what: "2 eggs", "1/2 avocado", "12 oz steak". "2% milk" and "80/20 beef" stay whole.
    static let count = #"\b\d+([.,/]\d+)?\s*(oz|ounces?|g|grams?|kg|lbs?|pounds?|ml|l|"#
        + #"cups?|tbsp|tablespoons?|tsp|teaspoons?|slices?|pieces?)\b"#
        + #"|^\s*(\d/\d\b|\d++([.,]\d++)?)(?![\w%/-])\s*+(?!%)"#

    /// Words a person adds that say little about which row to pick.
    static let vague: Set<String> = [
        "fresh", "homemade", "organic", "large", "small", "medium", "hot", "cold", "hard", "side", "bowl", "cup", "slice", "piece",
        "plate", "deli", "style", "birthday",
    ]

    /// Words that tell nothing about the food, or that every row of its kind has.
    private static let neutral: Set<String> = [
        "as", "to", "type", "form", "regular", "plain", "commercially", "commercial", "prepared", "all", "variety", "mature", "seed",
        "fresh", "ready", "serve", "eat", "heat", "average", "salt", "added", "vitamin", "enriched", "unenriched", "drained", "solid",
        "whole",
        "home", "recipe", "made", "food", "flesh", "fat", "broiler", "fryer", "class", "separable", "grade", "trimmed", "choice", "select",
        "bone", "boneless", "species", "mixed", "purchased", "bakery", "eaten", "noskin", "withskin", "meat", "only", "lean", "part",
        "raw", "peel", "commodity", "table", "d", "grain", "calcium", "sulfate", "magnesium", "chloride",
    ]

    /// Words that tell a little.
    private static let slight: Set<String> = [
        "sweet", "white", "restaurant", "ingredient", "long", "short", "medium", "frozen", "canned", "bottled", "cured", "firm", "soft",
    ]

    /// Words that turn a food into another one: an apple is not an apple pie.
    private static let dishes: Set<String> = [
        "pie", "cake", "mayonnaise", "salad", "sandwich", "juice", "sauce", "dressing", "muffin", "cookie", "candy", "snack",
        "yogurt", "pudding",
        "vodka", "whiskey", "rum", "gin", "tequila", "casserole", "stew", "dip", "burrito", "taco", "pizza", "croissant", "jam", "jelly",
        "syrup", "drink", "beverage", "chip", "flour", "powder",
        "nectar", "liqueur", "filling", "topping", "bar", "bun", "smoothie", "mix", "souffle", "quiche", "puff", "spread", "sub",
        "imitation",
        "substitute", "industrial", "evaporated", "island", "leaf", "liver", "giblet", "trimming", "meatless", "skin", "oil",
        "flavored", "meal",
        "dinner", "bread",
    ]

    static func cost(of word: String) -> Double {
        // "Not further specified" marks the row USDA itself uses as the default.
        if word == "nfs" || word == "ns" { return -0.25 }
        if word == "soup" { return 4 }
        return neutral.contains(word) ? 0.05 : slight.contains(word) ? 0.4 : dishes.contains(word) ? 2 : 1
    }

    private static let ignored: Set<String> = [
        "and", "with", "the", "of", "in", "or", "a", "an", "from", "for", "includes", "include", "s", "n", "on", "by", "at", "my", "some",
        "without", "no", "not", "style",
    ]

    /// Other names for the same thing, after `singular`. Used on names and queries alike.
    private static let aliases: [String: [String]] = [
        "garbanzo": ["chickpea"], "garbanzo bean": ["chickpea"], "chick pea": ["chickpea"], "chana": ["chickpea"], "channa": ["chickpea"],
        "coriander": ["cilantro"], "aubergine": ["eggplant"], "courgette": ["zucchini"], "prawn": ["shrimp"],
        "scallion": ["onion", "green"], "yoghurt": ["yogurt"], "yogourt": ["yogurt"], "catsup": ["ketchup"],
        "french frenchfry": ["frenchfry"], "french fried": ["frenchfry"], "french fry": ["frenchfry"],
        "bell pepper": ["sweet", "pepper"], "pepper bell": ["pepper", "sweet"], "capsicum": ["sweet", "pepper"],
        "pak choi": ["bokchoy"], "pak choy": ["bokchoy"], "bok choy": ["bokchoy"],
        "pot sticker": ["potsticker"], "gyoza": ["potsticker"], "mayo": ["mayonnaise"], "donut": ["doughnut"],
        "omelette": ["omelet"], "tabouli": ["tabbouleh"], "tabouleh": ["tabbouleh"], "tabbouli": ["tabbouleh"], "houmous": ["hummus"],
        "daal": ["dal"], "dhal": ["dal"], "dahl": ["dal"], "beetroot": ["beet"], "rocket": ["arugula"], "porridge": ["oatmeal"],
        "soya": ["soy"], "tinned": ["canned"], "chilli": ["chili"], "chile": ["chili"], "sour dough": ["sourdough"],
        "tikka masala": ["curry"], "meat loaf": ["meatloaf"],
        "fat free": ["nonfat"], "skim": ["nonfat"], "low fat": ["lowfat"], "wholemeal": ["whole", "wheat"], "baby food": ["babyfood"],
        "meat only": ["noskin"], "skin not eaten": ["noskin"], "without skin": ["noskin"], "skinless": ["noskin"], "no skin": ["noskin"],
        "coating not eaten": ["noskin"], "meat and skin": ["withskin"], "with skin": ["withskin"], "skin eaten": ["withskin"],
        "skin on": ["withskin"],
        "coating eaten": ["withskin"], "skin only": ["trimming"], "separable fat": ["trimming"], "flesh and skin": [],
        "in skin": [], "include skin": [],
        "from concentrate": [], "not fried": [], "not reconstituted": ["dry"], "dry heat": ["dryheat"], "moist heat": ["moistheat"],
        "dry roasted": ["roasted"], "stir fried": ["stirfried"], "stir fry": ["stirfried"], "pan fried": ["panfried"], "from raw": [],
        "commercially prepared": [], "home prepared": [], "dry or hard": ["hard"],
    ]

    /// Names people type that USDA words another way. Used on queries only.
    private static let queryAliases: [String: [String]] = [
        "soda": ["soft", "drink"], "baking soda": ["baking", "soda"], "club soda": ["club", "soda"], "soda bread": ["soda", "bread"],
        "soda cracker": ["soda", "cracker"], "coke": ["soft", "drink", "cola"], "cola": ["soft", "drink", "cola"],
        "mac": ["macaroni"], "big mac": ["big", "mac"], "burger": ["hamburger"], "burger king": ["burger", "king"],
        "turkey burger": ["turkey", "burger"], "chicken burger": ["chicken", "burger"],
        "veggie burger": ["veggie", "burger"], "vegetarian burger": ["veggie", "burger"], "buffalo wing": ["chicken", "wing"],
        "milk chocolate": ["milk", "chocolate", "candy"], "hot chocolate": ["hot", "chocolate", "cocoa"],
        "no fat": ["nonfat"], "sparkling water": ["club", "soda"], "seltzer": ["club", "soda"],
        "crisps": ["potato", "chip"], "cold brew": ["coffee"], "penne vodka": ["pasta", "vodka", "sauce"],
        "penne alla vodka": ["pasta", "vodka", "sauce"], "veggie": ["vegetable"],
        "toast": ["bread", "toasted"], "french toast": ["french", "toast"], "melba toast": ["melba", "toast"],
        "shrimp toast": ["shrimp", "toast"], "cinnamon toast": ["cinnamon", "toast"],
        "dr pepper": ["soft", "drink", "pepper", "type"], "butter chicken": ["chicken", "curry"],
        "mince": ["ground", "beef"], "grilled cheese": ["grilled", "cheese", "sandwich"], "blt": ["bacon", "lettuce", "tomato", "sandwich"],
        "string cheese": ["mozzarella", "cheese"], "hot sauce": ["hot", "pepper", "sauce"], "spring roll": ["egg", "roll"],
        "sashimi": ["raw"],
        "baba ganoush": ["eggplant", "dip"], "caprese": ["mozzarella", "tomato", "basil"], "penne": ["pasta"], "fusilli": ["pasta"],
        "rigatoni": ["pasta"], "polenta": ["cornmeal", "mush"], "tater": ["potato"], "garden salad": ["lettuce", "salad"],
        "green salad": ["lettuce", "salad"], "side salad": ["lettuce", "salad"], "minced": ["ground"], "roast": ["roast", "roasted"],
    ]

    /// Foods that USDA words another way, when typed alone: "pizza", but not "pizza sauce". Used on queries only.
    static let plainFoods: [String: [String]] = [
        "bun": ["roll", "hamburger", "bun"], "cake": ["cake", "cupcake"], "chocolate": ["milk", "chocolate", "candy"],
        "cocoa": ["hot", "chocolate", "cocoa"], "flour": ["flour", "wheat", "white"], "meatball": ["meatball", "sauce"],
        "parmesan": ["cheese", "parmesan"], "pea": ["green", "pea"], "pizza": ["pizza", "cheese"], "salad": ["lettuce", "salad", "assorted", "vegetable"],
        "spaghetti": ["pasta"], "veal": ["veal", "chop"], "vegetable": ["vegetable", "mixed"], "zucchini": ["squash", "summer", "zucchini"],
    ]

    private static let phraseStarts = Set((Array(aliases.keys) + Array(queryAliases.keys)).map { String($0.prefix { $0 != " " }) })

    private static let methods: [String: Cooking] = [
        "raw": .raw, "uncooked": [.raw, .uncooked], "unprepared": [.raw, .uncooked], "unheated": [.raw, .uncooked], "dry": .uncooked,
        "dehydrated": .uncooked,
        "concentrate": .uncooked, "undiluted": .uncooked, "condensed": .uncooked, "diluted": .cooked,
        "cooked": .cooked, "heated": .cooked, "prepared": .cooked, "reheated": .cooked, "reconstituted": .cooked,
        "roasted": .dryHeat, "baked": .dryHeat, "broiled": .dryHeat, "grilled": .dryHeat, "rotisserie": .dryHeat, "barbecued": .dryHeat,
        "dryheat": .dryHeat,
        "boiled": .wetHeat, "steamed": .wetHeat, "poached": .wetHeat, "simmered": .wetHeat, "stewed": .wetHeat, "braised": .wetHeat,
        "microwaved": .wetHeat, "moistheat": .wetHeat,
        "sauteed": .pan, "stirfried": .pan, "panfried": [.pan, .fried], "browned": .pan, "fried": .fried, "battered": .fried,
    ]

    static func isSoldUncooked(_ name: String) -> Bool {
        name.contains("unprepared") || name.contains("uncooked") || name.contains("unheated") || name.hasSuffix(", dry")
    }

    /// Food words in order, with the cooking words taken out.
    static func tokens(
        in text: some StringProtocol, isQuery: Bool = false
    ) -> (words: [String], denied: Set<String>, methodWords: [String], cooking: Cooking) {
        let isPlain = text.utf8.allSatisfy { $0 < 128 }
        // Curly quotes and the like split words, as straight ones do.
        let plain = isPlain ? text.lowercased() : String(
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).map { $0.isASCII || $0.isLetter ? $0 : " " })
        var raw: [String] = []
        var partEnds: Set<Int> = []
        for part in plain.utf8.split(separator: UInt8(ascii: ",")) {
            raw += part.split { !isWordByte($0) }.map { singular(String(Substring($0))) }
            partEnds.insert(raw.count)
        }
        var words: [String] = []
        var denied: Set<String> = []
        /// How many of the next words are not in the food: "without meat", "no added fat".
        var deniedLeft = 0
        var methodWords: [String] = []
        var cooking: Cooking = []
        func add(_ word: String) {
            if let method = methods[word] {
                cooking.formUnion(method)
                if !method.isDisjoint(with: .methods) { methodWords.append(word) }
            }
            // "Condensed" tells how a soup is sold, but also names a kind of milk.
            if methods[word] == nil || word == "condensed", !ignored.contains(word), !words.contains(word) {
                words.append(word)
                if deniedLeft > 0 { denied.insert(word) }
            }
        }
        var index = 0
        next: while index < raw.count {
            if partEnds.contains(index) { deniedLeft = 0 }
            let longest = phraseStarts.contains(raw[index]) ? min(3, raw.count - index) : 0
            for length in stride(from: longest, to: 0, by: -1) {
                let phrase = length == 1 ? raw[index] : raw[index..<(index + length)].joined(separator: " ")
                if let found = (isQuery ? queryAliases[phrase] : nil) ?? aliases[phrase] {
                    found.forEach(add)
                    deniedLeft = max(0, deniedLeft - 1)
                    index += length
                    continue next
                }
            }
            // "No sugar added ice cream": the word tells nothing more.
            if isQuery, raw[index] == "added", deniedLeft > 0 || denied.contains(words.last ?? "") {
                index += 1
                continue
            }
            add(raw[index])
            switch raw[index] {
            case "without": deniedLeft = .max
            // "No sugar ice cream" is ice cream, so in a query "no" covers one word.
            case "no": deniedLeft = isQuery ? 1 : .max
            case "or": if let last = words.last, denied.contains(last) { deniedLeft = max(1, deniedLeft) }
            case "with": deniedLeft = 0
            case "added": break
            default: deniedLeft = max(0, deniedLeft - 1)
            }
            index += 1
        }
        return (words, denied, methodWords, cooking)
    }

    /// ASCII letters and digits, and any byte of a letter outside ASCII.
    private static func isWordByte(_ byte: UInt8) -> Bool {
        byte >= 128 || (byte | 32) >= 97 && (byte | 32) <= 122 || byte >= 48 && byte <= 57
    }

    /// Words whose plural only adds an "s", though it ends in "ies" or "ches".
    private static let endsInE: Set<String> = [
        "pie", "cookie", "brownie", "smoothie", "veggie", "hoagie", "calorie", "smokie", "quiche", "brioche", "ceviche",
    ]

    private static func singular(_ word: String) -> String {
        if word == "fries" { return "frenchfry" }
        // Apple crisp and crisp lettuce are not chips.
        if word == "crisps" { return word }
        guard word.count > 3 else { return word }
        if word.hasSuffix("s"), endsInE.contains(String(word.dropLast())) { return String(word.dropLast()) }
        if word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        if ["oes", "ches", "shes", "xes"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") { return String(word.dropLast()) }
        return word
    }

    // MARK: Brands

    private static let notBrands: Set<String> = ["NFS", "NFSMI", "USDA", "BBQ", "DHA", "ARA", "THE", "AND", "USA"]
    private static let mixedCaseBrands: Set<String> = [
        "Pillsbury", "Kraft", "Archway", "Pepperidge", "Weston", "Martha", "Oscar", "Mayer", "Schar", "Udi", "Rudi", "Andrea", "Van",
        "Glutino",
        "Goya", "Gamesa", "Moderna", "Nabisco", "Snackwell", "Crunchmaster", "Mckee", "Mission", "Interstate", "Continental", "Hormel",
        "Gerber",
        "Similac", "Enfamil", "Nasoya", "Vitasoy", "Keebler", "Lean", "Reddi",
    ]

    /// Brands stand in capitals: "KFC, Coleslaw".
    static func brandWords(in text: Substring) -> [String] {
        let brands = text.utf8.split { !isWordByte($0) && !"'.&".utf8.contains($0) }.filter { word in
            guard word.count > 2, let first = word.first, first >= 65, first <= 90 else { return false }
            if word.allSatisfy({ $0 < 97 }) { return !notBrands.contains(String(Substring(word))) }
            return mixedCaseBrands.contains(String(Substring(word.prefix { $0 != UInt8(ascii: "'") })))
        }.map { String(Substring($0)) }
        return brands.isEmpty ? [] : tokens(in: brands.joined(separator: " ")).words
    }

    /// "(Burger King)" and "(Alaska Native)", but not "(cilantro)".
    static func isBrandNote(_ text: Substring) -> Bool {
        text.first?.isUppercase == true && !text.hasPrefix("Include") && !text.hasPrefix("All ")
    }
}
