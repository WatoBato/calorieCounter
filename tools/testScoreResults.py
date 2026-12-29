"""Tests for scoreResults.py. Expected values were worked out by hand; the sums sit beside them.

Run: python3 -m unittest tools/testScoreResults.py
"""
import json
import math
import os
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ElementTree

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import scoreResults as sr

script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "scoreResults.py")
svgSpace = "{http://www.w3.org/2000/svg}"


def makeRow(dishId, arm, truth, estimate, low=None, high=None, error=None, **extra):
    """Grams, protein, carbs and fat are fixed shares of kcal, which keeps their sums easy."""
    def spread(kcal):
        return None if kcal is None else {
            "kcal": kcal, "grams": kcal, "protein": kcal / 10, "carbs": kcal / 10, "fat": kcal / 20}
    return {"id": dishId, "arm": arm, "truth": spread(truth), "estimate": spread(estimate),
            "low": low, "high": high, "confidence": 0.5, "error": error, **extra}


# Absolute errors 10, 20, 30, 100, 20; dish f failed.
toyA = [
    makeRow("a", "A", 100, 110, 90, 130, ingredientCount=1),
    makeRow("b", "A", 200, 180, 190, 210, ingredientCount=2),
    makeRow("c", "A", 300, 330, 310, 350, ingredientCount=5),
    makeRow("d", "A", 400, 300, 250, 350, ingredientCount=6),
    makeRow("e", "A", 40, 60, 30, 70, ingredientCount=9),
    makeRow("f", "A", 160, None, error="timeout"),
]
# Absolute errors 0, 0, 10, 20, 5, 0.
toyB = [makeRow(*row) for row in (
    ("a", "B", 100, 100), ("b", "B", 200, 200), ("c", "B", 300, 290),
    ("d", "B", 400, 380), ("e", "B", 40, 45), ("f", "B", 160, 160))]


def asArms(*groups):
    return {rows[0]["arm"]: {row["id"]: row for row in rows} for rows in groups}


def writeRows(folder, name, rows):
    path = os.path.join(folder, name)
    with open(path, "w") as handle:
        handle.write("\n".join(json.dumps(row) for row in rows) + "\n\n")
    return path


class ToyMetrics(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.kcal = sr.measure(toyA, "kcal", draws=500)

    def check(self, name, expected, places=3):
        self.assertAlmostEqual(self.kcal[name]["value"], expected, places=places)

    def testCounts(self):
        self.assertEqual([self.kcal[key] for key in ("attempted", "failed", "n", "underFloor", "zeroTruth", "ranges")],
                         [6, 1, 5, 1, 0, 5])

    def testMeanErrors(self):
        self.check("mae", 36)  # 180 / 5
        self.check("maePercent", 17.3077)  # 36 / 208
        self.check("mape", 13.75)  # (10 + 10 + 10 + 25) / 4; the 40 kcal dish is out
        self.check("medianApe", 10)

    def testBiasAndLimits(self):
        # Errors 10, -20, 30, -100, 20: mean -12, squared deviations sum to 11080, SD = sqrt(2770) = 52.6308.
        self.check("bias", -12)
        self.check("limitLow", -115.1564)
        self.check("limitHigh", 91.1564)

    def testShares(self):
        self.check("within10Percent", 60)
        self.check("within20Percent", 60)
        self.check("within25Percent", 80)  # 100 off 400 is just inside
        self.check("within50Kcal", 80)

    def testCorrelations(self):
        self.check("pearson", 0.943354, 6)  # 64560 / sqrt(85280 * 54920) = 64560 / 68436.669
        self.check("spearman", 0.9)  # two ranks swapped: 1 - 6 * 2 / 120

    def testRange(self):
        self.check("rangeCoverage", 60)  # a, b, e
        self.check("rangeWidth", 48)  # (40 + 20 + 40 + 100 + 40) / 5

    def testFailuresAsZero(self):
        zero = sr.measure(toyA, "kcal", draws=100, failuresAsZero=True)
        self.assertEqual((zero["n"], zero["failed"]), (6, 1))
        self.assertAlmostEqual(zero["mae"]["value"], 340 / 6)
        self.assertAlmostEqual(zero["maePercent"]["value"], 28.3333, places=3)  # 340 / 1200
        self.assertAlmostEqual(zero["bias"]["value"], -220 / 6)
        self.assertEqual(zero["ranges"], 5)

    def testOtherNutrient(self):
        fat = sr.measure(toyA, "fat", draws=100)
        self.assertAlmostEqual(fat["mae"]["value"], 1.8)  # 36 / 20
        self.assertAlmostEqual(fat["maePercent"]["value"], 17.3077, places=3)
        self.assertIsNone(fat["within50Kcal"]["value"])


class Statistics(unittest.TestCase):
    def testSpearmanWithTies(self):
        # Ranks 1, 2.5, 2.5, 4 against 1, 2, 3, 4: 4.5 / sqrt(4.5 * 5).
        ones = np.ones((1, 4))
        rho = sr.weightedCorrelation(ones, sr.weightedRanks(ones, np.array([1, 2, 2, 3])),
                                     sr.weightedRanks(ones, np.array([1, 2, 3, 4])))
        self.assertAlmostEqual(rho[0], math.sqrt(0.9))

    def testPlatesAreDrawnWhole(self):
        counts = next(sr.countChunks(5, 50, 1, ["a", "a", "b", "c", "c"]))
        self.assertTrue((counts[:, 0] == counts[:, 1]).all() and (counts[:, 3] == counts[:, 4]).all())
        self.assertTrue((counts[:, 0] + counts[:, 2] + counts[:, 3] == 3).all())  # three plates, three picks

    def testPlatesFlipTogether(self):
        # Plate sums are 3, 3 and 3, so 2 of the 8 sign patterns reach 9. Dish by dish it would be 2 of 32.
        self.assertEqual(sr.permutationTest([1, 2, 3, 1, 2], plates=["a", "a", "b", "c", "c"]), (0.25, "exact"))

    def testDrawsMatchPlainResampling(self):
        rng = np.random.default_rng(1)
        x, y = rng.integers(0, 6, 9).astype(float), rng.normal(size=9)
        counts = next(sr.countChunks(9, 40, 3))
        medians, ranks = sr.weightedMedian(counts, y), sr.weightedRanks(counts, x)
        r = sr.weightedCorrelation(counts, x, y)
        for i, draw in enumerate(counts):
            picked = np.repeat(np.arange(9), draw.astype(int))
            self.assertEqual(len(picked), 9)
            self.assertAlmostEqual(medians[i], np.median(y[picked]))
            self.assertAlmostEqual(r[i], np.corrcoef(x[picked], y[picked])[0, 1])
            for dish in set(picked):
                drawn = x[picked]
                self.assertAlmostEqual(ranks[i, dish], (drawn < x[dish]).sum() + ((drawn == x[dish]).sum() + 1) / 2)

    def testBootstrapOfTwoDishes(self):
        # Mean error is 0, 5 or 10 with chance 1/4, 1/2, 1/4, so the 95% interval is 0 to 10.
        rows = [makeRow("a", "A", 100, 100), makeRow("b", "A", 100, 110)]
        self.assertEqual(sr.measure(rows, "kcal")["mae"], {"value": 5.0, "ci": [0.0, 10.0]})

    def testBootstrapMatchesNormalTheory(self):
        errors = np.random.default_rng(5).normal(20, 40, 400)
        rows = [makeRow(str(i), "A", 500, 500 + e) for i, e in enumerate(errors)]
        low, high = sr.measure(rows, "kcal")["bias"]["ci"]
        half = 1.96 * errors.std(ddof=1) / 20  # sqrt(400) = 20
        self.assertAlmostEqual(low, errors.mean() - half, delta=0.2)
        self.assertAlmostEqual(high, errors.mean() + half, delta=0.2)

    def testSameSeedSameAnswer(self):
        self.assertEqual(sr.measure(toyA, "kcal", 300, 9), sr.measure(toyA, "kcal", 300, 9))

    def testPermutationExact(self):
        self.assertEqual(sr.permutationTest([10, 20, 20, 80, 15]), (2 / 32, "exact"))
        # Sums of ±3±1±1 are 5, 3, 3, 1 and their negatives; 6 of 8 reach 3.
        self.assertEqual(sr.permutationTest([3, 1, -1]), (0.75, "exact"))
        self.assertEqual(sr.permutationTest([0, 0, 0])[0], 1)

    def testPermutationSampled(self):
        # 14 equal differences: only all-plus or all-minus match, 2 / 16384 = 0.00012.
        p, test = sr.permutationTest([1] * 14)
        self.assertEqual(test, "sampled")
        self.assertLess(p, 0.001)
        self.assertGreater(p, 0)
        # 10 plus and 10 minus sum to 0, so every flip is at least as far out.
        self.assertEqual(sr.permutationTest([1, -1] * 10)[0], 1)


class Comparisons(unittest.TestCase):
    def testPaired(self):
        arms = asArms(toyA, toyB)
        result = sr.compareArms(arms["A"], arms["B"], "kcal")
        self.assertEqual((result["n"], result["maeA"], result["maeB"]), (5, 36, 7))
        self.assertAlmostEqual(result["difference"]["value"], 29)  # 10, 20, 20, 80, 15
        self.assertEqual(result["pValue"], 0.0625)
        low, high = result["difference"]["ci"]
        self.assertTrue(10 <= low < 29 < high <= 80)

    def testPairedWithFailuresAsZero(self):
        arms = asArms(toyA, toyB)
        result = sr.compareArms(arms["A"], arms["B"], "kcal", failuresAsZero=True)
        self.assertEqual(result["n"], 6)
        self.assertAlmostEqual(result["difference"]["value"], (145 + 160) / 6)

    def testNoSharedDishes(self):
        result = sr.compareArms({"a": toyA[0]}, {"b": toyB[1]}, "kcal")
        self.assertEqual((result["n"], result["pValue"]), (0, None))


class Baseline(unittest.TestCase):
    def testLeavesTheDishOut(self):
        rows = sr.baselineRows(asArms(toyA))
        # The six truths sum to 1200, so dish a gets 1100 / 5.
        self.assertEqual([rows[d]["estimate"]["kcal"] for d in "abcdef"], [220, 200, 180, 160, 232, 208])
        result = sr.measure(list(rows.values()), "kcal", draws=100)
        self.assertAlmostEqual(result["mae"]["value"], 120)  # 120 + 0 + 120 + 240 + 192 + 48
        self.assertAlmostEqual(result["maePercent"]["value"], 60)

    def testNoCorrelationShown(self):
        scores = sr.scoreAll(asArms(toyA), draws=50)
        self.assertIsNone(scores["arms"]["predictMean"]["nutrients"]["kcal"]["pearson"]["value"])


class Splits(unittest.TestCase):
    def testPortionThirds(self):
        # Sorted 40, 100, 160, 200, 300, 400: the cuts fall at 140 and 233.3.
        groups = sr.portionGroups(asArms(toyA))
        self.assertEqual([ids for _, ids in groups], [{"a", "e"}, {"b", "f"}, {"c", "d"}])
        self.assertEqual(groups[1][0], "140 to 233 kcal")

    def testSplitScores(self):
        scores = sr.scoreAll(asArms(toyA, toyB), draws=50)
        middle = scores["byPortion"][1]["arms"]["A"]
        self.assertEqual((middle["n"], middle["failed"], middle["mae"]["value"]), (1, 1, 20))
        self.assertEqual([(g["group"], g["dishes"]) for g in scores["byIngredients"]],
                         [("1", 1), ("2-5", 2), ("6 or more", 2)])
        self.assertEqual(scores["byIngredients"][1]["arms"]["A"]["mae"]["value"], 25)

    def testNoIngredientCounts(self):
        self.assertEqual(sr.ingredientSplit(asArms(toyB)), [])


class EdgeCases(unittest.TestCase):
    def testAllFailed(self):
        rows = [makeRow("a", "A", 100, None, error="x"), makeRow("b", "A", 300, None, error="y")]
        scores = sr.scoreAll(asArms(rows), draws=50)
        kcal = scores["arms"]["A"]["nutrients"]["kcal"]
        self.assertEqual((kcal["n"], kcal["failed"], kcal["mae"]["value"]), (0, 2, None))
        self.assertEqual(kcal["failuresAsZero"]["mae"]["value"], 200)
        self.assertEqual(kcal["failuresAsZero"]["maePercent"]["value"], 100)
        json.dumps(scores, allow_nan=False)
        self.assertIn("| A | 0 | 2 | 0 |", sr.makeMarkdown(scores))

    def testZeroTruth(self):
        rows = [makeRow("a", "A", 0, 0), makeRow("b", "A", 0, 5)]
        kcal = sr.measure(rows, "kcal", draws=50)
        self.assertEqual((kcal["mae"]["value"], kcal["underFloor"]), (2.5, 2))
        self.assertIsNone(kcal["maePercent"]["value"])
        self.assertIsNone(kcal["mape"]["value"])
        self.assertIsNone(kcal["medianApe"]["value"])
        self.assertIsNone(kcal["pearson"]["value"])
        self.assertEqual(kcal["within10Percent"]["value"], 50)  # 0 for 0 counts as a hit

    def testZeroNutrientInARealDish(self):
        rows = [makeRow("a", "A", 100, 100), makeRow("b", "A", 200, 200)]
        rows[0]["truth"]["fat"], rows[0]["estimate"]["fat"] = 0, 3
        rows[1]["estimate"]["fat"] = 5
        fat = sr.measure(rows, "fat", draws=50)
        self.assertEqual((fat["underFloor"], fat["zeroTruth"], fat["mape"]["value"]), (0, 1, 50))

    def testOneRow(self):
        scores = sr.scoreAll(asArms(toyA[:1]), draws=50)
        kcal = scores["arms"]["A"]["nutrients"]["kcal"]
        self.assertEqual(kcal["mae"], {"value": 10.0, "ci": None})
        for name in ("limitLow", "pearson", "spearman"):
            self.assertIsNone(kcal[name]["value"])
        self.assertEqual(scores["arms"]["predictMean"]["failedRuns"], 1)
        json.dumps(scores, allow_nan=False)
        sr.makeMarkdown(scores)

    def testConstantEstimatesHaveNoCorrelation(self):
        rows = [makeRow(str(t), "A", t, 250) for t in (100, 200, 300, 400)]
        self.assertIsNone(sr.measure(rows, "kcal", draws=50)["pearson"]["value"])

    def testErrorBeatsEstimateAndNanFails(self):
        rows = [makeRow("a", "A", 100, 100, 90, 110, error="cut off"), makeRow("b", "A", 100, float("nan"))]
        self.assertEqual(sr.measure(rows, "kcal", draws=50)["failed"], 2)

    def testBadOrMissingRange(self):
        rows = [makeRow("a", "A", 100, 100, 90, 120), makeRow("b", "A", 100, 100, 120, 90), makeRow("c", "A", 100, 100)]
        kcal = sr.measure(rows, "kcal", draws=50)
        self.assertEqual((kcal["ranges"], kcal["rangeCoverage"]["value"], kcal["rangeWidth"]["value"]), (1, 100, 30))

    def testMissingTruthForOneNutrient(self):
        rows = [makeRow("a", "A", 100, 100), makeRow("b", "A", 100, 100)]
        rows[0]["truth"]["grams"] = None
        grams = sr.measure(rows, "grams", draws=50)
        self.assertEqual((grams["n"], grams["noTruth"], grams["failed"]), (1, 1, 0))


class Loading(unittest.TestCase):
    def load(self, *files):
        with tempfile.TemporaryDirectory() as folder:
            return sr.loadResults([writeRows(folder, f"{i}.jsonl", rows) for i, rows in enumerate(files)])

    def testJoinsFiles(self):
        arms = self.load(toyA[:3], toyA[3:] + toyB)
        self.assertEqual({arm: len(rows) for arm, rows in arms.items()}, {"A": 6, "B": 6})

    def testRejectsBadInput(self):
        changed = makeRow("a", "B", 101, 100)
        for files, message in (([toyA, toyA[:1]], "second run"), ([toyA, [changed]], "differs"),
                               ([[{"id": "a"}]], "bad row"), ([[]], "no results"),
                               ([[makeRow("a", "predictMean", 1, 1)]], "taken")):
            with self.assertRaisesRegex(ValueError, message):
                self.load(*files)

    def testNotRunIsCounted(self):
        scores = sr.scoreAll(asArms(toyA, toyB[:2]), draws=50)
        self.assertEqual(scores["arms"]["B"]["notRun"], 4)


class Figures(unittest.TestCase):
    def parse(self, svg):
        root = ElementTree.fromstring(svg)
        return root, [text.text for text in root.iter(svgSpace + "text")]

    def lines(self, root, style):
        return [{key: float(line.get(key)) for key in ("x1", "y1", "x2", "y2")}
                for line in root.iter(svgSpace + "line") if line.get("class") == style]

    def testTicks(self):
        self.assertEqual(sr.niceTicks(0, 1000), [0, 200, 400, 600, 800, 1000])
        self.assertEqual(sr.niceTicks(-120, 80), [-150, -100, -50, 0, 50, 100])

    def testScatter(self):
        root, texts = self.parse(sr.drawScatter([0, 500, 1000], [0, 500, 800], "A < B & C"))
        self.assertIn("A < B & C", texts)
        dots = [(float(c.get("cx")), float(c.get("cy"))) for c in root.iter(svgSpace + "circle")]
        # A 440 px square from (76, 92) with both axes 0 to 1,000.
        self.assertEqual(dots, [(76, 532), (296, 312), (516, 180)])
        self.assertEqual(self.lines(root, "reference"), [{"x1": 76, "y1": 532, "x2": 516, "y2": 92}])
        band = root.find(svgSpace + "polygon").get("points")
        self.assertEqual(band, "76.0,532.0 442.7,92.0 516.0,92.0 516.0,180.0")

    def testBlandAltman(self):
        truth, estimate = [100, 200, 300, 400, 40], [110, 180, 330, 300, 60]
        root, texts = self.parse(sr.drawBlandAltman(truth, estimate, "Toy"))
        for label in ("Upper limit 91", "Bias −12", "Lower limit −115"):
            self.assertIn(label, texts)
        self.assertEqual(len(self.lines(root, "reference")), 3)

    def testLabelsKeepApart(self):
        placed = sr.spreadLabels([100, 101, 102], 17)
        self.assertTrue(all(b - a > 16.9 for a, b in zip(placed, placed[1:])))
        self.assertAlmostEqual(sum(placed) / 3, 101)

    def testBars(self):
        root, texts = self.parse(sr.drawBars([("A", 20, 15, 25), ("B", 40, None, None)], "Bars", "", [("Other", 50)]))
        self.assertTrue({"20.0%", "40.0%", "Other 50.0%"} <= set(texts))
        self.assertEqual(len(self.lines(root, "whisker")), 3)
        (reference,), whisker = self.lines(root, "reference"), self.lines(root, "whisker")[0]
        zero = self.lines(root, "axis")[0]["x1"]
        # Distances from zero keep the ratio 15 : 25 : 50.
        full = reference["x1"] - zero
        self.assertAlmostEqual((whisker["x1"] - zero) / full, 0.3, places=3)
        self.assertAlmostEqual((whisker["x2"] - zero) / full, 0.5, places=3)

    def testEmptyFigures(self):
        for svg in (sr.drawScatter([], [], "None"), sr.drawBlandAltman([], [], "None"),
                    sr.drawBlandAltman([100], [90], "One")):
            self.parse(svg)

    def testFollowsDarkSetting(self):
        self.assertIn("prefers-color-scheme: dark", sr.drawScatter([1], [1], "x"))


class CommandLine(unittest.TestCase):
    def testWritesEverything(self):
        with tempfile.TemporaryDirectory() as folder:
            files = [writeRows(folder, "a.jsonl", toyA), writeRows(folder, "b.jsonl", toyB)]
            out = os.path.join(folder, "out")
            subprocess.run([sys.executable, script, *files, "--out", out, "--reference", "Other = study=26.1"], check=True)
            self.assertEqual(sorted(os.listdir(out)), [
                "blandAltmanA.svg", "blandAltmanB.svg", "maeBars.svg", "scatterA.svg", "scatterB.svg",
                "scores.json", "scores.md"])
            with open(os.path.join(out, "scores.json")) as handle:
                scores = json.load(handle)
            self.assertEqual(scores["arms"]["A"]["failedRuns"], 1)
            with open(os.path.join(out, "scores.md")) as handle:
                lines = handle.read().split("\n")
            self.assertIn("| A | 5 | 1 | 0 |", lines)
            for before, line in zip(lines, lines[1:]):
                if line.startswith("|---"):
                    self.assertEqual(line.count("|"), before.count("|"))


if __name__ == "__main__":
    unittest.main()
