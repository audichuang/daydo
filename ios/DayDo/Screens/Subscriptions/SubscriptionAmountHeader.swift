import SwiftUI
import DayDoCore

/// Centred hero amount header above the subscription desk pad (or top of the right column on iPad/Mac).
/// Shows one line per currency (never summed across currencies) with rolling digits.
struct SubscriptionAmountHeader: View {
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var summary: SubscriptionMonthSummary
    var today: LocalDay
    var defaultCurrency: String

    private enum MonthRelation {
        case past, current, future
    }

    private var relation: MonthRelation {
        let currentMonth = today.firstOfMonth
        let shown = summary.month.firstOfMonth
        if shown < currentMonth { return .past }
        if shown > currentMonth { return .future }
        return .current
    }

    private var caption: String {
        switch relation {
        case .current: "本月還要付"
        case .future: "\(summary.month.month) 月要付"
        case .past: "\(summary.month.month) 月已付"
        }
    }

    private var primaryLines: [(currency: String, text: String)] {
        if summary.totalsByCurrency.isEmpty {
            return [(defaultCurrency, SubscriptionSchedule.formatAmount(.zero, currency: defaultCurrency))]
        }
        return summary.totalsByCurrency.map { entry in
            let value = relation == .current ? entry.remaining : entry.total
            return (entry.currency, SubscriptionSchedule.formatAmount(value, currency: entry.currency))
        }
    }

    private var currentMonthTotalCaption: String? {
        guard relation == .current, !summary.totalsByCurrency.isEmpty else { return nil }
        let formatted = summary.totalsByCurrency.map { entry in
            SubscriptionSchedule.formatAmount(entry.total, currency: entry.currency)
        }.joined(separator: " · ")
        return "本月總額 \(formatted)"
    }

    private var heroFontSize: CGFloat {
        if primaryLines.count > 1 {
            return SubscriptionMetrics.heroMultiCurrencySize
        }
        return isRegular ? SubscriptionMetrics.heroAmountRegular : SubscriptionMetrics.heroAmountPhone
    }

    var body: some View {
        VStack(spacing: 4) {
            VStack(spacing: 2) {
                ForEach(primaryLines, id: \.currency) { line in
                    Text(line.text)
                        .font(.system(size: heroFontSize, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Palette.text)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .animation(Motion.count(reduceMotion), value: primaryLines.map(\.text))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("subscriptions.heroAmount")

            Text(caption)
                .txt(13, .medium)
                .foregroundStyle(Palette.textTertiary)
                .accessibilityIdentifier("subscriptions.heroCaption")

            // Other months keep the empty line, so turning a page does not move the desk pad.
            let totalLine = currentMonthTotalCaption
            Text(totalLine ?? " ")
                .txt(12, .medium)
                .monospacedDigit()
                .foregroundStyle(Palette.textSecondary)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(Motion.count(reduceMotion), value: totalLine)
                .padding(.top, 2)
                .accessibilityHidden(totalLine == nil)
                .accessibilityIdentifier("subscriptions.heroTotal")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, isRegular ? 8 : 6)
    }
}
