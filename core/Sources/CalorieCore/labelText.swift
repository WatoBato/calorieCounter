import Foundation

extension LabelReading {
    /// The figures on a panel, by the names used in `unsure`.
    public enum Figure: String, CaseIterable, Sendable {
        case servingAmount, kcal, protein, carbs, fat, fiber, sugar, saturatedFat, sodiumMg
    }

    /// No figures yet, for a panel that the user types in.
    public init(basis: Basis) { self.init(basis: basis, unsure: []) }

    public subscript(figure: Figure) -> Double? {
        get { self[keyPath: Self.path(figure)] }
        set { self[keyPath: Self.path(figure)] = newValue }
    }

    private static func path(_ figure: Figure) -> WritableKeyPath<LabelReading, Double?> {
        switch figure {
        case .servingAmount: \.servingAmount
        case .kcal: \.kcal
        case .protein: \.protein
        case .carbs: \.carbs
        case .fat: \.fat
        case .fiber: \.fiber
        case .sugar: \.sugar
        case .saturatedFat: \.saturatedFat
        case .sodiumMg: \.sodiumMg
        }
    }
}

/// Turns the lines of text on a photo into a `LabelReading`, without the internet.
public enum LabelText {
    /// One line of text and its box, in shares of the photo. `y` is the top left corner and grows downwards.
    public struct Line: Equatable, Sendable {
        public var text: String
        public var x, y, width, height: Double
        /// How far the line drops for each unit it runs to the right, when the photo is at an angle.
        public var slope: Double
        /// 0 to 1.
        public var confidence: Double

        public init(_ text: String, x: Double, y: Double, width: Double, height: Double, slope: Double = 0, confidence: Double = 1) {
            self.text = text
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.slope = slope
            self.confidence = confidence
        }
    }

    /// Nil when the lines hold no nutrition panel. Prefers the column per 100 g or ml, as `LabelReader` does.
    public static func reading(_ lines: [Line]) -> LabelReading? {
        Panel(rows(lines).map(Row.init)).reading
    }

    /// Puts lines that stand side by side together, left to right, then sorts the rows from top to bottom.
    private static func rows(_ lines: [Line]) -> [[Line]] {
        let bySlope = lines.sorted { $0.slope < $1.slope }
        var half = lines.reduce(0) { $0 + $1.width } / 2
        let slope = bySlope.first { half -= $0.width; return half <= 0 }?.slope ?? 0
        func middle(_ line: Line) -> Double { line.y + line.height / 2 - slope * line.x }

        var rows: [[Line]] = []
        for line in lines.sorted(by: { $0.x < $1.x }) {
            /// How far the line sits from where the row leads to. On a round pack the slope changes along the row.
            func distance(_ row: [Line]) -> Double {
                let last = row.last!
                let slope = (last.slope * last.width + line.slope * line.width) / (last.width + line.width)
                return abs(last.y + last.height / 2 + last.slope * last.width + slope * (line.x - last.x - last.width) - line.y - line.height / 2)
            }
            let near = rows.indices.filter { index in
                let last = rows[index].last!
                return last.x + last.width <= line.x + 0.02 && distance(rows[index]) <= 0.6 * max(last.height, line.height)
            }
            if let nearest = near.min(by: { distance(rows[$0]) < distance(rows[$1]) }) { rows[nearest].append(line) } else { rows.append([line]) }
        }
        return rows.sorted { middle($0[0]) < middle($1[0]) }
    }
}

// MARK: Words and numbers

/// What a word on the panel stands for.
private enum Name: Equatable {
    case figure(LabelReading.Figure), salt
    /// Something printed that we don't keep. Its numbers are its own.
    case other
    /// Words that say nothing.
    case filler

    /// Lower case, without accents and spaces. English, German, French, Spanish, Italian, some Dutch and Portuguese.
    static let words: [(name: Name, words: [[Character]])] = [
        (.figure(.kcal), "calories energy energie brennwert energiewert energetique energetico energia calorias kalorien"),
        (.figure(.fat), """
            fat fats totalfat fett fettgehalt matieresgrasses lipides graisses grasas grasa grasastotales grassi grassitotali vet vetten \
            lipidos gordura gorduras
            """),
        (.figure(.saturatedFat), """
            saturatedfat satfat saturated saturates saturees satures acidesgrassatures gesattigtefettsauren gesattigte gesfettsauren gesattfettsauren \
            saturadas saturados saturada grasassaturadas acidosgrasossaturados acidigrassisaturi grassisaturi saturi verzadigde verzadigdevetzuren \
            verzadigdvet
            """),
        (.figure(.carbs), """
            carbohydrate carbohydrates totalcarbohydrate totalcarbohydrates totalcarb totalcarbs carbs carb kohlenhydrate glucides \
            carbohidratos hidratosdecarbono hidratos carboidrati koolhydraten carboidratos
            """),
        (.figure(.sugar), "sugar sugars totalsugar totalsugars zucker sucres azucar azucares azucarestotales zuccheri suikers acucares"),
        (.figure(.fiber), """
            fiber fibre dietaryfiber dietaryfibre ballaststoffe fibres fibresalimentaires fibra fibraalimentaria fibraalimentare fibradietetica \
            fibrealimentari vezels voedingsvezel voedingsvezels
            """),
        (.figure(.protein), "protein proteins eiweiss eiweiß eiweib proteines proteinas proteine eiwitten eiwit"),
        (.figure(.sodiumMg), "sodium natrium sodio"),
        (.salt, "salt salz sel sal sale zout"),
        (.figure(.servingAmount), """
            servingsize servsize portion portionsgrosse portionsgroße tailledelaportion porcion tamanodelaporcion tamanoporracion racion porzione \
            portie porcao dose
            """),
        (.other, """
            transfat trans acidesgrastrans transfettsauren grasastrans polyunsaturatedfat polyunsaturates polyunsaturated monounsaturatedfat monounsaturates \
            monounsaturated unsaturated ungesattigte einfachungesattigtefettsauren mehrfachungesattigtefettsauren monoinsatures polyinsatures insatures \
            monoinsaturadas poliinsaturadas insaturadas monoinsaturi polinsaturi insaturi caloriesfromfat fatcalories addedsugar addedsugars sucresajoutes \
            azucaresanadidos zugesetzterzucker includes inclus sugaralcohol sugaralcohols polyols polyole polioli polialcoholes mehrwertigealkohole \
            starch starke amidon almidon amido solublefiber insolublefiber cholesterol cholesterin colesterol colesterolo vitamin vitamine vitamina \
            calcium kalzium calcio iron eisen hierro ferro potassium kalium potasio potassio magnesium magnesio phosphorus phosphor zinc folate \
            folicacid niacin riboflavin thiamin omega lactose laktose alcohol alkohol
            """),
        (.filler, "perserving amountperserving servingspercontainer servings caloriesperserving"),
    ].map { ($0, $1.split(separator: " ").map(Array.init)) }
}

private enum Unit { case kcal, kj, grams, milligrams, millilitres, percent, other }

private struct Amount {
    /// As printed, with a point for the decimals.
    var digits: String
    var unit: Unit?
    /// "kJ" or "kcal" printed before the number.
    var unitBefore: Unit?
    var center: Double
    var isClear: Bool

    var value: Double { Double(digits) ?? 0 }
}

/// A "per 100 g" or "100 ml" heading.
private struct Hundred {
    var center: Double
    var isLiquid: Bool
    /// Has the "per".
    var isNamed: Bool
    /// Its place among the headings of the row, and how many there are.
    var column, columns: Int
}

/// One row of the photo as names and amounts, left to right.
private struct Row {
    enum Token {
        case name(Name, Range<Int>), amount(Amount)

        var amount: Amount? { if case .amount(let amount) = self { amount } else { nil } }
    }

    var tokens: [Token] = []
    /// Lower case, without accents.
    var text = ""
    /// As printed.
    var printed: [Character] = []
    var hundred: Hundred?

    init(_ lines: [LabelText.Line]) {
        var letters: [Character] = [], centers: [Double] = [], isClear: [Bool] = []
        for line in lines {
            for (index, character) in line.text.enumerated() {
                printed.append(character)
                letters.append(Self.plain(character))
                centers.append(line.x + line.width * (Double(index) + 0.5) / Double(line.text.count))
                isClear.append(line.confidence >= 0.4)
            }
            printed.append("\n")
            letters.append("\n")
            centers.append(line.x + line.width)
            isClear.append(true)
        }
        Self.mendDigits(&letters, printed)
        text = String(letters)

        func offsets(_ range: Range<String.Index>) -> Range<Int> {
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            return start..<start + text.distance(from: range.lowerBound, to: range.upperBound)
        }
        func center(_ range: Range<Int>) -> Double { (centers[range.lowerBound] + centers[range.upperBound - 1]) / 2 }

        var found: [(at: Int, token: Token)] = []
        if let match = text.firstMatch(of: /(?:\b(per|pro|pour|por|par|je|auf)|[\/\n]|^)[ \/]*(100 ?(g|q|ml)(?![a-z0-9])|1009(?=\n))/) {
            func headings(_ text: Substring) -> Int { text.matches(of: /\b(?:per|pro|pour|por|par|je)\b/).count }
            let before = headings(text[..<match.range.lowerBound])
            hundred = Hundred(
                center: center(offsets(match.2.startIndex..<match.2.endIndex)), isLiquid: match.3 == "ml", isNamed: match.1 != nil,
                column: before, columns: before + 1 + headings(text[match.range.upperBound...]))
            for index in offsets(match.range) { letters[index] = "\n" }
            text = String(letters)
        }
        // A unit before it, the number, the unit after it.
        let numbers = #/
            (?: (kcal|kj) [^a-z0-9]{0,3} )?
            ( [0-9]{1,2} \x20 [0-9]{3} (?= \x20? k[jc] ) | [0-9]+ (?: \x20? [.,] \x20? [0-9]+ )* ) \x20?
            ( (?: kca[a-z]? | cal | kj? | gr? | q | mg | mq | mcg | ug | µg | μg | ml | cl | oz | fl ) (?![a-z]) | % )?
            /#
        for match in text.matches(of: numbers) {
            let range = offsets(match.2.startIndex..<match.2.endIndex), all = offsets(match.range)
            let unit = match.3.map { Self.unit($0) }
            found.append((range.lowerBound, .amount(Amount(
                digits: Self.decimal(String(match.2), unit: unit), unit: unit, unitBefore: match.1.map { Self.unit($0) },
                center: center(range), isClear: isClear[range.lowerBound]))))
            for index in all { letters[index] = "\n" }
        }
        tokens = (found + Self.names(in: letters, printed)).sorted { $0.at < $1.at }.map(\.token)
    }

    private static func plain(_ character: Character) -> Character {
        let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        return folded.count == 1 ? folded.first! : character
    }

    /// Text recognition mixes up 0 and O, and 1, I and l.
    private static func mendDigits(_ letters: inout [Character], _ printed: [Character]) {
        for index in letters.indices {
            let rest = String(letters[(index + 1)...].prefix(12))
            if startsWord(index, letters, printed), let digit: Character = ["o": "0", "i": "1", "l": "1", "|": "1"][letters[index]] {
                let endsNumber = letters[index] == "o" && index > 0 && letters[index - 1].isNumber && rest.first?.isLetter != true
                let startsNumber = rest.prefixMatch(of: /[oil|]?(?:[0-9]|(?:[.,] ?[0-9oil|]{1,2})? ?(?:mcg|mg|g|q|kcal|kj|ml|%)(?![a-z]))/) != nil
                if endsNumber || startsNumber { letters[index] = digit }
            } else if index > 1, letters[index - 1].isLetter, letters[index - 2].isLetter, let letter: Character = ["0": "o", "1": "l"][letters[index]],
                      rest.prefixMatch(of: /(?! ?(?:mcg|mg|g|kcal|kj|ml|%)(?![a-z]))(?:[a-z]| [a-z0-9])/) != nil {
                letters[index] = letter
            }
        }
    }

    /// Also true at the F of "TotalFat", where a space got lost.
    private static func startsWord(_ index: Int, _ letters: [Character], _ printed: [Character]) -> Bool {
        index == 0 || !letters[index - 1].isLetter || printed[index].isUppercase && printed[index - 1].isLowercase
    }

    private static func unit(_ text: Substring) -> Unit {
        switch text {
        case "kj", "k": .kj
        case "g", "gr", "q": .grams
        case "mg", "mq": .milligrams
        case "ml", "cl": .millilitres
        case "%": .percent
        case "oz", "fl", "mcg", "ug", "µg", "μg": .other
        default: .kcal
        }
    }

    /// "1,5" is one and a half, "1,046 kJ" is a thousand and forty-six.
    private static func decimal(_ text: String, unit: Unit?) -> String {
        let parts = text.split { !$0.isNumber }.map(String.init)
        guard parts.count > 1 else { return parts.joined() }
        let isThousands = parts.last!.count == 3 && parts[0] != "0" && unit != .grams
        return isThousands ? parts.joined() : parts.dropLast().joined() + "." + parts.last!
    }

    /// Finds the names, also when letters are wrong and spaces are lost.
    private static func names(in text: [Character], _ printed: [Character]) -> [(at: Int, token: Token)] {
        // Letters only. A number or the end of a line stays as a break that no name can cross.
        var letters: [Character] = [], places: [Int] = [], starts: [Bool] = []
        for (index, character) in text.enumerated() where character.isLetter || character == "\n" {
            letters.append(character)
            places.append(index)
            starts.append(startsWord(index, text, printed))
        }
        func isWordEnd(_ end: Int) -> Bool { end == letters.count || starts[end] || letters[end] == "\n" }

        var found: [(name: Name, range: Range<Int>, score: Int)] = []
        for (name, words) in Name.words {
            for word in words {
                // The fewest changes that turn the word into some stretch of the text, for every place where the stretch can end.
                var row = Array(repeating: (changes: 0, start: 0), count: letters.count + 1)
                for index in row.indices { row[index].start = index }
                for (count, letter) in word.enumerated() {
                    var corner = row[0]
                    row[0] = (count + 1, 0)
                    for index in letters.indices {
                        let cost = letters[index] == "\n" ? 99 : 1
                        var next = (changes: corner.changes + (letters[index] == letter ? 0 : cost), start: corner.start)
                        corner = row[index + 1]
                        if corner.changes + 1 < next.changes { next = (corner.changes + 1, corner.start) }
                        if row[index].changes + cost < next.changes { next = (row[index].changes + cost, row[index].start) }
                        row[index + 1] = next
                    }
                }
                // Short words must stand alone, and be right: "sal" is part of many words.
                let isShort = word.count < 6
                for (end, match) in row.enumerated() where match.changes <= (isShort ? 0 : word.count / 5) && match.start < end {
                    guard starts[match.start] || !isShort && (match.changes == 0 || word.count > 9), !isShort || isWordEnd(end) else { continue }
                    found.append((name, match.start..<end, word.count - 3 * match.changes))
                }
            }
        }
        var kept: [(name: Name, range: Range<Int>, score: Int)] = []
        for match in found.sorted(by: { $0.score > $1.score }) where !kept.contains(where: { $0.range.overlaps(match.range) }) { kept.append(match) }
        return kept.filter { $0.name != .filler }.map { match in
            let place = places[match.range.lowerBound]..<places[match.range.upperBound - 1] + 1
            return (place.lowerBound, .name(match.name, place))
        }
    }
}

// MARK: The panel

private struct Panel {
    struct Entry {
        let name: Name
        var row: Int
        /// A number without a name in the row above.
        var above: Amount?
        var amounts: [Amount] = []
    }

    private var entries: [Entry] = []
    private var loose: (amount: Amount, row: Int)?
    private var serving: Amount?
    private var servingText: String?
    private var hundred: Hundred?
    /// European panels print kilojoules, and leave fiber out of the carbohydrates.
    private let isEuropean: Bool
    private var printsUnits = false
    /// Middles of the columns, when there is more than one, and which one to read.
    private var columns: [Double] = []
    private var column = 0

    init(_ rows: [Row]) {
        isEuropean = rows.contains { $0.tokens.contains { ($0.amount?.unit ?? $0.amount?.unitBefore) == .kj } }
        for (index, row) in rows.enumerated() {
            let hasFigures = entries.contains { $0.name != .figure(.servingAmount) && !$0.amounts.isEmpty }
            // The adult's daily needs at the foot of the panel.
            if hasFigures, row.text.contains(/8[., ]?400 ?kj|2[., ]?000 ?k?cal|calories\W+2[., ]?000|per gram/) { break }
            read(row, index)
            guard !hasFigures else { continue }
            // Next to "100 g", "100 ml" is for the food as prepared.
            if let found = row.hundred, isEuropean || found.isNamed || !entries.contains(where: { $0.name == .figure(.servingAmount) }),
               !found.isLiquid || hundred?.isLiquid != false { hundred = found }
            if row.hundred != nil || row.text.contains(/\b(?:per|pro|pour|por|par|je) ?[0-9]/) {
                let heading = row.tokens.prefix { if case .name(let name, _) = $0 { name == .figure(.servingAmount) } else { true } }
                serving = serving ?? Self.weight(heading.compactMap(\.amount).filter { $0.value != 100 })
            }
        }
        let sizes = entries.filter { $0.name == .figure(.servingAmount) }.flatMap(\.amounts)
        serving = Self.weight(sizes) ?? serving

        let grams = entries.filter { ![.figure(.servingAmount), .figure(.kcal), .figure(.sodiumMg), .other].contains($0.name) }.compactMap(\.amounts.first)
        printsUnits = grams.filter { $0.unit != nil }.count * 2 > grams.count
        findColumns()
    }

    private mutating func read(_ row: Row, _ index: Int) {
        for token in row.tokens {
            switch token {
            case .name(let name, let range):
                if name == .figure(.servingAmount), servingText == nil {
                    let rest = String(row.printed[range.upperBound...])
                    servingText = rest.prefixMatch(of: /[ :\n]*([0-9(][^)\n]*\)?)/).map { String($0.1) }
                }
                // The same word again in another language, or energy in kJ and then in kcal.
                if let last = entries.last, last.name == name, last.amounts.isEmpty || name == .figure(.kcal) {
                    entries[entries.count - 1].row = index
                } else {
                    entries.append(Entry(name: name, row: index, above: loose?.row == index - 1 ? loose?.amount : nil))
                }
            case .amount(let amount):
                guard amount.unit != .percent, let last = entries.last else { continue }
                let isCalories = last.name == .figure(.kcal) && (amount.unit ?? amount.unitBefore) == .kcal
                if last.row == index || last.row == index - 1 && (last.amounts.isEmpty || isCalories) {
                    entries[entries.count - 1].amounts.append(amount)
                } else {
                    loose = (amount, index)
                }
            }
        }
    }

    private static func weight(_ amounts: [Amount]) -> Amount? {
        amounts.first { $0.unit == .grams && $0.value > 0 } ?? amounts.first { $0.unit == .millilitres && $0.value > 0 }
    }

    private mutating func findColumns() {
        let lists = entries.filter { $0.name != .figure(.servingAmount) && $0.name != .other }.map(usable).filter { $0.count > 1 }
        let sameCount = Dictionary(grouping: lists, by: \.count).max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }
        guard let sameCount, sameCount.value.count > 2 else { return }
        columns = (0..<sameCount.key).map { index in sameCount.value.map { $0[index].center }.sorted()[sameCount.value.count / 2] }
        if let hundred {
            let nearest = columns.indices.min { abs(columns[$0] - hundred.center) < abs(columns[$1] - hundred.center) }!
            column = hundred.columns == columns.count ? hundred.column : nearest
        }
    }

    /// The amounts of an entry in the unit it needs, one for each column.
    private func usable(_ entry: Entry) -> [Amount] {
        guard entry.name == .figure(.kcal) else {
            return entry.amounts.filter { $0.unit == nil || $0.unit == .grams || $0.unit == .milligrams }
        }
        func printed(_ unit: Unit) -> [Amount] { entry.amounts.filter { ($0.unit ?? $0.unitBefore) == unit } }
        let calories = entry.amounts.filter { $0.unit == .kcal }
        if !calories.isEmpty { return calories }
        let bare = entry.amounts.filter { $0.unit == nil }
        // "1046/250": kilojoules, then calories.
        let pairs = zip(bare, bare.dropFirst()).filter { (3.9...4.5).contains($0.value / max(1, $1.value)) }.map(\.1)
        if !pairs.isEmpty { return pairs }
        if !printed(.kcal).isEmpty { return printed(.kcal) }
        // Calories in large print can seem to stand higher than the word.
        guard isEuropean else { return bare.isEmpty ? entry.above.map { [$0] } ?? [] : bare }
        return printed(.kj).map { amount in
            var amount = amount
            amount.digits = String((amount.value / 4.184).rounded())
            return amount
        }
    }

    /// The amount in the column that we read.
    private func amount(_ name: Name) -> Amount? {
        for entry in entries where entry.name == name {
            let amounts = usable(entry)
            if columns.isEmpty { if let first = amounts.first { return first } else { continue } }
            if amounts.count == columns.count { return amounts[column] }
            func distance(_ amount: Amount, _ index: Int) -> Double { abs(amount.center - columns[index]) }
            if let near = amounts.min(by: { distance($0, column) < distance($1, column) }),
               columns.indices.allSatisfy({ distance(near, column) <= distance(near, $0) }) { return near }
        }
        return nil
    }

    // MARK: Making sense of it

    /// What an amount in grams can stand for, and how far-fetched that is. A "g" can be read as a 9, and a comma can get lost.
    private func meanings(_ name: Name) -> [(grams: Double, doubt: Double)] {
        guard let amount = amount(name) else { return [] }
        let digits = amount.digits
        if amount.unit == .milligrams { return [(amount.value / 1000, amount.isClear ? 0 : 0.1)] }
        if digits.count > 1, digits.hasPrefix("0"), !digits.contains(".") { return [(Double("0." + digits.dropFirst())!, 0.1)] }
        var meanings = [(text: digits, doubt: amount.isClear ? 0 : 0.1)]
        if amount.unit == nil, printsUnits, digits.count > 1, digits.hasSuffix("9") {
            if digits.dropLast().hasSuffix(".") { meanings[0].doubt = 0.1 } else { meanings = [(digits, 1.5), (String(digits.dropLast()), 1)] }
        }
        return meanings.flatMap { text, doubt in
            let value = Double(text)!
            // Panels for one serving print whole grams, and halves as in 1.5 g.
            let canLackComma = text.count > 1 && !text.contains(".") && (isEuropean || hundred != nil || text.hasSuffix("5"))
            return [(value, doubt)] + (canLackComma ? [(value / 10, doubt + 1)] : [])
        }
    }

    var reading: LabelReading? {
        var reading = LabelReading(basis: hundred.map { $0.isLiquid ? .per100ml : .per100g } ?? (serving == nil && isEuropean ? .per100g : .serving))
        reading.servingAmount = serving?.value
        reading.servingText = servingText ?? serving.map { "\($0.value.formatted()) \($0.unit == .grams ? "g" : "ml")" }
        let size = reading.basis == .serving ? serving?.value ?? .infinity : 100
        func set(_ figure: LabelReading.Figure, _ value: Double?, isSure: Bool) {
            reading[figure] = value
            if value != nil, !isSure { reading.unsure.append(figure.rawValue) }
        }

        let energy = amount(.figure(.kcal))
        let fiber = meanings(.figure(.fiber))
        func fits(_ protein: Double, _ carbs: Double, _ fat: Double) -> Bool {
            guard let energy else { return true }
            let sum = 4 * protein + 4 * carbs + 9 * fat, fiber = fiber.first?.grams ?? 0
            return energy.value >= 0.8 * (sum - 4 * min(fiber, carbs)) - 12 && energy.value <= 1.2 * (sum + 2 * fiber) + 12
        }

        // The likeliest macros that fit the calories and the weight.
        let macros: [LabelReading.Figure] = [.protein, .carbs, .fat]
        let choices = macros.map { figure in meanings(.figure(figure)).map(Optional.some) }.map { $0.isEmpty ? [nil] : $0 }
        let isWhole = !choices.contains { $0[0] == nil }
        var best: (macros: [(grams: Double, doubt: Double)?], doubt: Double, fits: Bool)?
        for protein in choices[0] {
            for carbs in choices[1] {
                for fat in choices[2] {
                    let picks = [protein, carbs, fat], grams = picks.map { $0?.grams ?? 0 }
                    let fits = grams.reduce(0, +) <= size * 1.05 + 1.5 && (!isWhole || fits(grams[0], grams[1], grams[2]))
                    let doubt = picks.reduce(fits ? 0 : 2.5) { $0 + ($1?.doubt ?? 0) }
                    if doubt < best?.doubt ?? .infinity { best = (picks, doubt, fits) }
                }
            }
        }
        guard let best else { return nil }
        for (figure, found) in zip(macros, best.macros) { set(figure, found?.grams, isSure: best.fits && found?.doubt == 0) }

        var isEnergySure = best.fits && energy?.isClear == true
        if let energy, columns.isEmpty, let joules = entries.first(where: { $0.name == .figure(.kcal) })?.amounts.first(where: { $0.unit == .kj }) {
            isEnergySure = isEnergySure && abs(joules.value / 4.184 - energy.value) <= 0.06 * energy.value + 2
        }
        set(.kcal, energy?.value, isSure: isEnergySure)

        /// Takes the likeliest meaning that is no more than the whole it belongs to.
        func setPart(_ figure: LabelReading.Figure, _ meanings: [(grams: Double, doubt: Double)], of whole: Double?) {
            let found = meanings.filter { $0.grams <= (whole ?? size) + 0.5 }.min { $0.doubt < $1.doubt }
            set(figure, (found ?? meanings.first)?.grams, isSure: whole != nil && found?.doubt == 0)
        }
        setPart(.sugar, meanings(.figure(.sugar)), of: reading.carbs)
        setPart(.saturatedFat, meanings(.figure(.saturatedFat)), of: reading.fat)
        let rest = size - (reading.protein ?? 0) - (reading.fat ?? 0) - (isEuropean ? reading.carbs ?? 0 : 0)
        setPart(.fiber, fiber, of: max(0, rest) + 0.05 * size)

        if let sodium = amount(.figure(.sodiumMg)) {
            let isMilligrams = sodium.unit == .milligrams || sodium.unit == nil && sodium.value > 10
            let mg = sodium.value * (isMilligrams ? 1 : 1000)
            set(.sodiumMg, mg, isSure: sodium.isClear && mg <= 40 * size)
        } else if let salt = meanings(.salt).min(by: { $0.doubt < $1.doubt }) {
            set(.sodiumMg, salt.grams * 1000 / 2.5, isSure: salt.doubt == 0 && salt.grams <= 0.1 * size)
        }

        // One figure alone can stand on any sign or menu.
        return [reading.kcal, reading.protein, reading.carbs, reading.fat].compactMap { $0 }.count > 1 ? reading : nil
    }
}
