# Plan

An open-source iOS calorie tracker. You take a photo, add what you know, and get a nutrition label that shows its sources. The working name is **Tare**, after the zero button on a kitchen scale.

It covers the features people expect from a photo calorie tracker. The name, look, words, icons and badges are our own.

## What sets it apart

1. **It uses what you tell it.** Write "from Delica in the Ferry Building" and it reads the shop's menu before it guesses.
2. **It measures first.** One step works out real sizes from the plate, cutlery or your own figures. Only then does it judge weight.
3. **It does the sums in code.** The model names foods and judges amounts. USDA data supplies the nutrition, and Swift adds it up.
4. **It shows its doubt.** Every AI figure has a likely range, and every item says where its numbers came from.

## Order of work

| Step | State |
| --- | --- |
| 1. Research features and published accuracy | Done |
| 2. Backend in `core/`, with tests | Done in this branch |
| 3. Accuracy study, rules fixed in advance | See `docs/study.md` |
| 4. Screen designs | Waiting for approval |
| 5. SwiftUI app | Starts after approval |
| 6. Simulator tests on GitHub Actions, within 190 minutes | With step 5 |

## Features

| Area | Included |
| --- | --- |
| Add food | Photo, gallery, barcode, label scan, search, describe by text or voice, saved foods, own foods and meals, copy to another day |
| Help the AI | Note, place, container dropdown, sizes, scale weight, share eaten |
| Result | Items with grams, servings, edit, fix in plain words, range, sources, nutrition label, health score |
| Day | Calories left, macros, fibre, sugar, sodium, water, steps, burned calories, roll over, day score |
| Exercise | Run, weights, common activities, describe, type calories |
| Progress | Weight trend, goal percent, BMI, photos, average calories, eaten against burned |
| Habit | Streak with one free rest day a month, milestones, reminders |
| System | Widgets, Live Activity, Apple Health, dark mode, units, languages, PDF report |
| Left out | Groups, paywall, ads, tracking |

## How an estimate is made

```
note names a place? ──> web research ──┐
photo ──> measure sizes ──> volume ────┼──> foods and grams ──> USDA row ──> sums in Swift ──> label, range, sources
sizes, weight, container ──────────────┘
```

## The AI key

The app talks straight to the Claude API with a key the user pastes in. The phone keeps it in the Keychain. No server of ours sees a photo or a key.

We looked at a Claude Code routine instead. It does not fit:

- Its [trigger](https://platform.claude.com/docs/en/api/claude-code/routines-fire) takes text only, so no photo.
- It returns a link to a session, not the answer, and the docs give no way to read the answer back.
- It allows 30 runs an hour and is still marked experimental.
- [Anthropic's terms](https://code.claude.com/docs/en/legal-and-compliance) do not let an app send other people's requests through a Claude subscription.

A direct call takes the photo and gives back the answer. `ModelClient` is a small protocol, so another AI or your own server can take its place.

## Safety

Goals never go under 1,200 kcal (1,500 for men). The planner refuses a loss goal for anyone under 18 or under a healthy weight. No badge rewards eating very little.
