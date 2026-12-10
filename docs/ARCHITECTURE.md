# FEAST architecture

How FEAST works and how its code is laid out. Read this before changing code, and update it in the same commit when a change makes it wrong. FIGHT and LIFT have the same kind of file in `docs/ARCHITECTURE.md`.

## In one paragraph

FEAST is an on-device food log and fuelling coach for fighters. Each day it works out a calorie and macro target from your body, your everyday activity and that day's training (read from FIGHT and LIFT through the family file), and the coach card says what to eat next around training. Foods come from built-in USDA basics, Open Food Facts (barcode and search) or a photo of the nutrition label read on the phone. All data is JSON files in Application Support. There is no account and no server.

## Layout

| Path | What lives there |
|---|---|
| `Sources/FeastKit/` | Pure logic with no UI: maths, rules, parsers. Compiled into both the app and the test target. |
| `Sources/App/` | SwiftUI screens, `Store`, HealthKit, the barcode scanner, label OCR, sounds. |
| `Sources/App/Family/` | `FamilyUI.swift`, `HoldCountdown.swift`. **Copies of LIFT's originals** (`scripts/sync-family-ui.sh ../feast` in LIFT). Never edit them here. |
| `Config/FEAST.entitlements` | HealthKit and the App Group `group.com.shon.family`. |
| `Tests/FEASTTests/` | XCTest: `FoodDataTests` (barcodes, Open Food Facts, label parser, search, nutrients), `ScienceTests` (energy, targets, timing), `LogAndFamilyTests` (family file, food log, body weight). |
| `project.yml` | XcodeGen. The `.xcodeproj` isn't committed. |
| `.github/workflows/build.yml` | macOS CI on every push: tests on a simulator, an unsigned Release build, Info.plist key checks, ad-hoc codesign with entitlements, and a `FEAST-IPA` artifact. |

## FeastKit, file by file

| File | Key types | Rules worth knowing |
|---|---|---|
| `Nutrients.swift` | `Nutrients`, `Double.macro`, `.plain` | Per 100 g on a food, totals on an entry. Sodium in mg. `isConsistent`: stated kcal within 20 % (or 15 kcal) of 4/4/9 Atwater energy; used to flag label and database typos. |
| `Models.swift` | `Food`, `Serving`, `Entry`, `WaterEntry`, `Profile`, `Lifestyle`, `Goal`, `WeighIn`, `BodyWeight` | An `Entry` stores its own nutrients, so editing a food never changes past days. Drinks are per 100 ml and treated as grams. `BodyWeight.latestOwn` is the only reading FEAST shares (typed into FEAST), so nothing echoes between apps. |
| `Barcode.swift` | `Barcode.normalized`, `isValid`, `lookupKeys`, `isIsraeli` | GS1 check digit. UPC-A becomes EAN-13 with a leading 0. Israeli codes start 729. |
| `OpenFoodFacts.swift` | `OpenFoodFacts.productURL`, `searchURL`, `food(fromProductJSON:)`, `foods(fromSearchJSON:)`, `packageGrams` | Read-only API v2 by barcode, `cgi/search.pl` for text. User-Agent `FEAST-iOS/1.0`, no personal data. kJ → kcal ÷ 4.184; salt → sodium ÷ 2.5. No calories → not usable (nil). |
| `LabelParser.swift` | `LabelParser.parse(lines:)` | Rows found by Hebrew or English name; saturated, trans, cholesterol and polyol rows are skipped. kJ/kcal pairs pick kcal by the 4.184 ratio. When no names are read, the Israeli row order (energy, protein, carbs, sugars, fat) is used and `byOrder` is set. The user always confirms the values. |
| `Search.swift` | `FoodSearch.normalize`, `score`, `search`, `isHebrew` | Strips niqqud, geresh and quotes; maps final letters (ם→מ etc.). Every query word must start, equal or (3+ letters) be inside a word of the name. Ties go to the foods you log most. |
| `BuiltinFoods.swift` | `BuiltinFoods.all` | About 56 basics, USDA FoodData Central values, English and Hebrew names. Ids are hashed from the English name, so never rename one. |
| `Energy.swift` | `TrainingSession`, `Energy` | See "The science" below. |
| `Targets.swift` | `DayTargets`, `TrainingLoad`, `Targets.day` | See "The science" below. `reasons` and `warnings` are shown on the Why screen. |
| `Timing.swift` | `MealAdvice`, `Timing.next` | The coach card. See "The science". |
| `Log.swift` | `FoodLog` | Day filter, totals, hour buckets, the timeline's hours (6–23, widened by entries), recent foods, usual amounts, daily totals for Progress. |
| `FamilyLink.swift` | `FamilyFile`, `FamilyEntry`, `FamilySession`, `FamilyPlannedSession`, `FamilyLink` | The family contract. See below. |

## The App folder

| File | What it does |
|---|---|
| `FeastApp.swift` | `@main`, `AppNav` (tab, You sheet, log sheet with an optional time), `RootView`, `FeastTabBar` (the family tab bar with a centre **+**), avatar toolbar. On launch and on return to foreground it reads the family file and Health weights. |
| `Store.swift` | `@MainActor` store. JSON in Application Support/FEAST: `profile`, `foods`, `entries`, `water`, `weighins`. A damaged file is copied aside and not overwritten. `targets(on:)` = `Targets.day` with `training(on:)` from the family file. |
| `TodayView.swift` | The one main screen: kcal left and macro bars (tap → `WhyView`), warnings, training today, the coach card, the hourly timeline, water, the morning weigh-in. |
| `LogSheet.swift` | Search (local + Open Food Facts after 450 ms), scan, label photo, quick add, recent. |
| `FoodViews.swift` | `FoodAmountView` (serving chips, grams, time, **Add**), `LabelEntryView`, `QuickAddView`, `EntryEditView`. |
| `Scanner.swift` | VisionKit `DataScannerViewController` (EAN-13/8, UPC-E, Code 128), photo picker, Vision OCR grouped into rows (right-to-left when Hebrew). |
| `FoodLookup.swift` | Barcode: your saved foods first, then Open Food Facts. `found` / `notFound` / `offline`; anything but `found` goes to the label photo. |
| `Health.swift` | Writes energy, protein, carbs, fat, water and body mass (sync id per entry so edits and deletes follow); reads body mass from other sources. |
| `ProgressTab.swift` | Weight trend, 14-day calories against target, protein days hit. |
| `YouView.swift`, `OnboardingView.swift` | Profile, goal and rate, fight date, sounds, Health, family status, reset. Onboarding is five short steps and pre-fills weight from the family file. |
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

**Timing (`Timing.next`)**

1. In a session: over 60 min, 30–60 g carbs an hour; otherwise water.
2. Within 2 h after, and no protein since: 0.3 g/kg protein (Moore 2015), carbs up to 1 g/kg; when the next session is under 8 h away, 1 g/kg now and low fat and fibre (Burke 2017).
3. A session in 1–4 h: about 1 g/kg carbs per whole hour left (1–4 g/kg in 1–4 h), low fat and fibre. Under 1 h: a small carb snack only if hungry.
4. Targets hit: done for today.
5. From 2 h before bed: 30–40 g slow protein (Res 2012).
6. Otherwise a normal meal: 0.4 g/kg protein (Schoenfeld and Aragon 2018) and an even share of the carbs left.

Not in v1, on purpose: fight-week water and sodium manipulation. It only appears later, and only with a coach or dietitian involved.

## The family contract

File `family.json` in App Group `group.com.shon.family`; keys `fight`, `lift`, `feast`. Each app rewrites only its own entry and keeps the others (decode, replace its own key, encode).

- FEAST **reads** `sessions` from FIGHT and LIFT, and `upcoming` (planned sessions for the next 7 days) from LIFT. A planned session with a logged one of the same kind group (gym; kickboxing/sparring) within 3 h counts as done.
- Weigh-ins: each app publishes only the latest reading typed into it (`bodyWeight`, `bodyWeightDate`). The others import it with source `family`. No app owns the weight.
- Fight date: read from whichever app has one still ahead.
- FEAST **writes** its own entry: `bodyWeight`, `bodyWeightDate`, `fightDate`. It never writes sessions.
- `upcoming` is optional; files without it still decode. FIGHT and LIFT must carry the field in their structs too, or they would drop it when they rewrite the file.

## Shared look

The family look is the shared `FamilyUI` (cards, choice rows, primary button, More section, big numbers, tab bar with a centre button) in each app's accent: FIGHT red, LIFT blue, FEAST green. Same dark-first palette, same avatar → You sheet, same sounds and haptics. Macro colours: protein pink-red, carbs orange, fat yellow, water blue.
