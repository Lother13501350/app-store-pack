import Foundation
import Observation

enum Kind: String, Codable, CaseIterable, Identifiable {
    case food, coffee, ride, home, fun

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .coffee: "cup.and.saucer.fill"
        case .ride: "tram.fill"
        case .home: "house.fill"
        case .fun: "ticket.fill"
        }
    }
    var name: String {
        switch self {
        case .food: String(localized: "Food")
        case .coffee: String(localized: "Coffee")
        case .ride: String(localized: "Getting around")
        case .home: String(localized: "Home")
        case .fun: String(localized: "Fun")
        }
    }
}

struct Entry: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var amount: Double
    var kind: Kind
    var day: Int
}

/// The month's spending. A real install starts empty and keeps its entries in UserDefaults.
@MainActor @Observable
final class Ledger {
    private(set) var entries: [Entry]
    let month: String
    let today: Int
    let weeklyBudget: Double
    private let saves: Bool

    init(entries: [Entry], month: String, today: Int, weeklyBudget: Double = 160, saves: Bool) {
        self.entries = entries
        self.month = month
        self.today = today
        self.weeklyBudget = weeklyBudget
        self.saves = saves
    }

    func add(_ amount: Double, _ kind: Kind) {
        entries.append(Entry(name: kind.name, amount: amount, kind: kind, day: today))
        if saves, let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: "entries") }
    }

    var total: Double { entries.reduce(0) { $0 + $1.amount } }
    func total(on day: Int) -> Double { entries.filter { $0.day == day }.reduce(0) { $0 + $1.amount } }
    var byKind: [(kind: Kind, total: Double)] {
        Kind.allCases.map { kind in (kind, entries.filter { $0.kind == kind }.reduce(0) { $0 + $1.amount }) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
    }
    var thisWeek: ClosedRange<Int> { max(1, today - 6)...today }
    var spentThisWeek: Double { thisWeek.reduce(0) { $0 + total(on: $1) } }

    static func launched() -> Ledger {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-demo") { return .demo() }
        #endif
        let stored = UserDefaults.standard.data(forKey: "entries").flatMap {
            try? JSONDecoder().decode([Entry].self, from: $0)
        }
        return Ledger(
            entries: stored ?? [], month: Date.now.formatted(.dateTime.month(.wide)),
            today: Calendar.current.component(.day, from: .now), saves: true)
    }
}

func money(_ amount: Double) -> String { amount.formatted(.number.precision(.fractionLength(2))) }
