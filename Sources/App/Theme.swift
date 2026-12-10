import SwiftUI
import UIKit

/// FEAST's brand: what makes the shared family look (Family/FamilyUI.swift) FEAST rather than FIGHT or LIFT.
enum Brand {
    /// Fresh green. FIGHT is red, LIFT is blue; everything else is shared.
    static let accent = Color(red: 34 / 255.0, green: 197 / 255.0, blue: 94 / 255.0)
    /// Where "More" sections remember being open.
    static let moreKeyPrefix = "feast.more."
}

/// FEAST's colours and fonts. Surfaces and type come from the shared family theme.
enum Theme {
    static let accent = Brand.accent
    static let canvas = FamilyTheme.canvas
    static let card = FamilyTheme.card
    static let raised = FamilyTheme.raised
    static let cardRadius = FamilyTheme.cardRadius

    static func number(_ size: CGFloat) -> Font { FamilyTheme.number(size) }

    // One colour per macro, used everywhere (bars, chips, the timeline).
    static let protein = Color(red: 1.0, green: 0.36, blue: 0.45)
    static let carbs = Color(red: 1.0, green: 0.62, blue: 0.11)
    static let fat = Color(red: 0.96, green: 0.79, blue: 0.26)
    static let water = Color(red: 0.25, green: 0.68, blue: 1.0)
}

extension Date {
    /// "14:30"
    var clock: String { formatted(date: .omitted, time: .shortened) }
}
