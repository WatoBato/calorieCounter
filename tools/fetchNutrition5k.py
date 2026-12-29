"""Draws the Nutrition5k samples used in the accuracy study and downloads their images.

Nutrition5k (Thames et al., CVPR 2021) is licensed CC BY 4.0:
https://github.com/google-research-datasets/Nutrition5k
Keep the output folder out of the repo.

Output:
  metadata/               dish tables and split lists, as published
  devSet/manifest.json    40 dishes from the official train depth split, for tuning
  tuneSet/manifest.json   120 more dishes from the train split, for choosing between variants
  testSet/manifest.json   200 dishes from the official test depth split, for scoring only
  samplingReport.json     counts for each step
Image paths in a manifest are relative to its folder. In depth images 10,000 units = 1 m.

Usage: python3 tools/fetchNutrition5k.py <outputFolder>
"""
import base64
import csv
import hashlib
import json
import os
import statistics
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

bucketUrl = "https://storage.googleapis.com/nutrition5k_dataset/nutrition5k_dataset/"
listUrl = "https://storage.googleapis.com/storage/v1/b/nutrition5k_dataset/o"
overheadPath = "imagery/realsense_overhead/"
dishFiles = ["dish_metadata_cafe1.csv", "dish_metadata_cafe2.csv"]
sampleSets = [
    {"name": "devSet", "splitFile": "depth_train_ids.txt", "size": 40, "seed": "calorieStudyDev1"},
    {"name": "tuneSet", "splitFile": "depth_train_ids.txt", "size": 120, "seed": "calorieStudyTune1"},
    {"name": "testSet", "splitFile": "depth_test_ids.txt", "size": 200, "seed": "calorieStudyTest1"},
]
imageNames = ["rgb.png", "depth_raw.png"]

minGrams = 10
maxKcalPerGram = 9.2  # pure fat is about 9
sumTolerance = 0.01  # share of the total, with a floor of 1 kcal


def fetch(url):
    for attempt in range(5):
        try:
            with urllib.request.urlopen(url, timeout=60) as reply:
                return reply.read()
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
            if attempt == 4 or getattr(error, "code", 500) in (400, 401, 403, 404):
                raise
            time.sleep(2 ** attempt)


def writeFile(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".part", "wb") as file:
        file.write(data)
    os.replace(path + ".part", path)


def writeJson(path, value):
    writeFile(path, (json.dumps(value, indent=1) + "\n").encode())


def listImages():
    """Maps "<dish>/<file>" to its size and MD5 for every overhead image in the bucket."""
    prefix = "nutrition5k_dataset/" + overheadPath
    query = {"prefix": prefix, "fields": "nextPageToken,items(name,size,md5Hash)"}
    images = {}
    while True:
        page = json.loads(fetch(listUrl + "?" + urllib.parse.urlencode(query)))
        for item in page.get("items", []):
            images[item["name"][len(prefix):]] = (int(item["size"]), item["md5Hash"])
        if "nextPageToken" not in page:
            return images
        query["pageToken"] = page["nextPageToken"]


def readDishes(paths):
    dishes = {}
    for path in paths:
        with open(path, newline="") as file:
            for row in csv.reader(file):
                # id, kcal, grams, fat, carbs, protein, then 7 fields per ingredient:
                # id, name, grams, kcal, fat, carbs, protein
                kcal, grams, fat, carbs, protein = map(float, row[1:6])
                ingredients = [{"name": row[i + 1], "grams": round(float(row[i + 2]), 3),
                                "kcal": round(float(row[i + 3]), 3)} for i in range(6, len(row), 7)]
                dishes[row[0]] = {"kcal": round(kcal, 3), "grams": round(grams, 3), "protein": round(protein, 3),
                                  "carbs": round(carbs, 3), "fat": round(fat, 3), "ingredients": ingredients}
    return dishes


def hasImages(dishId, images):
    return all(images.get(f"{dishId}/{name}", (0, ""))[0] > 0 for name in imageNames)


def caloriesAddUp(dish):
    itemSum = sum(item["kcal"] for item in dish["ingredients"])
    return abs(itemSum - dish["kcal"]) <= max(1, sumTolerance * dish["kcal"])


def draw(ids, size, seed):
    """Random draw that any language can repeat: sort by SHA-256 of "seed:id", take the first ones."""
    return sorted(ids, key=lambda dishId: hashlib.sha256(f"{seed}:{dishId}".encode()).hexdigest())[:size]


def summarize(ids, dishes):
    summary = {"dishes": len(ids)}
    for field in ("kcal", "grams"):
        values = [dishes[dishId][field] for dishId in ids]
        summary[field] = {"mean": round(statistics.mean(values), 1), "median": round(statistics.median(values), 1),
                          "min": round(min(values), 1), "max": round(max(values), 1)}
    return summary


def downloadImage(job):
    name, path, md5 = job
    if os.path.exists(path):
        with open(path, "rb") as file:
            if md5Of(file.read()) == md5:
                return
    data = fetch(bucketUrl + overheadPath + name)
    if md5Of(data) != md5:
        raise ValueError(f"{name}: checksum does not match the bucket's")
    writeFile(path, data)


def md5Of(data):
    return base64.b64encode(hashlib.md5(data).digest()).decode()


def main(outputFolder):
    metadataFolder = os.path.join(outputFolder, "metadata")
    for name in dishFiles:
        writeFile(os.path.join(metadataFolder, name), fetch(bucketUrl + "metadata/" + name))
    for sampleSet in sampleSets:
        name = sampleSet["splitFile"]
        writeFile(os.path.join(metadataFolder, name), fetch(bucketUrl + "dish_ids/splits/" + name))

    dishes = readDishes([os.path.join(metadataFolder, name) for name in dishFiles])
    images = listImages()
    # A dish leaves at the first rule it fails, in this order.
    rules = [
        ("noMetadata", lambda dishId: dishId in dishes),
        ("noImage", lambda dishId: hasImages(dishId, images)),
        ("zeroKcal", lambda dishId: dishes[dishId]["kcal"] > 0),
        ("under10Grams", lambda dishId: dishes[dishId]["grams"] >= minGrams),
        ("caloriesDoNotAddUp", lambda dishId: caloriesAddUp(dishes[dishId])),
        ("over9.2KcalPerGram", lambda dishId: dishes[dishId]["kcal"] <= maxKcalPerGram * dishes[dishId]["grams"]),
    ]

    report = {}
    jobs = []
    for sampleSet in sampleSets:
        with open(os.path.join(metadataFolder, sampleSet["splitFile"])) as file:
            pool = sorted(set(file.read().split()))
        entry = {"splitFile": sampleSet["splitFile"], "seed": sampleSet["seed"], "inSplit": len(pool), "dropped": {}}
        for rule, passes in rules:
            dropped = [dishId for dishId in pool if not passes(dishId)]
            pool = [dishId for dishId in pool if passes(dishId)]
            entry["dropped"][rule] = dropped
        chosen = draw(pool, sampleSet["size"], sampleSet["seed"])
        entry["eligible"] = summarize(pool, dishes)
        entry["sample"] = summarize(chosen, dishes)
        report[sampleSet["name"]] = entry

        folder = os.path.join(outputFolder, sampleSet["name"])
        manifest = []
        for dishId in chosen:
            for name in imageNames:
                key = f"{dishId}/{name}"
                jobs.append((key, os.path.join(folder, "images", dishId, name), images[key][1]))
            manifest.append({"id": dishId, "image": f"images/{dishId}/rgb.png",
                             "depth": f"images/{dishId}/depth_raw.png", **dishes[dishId]})
        writeJson(os.path.join(folder, "manifest.json"), manifest)

        print(f"{sampleSet['name']}: {entry['inSplit']} in split")
        for rule, dropped in entry["dropped"].items():
            print(f"  {rule}: -{len(dropped)}")
        print(f"  eligible: {entry['eligible']}\n  sample: {entry['sample']}")

    writeJson(os.path.join(outputFolder, "samplingReport.json"), report)
    with ThreadPoolExecutor(8) as workers:
        list(workers.map(downloadImage, jobs))
    print(f"{len(jobs)} images in place, checksums match")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
