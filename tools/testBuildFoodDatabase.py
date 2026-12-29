import unittest

from buildFoodDatabase import fieldOrder, readFood


def build(amounts, portions=()):
    """Reads a made-up food with these USDA nutrient numbers per 100 g."""
    base = {"208": 100, "203": 5, "204": 1, "205": 20}
    return readFood({
        "fdcId": 1, "description": "Test food", "dataType": "Foundation", "foodPortions": list(portions),
        "foodNutrients": [{"nutrient": {"number": n}, "amount": a} for n, a in (base | amounts).items()],
    })


def value(field, amounts):
    return build(amounts)["per100"][fieldOrder.index(field)]


class BuildFoodDatabaseTests(unittest.TestCase):
    def testFiberFallsBackToTheNewerMethod(self):
        self.assertEqual(value("fiber", {"293": 6.69}), 6.69)
        self.assertEqual(value("fiber", {"291": 2.2, "293": 3.97}), 2.2)

    def testFiberThatIsMostlyRawStarchStaysUnknown(self):
        self.assertIsNone(value("fiber", {"205": 17.8, "293": 14.9}))

    def testCarbsNeverGoBelowZero(self):
        self.assertEqual(value("carbs", {"205": -0.428}), 0)

    def testSugarIsTheSumWhenUsdaGivesNoTotal(self):
        each = {"210": 2, "211": 0.5, "212": 0.25, "213": 0, "214": 0}
        self.assertEqual(value("sugar", each), 2.75)
        self.assertEqual(value("sugar", each | {"287": 1}), 3.75)
        self.assertEqual(value("sugar", each | {"269": 3}), 3)
        self.assertEqual(value("sugar", each | {"269.3": 3}), 3)
        self.assertIsNone(value("sugar", {"210": 2}))

    def testLegalReferenceAmountReadsAsWords(self):
        portion = {"amount": 1.0, "measureUnit": {"name": "RACC"}, "gramWeight": 140}
        self.assertEqual(build({}, [portion])["portion"], ["1.0 reference serving", 140])


if __name__ == "__main__":
    unittest.main()
