# FEAST architecture

How FEAST works and how its code is laid out. Read this before changing code, and update it in the same commit when a change makes it wrong. FIGHT and LIFT have the same kind of file in `docs/ARCHITECTURE.md`.

## In one paragraph

FEAST is an on-device food log and fuelling coach for fighters. You give it your training week (every kickboxing class, sparring session, lift and run, with times). Each day it works out a calorie and macro target from your body, your everyday activity and that day's training, and lays out the day's meals around each session: before, during and after. Sessions logged or planned in FIGHT and LIFT (through the family file) take the place of a matching one in your week. Foods come from built-in USDA basics, Open Food Facts (barcode and search), a photo of the nutrition label read on the phone, or a photo of the meal: with your own Gemini key it is split into weighed ingredients (see "Photo meals"), without one FEAST's own food model names the food on the phone. All data is JSON files in Application Support. There is no account and no FEAST server.

## Layout

| Path | What lives there |
|---|---|
| `Sources/FeastKit/` | Pure logic with no UI: maths, rules, parsers. Compiled into both the app and the test target. |
| `Sources/App/` | SwiftUI screens, `Store`, HealthKit, the barcode scanner, label OCR, sounds. |
| `Sources/App/FoodModel/` | The food photo model, made by `ml/build.py`: `FoodCLIP.mlpackage` (image encoder; Xcode compiles it to `FoodCLIP.mlmodelc`), `food-vocab.json` and `food-vocab.bin` (the names and their vectors). Bundled into the app and the tests. Never edit by hand. |
| `Sources/App/Foods/usda.tsv` | The USDA food table (SR Legacy, 7,448 foods, 660 KB), made by `ml/usda.py`. Bundled into the app and the tests. Never edit by hand. |
| `ml/` | `usda.py` makes the USDA table. The rest is the Python that makes the food model (`build.py`, `finetune.py`, `compress.py` and its `compress-plan.json`), the name lists in `ml/vocab/`, and `ml/README.md`. Not part of the app build. |
| `Sources/App/Family/` | `FamilyUI.swift`, `HoldCountdown.swift`. **Copies of LIFT's originals** (`scripts/sync-family-ui.sh ../feast` in LIFT). Never edit them here. |
| `Sources/Shared/` | `MealsSnapshot.swift`: today's planned meals for the widget, written by the app to `feast-today.json` in the App Group. Compiled into the app and the widget. |
| `Sources/Widget/` | `FeastWidget.swift`: the **Next meal** widget (small, medium, lock-screen rectangular and inline). Timeline entries now, as each meal's window closes (time + 45 min) and at midnight. |
| `Config/FEAST.entitlements`, `Config/FEASTWidget.entitlements` | HealthKit and the App Group `group.com.shon.family` for the app; the App Group only for the widget. |
| `Tests/FEASTTests/` | XCTest: `FoodDataTests` (barcodes, Open Food Facts, label parser, search, nutrients), `ScienceTests` (energy, targets), `MealPlanTests` (training week, meal plan), `LogAndFamilyTests` (family file, food log, body weight), `AnalysisTests` (Progress: averages, changes, contributors, the burn's range, findings), `LearnAndLogTests` (weight trend, check-in, shortcuts, typed descriptions, photo labels, water and fibre), `FoodVocabTests` (half floats, the 16- and 8-bit vocab formats, ranking) and `FoodModelFilesTests` (the bundled names load; Core ML on the simulator gives PyTorch's embedding for `Resources/food-check.png`). |
| `project.yml` | XcodeGen. The `.xcodeproj` isn't committed. |
| `.github/workflows/screens.yml` | Screenshots of the main screens on a simulator with made-up data, as a `screens` artifact. Every push except `main`. |
| `.github/workflows/build.yml` | macOS CI on every push: tests on a simulator, an unsigned Release build, Info.plist key checks (including the widget's extension point), ad-hoc codesign of the widget and then the app with their entitlements, and a `FEAST-IPA` artifact. |

## FeastKit, file by file

| File | Key types | Rules worth knowing |
|---|---|---|
| `Nutrients.swift` | `Nutrients`, `Double.macro`, `.plain` | Per 100 g on a food, totals on an entry. Sodium in mg. `isConsistent`: stated kcal within 20 % (or 15 kcal) of 4/4/9 Atwater energy; used to flag label and database typos. |
| `Models.swift` | `Food`, `Serving`, `Entry`, `WaterEntry`, `Profile` (with `schedule`, `wakeHour`, `bedHour`, all optional so older profiles load), `Lifestyle`, `Goal`, `WeighIn` (optional `skip`), `BodyWeight`, `SavedMeal` | `Profile.learnedBaseline` and `lastCheckIn` hold the check-in result. A `SavedMeal` stores entries; logging it copies them with new ids and the same gaps. An `Entry` stores its own nutrients, so editing a food never changes past days. `mealID` and `mealName` (optional) tie the parts of a photographed meal together. An `.estimate` food is never saved: its entry has no `foodID` and scales from its own values. Drinks are per 100 ml and treated as grams. `BodyWeight.latestOwn` is the only reading FEAST shares (typed into FEAST), so nothing echoes between apps. |
| `Barcode.swift` | `Barcode.normalized`, `isValid`, `lookupKeys`, `isIsraeli` | GS1 check digit. UPC-A becomes EAN-13 with a leading 0. Israeli codes start 729. |
| `OpenFoodFacts.swift` | `OpenFoodFacts.productURL`, `searchURL`, `food(fromProductJSON:)`, `foods(fromSearchJSON:)`, `packageGrams` | Read-only API v2 by barcode, `cgi/search.pl` for text. User-Agent `FEAST-iOS/1.0`, no personal data. kJ → kcal ÷ 4.184; salt → sodium ÷ 2.5. No calories → not usable (nil). |
| `LabelParser.swift` | `LabelParser.parse(lines:)` | Rows found by Hebrew or English name; saturated, trans, cholesterol and polyol rows are skipped. kJ/kcal pairs pick kcal by the 4.184 ratio. When no names are read, the Israeli row order (energy, protein, carbs, sugars, fat) is used and `byOrder` is set. The user always confirms the values. |
| `Search.swift` | `FoodSearch.normalize`, `score`, `search`, `isHebrew` | Strips niqqud, geresh and quotes; maps final letters (ם→מ etc.). Every query word must start, equal or (3+ letters) be inside a word of the name. Ties go to the foods you log most. |
| `BuiltinFoods.swift` | `BuiltinFoods.all` | About 56 basics, USDA FoodData Central values, English and Hebrew names. Ids are hashed from the English name, so never rename one. |
| `Energy.swift` | `TrainingSession`, `Energy` | See "The science" below. |
| `Targets.swift` | `DayTargets`, `TrainingLoad`, `Targets.day` | See "The science" below. `reasons` and `warnings` are shown on the Why screen. |
| `Schedule.swift` | `WeeklySession`, `Schedule.sessions/merged/week(fromUpcoming:)/summary` | Your training week, weekday 1 = Monday (same as LIFT). `merged`: a FIGHT or LIFT session (logged or planned) replaces one of yours of the same kind group within 3 h. `week(fromUpcoming:)` starts your week from LIFT's shared plan. |
| `MealPlan.swift` | `PlannedMeal`, `MealPlan.slots/fill/day/next` | The day's meals: when (`slots`), how much (`fill`), and as the day goes (`day`: meals with an entry within 45 min are done; the meals ahead share what's left). See "The science". |
| `Log.swift` | `FoodLog` | Day filter, totals, hour buckets, the timeline's hours (6–23, widened by entries), recent foods, usual amounts, daily totals for Progress. `goTos`: a food logged on 2+ earlier days within 90 min of this time, over 6 weeks. `meals`: entries within 45 min of each other. `copyable`: yesterday's meals and the same weekday last week. `groups`: a photographed meal's parts (same `mealID`) as one row. Those parts stay out of `recent` and `goTos`. |
| `Adaptive.swift` | `WeightTrend`, `CheckIn`, `Adaptive` | See "Learning your burn" below. |
| `Analysis.swift` | `DayTarget`, `Nutrient`, `DayRecord`, `ChartPoint`, `Analysis` | The maths behind Progress; see "Progress" below. |
| `Describe.swift` | `Describe`, `PhotoLabels` | Typed logging with no model: splits on `, ; + and with עם` and new lines (decimal commas kept), reads grams, kg, ml, litres, counts, number words and `2x` in English and Hebrew, then matches each line with `FoodSearch` (English plurals made singular). Amount: grams if given, else count × the first serving (100 g without one), else the usual amount. `PhotoLabels.queries` turns Vision classifier labels into searches: confidence ≥ 0.1, generic labels (food, dish, plate…) dropped, at most 5. |
| `FoodVocab.swift` | `FoodVocab` | The food model's names. `food-vocab.json` = `{model, dim, scale, bits, names: [{en, he?}]}`, `food-vocab.bin` = `names × dim` float16 little-endian (`bits` 16 or missing), or int8 values then a float16 scale per row (`bits` 8); rows are made length 1 on load. `top`: cosine with the normalised photo embedding × `scale` (the model's logit scale), softmax over the whole list, best first. |
| `UsdaFoods.swift` | `UsdaTable` | The USDA table. Ids come from the FDC number, so never change the scheme. `search` (typed): every word must match. `candidates` (photo meals): any word may match; the first word and words naming the cut or kind count double, names with the same cooking method come first, raw foods aren't offered for cooked ones, "lean only" meat comes last unless asked for, restaurant chains last. `synonyms` covers names the table spells another way (entrecote is rib eye); `fatSeparately` leaves out foods that already include cooking fat. |
| `MealScan.swift` | `ScannedMeal`, `MealScan`, `MealScanError` | The two Gemini prompts, the JSON formats, and reading the answers. Grams are kept in 1–3,000; impossible nutrition is worked out again from the macros. |
| `Plate.swift` | `Plate`, `PlateDish`, `PlateItem` | What's about to be logged. Dish weight: parts keep their shares. Part weight: only that part, and the dish's cooking fat follows until you set it. |
| `GeminiMeals.swift` | `MealAnalyzing`, `GeminiMeals` | The network side, with the request function passed in so tests need no network. |
| `FamilyLink.swift` | `FamilyFile`, `FamilyEntry`, `FamilySession`, `FamilyPlannedSession`, `FamilyLink` | The family contract. See below. |

## The App folder

| File | What it does |
|---|---|
| `FeastApp.swift` | `@main`, `AppNav` (tab, You sheet, log sheet with an optional time), `RootView`, `FeastTabBar` (the family tab bar with a centre **+**), avatar toolbar. On launch and on return to foreground it reads the family file and Health weights. |
| `Store.swift` | `@MainActor` store. JSON in Application Support/FEAST: `profile`, `foods`, `entries`, `water`, `weighins`, `meals` (saved meals), `checkins`, `days` (days marked as not fully logged), `targets` (the targets each day had, so a new goal doesn't rewrite the past; days before this existed use today's rules). `records` is every day for Progress. `estimate`, `dueCheckIn`, `answerCheckIn`, `resetLearnedBurn`; `weightTrend` over the counted readings, which also sets the profile weight; `publishWidget` rewrites the snapshot and reloads widgets only when it changed. A damaged file is copied aside and not overwritten. `training(on:)` = your week merged with the family file; `targets(on:)` = `Targets.day` on it; `mealPlan(on:)` = `MealPlan.day`. |
| `TodayView.swift` | The one main screen: kcal left and macro bars (tap → `WhyView`), the weekly check-in card when one is due, warnings, training today, the coach card (the next planned meal), the hourly timeline with planned meals as dashed rows (tap to log), water against the day's target, the morning weigh-in, and "Not everything logged today" at the end of the timeline. Long-press an entry to have it again or save its meal. |
| `TrainingWeekView.swift` | `TrainingWeekEditor` (a row per weekday, + to add; a new session can go on several days at once; wake and bed time; "Copy my week from LIFT"), used in onboarding and as `TrainingWeekScreen` from You. |
| `LogSheet.swift` | Search (local + Open Food Facts after 450 ms); scan (barcode, then label photo); photo of your food; type what you ate; quick add; "usually around this time"; saved meals and yesterday's or last week's meals; recent. Adding keeps the sheet open (a tick on the row, **Done · N** to close), so several foods go in at once. |
| `QuickLogViews.swift` | `FoodClassifier` (FEAST's food model when bundled, else Vision `VNClassifyImageRequest`; on the phone, no network), `FoodModel` (`FoodCLIP` through `VNCoreMLRequest`, centre crop, then `FoodVocab.top`: the best name always, others at 3 % chance or more, up to 5), `FoodPhotoView` ("Looks like" chips, then local and Open Food Facts matches; you set the amount), `DescribeView` (lines matched as you type, each with a grams stepper and a tap to change the food), `FoodPickerSheet`. |
| `PhotoMealView.swift` | `PhotoMealView` (photo, description, **Find foods**, then the plate; the photo and text stay after an error), `PhotoMealSetupView` (what is sent, and the key; shown once, and from You), `UIImage.forUpload` (1,024 px JPEG drawn again, so no location data). |
| `PlateView.swift` | The plate: a section per dish with weights to type over, **Estimate** marks, swap, remove, split, add by search, barcode or another photo, **Log Foods**. |
| `KeyStore.swift` | The Gemini key in the Keychain (this phone only), and `PhotoMealAccess` (key and consent). "Delete all FEAST data" removes both. |
| `FoodViews.swift` | `FoodAmountView` (serving chips, grams, time, **Add**), `LabelEntryView`, `QuickAddView`, `EntryEditView`. |
| `Scanner.swift` | VisionKit `DataScannerViewController` (EAN-13/8, UPC-E, Code 128), photo picker, Vision OCR grouped into rows (right-to-left when Hebrew). |
| `FoodLookup.swift` | Barcode: your saved foods first, then Open Food Facts. `found` / `notFound` / `offline`; anything but `found` goes to the label photo. |
| `Health.swift` | Writes energy, protein, carbs, fat, water and body mass (sync id per entry and a timestamp version, so an edit replaces the old sample and deletes follow); reads body mass from other sources and, for women, menstrual-cycle starts. |
| `ProgressTab.swift` | `Metric` (name, unit, colour, number format) and `ProgressData` (everything Progress draws, worked out off the main thread when something changes and Progress is showing). The dashboard: up to three findings, then cards for trends, nutrition and habits. |
| `MetricView.swift` | One number over time: ranges 1W to All, by day, week or month, touch to read a day; then what's behind it (pace and fight day, how the burn adds up, check-ins, training against rest days, the foods it came from). `MetricChart` draws every full-size chart. |
| `NutritionView.swift` | Every nutrient against target for today, 1W, 1M or 3M; tap one for its top foods. |
| `WeighInList.swift` | Every reading, with a switch to leave it out of the trend. |
| `Demo.swift` | Debug builds only: made-up data and launch arguments for the screenshot job. |
| `YouView.swift`, `OnboardingView.swift` | Profile, goal and rate, your burn (learned or formula, "Use the formula again"), fight date, sounds, Health, family status, reset. Onboarding is six short steps (welcome, body, outside training, training week, goal, targets) and pre-fills weight and the week from the family file. |
| `Theme.swift`, `Components.swift`, `Feedback.swift` | Green accent and macro colours; `MacroBar`, `ValueStepper`, `NumberField`; the family's sound and haptic set. |

## The science

Every number comes from a published rule. Change a rule only with a source, and update the test that pins it.

**Daily burn**

- Resting: Mifflin–St Jeor (1990), or Cunningham (1980) `500 + 22 × lean mass` when body fat is entered (closer for trained people; Tinsley 2019).
- Body fat when not entered: Deurenberg (1991) `1.2 × BMI + 0.23 × age − 10.8 × sex − 5.4`, shown as an estimate.
- Everyday activity: FAO/WHO/UNU (2004) physical activity level 1.4 / 1.7 / 2.0, the low end of each band because training is added session by session.
- Training: the watch's active energy when there is one, else Compendium of Physical Activities METs, net of rest: `(MET − 1) × kg × hours`.

**Goal**

- Energy per kg of change: Forbes (2000) / Hall (2007), fat share `F / (F + 10.4)`, 9,400 kcal per kg fat and 1,800 per kg lean.
- Cutting 0.25–1 % of body weight a week (Helms 2014); gaining 0.25–0.5 % (Iraki 2019). The rate is clamped to these.
- Floor: never below 30 kcal per kg lean mass after training (energy availability; Loucks 2011, IOC REDs 2023). Raising it adds a warning.

**Macros**

- Protein 1.8 g/kg; when cutting 2.6 g/kg lean mass (Helms 2014; ISSN 2017).
- Carbs by the day's training load (ACSM / Academy / Dietitians of Canada 2016): rest or light 3–5 g/kg, moderate 5–7, high 6–10, very high 8–12. Cut takes the low end, maintain the middle, gain the high end.
- Fat: the rest, at least 20 % of calories (ACSM 2016). If fat would fall under that, carbs give way and a warning shows when they drop below the band.
- Load: hard minutes (moderate or hard intensity) under 45 → light; up to 75 → moderate; total up to 180 → high; more → very high.

**Meal plan (`MealPlan`)**

When (`slots`), from your wake and bed time (default 07:00 and 23:00) and the day's sessions:

1. Before each session: a pre-meal 2–3 h out with about 1 g carbs per kg for each hour before (1–4 g/kg in 1–4 h), low fat and fibre. With under 2 h since waking: a small carb snack (0.3 g/kg) 45 min before. With under 3.5 h since the last session: none, the meal after that one is the pre-meal too.
2. During a session over an hour: 30 g carbs an hour (the low end of 30–60 g; Jeukendrup 2014).
3. After: 30 min after the end, 0.3 g/kg protein (Moore 2015) and 1 g/kg carbs; 1.2 g/kg and low fat when the next session is under 8 h away (Burke 2017). Straight into another session (under 45 min): only the last one gets a post-meal.
4. Breakfast 30 min after waking, unless a training meal is within 1.5 h of it. Protein 1 h before bed (Res 2012), unless the post-meal is already that late.
5. Gaps over 5 h with no session in them get ordinary meals, evenly spaced, so protein comes every 3–5 h (Areta 2013; Schoenfeld and Aragon 2018).

How much (`fill`): training carbs first (scaled down to 80 % of the day's carbs if they'd take more, so ordinary meals keep some), the rest to ordinary meals (bed 0.3 share; on a day with no ordinary meal, to the post-meals). Protein by weight: meals, breakfast, post and bed 1, pre 0.75, snack and during 0. Fat: meals 1, bed 0.8, post 0.5 (0.2 when refuelling), pre 0.2. Each macro adds up exactly to the day's target.

**Learning your burn (`Adaptive`)**

The formula is a starting point. Once a week (first after two weeks) Today shows a check-in:

- Weight: the trend is an exponentially weighted average, 10 % per day (Walker, The Hacker's Diet 2005), with missing days filled by a straight line. Readings you switched off and fight week (7 days before to 2 days after) don't count.
- Window: the last 21 days up to yesterday; for women with cycle starts in Health, one whole cycle (21–40 days, the last start within 14 days), so cycle water is the same at both ends.
- Needs 14 fully logged days (two thirds of a cycle window), 4 counted weigh-ins and a 13-day span. Days marked "not everything logged" are left out.
- Burn = mean intake on logged days − least-squares weight slope × energy per kg (Forbes/Hall, above). The fitted slope is used, not the trend, because the trend lags. The mean training energy is taken off, so what's learned is the burn outside training; each day's sessions are still added on top.
- Proposal: halfway from the current number to the observed one, with the observed held within 75–135 % of the formula. You accept or skip; either way the check-in is saved and the next is a week later.

**Progress (`Analysis`)**

- Averages use only days that are over, have food logged and aren't marked as missing something. Today is drawn paler and left out.
- Hitting a target: within 10 % of it; for protein and fibre, at least 90 % of it.
- The burn's range is 95 %: Student's t × the standard error of the fitted weight slope (times the energy in a kg), combined with the standard error of mean intake over the days that weren't logged. Food logged wrongly isn't in it, and the screen says so.
- Fight day: the trend's pace over 14 days carried on in a straight line, with the average's own delay ((1 − α) / α = 9 days) taken out, only when the fight is within 16 weeks.
- Findings look at the last 28 days and each needs a minimum of data (for example 4 hard training days before it says carbs are low), so a new log says nothing.

**Also each day**

- Water from drinks: EFSA (2010) adequate intake 2.5 L (men) or 2.0 L (women) × 0.8 (the share from drinks), plus 0.5 L per hour of training (ACSM 2007).
- Fibre: 14 g per 1,000 kcal (IOM 2005). Sodium is shown, not capped.

Not in v1, on purpose: fight-week water and sodium manipulation. It only appears later, and only with a coach or dietitian involved.

## Photo meals

Two requests to Google's Gemini API (`v1beta/interactions`, `store: false`) with your own key:

1. Photo and description → dishes, parts with their exact cut and cooking method, grams, and any cooking fat as a part of its own.
2. Up to 12 USDA candidates per part → the same cut or kind, then the nearest cooking method, or none. The shortlist stays with the part as **Close matches** when you tap it.

- **Numbers:** nutrition comes from the USDA table. Grams are Gemini's estimates for you to correct. With no matching food, or when the second request fails, the part keeps Gemini's own values and is marked **Estimate**. This is the one place a number doesn't come from a published source, so it must always be marked.
- **Oil is never counted twice.** When a dish has a cooking-fat part, its other parts are looked up without frying words, and foods that already include the fat (fried, breaded, sautéed, scrambled, restaurant dishes) aren't offered.
- **Weights** are the food as served. A dish's weight includes its oil and breading.
- **Models:** `gemini-3.5-flash-lite`, then `gemini-3.1-flash-lite` when it's busy or out of its daily limit, twice each. `gemini-3.8-flash` was mostly overloaded on the free plan when this was tested (15 December 2026).
- **Checked** on 14 meal photos with descriptions: every ingredient looked for was found and every fried meal got an oil line. Calories haven't been checked against weighed meals yet.
- A wrong key comes back as HTTP 400 (`API_KEY_INVALID`). The free limit is 15 requests a minute per model.

## The food photo model

The on-phone version, used without a key or internet.


Zero-shot CLIP (Radford 2021): the photo and every food name go into one vector space, and the nearest names win, so a food is recognised once its name is in a list, with no training on photos of it.

- Model: MobileCLIP2-S0 (Apple 2025, `open_clip` `dfndr2b`), image encoder only on the phone (11 M parameters, 256 × 256, centre crop); the text vectors are made once on a computer. It replaced MobileCLIP2-S2 (36 M) to make the app smaller: the rule was to keep at least 90 % of S2's scores (92.1 % on Food-101, 71.1 % on 178 other foods).
- Names: about 8,900, from the built-in foods, `ml/vocab/extra.tsv`, Food-101, Wikidata dishes on 8+ Wikipedias and filtered Open Food Facts categories; Hebrew where known. Each is the mean of five prompt templates (prompt ensembling, Radford 2021), stored as 8 bits per value with a scale per row (no measurable loss).
- Fine-tuned on Food-101 with WiSE-FT weight averaging (Wortsman 2022): half fine-tuned, half original. S0: 85.9 → 88.9 % on Food-101, other foods 66.0 → 65.8 % (the fine-tuned model alone: 60.7 %).
- Compressed by `ml/compress.py` (`ml/compress-plan.json`): Core ML lookup tables (palettization, iOS 17: one table per tensor) on a weight with each output channel scaled to −1…1, the scale applied by a multiply after the layer. Bits per layer from measured sensitivity: 10 layers stay float16, 28 get 8 bits, 38 get 6, 14 get 4. Image encoder 22.7 → 7.8 MB at 87.9 % / 65.4 %; names 9.1 → 4.6 MB. The whole model went from 80 to about 12.6 MB. `ml/README.md` has every result.
- The guess only picks a search: you choose the match and set the amount. This model never estimates weight.

## The family contract

File `family.json` in App Group `group.com.shon.family`; keys `fight`, `lift`, `feast`. Each app rewrites only its own entry and keeps the others (decode, replace its own key, encode).

- FEAST **reads** `sessions` from FIGHT and LIFT, and `upcoming` (planned sessions for the next 7 days) from LIFT. A planned session with a logged one of the same kind group (gym; kickboxing/sparring) within 3 h counts as done.
- Weigh-ins: each app publishes only the latest reading typed into it (`bodyWeight`, `bodyWeightDate`). The others import it with source `family`. No app owns the weight.
- Fight date: read from whichever app has one still ahead.
- FEAST **writes** its own entry: `bodyWeight`, `bodyWeightDate`, `fightDate`. It never writes sessions.
- `upcoming` is optional; files without it still decode. FIGHT and LIFT must carry the field in their structs too, or they would drop it when they rewrite the file.

## Shared look

The family look is the shared `FamilyUI` (cards, choice rows, primary button, More section, big numbers, tab bar with a centre button) in each app's accent: FIGHT red, LIFT blue, FEAST green. Same dark-first palette, same avatar → You sheet, same sounds and haptics. Macro colours: protein pink-red, carbs orange, fat yellow, water blue.
