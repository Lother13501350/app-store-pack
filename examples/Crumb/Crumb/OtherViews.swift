import SwiftUI

/// A till: an amount, what it was for, print.
struct AddView: View {
    @Environment(Ledger.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var cents = 0
    @State private var kind = Kind.coffee

    var body: some View {
        VStack(spacing: 18) {
            Text(money(Double(cents) / 100)).font(.system(size: 64, weight: .black, design: .monospaced))
                .contentTransition(.numericText(value: Double(cents))).opacity(cents == 0 ? 0.25 : 1).padding(.top, 30)
                .accessibilityIdentifier("amount")
            HStack(spacing: 8) {
                ForEach(Kind.allCases) { item in
                    Button {
                        withAnimation(.snappy) { kind = item }
                    } label: {
                        Image(systemName: item.symbol).font(.system(size: 20, weight: .semibold)).frame(
                            maxWidth: .infinity
                        )
                        .frame(height: 50)
                        .background(kind == item ? Ink.counter : Ink.blue.opacity(0.07), in: .rect(cornerRadius: 16))
                    }
                    .accessibilityIdentifier("kind-\(item.rawValue)").accessibilityLabel(item.name)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: 3), spacing: 8) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "00", "0", "⌫"], id: \.self) { key in
                    Button {
                        withAnimation(.snappy(duration: 0.18)) { press(key) }
                    } label: {
                        Text(verbatim: key).font(.system(size: 26, weight: .semibold, design: .monospaced)).frame(
                            maxWidth: .infinity
                        )
                        .frame(height: 54).background(Ink.blue.opacity(0.07), in: .rect(cornerRadius: 16))
                    }
                    .accessibilityIdentifier("key-\(key)")
                }
            }
            Button {
                let amount = Double(cents) / 100
                let chosen = kind
                dismiss()
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    withAnimation(.spring(duration: 0.7)) { ledger.add(amount, chosen) }
                }
            } label: {
                Text("Print it").font(.system(size: 19, weight: .bold)).frame(maxWidth: .infinity).frame(height: 60)
                    .background(Ink.blue, in: .rect(cornerRadius: 20)).foregroundStyle(Ink.paper)
            }
            .disabled(cents == 0).accessibilityIdentifier("print")
        }
        .buttonStyle(.plain).foregroundStyle(Ink.blue).padding(.horizontal, 22).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Ink.paper)
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": cents /= 10
        case "00": cents = min(cents * 100, 9_999_999)
        default: cents = min(cents * 10 + (Int(key) ?? 0), 9_999_999)
        }
    }
}

/// Each kind of spending as a strip of paper, as long as its share.
struct WhereView: View {
    @Environment(Ledger.self) private var ledger
    @State private var shown = false

    var body: some View {
        let kinds = ledger.byKind
        let top = kinds.first?.total ?? 1
        VStack(alignment: .leading, spacing: 14) {
            Text("Where it went").font(.system(size: 38, weight: .black)).padding(.bottom, 10)
            ForEach(Array(kinds.enumerated()), id: \.element.kind) { index, item in
                GeometryReader { space in
                    let length = max(0.46, sqrt(item.total / top))
                    HStack {
                        Image(systemName: item.kind.symbol).font(.system(size: 20, weight: .semibold)).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.kind.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            Text(money(item.total)).font(.system(size: 22, weight: .black, design: .monospaced))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).frame(width: shown ? space.size.width * length : 60, height: 84)
                    .background(
                        index == 0 ? Ink.blue : Ink.paper,
                        in: .rect(topLeadingRadius: 0, bottomTrailingRadius: 18, topTrailingRadius: 18)
                    )
                    .foregroundStyle(index == 0 ? Ink.paper : Ink.blue)
                    .animation(.spring(duration: 0.8, bounce: 0.2).delay(Double(index) * 0.07), value: shown)
                }
                .frame(height: 84).padding(.leading, -24)
            }
            Spacer()
        }
        .padding(.horizontal, 24).padding(.top, 28).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
        .onAppear { shown = true }.accessibilityIdentifier("where")
    }
}

/// What is left of this week, and the days that used it up.
struct WeekView: View {
    @Environment(Ledger.self) private var ledger
    @State private var shown = false

    var body: some View {
        let left = ledger.weeklyBudget - ledger.spentThisWeek
        let days = Array(ledger.thisWeek)
        let top = max(days.map { ledger.total(on: $0) }.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 8) {
            Text(left >= 0 ? "Left this week" : "Over this week").font(.system(size: 22, weight: .bold))
            Text(money(abs(left))).font(.system(size: 78, weight: .black, design: .monospaced)).minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(left >= 0 ? Ink.blue : Ink.red).accessibilityIdentifier("left")
            Text("of \(money(ledger.weeklyBudget))").font(.system(size: 16, weight: .medium, design: .monospaced))
                .opacity(0.6)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(days, id: \.self) { day in
                    VStack(spacing: 8) {
                        Text(verbatim: "\(Int(ledger.total(on: day).rounded()))").font(
                            .system(size: 13, weight: .semibold, design: .monospaced)
                        )
                        .opacity(ledger.total(on: day) == 0 ? 0.35 : 1)
                        RoundedRectangle(cornerRadius: 10).fill(day == ledger.today ? Ink.blue : Ink.paper)
                            .frame(height: shown ? 12 + 250 * ledger.total(on: day) / top : 12)
                        Text(verbatim: "\(day)").font(
                            .system(size: 15, weight: day == ledger.today ? .black : .medium, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 330, alignment: .bottom).padding(.top, 34)
            Spacer()
        }
        .padding(.horizontal, 24).padding(.top, 28).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.25)) { shown = true } }.accessibilityIdentifier(
            "week")
    }
}
