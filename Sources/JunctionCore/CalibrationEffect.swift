import Foundation
import JunctionKernel

// The Calibration effect: a CalibrationProfile run by the kernel's correction stage on an output. Its one parameter,
// Amount, scales the filters' gains in dB. The kernel gets an immutable block of coefficients made here for the
// chain's sample rate, on the router's queue, whenever the profile or Amount changes; it cross-fades to it over one
// buffer, so neither clicks and the sink isn't rebuilt.

extension CalibrationProfile {
    /// The profile at `amount` (0…1): every filter's gain, the adjustment's tilt and shelves, and the preamp that makes
    /// room for them, scaled in dB. A low- or high-pass has no gain to scale: it runs whole above 0 and is switched off
    /// at 0.
    /// Channels' delays and levels stay as they are.
    public func scaled(by amount: Double) -> CalibrationProfile {
        let amount = min(max(amount, 0), 1)
        guard amount != 1 else { return self }
        var scaled = self
        scaled.preamp = preamp * amount
        scaled.adjustment = adjustment?.scaled(by: amount)
        for c in scaled.channels.indices {
            for f in scaled.channels[c].filters.indices {
                scaled.channels[c].filters[f].gain *= amount
                if amount == 0, scaled.channels[c].filters[f].kind.isCut { scaled.channels[c].filters[f].isOn = false }
            }
        }
        return scaled
    }

    /// How many of an output's first channels the profile corrects: every one when it has a single entry (a
    /// headphone preset), otherwise one per entry. The rest pass through.
    public func correctedChannels(of outputChannels: Int) -> Int {
        channels.count == 1 ? outputChannels : min(channels.count, outputChannels)
    }

    /// Where the correction's average level change is taken (dB averaged over the grid's points in it): the band
    /// most of what is heard lies in.
    public static let comparisonRange: ClosedRange<Double> = 100...10_000

    /// The correction's average level change in dB over `comparisonRange`, across the corrected channels: filters,
    /// preamp and channel levels (usually negative, as the preamp makes room for the boosts).
    public func averageLevelChange(sampleRate: Double = 48_000) -> Double {
        let frequencies = CalibrationGrid.frequencies.filter(Self.comparisonRange.contains)
        let means = (0..<max(1, channels.count)).map { channel in
            curve(channel: channel, sampleRate: sampleRate, at: frequencies).reduce(0, +) / Double(max(1, frequencies.count))
        }
        return means.reduce(0, +) / Double(means.count)
    }

    /// What a before/after comparison plays for "before": the correction off (no filters, delays or channel levels),
    /// with only its average level change made up, so neither side sounds better for being louder.
    public func comparison(sampleRate: Double = 48_000) -> CalibrationProfile {
        var before = self
        before.channels = channels.map { _ in CalibrationChannel(filters: []) }
        before.adjustment = nil
        before.preamp = averageLevelChange(sampleRate: sampleRate)
        return before
    }

    /// Whether the profile was made for another device than `uid` (one not tied to a device fits any).
    public func isForAnotherDevice(than uid: String?) -> Bool {
        guard let deviceUID else { return false }
        return deviceUID != uid
    }
}

extension Node {
    /// The node's first Calibration effect.
    public var calibrationEffect: Effect? { effects.first { $0.kind == .calibration } }

    /// Puts a profile into the node's Calibration effect `effect`, or into its first one, adding one at the end of
    /// the chain when it has none. Returns the effect's id.
    @discardableResult
    public mutating func setCalibration(_ profile: CalibrationProfile?, effect: UUID? = nil) -> UUID {
        let index = effects.firstIndex { $0.id == effect && $0.kind == .calibration }
            ?? effects.firstIndex { $0.kind == .calibration }
            ?? { effects.append(Effect(.calibration)); return effects.count - 1 }()
        effects[index].calibration = profile
        return effects[index].id
    }
}

extension Node {
    /// Puts a correction into the Calibration effect `effect` (or the first one, added when there is none), keeping
    /// the user's own filters, tilt, bass and treble already on it (see `replacingCorrection`).
    @discardableResult
    public mutating func useCorrection(_ correction: CalibrationProfile, effect: UUID? = nil) -> UUID {
        let current = effects.first { $0.id == effect && $0.kind == .calibration }?.calibration ?? calibrationEffect?.calibration
        return setCalibration(current?.replacingCorrection(with: correction) ?? correction, effect: effect)
    }
}

enum CalibrationKernel {
    /// A kernel block (JKCorrection) for `channels` output channels at `sampleRate`, at `amount` (0…1): each corrected
    /// channel's biquads, the adjustment's included (the first JK_CORRECTION_MAX_SECTIONS the rate can carry), its delay in frames (at most
    /// `maxDelayFrames`) and level, and the preamp. Nil when memory runs out. The caller hands it to a chain or frees it.
    ///
    /// With a `map` (a calibration placed on some of an output's channels), chain channel `c` plays the profile's
    /// channel `map[c]`, or passes untouched when it is negative (or beyond a per-channel profile's channels): the
    /// preamp goes into each played channel's level, so it never reaches the channels the calibration doesn't own.
    static func block(_ profile: CalibrationProfile, amount: Double, channels: Int, sampleRate: Double,
                      maxDelayFrames: Int, map: [Int]? = nil) -> OpaquePointer? {
        let profile = profile.scaled(by: amount)
        let plays: (Int) -> Bool = { $0 >= 0 && (profile.channels.count <= 1 || $0 < profile.channels.count) }
        let size = map.map { map in (map.prefix(channels).lastIndex(where: plays) ?? -1) + 1 }
            ?? profile.correctedChannels(of: channels)
        guard size > 0, let block = jk_correction_create(UInt32(size)) else { return nil }
        let preamp = map == nil ? 0 : profile.playedPreamp
        for c in 0..<size {
            let index = map?[c] ?? c
            guard plays(index) else {
                jk_correction_set_channel(block, UInt32(c), nil, 0, 0, 1)
                continue
            }
            let channel = profile.channel(index)
            let biquads = profile.coefficients(channel: index, sampleRate: sampleRate).prefix(Int(JK_CORRECTION_MAX_SECTIONS))
            let coefficients = biquads.flatMap { [$0.b0, $0.b1, $0.b2, $0.a1, $0.a2] }
            let delay = min(max(0, Int((channel.delay * sampleRate).rounded())), max(0, maxDelayFrames))
            let level = Float(pow(10, (channel.level + preamp) / 20))
            if jk_correction_set_channel(block, UInt32(c), coefficients, UInt32(biquads.count), UInt32(delay), level) == 0 {
                jk_correction_set_channel(block, UInt32(c), nil, 0, UInt32(delay), level)  // unusable filters: none
            }
        }
        jk_correction_set_preamp(block, map == nil ? Float(pow(10, profile.playedPreamp / 20)) : 1)
        return block
    }
}
