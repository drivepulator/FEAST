<p align="center">
  <img src="Sources/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" alt="FEAST" width="120">
</p>

<p align="center">
  <a href="https://github.com/drivepulator/feast/actions/workflows/build.yml"><img src="https://github.com/drivepulator/feast/actions/workflows/build.yml/badge.svg" alt="Build status"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-111111?logo=apple&logoColor=white" alt="iOS 17 or later">
  <img src="https://img.shields.io/badge/data-on--device%20only-111111" alt="Data stays on device">
</p>

FEAST is an iPhone food log for fighters, the third app in the family with [FIGHT](https://github.com/drivepulator/FIGHT) and [LIFT](https://github.com/drivepulator/LIFT). It works out what you need each day from your training, tells you what to eat next, and makes logging a matter of seconds.

No account. No subscription. No server of its own.

## What it does

| You ask | FEAST answers with |
|---|---|
| How much should I eat today? | Calories, protein, carbs and fat for today, from your body, your lifestyle and today's training: a sparring day gets far more carbs than a rest day. Tap the numbers to see every step and its source |
| When do I eat, around training? | Tell it your week (kickboxing, sparring, gym, runs, with times) and each day is laid out hour by hour: a pre-training meal 2–3 h before, carbs during long sessions, a refuel after, meals in between and protein before bed, each with grams of protein, carbs and fat |
| What do I eat now? | The coach card shows the next planned meal. As you log, the meals ahead adjust to what's left |
| How do I log a snack only sold in Israel? | Scan the barcode. Open Food Facts has most Israeli products; if it doesn't, take a photo of the nutrition label and FEAST reads it (Hebrew or English). Next time the barcode is instant |
| What's in this plate? | Photograph it and say what it is ("schnitzel fried in oil, 200 g rice"). FEAST lists every ingredient, frying oil included; you correct the weights and log. Needs your own free Gemini key |
| Can I search in Hebrew? | Yes. "קוטג" finds cottage cheese, with or without niqqud and final letters |
| Am I on track? | Progress opens with what stands out, then a card per number: weight trend, your burn with its likely range, calories, training, macros, water and habits. Tap one for a week to everything, how it changed, training days against rest days, which foods it came from, and where your weight lands on fight day |
| Is the formula right for me? | After two weeks of logging, FEAST checks in once a week: from what you ate and how your weight moved it learns what you really burn outside training, and offers to update your targets. Weigh-ins during a water cut and fight week are left out; for women it can use a whole cycle |
| What's next, without opening the app? | The **Next meal** widget on the home and lock screen |

## Logging

1. Tap **+**.
2. Pick what you usually have at this time, a saved meal, yesterday's meal, or something recent (one tap). Or search, scan a barcode (or the label), take a photo of your food, type what you ate ("200 g rice, 2 eggs"), or quick-add calories.
3. The amount is pre-filled with what you usually have. Tap **Add**; the sheet stays open for the next food.

### Photo meals

1. **+ › Photo of your food**, take the photo, describe it (your keyboard's microphone works too), **Find foods**.
2. The plate shows each dish and its parts. Type the weight of the whole dish and its parts keep their shares, or weigh each part. Frying oil is a line of its own and follows the food until you change it.
3. Tap a food to swap it, swipe to remove it or split a dish, add more by search, barcode or another photo. **Log Foods** puts it on Today as one meal.

Google's Gemini names the foods; the nutrition comes from the USDA table in the app. Anything marked **Estimate** didn't come from the table, or is cooking oil, which a photo can't measure.

You need a free API key from [Google AI Studio](https://aistudio.google.com/apikey) (leave billing off). The photo and your description are sent to Google, which on the free plan may use them to improve its products and have people look at them, so photograph only food. Location is removed first, and nothing else about you is sent. Without a key or internet there's an on-phone version that names one food at a time and sends nothing.

Typed descriptions work offline in English and Hebrew.

Tap an empty hour on the timeline to log at that time. Long-press an entry to have it again now or save its meal.

## The family

FIGHT, LIFT and FEAST share a small file on your phone (App Group `group.com.shon.family`). FEAST starts your training week from LIFT's plan if you use LIFT, and sessions logged in FIGHT and LIFT replace the planned ones, so the day's food follows what you actually did. Weigh-ins typed into any of the three show up in the others. Nothing leaves the phone except barcode and search requests to Open Food Facts, which carry no personal data, and photo meals if you set them up (above).

## Building

There is no Xcode project in the repo. CI (`.github/workflows/build.yml`) runs `xcodegen`, the unit tests and an unsigned Release build, and uploads `FEAST.ipa` with the HealthKit and App Group entitlements embedded, ready to sideload.
