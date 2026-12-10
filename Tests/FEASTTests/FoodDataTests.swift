import XCTest

final class BarcodeTests: XCTestCase {
    func testCheckDigit() {
        XCTAssertTrue(Barcode.isValid("4006381333931"))
        XCTAssertFalse(Barcode.isValid("4006381333932"))
        XCTAssertTrue(Barcode.isValid("96385074"))
    }

    func testNormalized() {
        XCTAssertEqual(Barcode.normalized("036000291452"), "0036000291452") // UPC-A to EAN-13
        XCTAssertEqual(Barcode.normalized("04006381333931"), "4006381333931") // GTIN-14
        XCTAssertEqual(Barcode.normalized(" 7290000066318\n"), "7290000066318")
        XCTAssertNil(Barcode.normalized("7290000066319"))
        XCTAssertNil(Barcode.normalized("12345"))
    }

    func testLookupKeysAndIsrael() {
        XCTAssertEqual(Barcode.lookupKeys("0036000291452"), ["0036000291452", "036000291452"])
        XCTAssertTrue(Barcode.isIsraeli("7290000066318"))
        XCTAssertFalse(Barcode.isIsraeli("4006381333931"))
    }
}

final class OpenFoodFactsTests: XCTestCase {
    func testProduct() throws {
        let json = """
        {"status":1,"product":{"code":"7290000066318","product_name":"Peanut snack","product_name_he":"במבה",
         "brands":"Osem, Nestle","nutriments":{"energy-kcal_100g":543,"proteins_100g":"16","carbohydrates_100g":36,
         "fat_100g":36.5,"salt_100g":1.0},"serving_quantity":"25","serving_size":"25 g","quantity":"80 g"}}
        """
        let f = try XCTUnwrap(OpenFoodFacts.food(fromProductJSON: Data(json.utf8)))
        XCTAssertEqual(f.name, "Peanut snack")
        XCTAssertEqual(f.nameHe, "במבה")
        XCTAssertEqual(f.brand, "Osem")
        XCTAssertEqual(f.barcode, "7290000066318")
        XCTAssertEqual(f.per100.kcal, 543)
        XCTAssertEqual(f.per100.protein, 16)
        XCTAssertEqual(f.per100.sodium!, 400, accuracy: 0.01) // 1 g salt = 0.4 g sodium
        XCTAssertEqual(f.servings.map(\.grams), [25, 80])
        XCTAssertEqual(f.source, .openFoodFacts)
        XCTAssertFalse(f.isDrink)
    }

    func testMissingAndKilojoules() {
        XCTAssertNil(OpenFoodFacts.food(fromProductJSON: Data(#"{"status":0}"#.utf8)))
        // No energy at all: not usable.
        XCTAssertNil(OpenFoodFacts.food(fromProductJSON: Data(#"{"status":1,"product":{"product_name":"X","nutriments":{}}}"#.utf8)))
        let kj = #"{"status":1,"product":{"product_name":"Juice","quantity":"1 l","nutriments":{"energy_100g":200}}}"#
        let f = OpenFoodFacts.food(fromProductJSON: Data(kj.utf8))
        XCTAssertEqual(f?.per100.kcal ?? 0, 47.8, accuracy: 0.1)
        XCTAssertEqual(f?.servings.map(\.grams), [1000])
    }

    func testSearch() {
        let json = #"{"products":[{"product_name":"A","nutriments":{"energy-kcal_100g":100}},{"product_name":"B","nutriments":{}}]}"#
        XCTAssertEqual(OpenFoodFacts.foods(fromSearchJSON: Data(json.utf8)).map(\.name), ["A"])
    }

    func testPackageGrams() {
        XCTAssertEqual(OpenFoodFacts.packageGrams("45 g"), 45)
        XCTAssertEqual(OpenFoodFacts.packageGrams("1 kg"), 1000)
        XCTAssertEqual(OpenFoodFacts.packageGrams("1,5 l"), 1500)
        XCTAssertEqual(OpenFoodFacts.packageGrams("500 מ\"ל"), 500)
        XCTAssertNil(OpenFoodFacts.packageGrams("6 x 30 g"))
        XCTAssertNil(OpenFoodFacts.packageGrams(nil))
    }
}

final class LabelParserTests: XCTestCase {
    func testHebrewLabel() {
        let r = LabelParser.parse(lines: [
            "ערכים תזונתיים ל-100 גרם",
            "אנרגיה (קלוריות) 452",
            "חלבונים (גרם) 6.5",
            "פחמימות (גרם) 61,2",
            "מתוכן סוכרים (גרם) 28",
            "שומנים (גרם) 20",
            "מתוכם חומצות שומן רוויות (גרם) 9.1",
            "נתרן (מ\"ג) 180",
            "גודל מנה: 30 גרם"
        ])
        XCTAssertTrue(r.isComplete)
        XCTAssertFalse(r.byOrder)
        XCTAssertEqual(r.per100.kcal, 452)
        XCTAssertEqual(r.per100.protein, 6.5)
        XCTAssertEqual(r.per100.carbs, 61.2, accuracy: 0.001)
        XCTAssertEqual(r.per100.sugar, 28)
        XCTAssertEqual(r.per100.fat, 20) // not the saturated row
        XCTAssertEqual(r.per100.sodium, 180)
        XCTAssertEqual(r.servingGrams, 30)
    }

    func testEnglishLabelWithKilojoules() {
        let r = LabelParser.parse(lines: [
            "Nutrition facts per 100 g",
            "Energy 1500 kJ / 359 kcal",
            "Fat 12.0 g",
            "of which saturates 3.1 g",
            "Carbohydrate 55 g",
            "of which sugars 20 g",
            "Fibre 3 g",
            "Protein 8 g."
        ])
        XCTAssertTrue(r.isComplete)
        XCTAssertEqual(r.per100.kcal, 359)
        XCTAssertEqual(r.per100.fat, 12)
        XCTAssertEqual(r.per100.carbs, 55)
        XCTAssertEqual(r.per100.sugar, 20)
        XCTAssertEqual(r.per100.fiber, 3)
        XCTAssertEqual(r.per100.protein, 8)
    }

    func testKilojoulesOnly() {
        let r = LabelParser.parse(lines: ["Energy 2092 kJ"])
        XCTAssertEqual(r.per100.kcal, 500, accuracy: 0.5)
    }

    /// Names unreadable (Hebrew not recognised): the Israeli row order.
    func testRowOrderFallback() {
        let r = LabelParser.parse(lines: ["~~ 452", "~~ 6.5", "~~ 61.2", "~~ 28", "~~ 20"])
        XCTAssertTrue(r.byOrder)
        XCTAssertTrue(r.isComplete)
        XCTAssertEqual(r.per100.kcal, 452)
        XCTAssertEqual(r.per100.sugar, 28)
        XCTAssertEqual(r.per100.fat, 20)
    }

    func testNumbers() {
        XCTAssertEqual(LabelParser.numbers(in: "2,5 g"), [2.5])
        XCTAssertEqual(LabelParser.numbers(in: "1,500 kj"), [1500])
        XCTAssertEqual(LabelParser.numbers(in: "359."), [359])
        XCTAssertEqual(LabelParser.numbers(in: "<0.5"), [0.5])
        XCTAssertEqual(LabelParser.numbers(in: "1500 / 359"), [1500, 359])
    }
}

final class SearchTests: XCTestCase {
    func food(_ en: String, _ he: String? = nil) -> Food {
        Food(name: en, nameHe: he, per100: Nutrients(kcal: 100), source: .manual)
    }

    func testHebrewNormalisation() {
        XCTAssertEqual(FoodSearch.normalize("שָׁלוֹם"), "שלומ")
        XCTAssertEqual(FoodSearch.normalize("קוטג'"), "קוטג")
        XCTAssertEqual(FoodSearch.normalize("Rice"), "rice")
        XCTAssertTrue(FoodSearch.isHebrew("במבה"))
        XCTAssertFalse(FoodSearch.isHebrew("bamba"))
    }

    func testSearchBothLanguages() {
        let foods = [food("Cottage cheese 5%", "קוטג' 5%"), food("Chicken breast", "חזה עוף"),
                     food("Chicken thigh", "פרגית"), food("Rice, white", "אורז לבן")]
        XCTAssertEqual(FoodSearch.search(foods, query: "chick").count, 2)
        XCTAssertEqual(FoodSearch.search(foods, query: "קוטג").first?.name, "Cottage cheese 5%")
        XCTAssertEqual(FoodSearch.search(foods, query: "עוף").first?.name, "Chicken breast")
        XCTAssertEqual(FoodSearch.search(foods, query: "rice white").first?.name, "Rice, white")
        XCTAssertTrue(FoodSearch.search(foods, query: "pizza").isEmpty)
    }

    func testUsesBreakTies() {
        let a = food("Chicken breast"), b = food("Chicken thigh")
        XCTAssertEqual(FoodSearch.search([a, b], query: "chicken", uses: [b.id: 5]).first?.id, b.id)
    }

    func testBuiltinFoods() {
        let all = BuiltinFoods.all
        XCTAssertGreaterThan(all.count, 40)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(BuiltinFoods.all.map(\.id), all.map(\.id)) // stable
        for f in all {
            XCTAssertTrue(f.per100.isConsistent, f.name)
            XCTAssertNotNil(f.nameHe, f.name)
        }
    }
}

final class NutrientsTests: XCTestCase {
    func testScaleAndSum() {
        let n = Nutrients(kcal: 200, protein: 10, carbs: 20, fat: 8, sugar: 5)
        let half = n.scaled(toGrams: 50)
        XCTAssertEqual(half.kcal, 100)
        XCTAssertEqual(half.sugar, 2.5)
        XCTAssertNil(half.fiber)
        let total = Nutrients.sum([half, half])
        XCTAssertEqual(total.protein, 10)
        XCTAssertEqual(total.sugar, 5)
    }

    func testConsistency() {
        XCTAssertTrue(Nutrients(kcal: 164, protein: 10, carbs: 20, fat: 4.4).isConsistent)
        XCTAssertFalse(Nutrients(kcal: 50, protein: 10, carbs: 20, fat: 8).isConsistent) // a typo
        XCTAssertEqual(Nutrients.kcal(fromKJ: 418.4), 100, accuracy: 0.001)
    }

    func testFormatting() {
        XCTAssertEqual(12.4.macro, "12")
        XCTAssertEqual(3.46.macro, "3.5")
        XCTAssertEqual(4.0.macro, "4")
        XCTAssertEqual(12.5.plain, "12.5")
        XCTAssertEqual(359.0.plain, "359")
    }
}
