import SwiftUI
import AppKit

// Plans page (v5, Figma "17 · Claude plans, recommendation"). Opened from Plan check.
// Plan names follow PlanCatalog (Claude: Free, Pro, Max, Ultra), not the older "Max 5x / Max 20x"
// labels in the Figma frame (renamed in late October 2026).

@MainActor
struct PlansPage: View {
    @ObservedObject var store: Store
    @ObservedObject var history: UsageHistory
    let app: String
    var now: Date = Date()
    var back: () -> Void

    var body: some View {
        let a = PlanAdvice.make(app: app, history: history, now: now)
        let best = Self.suggested(a)
        let name = store.name(app)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button("Back", systemImage: "chevron.left", action: back)
                    .iconButton()
                    .help("Back")
                Text("\(name) plans").font(.title3.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }

            Text("Based on your last 30 days of \(name). The bar shows how much of each plan your usual week would fill.")
                .font(.callout).foregroundStyle(Palette.subtitle)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                ForEach(PlanCatalog.plans(app)) { p in
                    PlanRow(plan: p, advice: a, appName: name, isBest: p == best)
                }
            }

            if let cur = a.current, cur.weekly != nil {
                valueCard(a, current: cur, best: best)
            }

            Text("Estimates from TAB's own readings. Prices as listed on \(PlanCatalog.pricesSite(app)) on \(PlanCatalog.checkedOn). TAB never changes your plan.")
                .font(.subheadline).foregroundStyle(Palette.faint)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                // Plain labels, not the shared 104pt ButtonText width, so both fit the 308pt row.
                if let best, let url = PlanCatalog.manageURL(app) {
                    Button(action: back) { Text("Not now") }
                        .secondaryButton()
                    Button { NSWorkspace.shared.open(url) } label: {
                        Text("Switch to \(best.name) on \(PlanCatalog.siteName(app))").lineLimit(1)
                    }
                    .primaryButton()
                    .help("Opens \(PlanCatalog.siteName(app)) in your browser. TAB never changes your plan.")
                } else {
                    Button(action: back) { ButtonText("Done") }
                        .secondaryButton()
                }
            }
        }
        .padding(16)
    }

    static func suggested(_ a: PlanAdvice) -> Plan? {
        switch a.verdict {
        case .switchDown(let p, _), .switchUp(let p, _): return p
        default: return nil
        }
    }

    private func valueCard(_ a: PlanAdvice, current cur: Plan, best: Plan?) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("What you get for what you pay").font(.body.weight(.semibold))
                valueRow("Now · \(cur.name)", dollars: a.dollarsUsed, of: cur.monthlyPrice,
                         fraction: a.usualWeek / 100, color: Pill.blueLiquid)
                if let best, let pr = a.projected(best) {
                    valueRow("On \(best.name)", dollars: best.monthlyPrice * min(pr.usual, 100) / 100, of: best.monthlyPrice,
                             fraction: pr.usual / 100, color: Pill.greenLiquid)
                }
            }
        }
    }

    private func valueRow(_ label: String, dollars: Double, of price: Double, fraction: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.callout).foregroundStyle(Palette.subtitle)
                Spacer()
                Text("$\(Int(dollars.rounded())) of $\(Int(price))").font(.callout.weight(.semibold)).monospacedDigit()
            }
            FitBar(fraction: fraction, color: color)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One plan: name, price, a tag, how much of it a usual week would fill, and one line on fit.
struct PlanRow: View {
    let plan: Plan
    let advice: PlanAdvice
    let appName: String
    let isBest: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        let pr = advice.projected(plan)
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(plan.name).font(.body.weight(.semibold))
                    Text(plan.priceText).font(.callout).foregroundStyle(Palette.subtitle)
                    Spacer(minLength: 6)
                    if let t = tag { PlanTag(text: t.text, tint: t.tint) }
                }
                if let pr {
                    FitBar(fraction: pr.usual / 100, color: barColor(pr))
                }
                Text(note(pr)).font(.callout).foregroundStyle(Palette.subtitle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .overlay { if isBest { shape.strokeBorder(Pill.greenText.opacity(0.45), lineWidth: 1) } }
        .accessibilityElement(children: .combine)
        .help(plan.approximate ? "\(appName) \(plan.name)'s limits aren't published as a number. TAB estimates them." : "")
    }

    private var isCurrent: Bool { plan == advice.current }

    private var tag: (text: String, tint: Color)? {
        if isCurrent { return ("Current", Color.accentColor) }
        if isBest, case .switchDown(_, _) = advice.verdict, let cur = advice.current {
            return ("Best fit · save $\(Int(cur.monthlyPrice - plan.monthlyPrice))", Pill.greenText)
        }
        if isBest { return ("Covers you", Pill.greenText) }
        if let pr = advice.projected(plan), pr.busiest > 100 { return ("Too small", Color.secondary) }
        return nil
    }

    private func barColor(_ pr: (usual: Double, busiest: Double)) -> Color {
        if isCurrent { return Pill.blueLiquid }
        if pr.busiest > 100 { return Pill.redLiquid }
        if advice.fits(plan) && (advice.current.map { plan.monthlyPrice < $0.monthlyPrice } ?? false) { return Pill.greenLiquid }
        return Pill.blueLiquid
    }

    private func note(_ pr: (usual: Double, busiest: Double)?) -> String {
        guard let pr else {
            return "\(plan.app == "claude" ? "Anthropic" : "OpenAI") doesn't publish this plan's limits, so TAB can't compare it."
        }
        let u = Int(pr.usual.rounded()), b = Int(pr.busiest.rounded())
        var s: String
        if isCurrent {
            s = "Your plan now. You use about \(u)% of it."
        } else if pr.usual > 100 {
            s = "You'd run out most weeks."
        } else if pr.busiest > 100 {
            s = "You'd run out in busy weeks."
        } else if pr.usual < 15 {
            s = "Far more than you need."
        } else {
            s = "Your usual week fills about \(u)%. Busiest week, about \(b)%."
        }
        if !isCurrent, let days = advice.sessionLimitDays(on: plan), days > 0, pr.usual <= 100 {
            s += " The 5-hour limit would have run out on \(days) day\(days == 1 ? "" : "s")."
        }
        if plan.noSessionLimit { s += " No 5-hour limit." }
        return s
    }
}

struct PlanTag: View {
    let text: String
    let tint: Color
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.16)))
    }
}

/// A thin bar: how much of a plan a week fills. Past 100% it stays full.
struct FitBar: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
