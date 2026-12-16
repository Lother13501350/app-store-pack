import SwiftUI

@main
struct CrumbApp: App {
    @State private var ledger = Ledger.launched()

    #if DEBUG
        init() { if ProcessInfo.processInfo.arguments.contains("-notify") { Interruption.shared.schedule() } }
    #endif

    var body: some Scene {
        WindowGroup { RootView().environment(ledger) }
    }
}

struct RootView: View {
    @State private var tab = Tab.receipt
    @State private var adding = false

    enum Tab: String { case receipt, breakdown, week }

    var body: some View {
        ZStack(alignment: .bottom) {
            Ink.counter.ignoresSafeArea()
            switch tab {
            case .receipt: ReceiptView()
            case .breakdown: WhereView()
            case .week: WeekView()
            }
            bar
        }
        .tint(Ink.blue)
        .foregroundStyle(Ink.blue)
        .sheet(isPresented: $adding) { AddView().presentationDetents([.height(580)]).presentationCornerRadius(36) }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            item("receipt", "Receipt", .receipt)
            item("chart.bar.xaxis", "Where", .breakdown)
            item("calendar", "Week", .week)
            Button {
                adding = true
            } label: {
                Image(systemName: "plus").font(.system(size: 24, weight: .bold))
                    .frame(width: 64, height: 56).background(Ink.blue, in: .rect(cornerRadius: 20)).foregroundStyle(
                        Ink.paper)
            }
            .accessibilityIdentifier("add")
            .accessibilityLabel(Text("Add"))
        }
        .padding(8)
        .background(Ink.paper, in: .rect(cornerRadius: 28))
        .shadow(color: Ink.blue.opacity(0.18), radius: 18, y: 8)
        .padding(.horizontal, 20)
        .frame(maxWidth: 480)
    }

    private func item(_ symbol: String, _ title: LocalizedStringKey, _ value: Tab) -> some View {
        Button {
            withAnimation(.snappy) { tab = value }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .semibold))
            }
            .frame(maxWidth: .infinity).frame(height: 56).opacity(tab == value ? 1 : 0.4).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(value.rawValue)")
    }
}

enum Ink {
    static let counter = Color(red: 1.0, green: 0.83, blue: 0.27)
    static let paper = Color(red: 0.985, green: 0.985, blue: 0.965)
    static let blue = Color(red: 0.10, green: 0.16, blue: 0.62)
    static let red = Color(red: 0.91, green: 0.26, blue: 0.20)
}
