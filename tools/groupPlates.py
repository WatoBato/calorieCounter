"""Groups Nutrition5k dishes that are likely scans of one plate as food was added to it.

The dataset scans a plate after each item. A dish id holds the scan time in seconds. Two dishes share a
plate when their scans are within 30 minutes and one ingredient list (with weights) holds the other.

Usage: python3 tools/groupPlates.py <manifest.json> <plates.json>
"""
import json
import sys

maxGapSeconds = 30 * 60


def holds(large, small):
    """True when every ingredient of `small` is in `large` at no less weight."""
    grams = {}
    for item in large:
        grams[item["name"]] = grams.get(item["name"], 0) + item["grams"]
    return all(grams.get(item["name"], -1) >= item["grams"] - 0.5 for item in small)


def groupPlates(dishes):
    plate = {dish["id"]: dish["id"] for dish in dishes}

    def root(dishId):
        while plate[dishId] != dishId:
            dishId = plate[dishId]
        return dishId

    ordered = sorted(dishes, key=lambda dish: dish["id"])
    for i, first in enumerate(ordered):
        for second in ordered[i + 1:]:
            if int(second["id"].split("_")[1]) - int(first["id"].split("_")[1]) > maxGapSeconds:
                break
            if holds(second["ingredients"], first["ingredients"]) or holds(first["ingredients"], second["ingredients"]):
                plate[root(second["id"])] = root(first["id"])
    return {dish["id"]: root(dish["id"]) for dish in dishes}


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as file:
        plates = groupPlates(json.load(file))
    with open(sys.argv[2], "w", encoding="utf-8") as file:
        json.dump(plates, file, indent=1)
    print(f"{len(plates)} dishes on {len(set(plates.values()))} plates")
