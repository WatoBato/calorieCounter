# Study protocol

We fixed these rules before running anything on the test set. The commit date shows it.
Any change after that goes in the "Changes" section at the end, with the reason.

## Question

How close does the meal analyzer in `core/` get to the true calories of a meal, and which kinds of help from the user (weight, sizes, a note, the name of the place) bring it closer?

We do not start from a claim that it is accurate. The study reports what we measure.

## Sets

| Set | What | Truth | Use |
| --- | --- | --- | --- |
| Dev | 40 Nutrition5k dishes from the official training split | Weighed ingredients | Tuning only, never reported as a result |
| Tune | 120 more dishes from the training split | Weighed ingredients | Choosing between versions, reported only as such |
| Test | 200 Nutrition5k dishes from the official depth test split | Weighed ingredients | Main result |
| Restaurants | About 30 free-licence photos of chain menu items | Figures the chain publishes | Does naming the place help? |
| Places | About 25 notes on independent places, some made up | Facts checked by hand | Does research find real facts, and own up when it can't? |
| Barcodes | About 40 packaged products | The maker's own label | Lookup accuracy |

`tools/fetchNutrition5k.py` draws the dishes with fixed seeds. It drops dishes with no image, 0 kcal, under 10 g, or labels that contradict themselves.

## Arms on the test set

1. **direct**: the photo and one plain question to the same model. This is what a thin wrapper would do.
2. **photo**: the photo through the full analyzer.
3. **sizes**: photo plus plate width and food height, taken from the depth camera the way a phone could. If the sizes prove too noisy on training dishes, we drop this arm and say so.
4. **weight**: photo plus the total weight of the food, as from a kitchen scale.

Each dish runs once per arm. We never rerun a dish because the answer looks wrong. A failed call is retried by the client as in the app; if it still fails it counts as a failure and we report it.

## Measures

- **Main measure**: mean absolute error in kcal, as a percent of the mean true kcal. This is how the Nutrition5k paper defines percent error, so results can be set side by side.
- Also: error in kcal, median percent error per dish (dishes of 50 kcal or more), share of dishes within 20%, bias, the same for weight, protein, carbs and fat, and how often the truth falls inside the range the app shows.
- 95% intervals from 10,000 bootstrap draws. Nutrition5k photographs some plates again after each food is added, so we draw plates, not dishes.
- Comparisons between arms are paired by dish.

## What would count as good

- Better than 26.1% (the Nutrition5k paper's photo-only model) and better than the 32.7% to 46.7% published for general AI models on this data.
- The full analyzer beats the direct question. If it does not, we say so.
- The range the app shows holds the truth about 80% of the time.

## Known limits, set down in advance

- Nutrition5k is public. The model may have seen it in training.
- Its dishes come from two cafeterias in California, shot from above. Home meals and other cuisines may differ.
- Its nutrient figures come from USDA data, as ours do. That hides some error.
- Some labels are wrong. Six test dishes are flagged in published work, and "fish" carries an energy value that does not fit its own macros (nine test dishes). The main result keeps them all. One extra table leaves these fifteen out.
- We cannot run Cal AI or other apps on these photos, so we make no head-to-head claim.

## Changes

1. Before any test run: added the Tune set. Forty dishes were too few to tell versions apart.
