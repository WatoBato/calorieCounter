# Tare

An open-source iOS calorie tracker that shows its working. Take a photo, add what you know, and get a nutrition label with a likely range and a source for every number.

"Tare" is a working name, after the zero button on a kitchen scale.

![Today, the camera, a counted meal, its label, and the week](docs/figures/app.png)

**State:** the app builds and its tests pass on the iOS simulator. It has not run on a real iPhone yet, and a Claude routine has not been tried from the app. There is no App Store version.

## What it does differently

- **It listens.** Write "shrimp cake from Delica in the Ferry Building" and it reads the shop's own menu first. If it can't find the place or the dish, it says so.
- **It takes your measurements.** Add a size, a container or a weight, and the count gets closer.
- **It adds up in code.** The model names foods and judges amounts. USDA data supplies the nutrition, and Swift does the sums.
- **It shows its doubt.** Every estimate comes with a range.

How close does it get? From a photo alone, about 25% off on average. With a kitchen scale, 16%. For chain food with the item and place named, under 4%, since it finds the published figures. See [the study](docs/study.md), limits and all.

## Build the app

You need a Mac with Xcode 26. Open `app/Tare.xcodeproj`. To run it on your own iPhone, first put your values in `app/Config/Local.xcconfig`, which git ignores:

```
DEVELOPMENT_TEAM = your team id
BUNDLE_ID = your.own.id
RELAY_URL = https:/$()/your-relay.example.com
```

The relay is only for the Claude routine. Leave that line out to use ours, at `api.transbay.dev/tare`. Then open You, AI Provider.

## Try the engine

You need Swift 6 and the `claude` command, signed in.

```bash
cd core
swift test
```

```bash
swift run calorieEval analyze --photo lunch.jpg --note "from Delica SF, shrimp cake and hijiki salad"
```

In an app, use `AnthropicClient` with an API key:

```swift
let analyzer = MealAnalyzer(client: AnthropicClient(apiKey: key))
let meal = try await analyzer.analyze(MealRequest(photos: [photo], note: "from Delica SF"))
print(meal.total.kcal, meal.kcalRange)
```

## What is where

| Path | What |
| --- | --- |
| `app/` | The iOS app and its widgets, in SwiftUI |
| `core/` | Swift package: analyzer, food data, barcodes, label, goals, streaks, exercise, progress |
| `relay/` | Go server that passes a photo to a Claude routine and the answer back |
| `docs/` | Plan, study rules, study |
| `evaluation/` | Test cases and results |
| `tools/` | Scripts that build the food table, fetch test photos and score results |

## Privacy

Photos go from the phone to the AI provider you choose, under your own key or plan. Keys stay in the Keychain. If you choose a Claude routine, photos, notes and answers pass through a small relay server ([`relay/`](relay)), which deletes the photo once there is an answer and the rest after a day. The routine needs a sign-in; the API key does not. Once you sign in, your meals, weights and goals are also kept in your Transbay account, so that a new phone gets them back. You can turn that off in You, Account. Photos are not sent, and what you delete is deleted there too. A scanned barcode goes to Open Food Facts. With Apple Health on, food and weight go there. Your phone's backup holds the diary and its photos, not the keys. There is no tracking. Claude Opus 5.6 needs 30-day data retention at Anthropic.

## Not medical advice

Estimates can be well off, above all for mixed dishes and hidden oil. Do not use them to dose insulin or to manage a condition. If counting calories makes you anxious, please stop and talk to someone you trust or a clinician.

## Data

- [USDA FoodData Central](https://fdc.nal.usda.gov/), public domain (CC0).
- [Open Food Facts](https://world.openfoodfacts.org/), Open Database Licence. The app looks products up live and names the source.
- [Nutrition5k](https://github.com/google-research-datasets/Nutrition5k) (Thames et al., CVPR 2021), CC BY 4.0. Used for testing only; the photos are not in this repo.

## Licence

MIT. See [LICENSE](LICENSE).
