#if DEBUG
    import Foundation

    // The demo mode App Store material is recorded in: `-demo` on launch. It swaps two inputs, the stored entries and
    // the date, and saves nothing. Everything on screen is still drawn and added up by the app itself.
    extension Ledger {
        static func demo() -> Ledger {
            let items: [(String.LocalizationValue, Double, Kind, Int)] = [
                ("Rent share", 420, .home, 1), ("Oat flat white", 4.8, .coffee, 2), ("Dumplings, 12", 11.5, .food, 3),
                ("Tram pass", 49, .ride, 4), ("Farmers’ market", 23.4, .food, 6), ("Late film, two seats", 26, .fun, 8),
                ("Filter beans", 14, .coffee, 9), ("Light bulbs", 9.9, .home, 11),
                ("Noodles in the rain", 13.2, .food, 13),
                ("Night bus", 3.1, .ride, 14), ("Record fair", 31, .fun, 15), ("Birthday cake", 28.5, .food, 16),
                ("Oat flat white", 4.8, .coffee, 17), ("Bakery, too much", 16.2, .food, 18),
            ]
            return Ledger(
                entries: items.map { Entry(name: String(localized: $0.0), amount: $0.1, kind: $0.2, day: $0.3) },
                month: String(localized: "May"), today: 18, saves: false)
        }
    }
#endif
