import Foundation

// Two things the user adds to any correction in the inspector. A range: the correction works only between two
// frequencies and leaves the rest as it is. A measured profile is fitted again from its measurements within the range
// (all its filters go there); a preset keeps its filters as it came in `fullRange` and plays filters fitted to its own
// curve within the range and to no change outside it, until the range is the whole one again. And custom filters:
// bells and shelves played on every channel after everything else, at full strength whatever the Calibration effect's
// Amount, within the correction stage's sections (the ones that don't fit beside the rest aren't played; the inspector
// says so). Boosts bring the preamp down to make room, as the headphone adjustment's do.

/// A preset as it came, before a range limited it.
public struct FullRangePreset: Codable, Hashable, Sendable {
    public var channels: [CalibrationChannel]
    public var preamp: Double

    public init(channels: [CalibrationChannel], preamp: Double) {
        self.channels = channels
        self.preamp = preamp
    }
}

extension CalibrationLimits {
    /// The bottoms of the range offered (nil: the whole range; for a measured profile, from the speaker's −6 dB point).
    public static let lowFrequencyChoices: [Double?] = [nil, 30, 40, 50, 60, 80, 100, 150, 200, 300, 500]
    /// The tops of the range offered.
    public static let highFrequencyChoices: [Double] = [100, 150, 200, 300, 500, 1_000, 2_000, 5_000, 10_000, 15_000,
                                                        20_000]

    /// Whether the range is the whole one.
    public var isFullRange: Bool { lowFrequency == nil && highFrequency >= CalibrationGrid.high }

    /// "100 Hz", "2 kHz", "1.5 kHz".
    public static func label(_ hertz: Double) -> String {
        hertz >= 1000 ? String(format: "%g kHz", hertz / 1000) : "\(Int(hertz.rounded())) Hz"
    }
}

extension CalibrationProfile {
    /// The most custom filters a profile keeps.
    public static let maximumCustomFilters = 10

    /// The profile corrected only from `low` (nil: the bottom of the whole range) up to `high` (see the top of this
    /// file). A measured profile is fitted again from its measurements; a preset fitted to its own curve within the
    /// range, or put back as it came for the whole range. The adjustment and custom filters stay.
    public func limited(from low: Double?, to high: Double, sampleRate: Double = 48_000) -> CalibrationProfile {
        var limits = self.limits
        limits.lowFrequency = low
        limits.highFrequency = max(high, (low ?? 0) * 1.5)
        if canRefit {
            return refitted(target: target, limits: limits, alignsSpeakers: alignment?.isOn ?? true, sampleRate: sampleRate)
        }
        var profile = self
        profile.limits = limits
        let preset = fullRange ?? FullRangePreset(channels: channels, preamp: preamp)
        if limits.isFullRange {
            profile.channels = preset.channels
            profile.preamp = preset.preamp
            profile.fullRange = nil
            return profile
        }
        let range = (low ?? CalibrationGrid.low)...limits.highFrequency
        profile.channels = preset.channels.map { channel in
            CalibrationChannel(filters: CalibrationFitter.fitBand(of: channel.filters, range: range, sampleRate: sampleRate),
                               delay: channel.delay, level: channel.level)
        }
        profile.preamp = min(0, CalibrationFitter.preamp(for: profile.channels.map(\.filters), sampleRate: sampleRate))
        profile.fullRange = preset
        return profile
    }

    /// The sections the correction's own filters and the adjustment take on the busiest channel.
    private var sectionsBeforeCustomFilters: Int {
        (channels.map { $0.filters.filter(\.isOn).count }.max() ?? 0) + adjustmentFilters.filter(\.isOn).count
    }

    /// How many switched-on custom filters can play beside the rest.
    public var roomForCustomFilters: Int { max(0, CalibrationLimits.maximumFilters - sectionsBeforeCustomFilters) }

    /// The custom filters as they play: the switched-on ones, as many as there is room for.
    public var playedCustomFilters: [CalibrationFilter] {
        Array((customFilters ?? []).filter(\.isOn).prefix(roomForCustomFilters))
    }

    /// The profile with other custom filters (none: nil).
    public func withCustomFilters(_ filters: [CalibrationFilter]) -> CalibrationProfile {
        var profile = self
        profile.customFilters = filters.isEmpty ? nil : Array(filters.prefix(Self.maximumCustomFilters))
        return profile
    }

    /// What the custom filters add in dB: their response and the extra room the preamp makes for them. With the
    /// preset's curve and `adjustmentCurve` it makes `curve`.
    public func customCurve(sampleRate: Double, at frequencies: [Double] = CalibrationGrid.frequencies) -> [Double] {
        CalibrationFilter.response(of: playedCustomFilters, preamp: playedPreamp - adjustedPreamp, sampleRate: sampleRate,
                                   at: frequencies)
    }

    /// Several channels' curves as they play (`curve`), reading the preamp once.
    public func curves(channels indices: [Int], sampleRate: Double,
                       at frequencies: [Double] = CalibrationGrid.frequencies) -> [[Double]] {
        let preamp = playedPreamp
        return indices.map { index in
            CalibrationFilter.response(of: playedFilters(channel: index), preamp: preamp + channel(index).level,
                                       sampleRate: sampleRate, at: frequencies)
        }
    }
}

extension CalibrationFilter {
    /// A custom filter's starting point: a bell 3 dB up at Q 1.4, or a shelf 3 dB up.
    public static func custom(_ kind: Kind, frequency: Double, gain: Double = 3) -> CalibrationFilter {
        CalibrationFilter(kind, frequency: frequency, gain: gain, q: kind == .peaking ? 1.41 : 1 / 2.0.squareRoot())
    }

    /// What a custom filter may be set to.
    public static let customFrequencyRange: ClosedRange<Double> = 20...20_000
    public static let customGainRange: ClosedRange<Double> = -18...12
    public static let customQRange: ClosedRange<Double> = 0.3...10

    /// The filter kept within what a custom filter may be (a shelf's Q at most 0.707, where it has no bump).
    public func clampedForCustom() -> CalibrationFilter {
        var filter = self
        filter.frequency = min(max(frequency, Self.customFrequencyRange.lowerBound), Self.customFrequencyRange.upperBound)
        filter.gain = min(max(gain, Self.customGainRange.lowerBound), Self.customGainRange.upperBound)
        let topQ = kind == .peaking ? Self.customQRange.upperBound : 1 / 2.0.squareRoot()
        filter.q = min(max(q, Self.customQRange.lowerBound), topQ)
        return filter
    }

    /// "Bell", "Low shelf", "High shelf", "Low-pass".
    public var kindTitle: String {
        switch kind {
        case .peaking: "Bell"
        case .lowShelf: "Low shelf"
        case .highShelf: "High shelf"
        case .lowPass: "Low-pass"
        }
    }
}
