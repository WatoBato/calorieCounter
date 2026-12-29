import Foundation
import Testing
@testable import CalorieCore

/// What a good answer looks like, worked out by reading the USDA rows, not the search results.
private struct Case: Sendable {
    let query: String
    /// The name must hold one of each group: "beef | steak & grilled". "^" means the name starts with it.
    let needs: [[String]]
    let energy: ClosedRange<Double>
    let bans: [String]

    init(_ query: String, _ needs: String, _ energy: ClosedRange<Double>, not bans: [String] = []) {
        self.query = query
        self.needs = needs.components(separatedBy: " & ").map { $0.components(separatedBy: " | ") }
        self.energy = energy
        self.bans = bans
    }

    func accepts(_ food: Food) -> Bool {
        let name = food.name.lowercased()
        let asksForBrand = query.contains("mcdonald") || query.contains("burger king")
        if !asksForBrand, Case.isBranded(food.name) || Case.neverWanted.contains(where: name.contains) { return false }
        return energy.contains(food.per100.kcal) && !bans.contains(where: name.contains) && needs.allSatisfy { group in
            group.contains { $0.hasPrefix("^") ? name.hasPrefix($0.dropFirst()) : name.contains($0) }
        }
    }

    private static let neverWanted = [
        "babyfood", "baby toddler", "baby food", "alaska native", "navajo", "apache", "hopi", "mcdonald", "burger king",
    ]

    private static func isBranded(_ name: String) -> Bool {
        name.split { !$0.isLetter && !"'&.".contains($0) }.contains { word in
            word.count > 2 && word.allSatisfy { !$0.isLowercase } && !["NFS", "BBQ", "USDA"].contains(String(word))
        }
    }
}

/// The ranking was tuned on these.
private let tunedCases = [
    Case("chicken breast roasted skinless", "^chicken,  | ^chicken breast & breast", 135...180, not: ["roll", "sliced", "fried", ", raw", "stewed", "coated"]),
    Case("broccoli cooked", "^broccoli", 28...80, not: ["chinese", "raab", "casserole", "cauliflower", "raw"]),
    Case("cauliflower roasted", "^cauliflower", 17...55, not: ["raw", "unprepared", "pickled"]),
    Case("grilled salmon", "^fish, salmon", 139...290, not: ["raw", "smoked", "canned", "cake", "liver", "dried", "kippered"]),
    Case("steamed green beans", "^beans, snap, green | ^green beans", 28...80, not: ["raw", "unprepared", "szechuan", "canned", "pickled"]),
    Case("baked sweet potato", "^sweet potato", 76...120, not: ["raw", "leaves", "chips", "fries", "candied", "unprepared", "canned"]),
    Case("boiled potatoes", "^potato & boiled", 78...135, not: ["sweet", "skin, skin"]),
    Case("fried chicken", "chicken & fried", 200...320, not: ["kfc", "popeyes", "denny", "cracker", "salad", "sandwich", "rice"]),
    Case("sauteed spinach", "^spinach", 20...90, not: ["raw", "unprepared", "souffle", "dip", "quiche"]),
    Case("garbanzo beans", "chickpea", 85...215, not: ["flour", "dry", "raw", "puffed"]),
    Case("cilantro", "cilantro", 20...26, not: ["seasoning"]),
    Case("fresh coriander leaves", "cilantro | coriander", 20...26, not: ["dried", "seed", "seasoning"]),
    Case("roasted aubergine", "^eggplant", 25...60, not: ["raw", "parmesan", "dip", "meat", "pickled", "cheese"]),
    Case("grilled courgette", "zucchini | summer squash | squash, summer", 14...60, not: ["raw", "unprepared", "muffin", "bread", "cake", "pickled", "canned"]),
    Case("scallions", "^onions & spring | green", 27...35, not: ["cooked", "dehydrated"]),
    Case("prawns", "^shrimp | ^crustaceans, shrimp", 70...150, not: ["dried", "imitation", "vegetables", "noodles", "with", "creole", "scampi", "chow", "and "]),
    Case("fries", "french fries | french fried", 145...335, not: ["sweet", "onion", "unprepared", "purchased", "cheese"]),
    Case("soda", "^soft drink | ^carbonated | ^beverages, carbonated", 32...55, not: ["diet", "low calorie", "sugar free", "reduced", "club", "tonic"]),
    Case("cola", "soft drink, cola | carbonated, cola", 36...46, not: ["diet", "low calorie", "reduced"]),
    Case("plain yoghurt", "^yogurt & plain", 50...100),
    Case("red bell pepper", "^pepper & red", 25...32, not: ["hot", "chili", "dried", "canned", "cooked"]),
    Case("brown rice cooked", "^rice, brown", 105...150, not: ["raw", "dry", "wild"]),
    Case("olive oil", "^oil, olive | ^olive oil", 850...905),
    Case("strawberries raw", "^strawberr & raw", 28...38),
    Case("roasted asparagus", "^asparagus", 18...50, not: ["raw", "unprepared", "canned"]),
    Case("kung pao chicken", "kung & chicken", 120...210, not: ["beef", "pork", "shrimp"]),
    Case("ground beef cooked", "^beef, ground | ^ground beef", 140...335, not: ["raw"]),
    Case("roasted chicken thigh", "^chicken & thigh", 170...250, not: ["fried", "stewed", "breaded", "coated", ", raw"]),
    Case("white rice", "^rice, white", 120...155, not: ["raw", "dry", "uncooked", "wild"]),
    Case("romaine lettuce", "romaine", 13...22, not: ["caesar"]),
    Case("dal", "^dal | ^lentil", 100...170, not: ["raw", "dry", "sprouted", "pink"]),
    Case("pesto", "pesto", 370...585, not: ["chicken"]),
    Case("beef taco", "taco & beef", 200...265, not: ["salad", "filling", "bowl", "chicken", "pork"]),
    Case("potato chips", "^potato chips | ^snack potato chips | ^snacks, potato chips | ^snack, potato chips", 525...560, not: ["reduced", "fat-free", "fat free", "sour", "barbecue", "cheese"]),
    Case("grilled pork chop", "^pork & chop", 150...275, not: ["raw", "coated", "stuffed"]),
    Case("kimchi", "kimchi", 10...40),
    Case("chicken lo mein", "^lo mein", 118...140, not: ["beef", "pork", "shrimp", "meatless"]),
    Case("coffee", "^coffee | ^beverages, coffee", 0...12, not: ["creamer", "cake", "powder", "latte", "sweetened", "mocha"]),
    Case("black beans cooked", "^beans, black | ^black beans", 85...205, not: ["raw", "rice", "meat"]),
    Case("roasted potatoes", "^potato & roasted | baked", 85...135, not: ["sweet", "skin only", "baked, skin", "unprepared"]),
    Case("vanilla ice cream", "ice cream & vanilla", 195...260, not: ["light", "no sugar", "fat free", "sandwich", "cone", "breyers", "low carbohydrate"]),
    Case("tzatziki", "tzatziki", 85...95),
    Case("baked potato", "^potato & baked", 85...135, not: ["skin only", "baked, skin", "chips", "fries"]),
    Case("chicken noodle soup", "soup & chicken & noodle", 20...80, not: ["dry", "condensed", "ramen"]),
    Case("soy sauce", "soy sauce", 50...92, not: ["peanut", "noodles", "shrimp"]),
    Case("fried shrimp", "shrimp & fried", 210...330, not: ["rice"]),
    Case("miso soup", "soup & miso", 18...45),
    Case("corn tortilla", "^tortilla & corn", 210...225, not: ["chips"]),
    Case("naan bread", "naan", 285...315, not: ["whole"]),
    Case("scrambled eggs", "^egg & scrambled", 140...225, not: ["cheese", "meat", "vegetables", "potato", "tomato", "mixture", "sandwich", "burrito", "peppers", "onions"]),
    Case("chicken teriyaki", "teriyaki & chicken", 140...180, not: ["sub", "sandwich", "bowl", "frozen"]),
    Case("feta cheese", "feta", 260...275),
    Case("pad thai", "thai & pad", 145...168),
    Case("butter", "^butter", 710...750, not: ["light", "buttermilk", "squash"]),
    Case("spaghetti with meat sauce", "spaghetti & meat", 85...180, not: ["no meat", "spaghetti sauce"]),
    Case("mac and cheese", "^macaroni |  macaroni & cheese", 80...225, not: ["unprepared", "uncooked", "loaf", "beef", "steak", "salad", "chili"]),
    Case("mcdonald's french fries", "mcdonald & french", 310...330),
    Case("chicken burrito", "burrito & chicken", 175...250, not: ["bowl", "taco bell"]),
    Case("couscous", "couscous", 105...115, not: ["dry"]),
    Case("cheese quesadilla", "quesadilla & cheese", 300...375, not: ["on the border"]),
    Case("cucumber", "^cucumber", 9...18, not: ["salad", "cooked", "namasu"]),
    Case("corn on the cob cooked", "^corn,", 80...125, not: ["raw", "unprepared", "canned", "flour"]),
    Case("fried egg", "^egg,  & fried", 140...200, not: ["rolls", "white"]),
    Case("grilled shrimp", "^shrimp | ^crustaceans, shrimp", 85...135, not: ["dried", "imitation", "vegetables", "noodles", "with", "creole", "fried", "coated", "breaded", "raw", "and "]),
    Case("beer", "^beer | ^alcoholic beverage, beer", 40...60, not: ["root", "wurst", "light", "nonalcoholic", "salami"]),
    Case("salmon sushi", "sushi & salmon", 95...115),
    Case("mashed potatoes", "^potato & mashed", 77...140, not: ["dry", "sweet", "gravy"]),
    Case("bacon cooked", "^bacon | ^pork bacon | ^pork, cured, bacon", 440...560, not: ["turkey", "meatless", "beef", "unprepared"]),
    Case("falafel", "falafel", 320...520, not: ["sandwich"]),
    Case("fried rice", "rice & fried", 160...185, not: ["flour", "bowl"]),
    Case("hard boiled egg", "^egg & boiled", 140...160, not: ["white", "yolk"]),
    Case("ranch dressing", "^ranch dressing | ^salad dressing, ranch | ^dressing, ranch", 420...515, not: ["fat-free", "light", "reduced"]),
    Case("orange juice", "^orange juice", 36...52, not: ["undiluted", "not reconstituted"]),
    Case("hamburger", "^hamburger | ^fast foods, hamburger", 240...300, not: ["double", "wrap", "buns"]),
    Case("roasted turkey breast", "^turkey & breast", 120...195, not: ["raw", "sliced", "prepackaged"]),
    Case("granola", "granola & cereal", 400...500, not: ["bar", "low fat"]),
    Case("red wine", "wine & red", 74...90, not: ["vinegar"]),
    Case("cheesecake", "cheesecake", 255...400, not: ["dry"]),
]

/// Held back while tuning.
private let heldBackCases = [
    Case("steamed dumplings", "dumpling", 105...140, not: ["beef", "chicken", "baby", "mutton", "fried"]),
    Case("grilled steak", "^beef | ^steak & steak", 145...315, not: ["raw", "country", "sandwich", "sauce", "teriyaki", "tartare", "onions"]),
    Case("apple", "^apple", 46...65, not: ["canned", "frozen", "dried", "dehydrated", "candied", "baked", "juice", "cooked"]),
    Case("refried beans", "refried", 75...180, not: ["on the border", "dip"]),
    Case("lasagna", "lasagna", 95...210, not: ["unprepared", "mix"]),
    Case("hummus", "hummus", 170...245, not: ["sandwich"]),
    Case("pita bread", "pita", 260...280, not: ["chips", "sandwich", "fruit"]),
    Case("peanut butter", "peanut butter", 580...615, not: ["sandwich", "cookie", "cereal", "cracker", "reduced", "snacks", "candies"]),
    Case("tuna salad", "tuna & salad", 70...215, not: ["sandwich", "macaroni"]),
    Case("apple pie", "pie & apple", 225...320, not: ["filling", "mcdonald", "burger king", "frozen"]),
    Case("cooked pasta", "^pasta", 120...180, not: ["dry", "with ", "sauce", "gluten"]),
    Case("potato salad", "potato & salad", 100...180, not: ["dressing"]),
    Case("quinoa", "quinoa", 110...150, not: ["uncooked", "flour", "puffed", "pasta"]),
    Case("vegetable egg roll", "egg roll", 190...280, not: ["wrappers", "pork", "shrimp", "chicken", "beef"]),
    Case("cooked carrots", "^carrots", 30...90, not: ["raw", "unprepared", "canned", "glazed"]),
    Case("pork carnitas", "carnitas", 260...280),
    Case("steamed white rice", "^rice, white", 120...155, not: ["raw", "dry", "uncooked", "wild"]),
    Case("brownie", "^cookie & brownie", 375...470, not: ["dry", "reduced", "sugar free"]),
    Case("soba noodles", "soba", 95...105, not: ["dry"]),
    Case("samosa", "samosa", 300...320),
    Case("palak paneer", "palak", 95...110),
    Case("tabbouleh", "tabbouleh", 120...135),
    Case("latte", "^coffee, latte", 28...60, not: ["flavored", "non-dairy"]),
    Case("mayonnaise", "^mayonnaise | ^salad dressing, mayonnaise", 600...720, not: ["light", "fat-free", "reduced", "low ", "imitation", "tofu", "sandwich", "with ,"]),
    Case("chicken curry", "^chicken curry", 90...125, not: ["rice"]),
    Case("strawberries", "^strawberr & raw", 28...38),
    Case("orange chicken", "chicken & orange", 255...270),
    Case("tomato soup", "^soup, tomato", 15...80, not: ["condensed", "dry", "beef", "noodle", "rice"]),
    Case("oatmeal", "^oatmeal | ^cereals, oats", 55...130, not: ["dry"]),
    Case("salsa", "salsa", 25...45, not: ["dip", "chips", "queso"]),
    Case("chicken biryani", "biryani & chicken", 95...150),
    Case("edamame", "edamame", 115...145, not: ["unprepared"]),
    Case("cheese pizza", "^pizza & cheese", 230...310, not: ["meat", "pepperoni", "vegetable", "fruit", "unprepared"]),
    Case("avocado", "^avocado", 118...210, not: ["dressing"]),
    Case("almonds", "^almonds | ^nuts, almonds", 565...630, not: ["honey", "paste", "flavored"]),
    Case("coleslaw", "coleslaw", 110...180, not: ["dressing", "kfc", "popeyes", "denny", "cracker", "applebee"]),
    Case("chocolate chip cookie", "^cookie & chocolate chip", 440...510, not: ["dry", "dough", "lower fat", "sandwich", "dietary"]),
    Case("baked salmon", "^fish, salmon", 139...290, not: ["raw", "smoked", "canned", "cake", "liver", "dried", "kippered"]),
    Case("cooked bok choy", "^cabbage & bok choy | pak", 10...40, not: ["raw"]),
    Case("guacamole", "guacamole", 90...200),
    Case("ketchup", "^ketchup | ^catsup", 95...120),
    Case("burger king whopper", "whopper", 220...270, not: ["jr", "double"]),
    Case("grilled chicken breast", "^chicken breast | ^chicken, broiler & breast", 135...210, not: ["sliced", "fried", ", raw", "stewed", "coated"]),
    Case("whole milk", "^milk & whole", 58...66, not: ["dry", "evaporated", "buttermilk", "chocolate"]),
    Case("roasted brussels sprouts", "^brussels", 35...70, not: ["raw", "unprepared"]),
    Case("banana", "^banana & raw", 80...100),
    Case("tofu", "^tofu", 55...150, not: ["dried", "soup", "fermented", "fried", "vegetables", "yogurt"]),
]

@Test(arguments: [("tuned", tunedCases), ("held back", heldBackCases)])
private func searchFindsTheRightFood(half: String, cases: [Case]) {
    var firstHits = 0, topFiveHits = 0, misses: [String] = []
    for item in cases {
        let found = FoodDatabase.bundled.search(item.query, limit: 5)
        if let first = found.first, item.accepts(first) { firstHits += 1 } else { misses.append("\(item.query): \(found.first?.name ?? "nothing")") }
        if found.contains(where: item.accepts) { topFiveHits += 1 }
    }
    #expect(Double(firstHits) >= 0.95 * Double(cases.count), "\(half): \(misses)")
    #expect(Double(topFiveHits) >= 0.98 * Double(cases.count), "\(half): \(misses)")
}

@Test func bundledFoodsLoad() {
    #expect(FoodDatabase.bundled.foods.count > 13_000)
    #expect(FoodDatabase.bundled.food(id: 171_477)?.name == "Chicken, broilers or fryers, breast, meat only, cooked, roasted")
    #expect(FoodDatabase.bundled.food(id: -1) == nil)
}

@Test func nonsenseFindsNothing() {
    for query in ["zzqqxx", "", "  ", "!?", "with"] { #expect(FoodDatabase.bundled.search(query).isEmpty) }
    #expect(FoodDatabase.bundled.search("rice", limit: 0).isEmpty)
}

@Test func unknownWordsDoNotSpoilASearch() {
    #expect(FoodDatabase.bundled.search("zzqqxx hummus").first == FoodDatabase.bundled.search("hummus").first)
}

@Test func scoresFallFromOne() {
    let scores = FoodDatabase.bundled.rankedSearch("chicken curry", limit: 20).map(\.score)
    #expect(scores.count == 20)
    #expect(scores.first == 1)
    #expect(scores == scores.sorted(by: >))
}

@Test(arguments: [
    ("garbanzo beans", "chickpeas"), ("coriander", "cilantro"), ("aubergine", "eggplant"), ("courgette", "zucchini"),
    ("scallions", "green onions"), ("prawns", "shrimp"), ("fries", "french fries"), ("natural yoghurt", "natural yogurt"),
    ("capsicum", "bell pepper"), ("pak choi", "bok choy"), ("catsup", "ketchup"), ("coke", "cola"),
])
func synonymsFindTheSameFood(word: String, other: String) {
    #expect(FoodDatabase.bundled.search(word).first == FoodDatabase.bundled.search(other).first)
}

private func food(_ id: Int, _ name: String, kcal: Double = 100, protein: Double = 2) -> Food {
    Food(id: id, name: name, source: "sr", per100: Nutrients(kcal: kcal, protein: protein, carbs: 10, fat: 1), portionName: nil, portionGrams: nil)
}

private func order(_ query: String, _ names: [String]) -> [String] {
    FoodDatabase(foods: names.enumerated().map { food($0, $1) }).search(query).map(\.name)
}

@Test func roastedMeansBakedOrCookedBeforeFriedAndRaw() {
    let names = ["Turnips, raw", "Turnips, fried", "Turnips, boiled", "Turnips, cooked", "Turnips, baked", "Turnips, roasted"]
    #expect(order("roasted turnips", names) == names.reversed())
}

@Test func friedStaysApartFromBaked() {
    #expect(order("fried turnips", ["Turnips, baked", "Turnips, raw", "Turnips, fried"]) == ["Turnips, fried", "Turnips, baked", "Turnips, raw"])
}

@Test func rawWinsOnlyWhenAskedOrUsual() {
    let grain = FoodDatabase(foods: [food(1, "Millet, raw", kcal: 378, protein: 11), food(2, "Millet, cooked", kcal: 119, protein: 3.5)])
    #expect(grain.search("millet").first?.id == 2)
    #expect(grain.search("raw millet").first?.id == 1)
    #expect(order("plums", ["Plums, stewed", "Plums, raw"]).first == "Plums, raw")
}

@Test func brandsLoseUnlessAskedFor() {
    let names = ["ACMEFOODS, coleslaw", "Coleslaw, with raisins"]
    #expect(order("coleslaw", names).first == "Coleslaw, with raisins")
    #expect(order("acmefoods coleslaw", names).first == "ACMEFOODS, coleslaw")
}

@Test func aWordAfterWithoutIsNotInTheFood() {
    #expect(order("rice with meat", ["Rice, without meat", "Rice, with meat"]).first == "Rice, with meat")
}

@Test func searchIsFast() {
    _ = FoodDatabase.bundled
    let clock = ContinuousClock()
    let times = (tunedCases + heldBackCases).map { item in clock.measure { _ = FoodDatabase.bundled.search(item.query) } }.sorted()
    #expect(times[times.count / 2] < .milliseconds(20))
}

/// USDA rows picked by reading the table: what a person means by the plain word.
@Test(arguments: [
    ("zucchini", "Squash, summer, zucchini"), ("pizza", "Pizza, cheese"), ("pizza slice", "Pizza, cheese"), ("2 slices of pizza", "Pizza, cheese"),
    ("salad", "Lettuce, salad"), ("cake", "Cake or cupcake, NFS"), ("birthday cake", "Cake or cupcake, NFS"), ("peas", "Peas, green"),
    ("toast", "Bread, white, toasted"), ("meatballs", "Meatballs, NS"), ("parmesan", "Cheese, parmesan"), ("spaghetti", "Pasta, cooked"),
    ("flour", "Wheat flour, white"), ("chocolate", "Candies, milk chocolate"), ("cocoa", "Hot chocolate / cocoa"), ("bun", "Roll, white, hamburger bun"),
    ("veal", "Veal, chop"), ("vegetables", "Vegetables, mixed"),
])
func aPlainWordFindsThePlainFood(query: String, start: String) {
    #expect(FoodDatabase.bundled.search(query).first?.name.hasPrefix(start) == true)
}

/// The plain meaning gives way when more words follow.
@Test(arguments: [
    ("pizza sauce", "Sauce, pizza"), ("french toast", "French toast"), ("zucchini bread", "Bread, zucchini"), ("hot chocolate", "Hot chocolate"),
    ("veggie burger", "Veggie burger"), ("chicken parmesan", "Restaurant, Italian, chicken parmesan"),
])
func aPlainWordKeepsItsDishes(query: String, start: String) {
    #expect(FoodDatabase.bundled.search(query).first?.name.hasPrefix(start) == true)
}

@Test func cookedPeasAreNearTheTop() {
    #expect(FoodDatabase.bundled.search("peas", limit: 5).contains { $0.name.hasPrefix("Green peas") && $0.name.contains("cooked") })
}

@Test(arguments: ["shepherd's pie", "McDonald's french fries", "Wendy's chicken nuggets", "Reese's peanut butter cups"])
func curlyQuotesMatchStraightOnes(query: String) {
    let curly = query.replacingOccurrences(of: "'", with: "\u{2019}")
    #expect(FoodDatabase.bundled.search(curly) == FoodDatabase.bundled.search(query))
    #expect(FoodDatabase.bundled.search("\u{201C}\(curly)\u{201D}").first == FoodDatabase.bundled.search(query).first)
}

@Test(arguments: [
    ("taco without cheese", "taco", ["taco, cheese", ", cheese"]), ("coffee without sugar", "coffee", ["with sugar"]),
    ("coffee no sugar", "coffee", ["with sugar"]), ("coffee with no sugar", "coffee", ["with sugar"]),
    ("salad without dressing", "salad", ["salad dressing"]), ("burger without cheese", "hamburger", ["with cheese"]),
    ("burger no cheese or bacon", "hamburger", ["with cheese", "with bacon"]), ("pasta without sauce", "pasta", ["with sauce", "cream sauce"]),
    ("toast no peanut butter", "bread", ["peanut"]),
])
func deniedWordsAreNotInTheHits(query: String, food: String, bans: [String]) {
    let names = FoodDatabase.bundled.search(query, limit: 5).map { $0.name.lowercased() }
    #expect(names.first?.contains(food) == true)
    #expect(!names.contains { name in bans.contains(where: name.contains) }, "\(names)")
}

@Test func denyingEndsWhereTheNextFoodStarts() {
    #expect(FoodDatabase.bundled.search("no sugar ice cream").first?.name == "Ice cream, NFS")
    #expect(FoodDatabase.bundled.search("no sugar added ice cream").first?.name == "Ice cream, NFS")
    #expect(FoodDatabase.bundled.search("rice, cooked without salt, white").first?.name.hasPrefix("Rice, white") == true)
    #expect(order("stew without beans with carrots", ["Stew, beans", "Stew, carrots"]).first == "Stew, carrots")
}

@Test(arguments: [
    ("turkey sandwiches", "turkey sandwich"), ("ham sandwiches", "ham sandwich"), ("cookies", "cookie"), ("apple pies", "apple pie"),
    ("fruit smoothies", "fruit smoothie"), ("squashes", "squash"), ("knishes", "knish"), ("relishes", "relish"), ("veggies", "veggie"),
    ("radishes", "radish"), ("peaches", "peach"), ("quiches", "quiche"), ("cherries", "cherry"), ("lunch boxes", "lunch box"),
])
func pluralsFindTheSameFood(plural: String, singular: String) {
    #expect(FoodDatabase.bundled.search(plural).first == FoodDatabase.bundled.search(singular).first)
}

@Test func pluralsFindSomething() {
    for word in ["squashes", "knishes", "relishes", "veggies"] { #expect(!FoodDatabase.bundled.search(word).isEmpty) }
    #expect(FoodDatabase.bundled.search("turkey sandwiches").first?.name.hasPrefix("Turkey sandwich") == true)
    #expect(FoodDatabase.bundled.search("cookies").first?.name == "Cookie, NFS")
}

@Test(arguments: [
    ("2 eggs", "eggs"), ("2 pancakes", "pancakes"), ("12 oz steak", "steak"), ("100g chicken breast", "chicken breast"),
    ("chicken breast 200 g", "chicken breast"), ("1/2 avocado", "avocado"), ("1 1/2 cups rice", "rice"), ("2.5 bagels", "bagels"),
])
func countsAreNotFoodWords(query: String, food: String) {
    #expect(FoodDatabase.bundled.search(query) == FoodDatabase.bundled.search(food))
}

@Test func numbersThatNameTheFoodStay() {
    #expect(FoodDatabase.bundled.search("2% milk").first?.name == "Milk, reduced fat (2%)")
    #expect(FoodDatabase.bundled.search("80/20 ground beef").first?.name.contains("80% lean meat / 20% fat") == true)
    #expect(FoodDatabase.bundled.search("93/7 ground turkey").first?.name.contains("93% lean, 7% fat") == true)
}

@Test func aMissingWordLowersTheScore() throws {
    let database = FoodDatabase(foods: [food(1, "Hummus"), food(2, "Oil, cold pressed")])
    #expect(try #require(database.rankedSearch("hummus").first).score == 1)
    #expect(try #require(database.rankedSearch("large hummus").first).score == 1)
    let partial = try #require(database.rankedSearch("zzqqxx hummus").first)
    #expect(partial.food.id == 1 && partial.score < 0.6)
    // Only "cold" is known, and it names no food.
    #expect(database.search("cold zzqqxx").isEmpty)
}

@Test(arguments: [
    ("cold brew", "Coffee"), ("dr pepper", "Soft drink, pepper type"), ("butter chicken", "Chicken curry"), ("penne vodka", "Pasta with sauce"),
    ("apple crisp", "Crisp, apple"), ("peach crisp", "Crisp, peach"), ("crisps", "Potato chips"), ("salted crisps", "Potato chips"),
])
func namesUsdaWordsAnotherWay(query: String, start: String) {
    #expect(FoodDatabase.bundled.search(query).first?.name.hasPrefix(start) == true)
}

@Test func crispLettuceIsLettuce() {
    #expect(FoodDatabase.bundled.search("crisp lettuce").first?.name.hasPrefix("Lettuce") == true)
}

@Test func oneFrenchFryIsStillAFry() {
    #expect(FoodDatabase.bundled.search("french fry") == FoodDatabase.bundled.search("french fries"))
}

/// Values read from the USDA files.
@Test func bundledFoodsKeepWhatUsdaMeasured() throws {
    func food(_ id: Int) throws -> Food { try #require(FoodDatabase.bundled.food(id: id)) }
    #expect(try food(2_644_285).per100.fiber == 6.69) // canned black beans, by the newer fiber method
    #expect(try food(2_346_401).per100.fiber == nil) // raw russet potato, where that method counts starch
    #expect(try food(2_727_569).per100.carbs == 0) // raw chicken breast, -0.428 by difference
    #expect(try food(2_758_989).per100.sugar == 10.7) // peanut butter, all of it sucrose
    #expect(try food(2_346_411).portionName == "1.0 reference serving")
    #expect(!FoodDatabase.bundled.foods.contains { $0.per100.carbs < 0 || $0.portionName?.contains("RACC") == true })
}

@Test func addingKeepsUnknownApartFromZero() {
    let known = Nutrients(kcal: 10, protein: 1, carbs: 1, fat: 0, fiber: 2)
    let unknown = Nutrients(kcal: 5, protein: 0, carbs: 1, fat: 0)
    for sum in [known + unknown, unknown + known, known + unknown + known] {
        #expect(sum.partial == [.fiber])
    }
    #expect((known + unknown).fiber == 2)
    #expect((unknown + unknown).fiber == nil)
    #expect((unknown + unknown).partial.isEmpty)
    #expect((known + known).partial.isEmpty)
    #expect((known + unknown).scaled(by: 2).partial == [.fiber])
    #expect((known + unknown).scaled(by: 2).fiber == 4)
}

@Test func zeroStartsASumWithoutTouchingIt() {
    let known = Nutrients(kcal: 10, protein: 1, carbs: 1, fat: 0, fiber: 2)
    #expect([known].reduce(.zero, +) == known)
    #expect(known + .zero == known)
}
