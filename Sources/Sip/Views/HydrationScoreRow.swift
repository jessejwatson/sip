import SwiftUI

/// "Hydration score 82 ↑ Mostly there", or "Building your score" until enough days have counted.
struct HydrationScoreRow: View {
    @Environment(Store.self) private var store

    var body: some View {
        // Today joins the score when the work day ends, so re-check each minute while open.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let _ = context.date
            content(store.hydrationScore(at: store.now()))
        }
    }

    @ViewBuilder
    private func content(_ score: HydrationScore?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "drop.circle")
                .foregroundStyle(.tint)
            Text("Hydration score")
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            if let score {
                Text("\(score.score)")
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(score.score)))
                if let symbol = Self.trendSymbol(score.trend) {
                    Image(systemName: symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(score.band.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text("Building your score")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.snappy, value: score)
        .help(Self.help(score))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(score))
    }

    /// Only up and down get an arrow; flat and no trend show nothing.
    static func trendSymbol(_ trend: HydrationScore.Trend?) -> String? {
        switch trend {
        case .up: "arrow.up.right"
        case .down: "arrow.down.right"
        case .flat, nil: nil
        }
    }

    static func help(_ score: HydrationScore?) -> String {
        let about = "How consistently you've reached your goal over your last \(HydrationScore.windowDays) work days. Recent days count more."
        guard score != nil else {
            return "\(about) Your score appears after \(HydrationScore.minimumDays) work days."
        }
        return about
    }

    static func accessibilityLabel(_ score: HydrationScore?) -> String {
        guard let score else { return "Hydration score: building your score" }
        let trend = switch score.trend {
        case .up: ", trending up"
        case .down: ", trending down"
        case .flat, nil: ""
        }
        return "Hydration score \(score.score) out of 100, \(score.band.title)\(trend)"
    }
}
