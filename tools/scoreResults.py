"""Scores a photo calorie estimator against known dishes.

Input: JSON lines files, one run per line:
  {"id", "arm", "truth": {"kcal", "grams", "protein", "carbs", "fat"}, "estimate": {same keys},
   "low": kcal, "high": kcal, "confidence": 0-1, "error": null or text, "ingredientCount": optional}
Output, in the --out folder: scores.json, scores.md and SVG figures.

Usage: python3 tools/scoreResults.py <results.jsonl>... --out <folder> [--reference "name=percent"]...
"""
import argparse
import itertools
import json
import math
import os
import re
from xml.sax.saxutils import escape

import numpy as np

nutrients = ["kcal", "grams", "protein", "carbs", "fat"]
nutrientTitles = {"kcal": "Energy (kcal)", "grams": "Weight (g)", "protein": "Protein (g)",
                  "carbs": "Carbs (g)", "fat": "Fat (g)"}
baselineArm = "predictMean"
percentErrorFloor = 50  # kcal; percent errors mean little on smaller dishes
defaultDraws = 10_000
defaultSeed = 20_260_101
chunkSize = 1_000
ingredientGroups = [("1", 1, 1), ("2-5", 2, 5), ("6 or more", 6, math.inf)]


# Loading

def isNumber(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def loadResults(paths):
    """Returns {arm: {id: row}}. Stops on doubled runs or on truth that differs between arms."""
    arms, truths = {}, {}
    for path in paths:
        with open(path, encoding="utf-8") as handle:
            for number, line in enumerate(handle, 1):
                if not line.strip():
                    continue
                where = f"{path}:{number}"
                try:
                    row = json.loads(line)
                    dishId, arm, truth = row["id"], row["arm"], row["truth"]
                except (ValueError, KeyError, TypeError) as problem:
                    raise ValueError(f"{where}: bad row ({problem!r})") from None
                if arm == baselineArm:
                    raise ValueError(f"{where}: the arm name {baselineArm} is taken")
                if not isNumber(truth.get("kcal")):
                    raise ValueError(f"{where}: no true kcal")
                if dishId in arms.setdefault(arm, {}):
                    raise ValueError(f"{where}: second run of dish {dishId} in arm {arm}")
                if truths.setdefault(dishId, truth) != truth:
                    raise ValueError(f"{where}: truth for dish {dishId} differs between arms")
                arms[arm][dishId] = row
    if not arms:
        raise ValueError("no results found")
    return arms


def baselineRows(arms):
    """Guesses each dish as the mean of all the other dishes."""
    dishes = {dishId: row for rows in arms.values() for dishId, row in rows.items()}
    guesses = {dishId: {} for dishId in dishes}
    for nutrient in nutrients:
        known = {dishId: row["truth"][nutrient] for dishId, row in dishes.items()
                 if isNumber(row["truth"].get(nutrient))}
        total = sum(known.values())
        for dishId, value in known.items():
            if len(known) > 1:
                guesses[dishId][nutrient] = (total - value) / (len(known) - 1)
    return {dishId: {**{key: row[key] for key in ("ingredientCount", "plate") if key in row},
                     "id": dishId, "arm": baselineArm, "truth": row["truth"],
                     "estimate": guesses[dishId], "error": None}
            for dishId, row in dishes.items()}


def readEstimate(row, nutrient):
    """The estimate, or None for a failed run."""
    if row.get("error"):
        return None
    value = (row.get("estimate") or {}).get(nutrient)
    return float(value) if isNumber(value) else None


# Statistics. Each works on a counts matrix: one row per draw, one column per dish, holding how often
# the draw picked the dish. A row of ones gives the plain figure, so both share the same code.

def countChunks(n, draws, seed, plates=None):
    """With `plates` (one label per dish), draws whole plates, so repeat photos of a plate stay together."""
    rng = np.random.default_rng(seed)
    plateOf = np.arange(n) if plates is None else np.unique(plates, return_inverse=True)[1]
    count = plateOf.max() + 1
    for start in range(0, draws, chunkSize):
        yield rng.multinomial(count, np.full(count, 1 / count), size=min(chunkSize, draws - start)).astype(float)[:, plateOf]


def platesOf(rows):
    """Plate labels when every row has one, else None."""
    labels = [row.get("plate") for row in rows]
    return labels if labels and None not in labels else None


def divide(top, bottom):
    with np.errstate(divide="ignore", invalid="ignore"):
        return np.where(bottom > 0, top / bottom, np.nan)


def weightedMean(counts, values):
    return divide(counts @ values, counts.sum(axis=1))


def weightedMedian(counts, values):
    if len(values) == 0:
        return np.full(len(counts), np.nan)
    order = np.argsort(values)
    running = np.cumsum(counts[:, order], axis=1)
    total = running[:, -1:]
    lower = values[order][np.argmax(running >= (total + 1) // 2, axis=1)]
    upper = values[order][np.argmax(running >= total // 2 + 1, axis=1)]
    return np.where(total[:, 0] > 0, (lower + upper) / 2, np.nan)


def weightedRanks(counts, values):
    """Rank of each dish within each draw; ties share the mean rank."""
    distinct, group = np.unique(values, return_inverse=True)
    sizes = np.zeros((len(counts), len(distinct)))
    for column, target in enumerate(group):
        sizes[:, target] += counts[:, column]
    return (np.cumsum(sizes, axis=1) - sizes + (sizes + 1) / 2)[:, group]


def weightedCorrelation(counts, x, y):
    n = counts.sum(axis=1, keepdims=True)
    x = np.broadcast_to(x, counts.shape)
    y = np.broadcast_to(y, counts.shape)
    dx = x - (counts * x).sum(axis=1, keepdims=True) / n
    dy = y - (counts * y).sum(axis=1, keepdims=True) / n
    xx, yy = (counts * dx * dx).sum(axis=1), (counts * dy * dy).sum(axis=1)
    tiny = 1e-12 * (1 + (x * x).max() * (y * y).max())
    product = np.where(xx * yy > tiny, xx * yy, 0)
    return divide((counts * dx * dy).sum(axis=1), np.sqrt(product))


def computeStats(counts, truth, estimate, usePercent, low, high, isKcal, correlate):
    n = counts.shape[1]
    error = estimate - truth
    size = np.abs(error)
    share = 100 * size[usePercent] / truth[usePercent]
    stats = {
        "meanTruth": weightedMean(counts, truth),
        "meanEstimate": weightedMean(counts, estimate),
        "mae": weightedMean(counts, size),
        "maePercent": 100 * divide(counts @ size, counts @ truth),
        "mape": weightedMean(counts[:, usePercent], share),
        "medianApe": weightedMedian(counts[:, usePercent], share),
        "bias": weightedMean(counts, error),
    }
    if n > 1:
        spread = (counts * (error - stats["bias"][:, None]) ** 2).sum(axis=1)
        deviation = np.sqrt(spread / (n - 1))
        stats["limitLow"] = stats["bias"] - 1.96 * deviation
        stats["limitHigh"] = stats["bias"] + 1.96 * deviation
    for percent in (10, 20, 25):
        stats[f"within{percent}Percent"] = 100 * weightedMean(counts, size <= percent / 100 * truth + 1e-9)
    if isKcal:
        stats["within50Kcal"] = 100 * weightedMean(counts, size <= 50 + 1e-9)
    if correlate and n > 2:
        stats["pearson"] = weightedCorrelation(counts, truth, estimate)
        stats["spearman"] = weightedCorrelation(
            counts, weightedRanks(counts, truth), weightedRanks(counts, estimate))
    if isKcal and low is not None:
        hasRange = low <= high  # false for a missing range (nan)
        held = (low <= truth) & (truth <= high)
        stats["rangeCoverage"] = 100 * weightedMean(counts[:, hasRange], held[hasRange])
        stats["rangeWidth"] = weightedMean(counts[:, hasRange], (high - low)[hasRange])
    return stats


statNames = ["meanTruth", "meanEstimate", "mae", "maePercent", "mape", "medianApe", "bias", "limitLow", "limitHigh",
             "within10Percent", "within20Percent", "within25Percent", "within50Kcal", "pearson", "spearman",
             "rangeCoverage", "rangeWidth"]


def clean(value):
    return float(value) if np.isfinite(value) else None


def interval(values):
    values = values[np.isfinite(values)]
    return [float(edge) for edge in np.quantile(values, [0.025, 0.975])] if len(values) else None


def withIntervals(function, n, draws, seed, plates=None):
    """Runs function(counts) on the plain data and on every draw. Returns {name: {"value", "ci"}}."""
    plain = function(np.ones((1, n)))
    chunks = [function(counts) for counts in countChunks(n, draws, seed, plates)] if n > 1 else []
    result = {}
    for name, value in plain.items():
        point = clean(value[0])
        drawn = np.concatenate([chunk[name] for chunk in chunks]) if chunks else np.array([])
        result[name] = {"value": point, "ci": interval(drawn) if point is not None else None}
    return result


def measure(rows, nutrient, draws=defaultDraws, seed=defaultSeed, failuresAsZero=False, correlate=True):
    """All figures for one arm and nutrient. `rows` are the runs of one arm."""
    known = [row for row in rows if isNumber(row["truth"].get(nutrient))]
    estimates = [readEstimate(row, nutrient) for row in known]
    failed = sum(value is None for value in estimates)
    kept = [(row, 0.0 if value is None else value) for row, value in zip(known, estimates)
            if failuresAsZero or value is not None]
    result = {"attempted": len(known), "failed": failed, "n": len(kept), "noTruth": len(rows) - len(known)}
    empty = {"value": None, "ci": None}
    if not kept:
        return {**result, "underFloor": 0, "zeroTruth": 0, "ranges": 0, **dict.fromkeys(statNames, empty)}
    truth = np.array([row["truth"][nutrient] for row, _ in kept], dtype=float)
    kcal = np.array([row["truth"]["kcal"] for row, _ in kept], dtype=float)
    estimate = np.array([value for _, value in kept])
    low, high = (np.array([row[key] if isNumber(row.get(key)) and not row.get("error") else np.nan
                           for row, _ in kept], dtype=float) for key in ("low", "high"))
    usePercent = (kcal >= percentErrorFloor) & (truth > 0)
    result["underFloor"] = int((kcal < percentErrorFloor).sum())
    result["zeroTruth"] = int(((kcal >= percentErrorFloor) & (truth <= 0)).sum())
    result["ranges"] = int((low <= high).sum()) if nutrient == "kcal" else 0
    stats = withIntervals(
        lambda counts: computeStats(counts, truth, estimate, usePercent, low, high, nutrient == "kcal", correlate),
        len(kept), draws, seed, platesOf([row for row, _ in kept]))
    return {**result, **{name: stats.get(name, empty) for name in statNames}}


def permutationTest(differences, draws=defaultDraws, seed=defaultSeed, plates=None):
    """Two-sided sign-flip test of a zero mean. Tries every flip when there are few enough.
    With `plates`, all dishes of a plate flip together."""
    differences = np.asarray(differences, dtype=float)
    if plates is not None:
        differences = np.bincount(np.unique(plates, return_inverse=True)[1], weights=differences)
    n = len(differences)
    edge = abs(differences.sum()) - 1e-9 * (1 + np.abs(differences).sum())
    if 2 ** n <= draws:
        signs = np.array(list(itertools.product((-1, 1), repeat=n)))
        return float(np.mean(np.abs(signs @ differences) >= edge)), "exact"
    rng = np.random.default_rng(seed)
    hits = 0
    for start in range(0, draws, chunkSize):
        signs = rng.integers(0, 2, size=(min(chunkSize, draws - start), n)) * 2 - 1
        hits += int((np.abs(signs @ differences) >= edge).sum())
    return (hits + 1) / (draws + 1), "sampled"


def compareArms(rowsA, rowsB, nutrient, draws=defaultDraws, seed=defaultSeed, failuresAsZero=False):
    """MAE of A minus MAE of B on the dishes both ran. Below zero, A is closer to the truth."""
    errorsA, errorsB, used = [], [], []
    for dishId in rowsA:
        if dishId not in rowsB or not isNumber(rowsA[dishId]["truth"].get(nutrient)):
            continue
        truth = rowsA[dishId]["truth"][nutrient]
        pair = [readEstimate(rows[dishId], nutrient) for rows in (rowsA, rowsB)]
        if failuresAsZero:
            pair = [0.0 if value is None else value for value in pair]
        if None not in pair:
            errorsA.append(abs(pair[0] - truth))
            errorsB.append(abs(pair[1] - truth))
            used.append(rowsA[dishId])
    n = len(errorsA)
    if n == 0:
        return {"n": 0, "maeA": None, "maeB": None, "difference": {"value": None, "ci": None},
                "pValue": None, "test": None}
    differences = np.array(errorsA) - np.array(errorsB)
    stats = withIntervals(lambda counts: {"difference": weightedMean(counts, differences)}, n, draws, seed, platesOf(used))
    pValue, test = permutationTest(differences, draws, seed, platesOf(used))
    return {"n": n, "maeA": float(np.mean(errorsA)), "maeB": float(np.mean(errorsB)), **stats,
            "pValue": pValue, "test": test}


def portionGroups(arms):
    """Cuts all dishes into thirds by true kcal. Every arm uses the same cuts."""
    kcal = {dishId: row["truth"]["kcal"] for rows in arms.values() for dishId, row in rows.items()}
    first, second = (float(cut) for cut in np.quantile(list(kcal.values()), [1 / 3, 2 / 3]))
    names = [f"up to {first:.0f} kcal", f"{first:.0f} to {second:.0f} kcal", f"over {second:.0f} kcal"]
    return [(names[0], {d for d, value in kcal.items() if value <= first}),
            (names[1], {d for d, value in kcal.items() if first < value <= second}),
            (names[2], {d for d, value in kcal.items() if value > second})]


def ingredientSplit(arms):
    counts = {dishId: row["ingredientCount"] for rows in arms.values() for dishId, row in rows.items()
              if isNumber(row.get("ingredientCount"))}
    return [(name, {d for d, count in counts.items() if low <= count <= high})
            for name, low, high in ingredientGroups] if counts else []


def drawUnit(arms):
    return "plates" if platesOf([row for rows in arms.values() for row in rows.values()]) else "dishes"


def scoreAll(arms, draws=defaultDraws, seed=defaultSeed):
    everyArm = {**arms, baselineArm: baselineRows(arms)}
    dishCount = len(everyArm[baselineArm])
    scores = {
        "settings": {"draws": draws, "seed": seed, "interval": f"95% percentile bootstrap over {drawUnit(arms)}",
                     "percentErrorFloorKcal": percentErrorFloor, "baselineArm": baselineArm},
        "dishes": dishCount, "arms": {}, "comparisons": [], "byPortion": [], "byIngredients": [],
    }
    for arm, rows in everyArm.items():
        runs = list(rows.values())
        # A leave-one-out mean falls as the truth rises, so its correlation is -1 by construction.
        correlate = arm != baselineArm
        scores["arms"][arm] = {
            "notRun": dishCount - len(rows),
            "failedRuns": sum(readEstimate(row, "kcal") is None for row in runs),
            "nutrients": {nutrient: {
                **measure(runs, nutrient, draws, seed, correlate=correlate),
                "failuresAsZero": measure(runs, nutrient, draws, seed, failuresAsZero=True, correlate=False),
            } for nutrient in nutrients},
        }
    for armA, armB in itertools.combinations(everyArm, 2):
        for nutrient in nutrients:
            scores["comparisons"].append({
                "armA": armA, "armB": armB, "nutrient": nutrient,
                **compareArms(everyArm[armA], everyArm[armB], nutrient, draws, seed),
                "failuresAsZero": compareArms(everyArm[armA], everyArm[armB], nutrient, draws, seed, True),
            })
    for key, groups in (("byPortion", portionGroups(arms)), ("byIngredients", ingredientSplit(arms))):
        for name, dishIds in groups:
            scores[key].append({"group": name, "dishes": len(dishIds), "arms": {
                arm: measure([row for dishId, row in rows.items() if dishId in dishIds], "kcal", draws, seed,
                             correlate=arm != baselineArm)
                for arm, rows in everyArm.items()}})
    return scores


# Markdown

def showNumber(value, digits=1):
    if value is None:
        return "–"
    return f"{round(value, digits) + 0.0:,.{digits}f}".replace("-", "−")


def showStat(stat, digits=1, unit="", ci=True):
    if stat["value"] is None:
        return "–"
    text = showNumber(stat["value"], digits) + unit
    if ci and stat["ci"]:
        text += f" ({showNumber(stat['ci'][0], digits)} to {showNumber(stat['ci'][1], digits)})"
    return text


def showP(comparison):
    p = comparison["pValue"]
    return "–" if p is None else "<0.001" if p < 0.001 else f"{p:.3f}"


def table(header, rows, textColumns=1):
    def line(cells):
        return "| " + " | ".join(str(cell).replace("|", "\\|") for cell in cells) + " |"
    return "\n".join([line(header), "|" + "---|" * textColumns + "---:|" * (len(header) - textColumns), *map(line, rows)]) + "\n"


def makeMarkdown(scores):
    arms = scores["arms"]
    settings = scores["settings"]
    parts = [
        "# Scores\n",
        f"{scores['dishes']} dishes. Brackets hold 95% intervals from {settings['draws']:,} bootstrap draws over {settings['interval'].split()[-1]} "
        f"(seed {settings['seed']}). `{baselineArm}` guesses every dish as the mean of the others.\n",
        "## Runs\n",
        table(["Arm", "Scored", "Failed", "Not run"], [
            [arm, data["nutrients"]["kcal"]["attempted"] - data["failedRuns"], data["failedRuns"], data["notRun"]]
            for arm, data in arms.items()]),
        "Failed runs are left out of the tables below, except where a table says it scores them as 0.\n",
    ]
    for nutrient in nutrients:
        data = {arm: entry["nutrients"][nutrient] for arm, entry in arms.items()}
        isKcal = nutrient == "kcal"
        parts += [
            f"## {nutrientTitles[nutrient]}\n",
            table(["Arm", "n", "MAE", "MAE, % of mean truth", "Mean % error", "Median % error", "Left out of % error",
                   "Bias", "95% limits of agreement"], [
                [arm, d["n"], showStat(d["mae"]), showStat(d["maePercent"], unit="%"), showStat(d["mape"], unit="%"),
                 showStat(d["medianApe"], unit="%"), d["underFloor"] + d["zeroTruth"], showStat(d["bias"]),
                 "–" if d["limitLow"]["value"] is None else
                 f"{showNumber(d['limitLow']['value'])} to {showNumber(d['limitHigh']['value'])}"]
                for arm, d in data.items()]),
            table(["Arm", "Within 10%", "Within 20%", "Within 25%", *(["Within 50 kcal"] if isKcal else []),
                   "Pearson r", "Spearman rho"], [
                [arm, *(showStat(d[f"within{p}Percent"], unit="%") for p in (10, 20, 25)),
                 *([showStat(d["within50Kcal"], unit="%")] if isKcal else []),
                 showStat(d["pearson"], 2), showStat(d["spearman"], 2)] for arm, d in data.items()]),
        ]
        if isKcal:
            parts += ["### Low to high range\n", table(
                ["Arm", "Runs with a range", "Truth inside the range", "Mean width, kcal"],
                [[arm, d["ranges"], showStat(d["rangeCoverage"], unit="%"), showStat(d["rangeWidth"])]
                 for arm, d in data.items() if arm != baselineArm])]
    parts += [
        "## Failed runs scored as 0\n",
        table(["Arm", "Failed", "n", "Energy MAE, kcal", "MAE, % of mean truth", "Within 20%"], [
            [arm, z["failed"], z["n"], showStat(z["mae"]), showStat(z["maePercent"], unit="%"),
             showStat(z["within20Percent"], unit="%")]
            for arm, z in ((arm, entry["nutrients"]["kcal"]["failuresAsZero"]) for arm, entry in arms.items())]),
        "## Paired comparisons, energy\n",
        "MAE of A minus MAE of B, on dishes both arms scored. Below zero, A is closer to the truth. "
        "p comes from a paired sign-flip test and is not adjusted for the number of comparisons.\n",
        table(["A", "B", "n", "MAE A", "MAE B", "Difference, kcal", "p", "Difference, failures as 0"], [
            [c["armA"], c["armB"], c["n"], showNumber(c["maeA"]), showNumber(c["maeB"]), showStat(c["difference"]),
             showP(c), showStat(c["failuresAsZero"]["difference"])]
            for c in scores["comparisons"] if c["nutrient"] == "kcal"], textColumns=2),
    ]
    for key, title, column in (("byPortion", "Energy by portion size", "True energy"),
                               ("byIngredients", "Energy by number of ingredients", "Ingredients")):
        if scores[key]:
            parts += [f"## {title}\n", table(
                [column, "Arm", "n", "Failed", "MAE, kcal", "MAE, % of mean truth", "Bias, kcal", "Within 20%"],
                [[group["group"], arm, d["n"], d["failed"], showStat(d["mae"]), showStat(d["maePercent"], unit="%"),
                  showStat(d["bias"]), showStat(d["within20Percent"], unit="%")]
                 for group in scores[key] for arm, d in group["arms"].items()], textColumns=2)]
    parts += [
        "## Notes\n",
        "- MAE, % of mean truth: MAE divided by the mean true value of the same dishes, as in Nutrition5k.\n"
        f"- Percent errors use only dishes of {percentErrorFloor} kcal or more with some of the nutrient in them.\n"
        "- Bias is estimate minus truth. The limits of agreement are bias ± 1.96 SD.\n"
        f"- `{baselineArm}` has no correlation: leaving out the dish itself forces r to −1.\n",
    ]
    return "\n".join(parts)


# Figures. Each SVG carries its own background, so it reads on any page, and follows the reader's light or dark setting.

figureStyle = """
text { font: 13px system-ui, -apple-system, "Segoe UI", sans-serif; fill: #666666; font-variant-numeric: tabular-nums; }
.title { font-size: 16px; font-weight: 600; fill: #191919; }
.value { fill: #191919; }
.surface { fill: #ffffff; stroke: #e7e7e7; }
.grid { stroke: #e7e7e7; }
.axis { stroke: #c2c2c2; }
.reference { stroke: #666666; stroke-width: 1.5; stroke-dasharray: 6 4; }
.leader { stroke: #666666; }
.band { fill: #666666; fill-opacity: 0.1; }
.bar { fill: #257de0; }
.dot { fill: #257de0; stroke: #ffffff; stroke-width: 2; paint-order: stroke; }
.whisker { stroke: #191919; stroke-width: 1.5; }
@media (prefers-color-scheme: dark) {
  text { fill: #9c9c9c; }
  .title, .value { fill: #efefef; }
  .surface { fill: #191919; stroke: #303030; }
  .grid { stroke: #303030; }
  .axis { stroke: #474747; }
  .reference, .leader { stroke: #9c9c9c; }
  .band { fill: #9c9c9c; fill-opacity: 0.14; }
  .bar { fill: #338ced; }
  .dot { fill: #338ced; stroke: #191919; }
  .whisker { stroke: #efefef; }
}
"""


def makeSvg(width, height, title, subtitle, body):
    return "\n".join([
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:g} {height:g}" width="{width:g}" '
        f'height="{height:g}" role="img">',
        f"<title>{escape(title)}</title>", f"<desc>{escape(subtitle)}</desc>", f"<style>{figureStyle}</style>",
        f'<rect class="surface" x="0.5" y="0.5" width="{width - 1:g}" height="{height - 1:g}" rx="8"/>',
        svgText(24, 32, title, "title"), svgText(24, 52, subtitle), *body, "</svg>", ""])


def svgText(x, y, text, style="", anchor="start", extra=""):
    name = f' class="{style}"' if style else ""
    return f'<text{name} x="{x:.1f}" y="{y:.1f}" text-anchor="{anchor}"{extra}>{escape(str(text))}</text>'


def svgLine(x1, y1, x2, y2, style):
    return f'<line class="{style}" x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}"/>'


def niceTicks(low, high, count=5):
    """Round tick values that cover low to high."""
    span = (high - low) or 1
    rough = span / count
    power = 10 ** math.floor(math.log10(rough))
    step = next(factor * power for factor in (1, 2, 2.5, 5, 10) if factor * power >= rough * 0.999)
    first, last = math.floor(low / step + 1e-9), math.ceil(high / step - 1e-9)
    return [index * step for index in range(first, max(last, first + 1) + 1)]


def tickText(value, ticks):
    step = ticks[1] - ticks[0]
    digits = 0 if step >= 1 and step == int(step) else max(1, -math.floor(math.log10(step)))
    return showNumber(value, digits)


def drawScatter(truth, estimate, title, subtitle="", unit="kcal"):
    """Estimate against truth, with the exact-match line and a 20% band."""
    left, top, size = 76, 92, 440
    ticks = niceTicks(0, max([1, *truth, *estimate]))
    floor = min([0, *estimate])  # a negative estimate must still show
    if floor < 0:
        ticks = niceTicks(floor, ticks[-1])
    span = ticks[-1] - ticks[0]

    def x(value): return left + size * (value - ticks[0]) / span
    def y(value): return top + size - size * (value - ticks[0]) / span

    end = ticks[-1]
    corners = [(0, 0), (end / 1.2, end), (end, end), (end, 0.8 * end)]
    body = [line for tick in ticks for line in (
        svgLine(left, y(tick), left + size, y(tick), "grid"),
        svgText(left - 8, y(tick) + 4, tickText(tick, ticks), anchor="end"),
        svgText(x(tick), top + size + 20, tickText(tick, ticks), anchor="middle"))]
    body += [
        '<polygon class="band" points="' + " ".join(f"{x(a):.1f},{y(b):.1f}" for a, b in corners) + '"/>',
        svgLine(left, y(0), left + size, y(0), "axis"), svgLine(x(0), top, x(0), top + size, "axis"),
        svgLine(x(0), y(0), x(end), y(end), "reference"),
        svgText(x(end) + 8, y(end) + 4, "Exact match"), svgText(x(end) + 8, y(0.8 * end) + 4, "20% under"),
        svgText(x(end / 1.2), top - 8, "20% over", anchor="middle"),
        *(f'<circle class="dot" cx="{x(a):.1f}" cy="{y(b):.1f}" r="4"/>' for a, b in zip(truth, estimate)),
        svgText(left + size / 2, top + size + 44, f"Truth, {unit}", anchor="middle"),
        svgText(22, top + size / 2, f"Estimate, {unit}", anchor="middle",
                extra=f' transform="rotate(-90 22 {top + size / 2:g})"'),
    ]
    return makeSvg(left + size + 100, top + size + 64, title, subtitle, body)


def spreadLabels(positions, gap):
    """Moves label heights (sorted, top to bottom) apart until each pair has room."""
    placed = list(positions)
    for _ in range(100):
        for i in range(len(placed) - 1):
            short = gap - (placed[i + 1] - placed[i])
            if short > 0:
                placed[i] -= short / 2
                placed[i + 1] += short / 2
    return placed


def drawBlandAltman(truth, estimate, title, subtitle="", unit="kcal"):
    """Error against the mean of truth and estimate, with bias and 95% limits of agreement."""
    left, top, plotWidth, plotHeight = 76, 80, 520, 380
    truth, estimate = np.asarray(truth, dtype=float), np.asarray(estimate, dtype=float)
    middle, error = (truth + estimate) / 2, estimate - truth
    marks = []
    if len(error):
        marks = [("Bias", float(error.mean()))]
    if len(error) > 1:
        reach = 1.96 * float(error.std(ddof=1))
        marks = [("Upper limit", marks[0][1] + reach), *marks, ("Lower limit", marks[0][1] - reach)]
    heights = [0, *error, *(value for _, value in marks)]
    xTicks = niceTicks(min([0, *middle]), max([1, *middle]))
    yTicks = niceTicks(min(heights), max(heights))

    def x(value): return left + plotWidth * (value - xTicks[0]) / (xTicks[-1] - xTicks[0])
    def y(value): return top + plotHeight - plotHeight * (value - yTicks[0]) / (yTicks[-1] - yTicks[0])

    right, bottom = left + plotWidth, top + plotHeight
    body = [line for tick in yTicks for line in (
        svgLine(left, y(tick), right, y(tick), "axis" if tick == 0 else "grid"),
        svgText(left - 8, y(tick) + 4, tickText(tick, yTicks), anchor="end"))]
    body += [svgText(x(tick), bottom + 20, tickText(tick, xTicks), anchor="middle") for tick in xTicks]
    body += [f'<circle class="dot" cx="{x(a):.1f}" cy="{y(b):.1f}" r="4"/>' for a, b in zip(middle, error)]
    for (name, value), labelY in zip(marks, spreadLabels([y(value) for _, value in marks], 17)):
        body += [svgLine(left, y(value), right, y(value), "reference"),
                 svgLine(right, y(value), right + 12, labelY, "leader"),
                 svgText(right + 16, labelY + 4, f"{name} {showNumber(value, 0 if unit == 'kcal' else 1)}", "value")]
    body += [svgText(left + plotWidth / 2, bottom + 44, f"Mean of truth and estimate, {unit}", anchor="middle"),
             svgText(22, top + plotHeight / 2, f"Estimate minus truth, {unit}", anchor="middle",
                     extra=f' transform="rotate(-90 22 {top + plotHeight / 2:g})"')]
    return makeSvg(right + 150, bottom + 64, title, subtitle, body)


def drawBars(bars, title, subtitle="", references=()):
    """One bar per arm. `bars`: (name, value, low, high), low and high may be None. `references`: (name, value)."""
    letter, row, thickness = 7.2, 40, 20
    references = sorted(references, key=lambda reference: reference[1])
    left = 24 + max(40, letter * max(len(name) for name, *_ in bars)) + 12
    plotWidth = 520
    ticks = niceTicks(0, max([1, *(high if high is not None else value for _, value, _, high in bars),
                              *(value for _, value in references)]))
    top = 76 + 18 * len(references)
    bottom = top + row * len(bars)

    def x(value): return left + plotWidth * value / ticks[-1]

    body = [line for tick in ticks for line in (
        svgLine(x(tick), top, x(tick), bottom, "axis" if tick == 0 else "grid"),
        svgText(x(tick), bottom + 20, f"{tickText(tick, ticks)}%", anchor="middle"))]
    labels = []
    for index, (name, value, low, high) in enumerate(bars):
        center = top + row * (index + 0.5)
        length = x(value) - left
        corner = min(4, length)
        body += [svgText(left - 12, center + 4, name, "value", "end"),
                 f'<path class="bar" d="M{left:.1f},{center - thickness / 2:.1f} h{length - corner:.1f} '
                 f'q{corner:.1f},0 {corner:.1f},{corner:.1f} v{thickness - 2 * corner:.1f} '
                 f'q0,{corner:.1f} {-corner:.1f},{corner:.1f} h{corner - length:.1f} z"/>']
        if low is not None and high is not None:
            body += [svgLine(x(low), center, x(high), center, "whisker"),
                     *(svgLine(x(edge), center - 5, x(edge), center + 5, "whisker") for edge in (low, high))]
        tip = x(max(value, high or 0)) + 8
        text = f"{showNumber(value)}%"
        # The backing keeps the number clear of any reference line behind it.
        labels += [f'<rect class="surface" style="stroke: none" x="{tip - 4:.1f}" y="{center - 9:.1f}" '
                   f'width="{letter * len(text) + 8:.1f}" height="18"/>', svgText(tip, center + 4, text, "value")]
    for index, (name, value) in enumerate(references):
        labelY = top - 12 - 18 * (len(references) - 1 - index)
        text = f"{name} {showNumber(value)}%"
        fits = x(value) + letter * len(text) < left + plotWidth + 90
        body += [svgLine(x(value), labelY + 6, x(value), bottom, "reference"),
                 svgText(x(value) + (6 if fits else -6), labelY + 4, text, anchor="start" if fits else "end")]
    return makeSvg(left + plotWidth + 100, bottom + 40, title, subtitle, body + labels)


# Command line

def armFileName(arm):
    return "".join(part[0].upper() + part[1:] for part in re.split(r"[^A-Za-z0-9]+", arm) if part)


def writeFigures(arms, scores, folder, references):
    names = {arm: armFileName(arm) for arm in arms}
    if len(set(names.values())) < len(names):
        raise ValueError(f"arm names give the same file name: {sorted(names)}")
    for arm, rows in arms.items():
        pairs = [(row["truth"]["kcal"], readEstimate(row, "kcal")) for row in rows.values()]
        drawn = [(truth, estimate) for truth, estimate in pairs if estimate is not None]
        truth, estimate = [a for a, _ in drawn], [b for _, b in drawn]
        subtitle = f"{len(drawn)} dishes; {len(pairs) - len(drawn)} failed runs not drawn"
        for prefix, draw, title in (("scatter", drawScatter, f"Estimated against true energy: {arm}"),
                                    ("blandAltman", drawBlandAltman, f"Error by dish size: {arm}")):
            writeText(os.path.join(folder, f"{prefix}{names[arm]}.svg"), draw(truth, estimate, title, subtitle))
    stats = {arm: data["nutrients"]["kcal"]["maePercent"] for arm, data in scores["arms"].items()}
    bars = [(arm, stat["value"], *(stat["ci"] or (None, None))) for arm, stat in stats.items()
            if stat["value"] is not None]
    if bars:
        writeText(os.path.join(folder, "maeBars.svg"), drawBars(
            bars, "Energy error by arm", "MAE as % of mean true energy; lower is better. Whiskers: 95% interval.",
            references))


def writeText(path, text):
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def readReference(text):
    name, _, value = text.rpartition("=")
    if not name:
        raise argparse.ArgumentTypeError('write it as "name=percent"')
    return name, float(value)


def main():
    parser = argparse.ArgumentParser(description="Score calorie estimates against known dishes.")
    parser.add_argument("files", nargs="+")
    parser.add_argument("--out", required=True, help="folder for scores.json, scores.md and the figures")
    parser.add_argument("--reference", action="append", default=[], type=readReference,
                        help='line on the bar chart, as "name=percent"; repeat for more')
    parser.add_argument("--plates", help="JSON file {dish id: plate id}; intervals then draw plates, not dishes")
    options = parser.parse_args()
    arms = loadResults(options.files)
    if options.plates:
        with open(options.plates, encoding="utf-8") as file:
            plates = json.load(file)
        for rows in arms.values():
            for dishId, row in rows.items():
                row["plate"] = plates[dishId]
    scores = scoreAll(arms)
    os.makedirs(options.out, exist_ok=True)
    writeText(os.path.join(options.out, "scores.json"), json.dumps(scores, indent=2, ensure_ascii=False) + "\n")
    writeText(os.path.join(options.out, "scores.md"), makeMarkdown(scores))
    writeFigures(arms, scores, options.out, options.reference)


if __name__ == "__main__":
    main()
