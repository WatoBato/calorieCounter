"""Builds the compact food table that ships with the app.

Input: a folder holding the unzipped USDA FoodData Central JSON files
(SR Legacy, Foundation and Survey/FNDDS). USDA publishes them in the public domain (CC0).
Output: foods.json, one row per food, values per 100 g.

Usage: python3 tools/buildFoodDatabase.py <usdaFolder> <outputFile>
"""
import glob
import json
import sys

# USDA nutrient number -> our field. Energy is handled apart, since Foundation foods use other numbers.
nutrientFields = {
    "203": "protein", "204": "fat", "205": "carbs", "291": "fiber", "269": "sugar",
    "606": "saturatedFat", "605": "transFat", "601": "cholesterol", "307": "sodium",
    "306": "potassium", "301": "calcium", "303": "iron", "328": "vitaminD",
}
fieldOrder = ["kcal", "protein", "carbs", "fat", "fiber", "sugar", "saturatedFat", "transFat",
              "cholesterol", "sodium", "potassium", "calcium", "iron", "vitaminD"]
sugarNumbers = ["210", "211", "212", "213", "214"]  # sucrose, glucose, fructose, lactose, maltose
energyNumbers = ["208", "958", "957"]  # kcal, then Atwater specific, then Atwater general
sourceNames = {"SR Legacy": "sr", "Foundation": "foundation", "Survey (FNDDS)": "survey"}


def readFood(food):
    amounts = {}
    for entry in food.get("foodNutrients", []):
        number = str(entry.get("nutrient", {}).get("number"))
        amount = entry.get("amount")
        if amount is None:
            continue
        if number == "269.3":  # Foundation files list total sugars (NLEA) under this number
            number = "269"
        amounts.setdefault(number, amount)
    if "269" not in amounts and all(n in amounts for n in sugarNumbers):
        amounts["269"] = sum(amounts[n] for n in sugarNumbers) + amounts.get("287", 0)  # 287: galactose
    # Carbs are what is left after water, protein, fat and ash, so in raw meat they can come out just under 0.
    if "205" in amounts:
        amounts["205"] = max(0, amounts["205"])
    # Some Foundation foods list fiber only by the newer method, 293. In raw potato that counts starch
    # that cooking makes digestible, so leave fiber unknown when it is most of the carbs.
    if "293" in amounts and amounts["293"] <= amounts.get("205", 0) / 2:
        amounts.setdefault("291", amounts["293"])
    kcal = next((amounts[n] for n in energyNumbers if n in amounts), None)
    protein, carbs, fat = (amounts.get(n) for n in ("203", "205", "204"))
    if kcal is None and None not in (protein, carbs, fat):
        kcal = 4 * protein + 4 * carbs + 9 * fat
    if kcal is None or None in (protein, carbs, fat):
        return None
    values = {"kcal": kcal}
    for number, field in nutrientFields.items():
        values[field] = amounts.get(number)
    portion = None
    for option in sorted(food.get("foodPortions", []), key=lambda p: p.get("sequenceNumber", 99)):
        grams = option.get("gramWeight") or 0
        unit = (option.get("measureUnit") or {}).get("name", "")
        unit = {"undetermined": "", "RACC": "reference serving"}.get(unit, unit)  # RACC: the legal reference amount
        text = option.get("portionDescription") or " ".join(
            str(part) for part in (option.get("amount"), unit, option.get("modifier")) if part)
        if grams > 0 and text and "not specified" not in text:
            portion = [text.strip(), round(grams, 1)]
            break
    return {
        "id": food["fdcId"], "name": food["description"], "source": sourceNames[food["dataType"]],
        "per100": [None if values[f] is None else round(values[f], 3) for f in fieldOrder], "portion": portion,
    }


def main(folder, outputFile):
    foods, skipped = [], 0
    for path in sorted(glob.glob(f"{folder}/*.json")):
        with open(path) as handle:
            data = json.load(handle)
        for food in next(iter(data.values())):
            row = readFood(food)
            if row is None:
                skipped += 1
            else:
                foods.append(row)
    foods.sort(key=lambda f: f["id"])
    with open(outputFile, "w") as handle:
        handle.write('{"fields":' + json.dumps(fieldOrder) + ',"foods":[\n')
        handle.write(",\n".join(json.dumps(
            [f["id"], f["name"], f["source"], f["per100"], f["portion"]], ensure_ascii=False, separators=(",", ":")) for f in foods))
        handle.write("\n]}\n")
    print(f"wrote {len(foods)} foods, skipped {skipped} without full energy and macros")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
