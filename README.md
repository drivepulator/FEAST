<p align="center">
  <img src="Sources/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" alt="FEAST" width="120">
</p>

<p align="center">
  <a href="https://github.com/drivepulator/feast/actions/workflows/build.yml"><img src="https://github.com/drivepulator/feast/actions/workflows/build.yml/badge.svg" alt="Build status"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-111111?logo=apple&logoColor=white" alt="iOS 17 or later">
  <img src="https://img.shields.io/badge/data-on--device%20only-111111" alt="Data stays on device">
</p>

FEAST is an iPhone food log for fighters, the third app in the family with [FIGHT](https://github.com/drivepulator/FIGHT) and [LIFT](https://github.com/drivepulator/LIFT). It works out what you need each day from your training, tells you what to eat next, and makes logging a matter of seconds.

No account. No subscription. No server.

## What it does

| You ask | FEAST answers with |
|---|---|
| How much should I eat today? | Calories, protein, carbs and fat for today, from your body, your lifestyle and today's training: a sparring day gets far more carbs than a rest day. Tap the numbers to see every step and its source |
| When do I eat, around training? | Tell it your week (kickboxing, sparring, gym, runs, with times) and each day is laid out hour by hour: a pre-training meal 2–3 h before, carbs during long sessions, a refuel after, meals in between and protein before bed, each with grams of protein, carbs and fat |
| What do I eat now? | The coach card shows the next planned meal. As you log, the meals ahead adjust to what's left |
| How do I log a snack only sold in Israel? | Scan the barcode. Open Food Facts has most Israeli products; if it doesn't, take a photo of the nutrition label and FEAST reads it (Hebrew or English). Next time the barcode is instant |
| Can I search in Hebrew? | Yes. "קוטג" finds cottage cheese, with or without niqqud and final letters |
| Am I on track? | Weight trend from a 7-day average and a 3-week fit, calories per day against target, protein days hit |

## Logging

1. Tap **+**.
2. Pick something you had recently (one tap), search, scan a barcode, photograph a label, or quick-add calories.
3. The amount is pre-filled with what you usually have. Tap **Add**.

Tap an empty hour on the timeline to log at that time. Long-press an entry to have it again now.

## The family

FIGHT, LIFT and FEAST share a small file on your phone (App Group `group.com.shon.family`). FEAST starts your training week from LIFT's plan if you use LIFT, and sessions logged in FIGHT and LIFT replace the planned ones, so the day's food follows what you actually did. Weigh-ins typed into any of the three show up in the others. Nothing leaves the phone except barcode and search requests to Open Food Facts, which carry no personal data.

## Building

There is no Xcode project in the repo. CI (`.github/workflows/build.yml`) runs `xcodegen`, the unit tests and an unsigned Release build, and uploads `FEAST.ipa` with the HealthKit and App Group entitlements embedded, ready to sideload.
