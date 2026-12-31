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
| 2. Engine in `core/`, with tests | Done |
| 3. Accuracy study, rules fixed in advance | Done, see [study.md](study.md) |
| 4. Screen designs | Approved |
| 5. SwiftUI app | Built. Not yet run on a real iPhone |
| 6. Simulator tests on GitHub Actions, within 190 minutes | Done |

## Features

| Area | Included |
| --- | --- |
| Plus button | Tap for the camera, swipe up or hold for a menu of eight. A first-launch screen shows both. |
| Add food | Photo, gallery, barcode, label scan, search, describe by text or voice, saved foods, own foods and meals, copy to another day |
| Help the AI | Note, place, container dropdown, sizes, scale weight, share eaten |
| Result | Items with grams, servings, edit, fix in plain words, range, sources, nutrition label, health score |
| Day | Calories left, macros, fibre, sugar, sodium, steps, burned calories, roll over, day score |
| Exercise | Run, weights, common activities, describe, type calories |
| Progress | Weight trend, goal percent, BMI, average calories, eaten against burned |
| Habit | Two streaks, for logging and for meeting the goal, with one free rest day a month, milestones, reminders |
| Account | Copy of the diary in the user's Transbay account, on once signed in, kept the same on every phone |
| Limits | Meals wait for a usage limit to reset |
| System | Widgets, Live Activity, Control Center button, Apple Health, dark mode, units, PDF report |
| Not yet | Languages other than English |
| Left out | Groups, paywall, ads, tracking |

## How an estimate is made

```
note names a place? ──> web research ──┐
photo ──> measure sizes ──> volume ────┼──> foods and grams ──> USDA row ──> sums in Swift ──> label, range, sources
sizes, weight, container ──────────────┘
```

## The AI provider

The user picks one in You, under AI Provider.

| | Claude routine | Claude API key |
| --- | --- | --- |
| Paid by | The user's Claude plan | Per use, at API prices |
| Photo | Full size, through a small relay server | Full size, straight to Claude |
| Answer | The routine posts it to the relay; the app picks it up there | Comes straight back |
| Speed | 21 to 44 seconds in four test meals, plus the time a routine takes to start, which we have not measured | About 25 seconds a meal in our tests |
| Limits | 30 runs an hour for each routine, and the plan's own limits | The API account's limits |
| Set-up | Sign in, create a routine, make a token | Paste a key |

The routine needs the relay because its [trigger](https://platform.claude.com/docs/en/api/claude-code/routines-fire) takes text only and returns a link to a session, not the answer. The app uploads the photo and starts the routine with a one-time ticket. The routine fetches the photo with the ticket and posts the answer back. The relay deletes the photo once there is an answer, and the rest after a day.

The relay ([`relay/`](../relay)) is one small Go program:

- People sign in with Transbay Accounts. The relay checks the sign-in itself, against the published keys.
- The app starts the routine, so the relay never holds a Claude token.
- It uses 5 to 10 MB of memory and sleeps when idle. On Railway that is about 2 cents a month at five meals a day, and about 10 cents if it never slept. It meters itself, stops taking work at 35 cents, and stops listening at 40, until the next month.

Anthropic marks the trigger experimental. It suits your own phone and your own plan: Anthropic's [terms](https://code.claude.com/docs/en/legal-and-compliance) do not let an app send other people's requests through your subscription. The prompt, the relay and the reply have run together on one machine. A real routine has not been tried yet.

Tokens and keys stay in the phone's Keychain. `ModelClient` is a small protocol, so another AI or your own server can take its place.

### When a limit is reached

`MealQueue` keeps the meal, its photo and the time it was logged. It waits until the reset time the provider gives, or tries again after 5, 15, 30 and then 60 minutes when it gives none. The meal then counts on the day it was eaten. The user can turn waiting off. iOS decides when an app may run in the background, so the app also sends a notice at the reset time, and counts the meals as soon as it opens.

## Safety

The planner suggests no less than 1,800 kcal, or 250 under what the body burns where that is lower, and never under 1,200 (1,500 for men). A goal set by hand may be lower. The planner refuses a loss goal for anyone under a healthy weight. Under 18, only teens from 12 who are overweight for their age by WHO's reference can plan a loss, of at most 0.5 kg a week.
