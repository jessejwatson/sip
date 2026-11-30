import Foundation

/// A 0–100 measure of how consistently the work-hours goal is hit over recent weeks.
///
/// Health outcomes track long-term habitual intake, and urine markers reset within about 24 hours,
/// so this is a rolling, recency-weighted average rather than a streak. Pure logic: callers pass in
/// each counted day's credit, most recent first.
struct HydrationScore: Equatable, Sendable {
    /// Most recent counted work days considered.
    static let windowDays = 20
    /// How far back to look for counted days, in calendar days including today.
    static let lookbackDays = 90
    /// A counted day's weight halves every this many counted days.
    static let halfLifeDays = 10.0
    /// Below this many counted days there isn't enough data to score.
    static let minimumDays = 5
    /// Gap in points between the recent and older halves needed to call a trend.
    static let trendThreshold = 5.0

    enum Band: Equatable, Sendable {
        case consistent, mostlyThere, patchy, fallingShort

        init(score: Int) {
            switch score {
            case 90...: self = .consistent
            case 75..<90: self = .mostlyThere
            case 50..<75: self = .patchy
            default: self = .fallingShort
            }
        }

        var title: String {
            switch self {
            case .consistent: "Consistent"
            case .mostlyThere: "Mostly there"
            case .patchy: "Patchy"
            case .fallingShort: "Falling short"
            }
        }
    }

    enum Trend: Equatable, Sendable {
        case up, down, flat
    }

    var score: Int
    var band: Band
    /// nil when there are too few older days to compare against.
    var trend: Trend?
    /// Counted days the score is based on, at most `windowDays`.
    var days: Int

    /// Credit for one day: the fraction of the goal reached, capped at 1 because the benefit
    /// levels off once needs are met. 0 when the goal is 0.
    static func credit(totalML: Int, goalML: Int) -> Double {
        guard goalML > 0 else { return 0 }
        return min(Double(max(0, totalML)) / Double(goalML), 1)
    }

    /// Scores counted-day credits, most recent first. Only the first `windowDays` are used.
    /// nil while fewer than `minimumDays` days have counted ("Building your score").
    init?(credits: [Double]) {
        let credits = Array(credits.prefix(Self.windowDays))
        guard credits.count >= Self.minimumDays else { return nil }

        var weighted = 0.0
        var totalWeight = 0.0
        for (i, credit) in credits.enumerated() {
            let w = pow(0.5, Double(i) / Self.halfLifeDays)
            weighted += w * credit
            totalWeight += w
        }
        score = Int((100 * weighted / totalWeight).rounded())
        band = Band(score: score)
        trend = Self.trend(credits)
        days = credits.count
    }

    /// Plain mean of days 0–9 against days 10–19; nil if the older group has fewer than 5 days.
    static func trend(_ credits: [Double]) -> Trend? {
        let half = windowDays / 2
        let recent = credits.prefix(half)
        let older = credits.dropFirst(half).prefix(half)
        guard older.count >= minimumDays else { return nil }
        let mean = { (xs: ArraySlice<Double>) in xs.reduce(0, +) / Double(xs.count) }
        let gap = (mean(recent) - mean(older)) * 100
        // Small tolerance so a gap of exactly 5 isn't lost to floating-point error.
        if gap >= trendThreshold - 1e-9 { return .up }
        if gap <= -trendThreshold + 1e-9 { return .down }
        return .flat
    }
}
