import Foundation

/// Everyday basics that work offline, in English and Hebrew. Values per 100 g from USDA FoodData
/// Central (SR Legacy / Foundation), rounded. Packaged products come from barcodes instead.
enum BuiltinFoods {
    private static func f(_ en: String, _ he: String, _ kcal: Double, _ p: Double, _ c: Double, _ fat: Double,
                          fiber: Double? = nil, drink: Bool = false, _ servings: [(String, Double)] = []) -> Food {
        // Stable ids, so logs and "recent" survive app updates.
        let id = UUID(uuidString: uuidString(en)) ?? UUID()
        return Food(id: id, name: en, nameHe: he, per100: Nutrients(kcal: kcal, protein: p, carbs: c, fat: fat, fiber: fiber),
                    servings: servings.map { Serving(name: $0.0, grams: $0.1) }, source: .builtin, verified: true, isDrink: drink)
    }

    /// A UUID made from the name (FNV-1a), so the same food keeps the same id.
    private static func uuidString(_ s: String) -> String {
        var h1: UInt64 = 0xcbf29ce484222325, h2: UInt64 = 0x84222325cbf29ce4
        for b in s.utf8 {
            h1 = (h1 ^ UInt64(b)) &* 0x100000001b3
            h2 = (h2 ^ UInt64(b)) &* 0x100000001b3 &+ 7
        }
        let hex = String(format: "%016llx%016llx", h1, h2)
        let a = Array(hex)
        return "\(String(a[0..<8]))-\(String(a[8..<12]))-\(String(a[12..<16]))-\(String(a[16..<20]))-\(String(a[20..<32]))"
    }

    static let all: [Food] = [
        // Proteins
        f("Chicken breast, cooked", "חזה עוף מבושל", 165, 31, 0, 3.6, [("1 breast", 120)]),
        f("Chicken thigh, cooked", "פרגית מבושלת", 209, 26, 0, 10.9, [("1 thigh", 100)]),
        f("Turkey breast, cooked", "חזה הודו מבושל", 147, 30, 0, 2.1),
        f("Beef, lean mince, cooked", "בשר בקר טחון רזה מבושל", 217, 26, 0, 11.8),
        f("Beef steak, cooked", "סטייק בקר", 252, 29, 0, 14.6),
        f("Salmon, cooked", "סלמון מבושל", 206, 22, 0, 12.4, [("1 fillet", 150)]),
        f("Tuna in water, drained", "טונה במים", 116, 26, 0, 0.8, [("1 can, drained", 112)]),
        f("Egg, whole", "ביצה", 143, 12.6, 0.7, 9.5, [("1 large egg", 50)]),
        f("Egg white", "חלבון ביצה", 52, 10.9, 0.7, 0.2, [("1 egg white", 33)]),
        f("Tofu, firm", "טופו", 144, 17.3, 2.8, 8.7),
        // Dairy
        f("Cottage cheese", "קוטג'", 98, 11.1, 3.4, 4.3),
        f("Greek yoghurt, plain 0%", "יוגורט יווני 0%", 59, 10.2, 3.6, 0.4, [("1 cup", 170)]),
        f("Milk 3%", "חלב 3%", 60, 3.2, 4.8, 3.2, drink: true, [("1 glass", 240)]),
        f("Milk 1%", "חלב 1%", 42, 3.4, 5, 1, drink: true, [("1 glass", 240)]),
        f("Yellow cheese (gouda)", "גבינה צהובה", 356, 24.9, 2.2, 27.4, [("1 slice", 20)]),
        // Grains and starches
        f("White rice, cooked", "אורז לבן מבושל", 130, 2.7, 28, 0.3, fiber: 0.4, [("1 cup", 158)]),
        f("Brown rice, cooked", "אורז מלא מבושל", 123, 2.7, 25.6, 1, fiber: 1.6, [("1 cup", 195)]),
        f("Pasta, cooked", "פסטה מבושלת", 158, 5.8, 30.9, 0.9, fiber: 1.8, [("1 cup", 140)]),
        f("Couscous, cooked", "קוסקוס מבושל", 112, 3.8, 23.2, 0.2, fiber: 1.4),
        f("Bulgur, cooked", "בורגול מבושל", 83, 3.1, 18.6, 0.2, fiber: 4.5),
        f("Quinoa, cooked", "קינואה מבושלת", 120, 4.4, 21.3, 1.9, fiber: 2.8),
        f("Oats, dry", "שיבולת שועל", 379, 13.2, 67.7, 6.5, fiber: 10.1, [("1/2 cup", 40)]),
        f("Potato, boiled", "תפוח אדמה מבושל", 87, 1.9, 20.1, 0.1, fiber: 1.8, [("1 medium", 170)]),
        f("Sweet potato, baked", "בטטה אפויה", 90, 2, 20.7, 0.2, fiber: 3.3, [("1 medium", 150)]),
        f("Pita bread", "פיתה", 275, 9.1, 55.7, 1.2, fiber: 2.2, [("1 pita", 60)]),
        f("White bread", "לחם לבן", 266, 8.9, 49.2, 3.3, fiber: 2.7, [("1 slice", 30)]),
        f("Whole wheat bread", "לחם מלא", 252, 12.4, 42.7, 3.5, fiber: 6, [("1 slice", 30)]),
        f("Rice cakes", "פריכיות אורז", 387, 8.2, 81.5, 2.8, fiber: 4.2, [("1 cake", 9)]),
        // Fruit and vegetables
        f("Banana", "בננה", 89, 1.1, 22.8, 0.3, fiber: 2.6, [("1 medium", 118)]),
        f("Apple", "תפוח", 52, 0.3, 13.8, 0.2, fiber: 2.4, [("1 medium", 182)]),
        f("Orange", "תפוז", 47, 0.9, 11.8, 0.1, fiber: 2.4, [("1 medium", 131)]),
        f("Dates, Medjool", "תמרים מג'הול", 277, 1.8, 75, 0.2, fiber: 6.7, [("1 date", 24)]),
        f("Grapes", "ענבים", 69, 0.7, 18.1, 0.2, fiber: 0.9),
        f("Watermelon", "אבטיח", 30, 0.6, 7.6, 0.2, fiber: 0.4),
        f("Cucumber", "מלפפון", 15, 0.7, 3.6, 0.1, fiber: 0.5, [("1 medium", 200)]),
        f("Tomato", "עגבנייה", 18, 0.9, 3.9, 0.2, fiber: 1.2, [("1 medium", 123)]),
        f("Red pepper", "פלפל אדום", 31, 1, 6, 0.3, fiber: 2.1),
        f("Broccoli, cooked", "ברוקולי מבושל", 35, 2.4, 7.2, 0.4, fiber: 3.3),
        f("Carrot", "גזר", 41, 0.9, 9.6, 0.2, fiber: 2.8),
        f("Avocado", "אבוקדו", 160, 2, 8.5, 14.7, fiber: 6.7, [("1/2 avocado", 68)]),
        // Israeli staples
        f("Hummus", "חומוס", 166, 7.9, 14.3, 9.6, fiber: 6),
        f("Tahini", "טחינה גולמית", 595, 17, 21.2, 53.8, fiber: 9.3, [("1 tbsp", 15)]),
        f("Falafel", "פלאפל", 333, 13.3, 31.8, 17.8, fiber: 4.9, [("1 ball", 17)]),
        f("Chickpeas, cooked", "גרגירי חומוס מבושלים", 164, 8.9, 27.4, 2.6, fiber: 7.6),
        f("Lentils, cooked", "עדשים מבושלות", 116, 9, 20.1, 0.4, fiber: 7.9),
        // Fats, nuts, extras
        f("Olive oil", "שמן זית", 884, 0, 0, 100, [("1 tbsp", 13.5)]),
        f("Peanut butter", "חמאת בוטנים", 588, 25, 20, 50, fiber: 6, [("1 tbsp", 16)]),
        f("Almonds", "שקדים", 579, 21.2, 21.6, 49.9, fiber: 12.5, [("a handful", 28)]),
        f("Walnuts", "אגוזי מלך", 654, 15.2, 13.7, 65.2, fiber: 6.7),
        f("Honey", "דבש", 304, 0.3, 82.4, 0, [("1 tbsp", 21)]),
        f("Sugar", "סוכר", 387, 0, 100, 0, [("1 tsp", 4)]),
        f("Dark chocolate 70%", "שוקולד מריר 70%", 598, 7.8, 45.9, 42.6, fiber: 10.9),
        // Drinks
        f("Orange juice", "מיץ תפוזים", 45, 0.7, 10.4, 0.2, drink: true, [("1 glass", 240)]),
        f("Sports drink", "משקה איזוטוני", 26, 0, 6.4, 0, drink: true, [("1 bottle", 500)]),
        f("Cola", "קולה", 42, 0, 10.6, 0, drink: true, [("1 can", 330)]),
        f("Black coffee", "קפה שחור", 1, 0.1, 0, 0, drink: true, [("1 cup", 240)])
    ]
}
