# How close does it get?

A test of the calorie engine in `core/`, December 2026.

**Who did this:** an AI assistant built the engine, ran the tests and wrote this page. A second AI agent recomputed every figure from the raw answers and made us correct several claims. No person has checked it yet. The raw answers are in [`evaluation/results`](../evaluation/results), so you can.

## In short

- **From a photo alone it is not super accurate.** The average error is 65 kcal a dish, or 24.8%. 43% of dishes land within 20% of the truth.
- **It runs low.** From a photo it counts 28 kcal too few on average, or 11%.
- **Our engine does no better than one plain question to the same AI** when all it has is the photo (24.8% against 24.6%).
- **Extra facts are what count.** A kitchen scale cuts the error to 16.1%. Sizes from a depth camera cut it to 21.3%.
- **For chain food, name the item and the place.** That cuts the error from 20.6% to 3.6%, because the app then finds the chain's own figures, the same ones we score against.
- **The range holds the truth 83% of the time**, but it is wide: 247 kcal on average, for dishes that average 262.
- **Labels beat barcodes.** It read 20 of 20 nutrition labels without a mistake. Barcodes gave the right calories for 37 of 39 products found, but some figure was wrong or missing for 14.

We fixed the [rules](studyProtocol.md) before the main test. That page also lists each change since.

## Main test: 200 weighed dishes

[Nutrition5k](https://github.com/google-research-datasets/Nutrition5k) holds photos of cafeteria plates whose every ingredient was weighed. We drew 200 dishes at random from its official test split. The engine had never been tuned on them.

| What the engine gets | Error, % of mean calories | Error, kcal | Lean, kcal | Within 20% | Median error per dish | Weight error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Guess the average dish every time | 64.6% (57.2 to 73.3) | 169 | 0 | 20.5% | 43.2% | 61.0% |
| Photo, one plain question | 24.6% (20.8 to 29.3) | 65 | +23 | 43.0% | 20.9% | 28.2% |
| Photo, engine without its measuring step | 26.0% (21.6 to 31.2) | 68 | +21 | 44.0% | 20.7% | 26.0% |
| **Photo, full engine** | **24.8% (21.6 to 28.4)** | **65** | **−28** | **43.0%** | **21.9%** | **24.2%** |
| Photo and sizes from a depth camera | 21.3% (18.5 to 24.3) | 56 | −14 | 54.5% | 18.0% | 16.1% |
| Photo and total weight | 16.1% (13.3 to 19.5) | 42 | −7 | 64.5% | 13.1% | 0% |

The AI is the app's default model, named in `anthropicClient.swift`. "Lean" is the mean miss: below zero, it counts too few. The depth camera gave plate width, food area, height and volume, which is more than a user would type.

Brackets hold 95% intervals. The first column is the mean error divided by the mean true calories, the measure the Nutrition5k paper uses. The median leaves out 29 dishes under 50 kcal.

![Error by arm](figures/maeBars.svg)

Compared dish by dish:

- Sizes beat the photo alone by 9 kcal (2 to 17, p = 0.007).
- Weight beats the photo alone by 23 kcal (12 to 34, p < 0.001).
- The full engine and the plain question do not differ (0.6 kcal, −8 to 10, p = 0.89).

### What went against us

**The measuring step did not pay off.** We added a step that works out real sizes before it judges weight. On 120 tuning dishes it cut the error from about 36% to 29%. On the 200 test dishes the gain was 3 kcal, which could be chance (p = 0.55).

The step seems to help small and middling plates and hurt big ones. We looked at this split after the fact, so take it as a lead, not a finding:

| True calories | Plain question, within 20% | Full engine, within 20% | Full engine, mean miss |
| --- | ---: | ---: | ---: |
| Up to 115 | 25.4% | 31.3% | +11 kcal |
| 115 to 324 | 37.9% | 48.5% | −4 kcal |
| Over 324 | 65.7% | 49.3% | −91 kcal |

It gets plate width right on average, but the volumes it works out are too small, about 0.7 times what the depth camera saw.

**Fat is the weakest figure.** Its error is 38.1% from a photo and still 34.3% with the true weight. The plain question does better on fat, at 32.9%, so our engine adds some of that error itself. Protein is off by 30.9% and carbs by 28.8%.

**The range had to be stretched.** The AI's own ranges held the truth only about half the time on tuning dishes, so we widened them 1.8 times. When the truth falls outside, it is mostly above: 14.5% of dishes, against 2.5% below.

![Estimate against truth, photo only](figures/scatterPhoto.svg)

## Chain food: does naming the place help?

30 free-licence photos of items from 17 chains in the US, Japan and the UK. The truth is the figure the chain publishes, except for one item that uses USDA's. For at least five items we added up the chain's figures for the parts. Each note names the item, and often its size, count or toppings, as in "12 nuggets from Chick-fil-A, US, no sauce".

| What the engine gets | Error, % of mean calories | Within 20% |
| --- | ---: | ---: |
| Photo, one plain question | 13.4% (6.8 to 21.4) | 23 of 30 |
| Photo, full engine | 20.6% (14.7 to 27.6) | 19 of 30 |
| Photo and note, no web | 11.1% (7.4 to 15.6) | 25 of 30 |
| **Photo and note, web look-up on** | **3.6% (1.1 to 6.6)** | **28 of 30** |

Read this with care. The look-up finds the same published figures we score against, so the last row shows that it finds the right page and item. It does not show that it can see calories. For a chain meal that is what you want.

With only a photo, the plain question did better than our engine here (p = 0.002). Our guess is that the AI knows famous items by sight and our steps pull it away from what it knows. We have not tested that.

## Independent shops

23 notes such as "Delica SF, one potato croquette and a scoop of the hijiki salad", on 12 real places and one we made up. None publishes nutrition.

- It confirmed all 20 real dishes and declined all 3 traps: a dish Delica does not sell, a topping a pizzeria never uses, and the made-up shop.
- We held its facts against ones we had gathered by hand. It found 81 of 99, and 63 of the 75 about the food itself. It got two wrong, both prices from outdated listings.
- It stated 142 facts of its own. None was made up: 128 match our list or the page it named, the two prices match their page but not the menu, and 12 sit on pages that block scripts, so we could not check them.
- Saying no could be clearer. For the salmon croquette that Delica does not sell, the research said so, but the food list still described one.
- Its calories fell inside our hand-worked range for 18 of 20. Those ranges are estimates, some of them wide. They catch wild errors and prove no more than that.
- We also ran these cases once on an earlier build, while we worked on the look-up. That run got the same 23 right and 17 of 20 in range. So this set is not unseen.

## Packs

| Test | Result |
| --- | --- |
| 20 photos of nutrition labels, seven countries | Every figure right on all 20, within 5% or label rounding |
| 40 barcodes, found in Open Food Facts | 39 |
| Calories match the maker's figure | 37 of 39 |
| Calories, protein, carbs, fat and sodium all match | 25 of 39 |

The label test was not in the rules. We added it with the label reader, after the main run.

Most barcode misses came from old recipes, or from another country's pack under the same code.

## Set beside other work

| Source, photo only | Error, same measure and dataset |
| --- | ---: |
| [Food-R1](https://arxiv.org/abs/2606.04986), trained on this dataset | 14.4% |
| [DPF-Nutrition](https://arxiv.org/abs/2310.11702), trained on this dataset | 14.7% |
| Swin-Nutrition, trained on this dataset, as DPF-Nutrition reports it | 16.2% |
| **Ours, not trained on it**, 200 dishes | **24.8%** |
| [Nutrition5k paper](https://arxiv.org/abs/2103.03375), trained on it, 2021 | 26.1% |
| [Older general AI models](https://doi.org/10.1145/3765612.3767255), not trained on it, 505 dishes | 32.7% to 46.7% |

So models built for these plates do much better on them than we do. Whether that holds for food from other kitchens, we don't know. We beat the older general models, but so does the plain question, so the credit goes to the newer AI and not to our engine. Our 200 dishes are part of the same test split, so treat small gaps as noise.

People find this hard too. In the Nutrition5k paper, four nutritionists missed the weight of ten simple plates by 41%, and sixteen other people by 53%. That is a different measure from the table above.

**We make no claim about Cal AI or any other app.** We could not run them on these photos. A [preliminary NIH study](https://www.eurekalert.org/news-releases/1136415) of four such apps found they ran 250 to 345 kcal low per meal. It used other meals and another measure, so the figures do not compare with ours.

## Did it meet the bar we set?

| Set in advance | Met? |
| --- | --- |
| Beat 26.1%, the paper's photo-only model | Not shown. 24.8%, but the interval reaches 28.4% |
| Beat 32.7% to 46.7%, older general AI models | Yes, but so does the plain question |
| The full engine beats a plain question | **No** |
| The range holds the truth about 80% of the time | Yes, 83%, after we widened it on tuning dishes |

## Limits

- Nutrition5k is public. The AI may have seen it in training.
- Its plates come from two cafeterias in California, shot from straight above. Home food, other cuisines and other angles may do worse.
- It takes its nutrition figures from USDA data, as we do. That hides some error.
- The sizes came from a lab depth camera, not a phone.
- Some labels in the dataset are wrong. Without 15 dishes we flagged in advance, the errors are 26.0% (photo), 22.2% (sizes) and 16.1% (weight).
- The 200 dishes come from about 123 plates, some shot again as food was added. Our intervals allow for that.
- An AI chose the chain items, and not blind. Most of the fries, drinks and custom bowls dropped out for want of a clear size or an official figure, so that set is likely easier than real life. 19 of the photos are older than the figures.
- One AI agent read the 20 labels that serve as truth, twice.
- Provider limits cut the main run in two. We finished it with the same build and kept every earlier answer.
- We ran each dish once. The main, chain and shop tests used the commit `2e5de0a`. The label reader and barcode look-up came later. So did fixes to the food table, to food search, and to which published figures the engine accepts. These figures do not cover those changes.

## What we would do next

1. Correct the measuring step on full plates, then test it on the 302 test dishes we have not touched.
2. Trust the AI's own knowledge when it knows a branded item by sight.
3. Ask about oil when it could change the answer.

## Run it again

```bash
python3 tools/fetchNutrition5k.py data
```

```bash
cd core && swift run calorieEval bench --manifest ../data/testSet/manifest.json --arm photo --out ../photo.jsonl
```

```bash
python3 tools/scoreResults.py evaluation/results/testPhoto.jsonl evaluation/results/testWeight.jsonl --plates evaluation/results/plates.json --out scores
```
