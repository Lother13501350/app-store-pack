import SwiftUI

/// The month as one long receipt: every entry is a printed line.
struct ReceiptView: View {
    @Environment(Ledger.self) private var ledger

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    ForEach(ledger.entries) { entry in
                        line(entry).id(entry.id)
                            .transition(
                                .asymmetric(insertion: .push(from: .top).combined(with: .opacity), removal: .opacity))
                    }
                    footer.id("end")
                }
                .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 46)
                .background(Paper().fill(Ink.paper).shadow(color: Ink.blue.opacity(0.16), radius: 22, y: 12))
                .padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 130)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("receipt")
            .onChange(of: ledger.entries.count) {
                withAnimation(.spring(duration: 0.9)) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(verbatim: "CRUMB").font(.system(size: 40, weight: .black, design: .monospaced)).tracking(6)
            Text("\(ledger.month), so far").font(.system(size: 15, weight: .medium, design: .monospaced))
            Dashes().padding(.vertical, 14)
        }
    }

    private func line(_ entry: Entry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: String(format: "%02d", entry.day)).opacity(0.45).fixedSize()
            Text(entry.name).lineLimit(1).layoutPriority(1)
            Leader()
            Text(money(entry.amount)).fontWeight(.semibold).fixedSize()
        }
        .font(.system(size: 15, design: .monospaced))
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Dashes().padding(.vertical, 14)
            HStack(alignment: .firstTextBaseline) {
                Text("TOTAL").font(.system(size: 17, weight: .bold, design: .monospaced))
                Spacer()
                Text(money(ledger.total)).font(.system(size: 34, weight: .black, design: .monospaced))
                    .contentTransition(.numericText(value: ledger.total)).accessibilityIdentifier("total")
            }
            Barcode(values: (1...31).map { ledger.total(on: $0) }).frame(height: 62).padding(.top, 20)
            Text("One bar a day. Thicker days cost more.").font(.system(size: 11, design: .monospaced)).opacity(0.55)
                .padding(.top, 8)
        }
    }
}

/// A barcode that means something: each day's bar is as thick as its spending.
struct Barcode: View {
    var values: [Double]

    var body: some View {
        Canvas { context, size in
            let slot = size.width / Double(values.count)
            let top = max(values.max() ?? 1, 1)
            for (day, value) in values.enumerated() {
                let width = value == 0 ? 1 : 2 + (slot - 3) * sqrt(value / top)
                let bar = CGRect(x: Double(day) * slot, y: 0, width: width, height: size.height)
                context.fill(Path(bar), with: .color(Ink.blue.opacity(value == 0 ? 0.25 : 1)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Paper torn off a printer: straight sides, a saw-tooth bottom.
struct Paper: Shape {
    func path(in rect: CGRect) -> Path {
        let tooth = 12.0
        let count = Int((rect.width / tooth).rounded())
        let step = rect.width / Double(count)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 7))
        for index in 0..<count {
            let right = rect.maxX - Double(index) * step
            path.addLine(to: CGPoint(x: right - step / 2, y: rect.maxY))
            path.addLine(to: CGPoint(x: right - step, y: rect.maxY - 7))
        }
        path.closeSubpath()
        return path
    }
}

struct Dashes: View {
    var body: some View {
        Line().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).frame(height: 1.5)
    }
}

private struct Leader: View {
    var body: some View {
        Line().stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 6])).frame(height: 1.5).opacity(
            0.35
        )
        .frame(minWidth: 12)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: CGPoint(x: rect.minX, y: rect.midY))
            $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
