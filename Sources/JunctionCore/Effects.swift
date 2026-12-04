import AudioToolbox
import Foundation
import JunctionKernel

// Effects in Effects nodes (see EffectsNodes.swift): each node's chain processes what goes through it, a sub-mix of
// sources before the virtual device or part of what an output plays after it. Gain, pan, mono, the noise gate and
// Calibration (a speaker or headphone correction, run by calibration nodes) are built into the render kernel;
// high-pass, EQ, dynamics and the
// limiter are Apple's Audio Units, rendered by the kernel through AudioUnitRender. Any other installed effect Audio Unit
// can be added as a plugin (see Plugins.swift); plugins load out of process where macOS allows it. Everything here
// that creates or configures a unit runs off the audio thread (the router's queue, or the app for saving a unit's
// state).

/// One effect in a node's chain, as saved: the Audio Unit component it is (built-in effects have codes of their own),
/// its bypass, the parameters set in Junction and, for Audio Units, the unit's whole state. A plugin also keeps its name
/// and maker, so it can be named while it isn't installed; Calibration keeps its profile.
public struct Effect: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Four-character component codes: type, subtype, manufacturer.
    public var type: String
    public var subtype: String
    public var manufacturer: String
    public var bypass: Bool
    /// Parameter values by parameter ID ("0", "1000"…): the built-in effects' settings, and the parameters changed on
    /// an Audio Unit (applied after its state, and while it runs).
    public var parameters: [String: Double]
    /// An Audio Unit's state (kAudioUnitProperty_ClassInfo) as a binary property list; restored when its unit is made.
    public var state: Data?
    /// A plugin's name and maker, as the system listed them when it was added (absent for Junction's own effects).
    public var name: String?
    public var vendor: String?
    /// Calibration's correction (absent until one is loaded: the effect then passes the audio through).
    public var calibration: CalibrationProfile?
    /// For a plugin that doesn't take all of its chain's channels: the chain channels (from 0) the user chose for it
    /// to run on, a pair for a stereo plugin or one channel for a mono one (absent: chosen automatically, see
    /// `EffectUnit.channelChoices`). Ignored while it takes every channel or when they no longer carry sound.
    /// For a calibration in a chain (never saved this way): per chain channel, the calibration channel it plays, or −1
    /// to pass untouched (see `CalibrationKernel.block`). The planner leaves it out: a calibration node's bus has the
    /// calibration's own channels.
    public var channels: [Int]?

    public init(id: UUID = UUID(), type: String, subtype: String, manufacturer: String, bypass: Bool = false,
                parameters: [String: Double] = [:], state: Data? = nil, name: String? = nil, vendor: String? = nil,
                calibration: CalibrationProfile? = nil, channels: [Int]? = nil) {
        self.id = id
        self.type = type
        self.subtype = subtype
        self.manufacturer = manufacturer
        self.bypass = bypass
        self.parameters = parameters
        self.state = state
        self.name = name
        self.vendor = vendor
        self.calibration = calibration
        self.channels = channels
    }

    /// A plugin as the picker lists it.
    public init(plugin: PluginInfo) {
        self.init(type: plugin.type, subtype: plugin.subtype, manufacturer: plugin.manufacturer, name: plugin.name,
                  vendor: plugin.vendor)
    }

    /// A new effect of a kind, with its starting settings.
    public init(_ kind: EffectKind) {
        let codes = kind.codes
        self.init(type: codes.type, subtype: codes.subtype, manufacturer: codes.manufacturer, parameters: kind.setup)
    }

    public var kind: EffectKind? { EffectKind(type: type, subtype: subtype, manufacturer: manufacturer) }

    /// An Audio Unit that isn't one of the effects Junction offers itself: a plugin added from the picker.
    public var isPlugin: Bool { kind == nil && manufacturer != EffectKind.builtInManufacturer }

    /// The Audio Unit to make: the kind's, or the plugin's (nil for built-in effects and ones from a newer Junction).
    public var component: AudioComponentDescription? {
        if let kind { return kind.component }
        guard isPlugin else { return nil }
        return AudioComponentDescription(componentType: fourCC(type), componentSubType: fourCC(subtype),
                                         componentManufacturer: fourCC(manufacturer), componentFlags: 0, componentFlagsMask: 0)
    }

    /// The component codes, to tell whether two effects are the same unit.
    var codes: [String] { [type, subtype, manufacturer] }

    /// "Noise Gate", "Space Reverb".
    public var title: String { kind?.title ?? name ?? (isPlugin ? "\(manufacturer) \(subtype)" : "Unknown Effect") }

    /// "Gate", "Space Reverb": for labels where space is short (a plugin keeps its name).
    public var shortTitle: String { kind?.shortTitle ?? title }

    /// A parameter's value: as set, or the effect's default.
    public func value(_ parameter: EffectParameter) -> Double {
        parameters[String(parameter.id)] ?? parameter.defaultValue
    }

    public mutating func set(_ parameter: EffectParameter, _ value: Double) {
        parameters[String(parameter.id)] = min(max(value, parameter.range.lowerBound), parameter.range.upperBound)
    }

    /// The parameters as Audio Unit parameter IDs.
    var unitParameters: [(AudioUnitParameterID, Float)] {
        parameters.compactMap { key, value in UInt32(key).map { ($0, Float(value)) } }.sorted { $0.0 < $1.0 }
    }
}

/// The effects Junction offers.
public enum EffectKind: String, CaseIterable, Sendable {
    case gain, pan, mono, gate, highPass, equalizer, dynamics, limiter, calibration

    public var title: String {
        switch self {
        case .gain: "Gain"
        case .pan: "Pan"
        case .mono: "Mono"
        case .gate: "Noise Gate"
        case .highPass: "High-Pass Filter"
        case .equalizer: "Equalizer"
        case .dynamics: "Compressor"
        case .limiter: "Limiter"
        case .calibration: "Calibration"
        }
    }

    /// The title in a word, for the labels on canvas nodes.
    public var shortTitle: String {
        switch self {
        case .gain: "Gain"
        case .pan: "Pan"
        case .mono: "Mono"
        case .gate: "Gate"
        case .highPass: "High-Pass"
        case .equalizer: "EQ"
        case .dynamics: "Comp"
        case .limiter: "Limiter"
        case .calibration: "Cal"
        }
    }

    public var symbol: String {
        switch self {
        case .gain: "speaker.wave.2"
        case .pan: "arrow.left.and.right"
        case .mono: "circle.circle"
        case .gate: "door.left.hand.closed"
        case .highPass: "line.diagonal.arrow"
        case .equalizer: "slider.vertical.3"
        case .dynamics: "arrow.down.right.and.arrow.up.left"
        case .limiter: "rectangle.compress.vertical"
        case .calibration: "tuningfork"
        }
    }

    /// Built into the render kernel (no Audio Unit).
    public var isBuiltIn: Bool { kernelKind != nil }

    /// Whether Add Effect offers the kind: not Calibration, which is a node of its own between the virtual device and
    /// outputs (see `Calibration`).
    public var isOffered: Bool { self != .calibration }

    var kernelKind: JKEffectKind? {
        switch self {
        case .gain: JK_EFFECT_GAIN
        case .pan: JK_EFFECT_PAN
        case .mono: JK_EFFECT_MONO
        case .gate: JK_EFFECT_GATE
        case .calibration: JK_EFFECT_CORRECTION
        default: nil
        }
    }

    static let builtInType = "aufx", builtInManufacturer = "Jnct"

    var codes: (type: String, subtype: String, manufacturer: String) {
        switch self {
        case .gain: (Self.builtInType, "gain", Self.builtInManufacturer)
        case .pan: (Self.builtInType, "pan ", Self.builtInManufacturer)
        case .mono: (Self.builtInType, "mono", Self.builtInManufacturer)
        case .gate: (Self.builtInType, "gate", Self.builtInManufacturer)
        case .highPass: ("aufx", "hpas", "appl")
        case .equalizer: ("aufx", "nbeq", "appl")
        case .dynamics: ("aufx", "dcmp", "appl")
        case .limiter: ("aufx", "lmtr", "appl")
        case .calibration: (Self.builtInType, "cali", Self.builtInManufacturer)
        }
    }

    init?(type: String, subtype: String, manufacturer: String) {
        guard let kind = Self.allCases.first(where: { $0.codes == (type, subtype, manufacturer) }) else { return nil }
        self = kind
    }

    /// The Audio Unit to make (nil for built-in effects).
    public var component: AudioComponentDescription? {
        guard !isBuiltIn else { return nil }
        let codes = self.codes
        return AudioComponentDescription(componentType: fourCC(codes.type), componentSubType: fourCC(codes.subtype),
                                         componentManufacturer: fourCC(codes.manufacturer), componentFlags: 0,
                                         componentFlagsMask: 0)
    }

    /// Bands of the equalizer: a low shelf, a bell and a high shelf.
    static let equalizerBands = 3

    /// The parameters the inspector shows, with Apple's ranges and defaults for its units.
    public var parameters: [EffectParameter] {
        switch self {
        case .gain: [EffectParameter(id: 0, name: "Level", range: -60...24, defaultValue: 0, unit: .decibels)]
        case .pan: [EffectParameter(id: 0, name: "Balance", range: -1...1, defaultValue: 0, unit: .balance)]
        case .mono: []
        case .gate:
            [EffectParameter(id: 0, name: "Threshold", range: -80...0, defaultValue: -40, unit: .decibels),
             EffectParameter(id: 1, name: "Release", range: 0.02...2, defaultValue: 0.15, unit: .seconds)]
        case .highPass:
            [EffectParameter(id: UInt32(kHipassParam_CutoffFrequency), name: "Cutoff", range: 10...2000, defaultValue: 80,
                             unit: .hertz),
             EffectParameter(id: UInt32(kHipassParam_Resonance), name: "Resonance", range: -20...20, defaultValue: 0,
                             unit: .decibels)]
        case .equalizer:
            [("Low", 100.0), ("Mid", 1000.0), ("High", 8000.0)].enumerated().flatMap { band, entry in
                [EffectParameter(id: UInt32(kAUNBandEQParam_Gain) + UInt32(band), name: "\(entry.0) gain",
                                 range: -24...24, defaultValue: 0, unit: .decibels),
                 EffectParameter(id: UInt32(kAUNBandEQParam_Frequency) + UInt32(band), name: "\(entry.0) frequency",
                                 range: 20...20000, defaultValue: entry.1, unit: .hertz)]
            }
        case .dynamics:
            [EffectParameter(id: UInt32(kDynamicsProcessorParam_Threshold), name: "Threshold", range: -40...20,
                             defaultValue: -20, unit: .decibels),
             EffectParameter(id: UInt32(kDynamicsProcessorParam_HeadRoom), name: "Headroom", range: 0.1...40,
                             defaultValue: 5, unit: .decibels),
             EffectParameter(id: UInt32(kDynamicsProcessorParam_AttackTime), name: "Attack", range: 0.0001...0.2,
                             defaultValue: 0.001, unit: .seconds),
             EffectParameter(id: UInt32(kDynamicsProcessorParam_ReleaseTime), name: "Release", range: 0.01...3,
                             defaultValue: 0.05, unit: .seconds),
             EffectParameter(id: UInt32(kDynamicsProcessorParam_OverallGain), name: "Make-up gain", range: -40...40,
                             defaultValue: 0, unit: .decibels)]
        case .limiter:
            [EffectParameter(id: UInt32(kLimiterParam_PreGain), name: "Input gain", range: -40...40, defaultValue: 0,
                             unit: .decibels),
             EffectParameter(id: UInt32(kLimiterParam_AttackTime), name: "Attack", range: 0.001...0.03,
                             defaultValue: 0.012, unit: .seconds),
             EffectParameter(id: UInt32(kLimiterParam_DecayTime), name: "Release", range: 0.001...0.06,
                             defaultValue: 0.024, unit: .seconds)]
        case .calibration: [EffectParameter(id: 0, name: "Amount", range: 0...100, defaultValue: 100, unit: .percent)]
        }
    }

    /// Settings a new effect starts with beyond the defaults: the equalizer's bands switched on, as shelves and a bell.
    var setup: [String: Double] {
        switch self {
        case .highPass: ["\(kHipassParam_CutoffFrequency)": 80]
        case .equalizer:
            (0..<Self.equalizerBands).reduce(into: [:]) { values, band in
                values["\(Int(kAUNBandEQParam_BypassBand) + band)"] = 0
                values["\(Int(kAUNBandEQParam_FilterType) + band)"] =
                    Double([kAUNBandEQFilterType_LowShelf, kAUNBandEQFilterType_Parametric, kAUNBandEQFilterType_HighShelf][band])
                values["\(Int(kAUNBandEQParam_Frequency) + band)"] = [100.0, 1000.0, 8000.0][band]
                values["\(Int(kAUNBandEQParam_Bandwidth) + band)"] = 1
                values["\(Int(kAUNBandEQParam_Gain) + band)"] = 0
            }
        default: [:]
        }
    }
}

public struct EffectParameter: Sendable, Identifiable, Hashable {
    public enum Unit: Sendable, Hashable { case decibels, hertz, seconds, balance, percent }

    public var id: UInt32
    public var name: String
    public var range: ClosedRange<Double>
    public var defaultValue: Double
    public var unit: Unit

    /// "−12.0 dB", "80 Hz", "1.2 kHz", "150 ms", "L 30", "Center", "75 %".
    public func text(_ value: Double) -> String {
        switch unit {
        case .decibels: return Gain.text(value).replacingOccurrences(of: "−∞ dB", with: String(format: "%.1f dB", value))
        case .hertz: return value >= 1000 ? String(format: "%.1f kHz", value / 1000) : "\(Int(value.rounded())) Hz"
        case .seconds: return value < 1 ? String(format: value < 0.01 ? "%.1f ms" : "%.0f ms", value * 1000) : String(format: "%.2f s", value)
        case .balance:
            let percent = Int((abs(value) * 100).rounded())
            return percent == 0 ? "Center" : (value < 0 ? "L \(percent)" : "R \(percent)")
        case .percent: return "\(Int(value.rounded())) %"
        }
    }

    /// Frequencies and times move along a logarithmic scale on a slider.
    public var isLogarithmic: Bool { (unit == .hertz || unit == .seconds) && range.lowerBound > 0 }
}

/// A four-character code from its text: four printable characters, or "0x" and eight hex digits for codes that have
/// other bytes (see `fourCCText`).
func fourCC(_ text: String) -> OSType {
    if text.hasPrefix("0x"), text.count == 10, let value = OSType(text.dropFirst(2), radix: 16) { return value }
    return text.utf8.prefix(4).reduce(0) { ($0 << 8) | OSType($1) }
}

/// A four-character code as text: "aufx", or "0x00000001" when a byte isn't printable ASCII.
func fourCCText(_ code: OSType) -> String {
    let bytes = (0..<4).map { UInt8((code >> (24 - 8 * $0)) & 0xFF) }
    guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return String(format: "0x%08x", code) }
    return String(decoding: bytes, as: UTF8.self)
}

// MARK: Audio Units

public enum EffectError: Error, LocalizedError, Equatable {
    case notInstalled(String)
    case failed(String, OSStatus)
    case timedOut(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let name): "\(name) isn't installed on this Mac, so it passes the audio through. Its settings are kept."
        case .failed(let name, let status): "\(name) couldn't start (\(HAL.describe(status)))."
        case .timedOut(let name): "\(name) took too long to load."
        }
    }
}

/// An effect unit (Apple's, or a plugin), set up for the kernel's chains: non-interleaved float channels at a fixed
/// rate, room for JK_MAX_FRAMES per render, its input callback and buffers made (`kernel`). Freed when the last chain
/// (or plugin window) using it is.
public final class EffectUnit: @unchecked Sendable {
    /// Where a unit runs. Plugins load out of process when macOS allows it, so one that crashes takes down only its
    /// own process (the audio then passes through); Apple's units Junction offers itself load in process.
    public enum Loading: Sendable { case automatic, inProcess, outOfProcess }

    public let unit: AudioUnit
    /// The kernel's side (a JKUnit).
    let kernel: OpaquePointer
    public let kind: EffectKind?
    let codes: [String]
    public let title: String
    /// The unit's own channel count: the chain's, or fewer when it doesn't take that many (see `map`).
    public let channels: Int
    /// The chain's channel count it was made for.
    public let chainChannels: Int
    /// The chain channels that carry sound, as asked for (nil: all of them).
    let used: [Int]?
    /// The channels the user chose for it (`Effect.channels`), as asked for.
    let picked: [Int]?
    /// The chain channel each of the unit's channels renders, when it renders only some (nil: all, in order). The
    /// others pass through it; a channel listed twice (a mono channel through a stereo-only plugin) gets their average.
    public let map: [Int]?
    public let sampleRate: Double
    /// Whether macOS loaded the unit into a process of its own.
    public let isOutOfProcess: Bool
    /// Parameter values applied so far, so only changes are sent.
    private var applied: [AudioUnitParameterID: Float] = [:]

    /// How long a plugin may take to load before it is given up on.
    static let loadTimeout: TimeInterval = 10

    /// Makes, configures and initialises the unit, restores `effect.state` and applies its parameters. A unit that
    /// doesn't take `channels` (most plugins take only mono or stereo) gets the `used` channels instead, then the
    /// channels the user chose (`effect.channels`), then a stereo pair of them (see `channelChoices`).
    public init(_ effect: Effect, channels: Int, used: [Int]? = nil, sampleRate: Double,
                loading: Loading = .automatic) throws {
        let title = effect.title
        guard var componentDescription = effect.component else { throw EffectError.notInstalled(title) }
        guard let component = AudioComponentFindNext(nil, &componentDescription) else { throw EffectError.notInstalled(title) }
        let outOfProcess = loading == .outOfProcess || (loading == .automatic && effect.isPlugin)
        let (made, loadedOutOfProcess) = try Self.instantiate(component, title: title, outOfProcess: outOfProcess)
        let unit = made
        var status = noErr
        func fail(_ status: OSStatus) -> EffectError {
            AudioComponentInstanceDispose(unit)
            return EffectError.failed(title, status)
        }
        func configure(_ count: Int) -> OSStatus {
            var format = AudioStreamBasicDescription(
                mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(count),
                mBitsPerChannel: 32, mReserved: 0)
            for scope in [kAudioUnitScope_Input, kAudioUnitScope_Output] {
                let status = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, scope, 0, &format,
                                                  UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
                guard status == noErr else { return status }
            }
            var maximumFrames = UInt32(JK_MAX_FRAMES)
            let status = AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0,
                                              &maximumFrames, UInt32(MemoryLayout<UInt32>.size))
            guard status == noErr else { return status }
            if effect.kind == .equalizer {
                var bands = UInt32(EffectKind.equalizerBands)
                AudioUnitSetProperty(unit, kAUNBandEQProperty_NumberOfBands, kAudioUnitScope_Global, 0, &bands,
                                     UInt32(MemoryLayout<UInt32>.size))
            }
            return AudioUnitInitialize(unit)
        }
        // The chain's channels if it takes them, else the fewest it does take of those that carry sound. The first
        // refusal is the one reported if it takes none.
        var chosen: (count: Int, map: [Int]?)?
        var refusal: OSStatus = noErr
        for choice in Self.channelChoices(channels: channels, used: used, picked: effect.channels) {
            status = configure(choice.count)
            if status == noErr {
                chosen = choice
                break
            }
            if refusal == noErr { refusal = status }
        }
        guard let chosen else { throw fail(refusal) }
        if let state = effect.state { _ = Self.restore(state, into: unit) }
        guard let kernel = jk_unit_create(unit, UInt32(chosen.count)) else {
            AudioUnitUninitialize(unit)
            throw fail(kAudio_MemFullError)
        }
        self.unit = unit
        self.kernel = kernel
        self.kind = effect.kind
        self.codes = effect.codes
        self.title = title
        self.channels = chosen.count
        self.chainChannels = channels
        self.used = used
        self.picked = effect.channels
        self.map = chosen.map
        self.sampleRate = sampleRate
        self.isOutOfProcess = loadedOutOfProcess
        apply(effect)
    }

    /// The channel counts to try, in order, each with the chain channels it renders (nil: all of them): the chain's
    /// own count; the channels that carry sound (`used`), when fewer; the channels the user chose (`picked`, when they
    /// all carry sound), a single one also fed to both sides of a stereo unit; then the first two that carry sound, or
    /// a single one fed to both sides. A stereo pair is never split into one channel automatically.
    static func channelChoices(channels: Int, used: [Int]?, picked: [Int]? = nil) -> [(count: Int, map: [Int]?)] {
        guard channels > 0 else { return [] }
        let sounding = Array(Set((used ?? []).filter { (0..<channels).contains($0) })).sorted()
        let carrying = sounding.isEmpty ? Array(0..<channels) : sounding
        var choices: [(count: Int, map: [Int]?)] = [(channels, nil)]
        if carrying.count < channels { choices.append((carrying.count, carrying)) }
        if let picked, !picked.isEmpty, Set(picked).count == picked.count, picked.allSatisfy(carrying.contains) {
            choices.append((picked.count, picked))
            if picked.count == 1 { choices.append((2, [picked[0], picked[0]])) }
        }
        if carrying.count >= 3 { choices.append((2, Array(carrying.prefix(2)))) }
        if carrying.count == 1 { choices.append((2, [carrying[0], carrying[0]])) }
        var seen = Set<Int>()
        return choices.filter { seen.insert($0.count).inserted }
    }

    /// The chain channels that carry sound but that this unit doesn't render (they pass through it).
    var skipped: [Int] {
        guard let map else { return [] }
        let carrying = used.map { Array(Set($0.filter { (0..<chainChannels).contains($0) })).sorted() } ?? []
        return (carrying.isEmpty ? Array(0..<chainChannels) : carrying).filter { !map.contains($0) }
    }

    /// Makes an instance: out of process when asked and macOS allows it (AudioComponentInstantiate, waited for here,
    /// off the audio thread), otherwise in this process. Returns the unit and whether it runs out of process.
    private static func instantiate(_ component: AudioComponent, title: String,
                                    outOfProcess: Bool) throws -> (AudioUnit, Bool) {
        if outOfProcess {
            final class Result: @unchecked Sendable {
                let lock = NSLock()
                var unit: AudioUnit?
                var status: OSStatus = noErr
                var abandoned = false
            }
            let result = Result()
            let done = DispatchSemaphore(value: 0)
            AudioComponentInstantiate(component, .loadOutOfProcess) { unit, status in
                let keep = result.lock.withLock { () -> Bool in
                    guard !result.abandoned else { return false }
                    result.unit = unit
                    result.status = status
                    return true
                }
                if !keep, let unit { AudioComponentInstanceDispose(unit) }  // arrived after it was given up on
                done.signal()
            }
            if done.wait(timeout: .now() + loadTimeout) == .timedOut {
                let unit = result.lock.withLock { () -> AudioUnit? in
                    result.abandoned = true
                    return result.unit
                }
                guard let unit else { throw EffectError.timedOut(title) }
                AudioComponentInstanceDispose(unit)
                throw EffectError.timedOut(title)
            }
            let (unit, status) = result.lock.withLock { (result.unit, result.status) }
            if status == noErr, let unit { return (unit, true) }
            // macOS couldn't host it in a process of its own: load it here instead.
        }
        var unit: AudioUnit?
        let status = AudioComponentInstanceNew(component, &unit)
        guard status == noErr, let unit else { throw EffectError.failed(title, status) }
        return (unit, false)
    }

    deinit {
        jk_unit_destroy(kernel)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    /// Sends the parameters that changed since the last call (safe while it renders).
    public func apply(_ effect: Effect) {
        for (id, value) in effect.unitParameters where applied[id] != value {
            if AudioUnitSetParameter(unit, id, kAudioUnitScope_Global, 0, value, 0) == noErr { applied[id] = value }
        }
    }

    public func parameter(_ id: AudioUnitParameterID) -> Float? {
        var value: AudioUnitParameterValue = 0
        return AudioUnitGetParameter(unit, id, kAudioUnitScope_Global, 0, &value) == noErr ? value : nil
    }

    /// The delay the unit adds (kAudioUnitProperty_Latency), in seconds.
    public var latency: TimeInterval {
        var seconds: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &seconds, &size)
        return status == noErr && seconds.isFinite && seconds > 0 ? seconds : 0
    }

    /// The unit's whole state (kAudioUnitProperty_ClassInfo) as a binary property list.
    public var state: Data? {
        var list: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, &list, &size) == noErr,
              let plist = list?.takeRetainedValue()
        else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    }

    /// Puts a saved state back. Only off the audio thread, before the unit renders.
    static func restore(_ state: Data, into unit: AudioUnit) -> Bool {
        guard let object = try? PropertyListSerialization.propertyList(from: state, format: nil) else { return false }
        let plist = object as CFPropertyList
        // The property takes a pointer to a CFPropertyListRef, so pass the reference itself, kept alive meanwhile.
        let reference = Unmanaged.passUnretained(plist)
        return withExtendedLifetime(plist) {
            withUnsafePointer(to: reference) {
                AudioUnitSetProperty(unit, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, $0,
                                     UInt32(MemoryLayout<Unmanaged<CFPropertyList>>.size)) == noErr
            }
        }
    }

    /// Renders `frames` frames of non-interleaved channels in place through the kernel's unit stage (for tests and the
    /// self-test; the router renders units inside chains).
    public func process(_ channels: [UnsafeMutablePointer<Float>], frames: Int) {
        channels.withUnsafeBufferPointer { pointers in
            jk_unit_process(UnsafeMutableRawPointer(kernel), pointers.baseAddress!, UInt32(channels.count), UInt32(frames))
        }
    }

    /// Renders that failed so far (the audio passed through).
    public var errorCount: UInt64 { jk_unit_error_count(kernel) }

    /// The state an effect would be saved with: a unit is made (not rendered) with its state and parameters, and its
    /// ClassInfo read back. Nil for built-in effects and plugins (a plugin's state comes from its running unit, which
    /// its window changes), or when the unit isn't available.
    public static func capturedState(_ effect: Effect) -> Data? {
        guard effect.kind?.isBuiltIn == false, let unit = try? EffectUnit(effect, channels: 2, sampleRate: 48_000) else { return nil }
        return unit.state
    }
}

// MARK: Chains

/// Where a chain runs: before the mix on a source's channels, in an Effects or calibration node (a bus), or after the
/// mix on the sink's.
public enum ChainPosition: String, Hashable, Sendable { case source, bus, mix }

/// Keeps Audio Units alive and configured across sink rebuilds and chain changes, by effect and where it runs. Only on
/// the router's queue.
final class EffectPool {
    struct Key: Hashable {
        var effect: UUID
        var position: ChainPosition
    }

    private var units: [Key: EffectUnit] = [:]
    private(set) var problems: [UUID: String] = [:]
    /// Where plugin loads, failures and closes are written (the routing log); nil writes nothing.
    private let events: EventLog?
    /// How long `EffectUnit.init` takes (tests stand in for it).
    private let clock: () -> Date

    init(events: EventLog? = nil, clock: @escaping () -> Date = Date.init) {
        self.events = events
        self.clock = clock
    }

    /// The unit for an effect, made if needed, or remade when the channels or rate changed (a running unit is never
    /// reconfigured: an older chain may still render it). Nil, with the reason in `problems`, when it can't be made.
    /// `used` lists the chain channels that carry sound (nil: all), for a unit that doesn't take them all; `numbers`
    /// the channel numbers the user sees for the chain's channels (nil: 1, 2, …). When it renders only some of the
    /// channels that carry sound, `problems` says which. `sink` names where it runs, for the log.
    func unit(for effect: Effect, position: ChainPosition, channels: Int, used: [Int]? = nil, numbers: [Int]? = nil,
              sampleRate: Double, sink: String? = nil) -> EffectUnit? {
        let key = Key(effect: effect.id, position: position)
        if let unit = units[key], unit.codes == effect.codes, unit.chainChannels == channels, unit.sampleRate == sampleRate,
           unit.map == nil || (unit.used == used && unit.picked == effect.channels) {
            unit.apply(effect)
            problems[effect.id] = Self.skippedMessage(unit, position: position, numbers: numbers)
            return unit
        }
        var seeded = effect
        if let old = units[key], old.codes == effect.codes, let state = old.state { seeded.state = state }  // keep its settings
        let reloading = units[key] != nil
        let started = clock()
        do {
            let unit = try EffectUnit(seeded, channels: channels, used: used, sampleRate: sampleRate)
            units[key] = unit
            problems[effect.id] = Self.skippedMessage(unit, position: position, numbers: numbers)
            if effect.isPlugin {
                var line = Self.loadedMessage(effect, outOfProcess: unit.isOutOfProcess,
                                              seconds: clock().timeIntervalSince(started), channels: unit.channels,
                                              sampleRate: sampleRate, position: position, sink: sink, reloaded: reloading)
                if let fit = Self.fitMessage(unit, position: position, numbers: numbers) { line += "; " + fit }
                events?.add(unit.isOutOfProcess ? .info : .warning, line)
            }
            return unit
        } catch {
            units[key] = nil
            let problem = error.localizedDescription
            // A unit that can't be made is tried again at every rebuild: log it once, until the reason changes.
            if problems[effect.id] != problem {
                let missing = (error as? EffectError).map { if case .notInstalled = $0 { true } else { false } } ?? false
                events?.add(missing ? .warning : .error,
                            Self.failedMessage(effect, problem: problem, seconds: clock().timeIntervalSince(started),
                                               sink: sink, missing: missing))
            }
            problems[effect.id] = problem
            return nil
        }
    }

    /// Lets go of units no chain asks for any more (chains still holding one keep it alive until they are freed).
    func keep(_ keys: Set<Key>) {
        let closed = units.filter { !keys.contains($0.key) && $0.value.kind == nil }.map(\.value.title).sorted()
        units = units.filter { keys.contains($0.key) }
        let effects = Set(keys.map(\.effect))
        problems = problems.filter { effects.contains($0.key) }
        for title in closed { events?.add(.info, "Closed plugin \(title): no running chain uses it now") }
    }

    // MARK: Log lines

    /// "AirPods Pro: loaded plugin Space Echo (Acme) in its own process in 0.42 s (2 ch at 48000 Hz, after the mix)".
    static func loadedMessage(_ effect: Effect, outOfProcess: Bool, seconds: TimeInterval, channels: Int,
                              sampleRate: Double, position: ChainPosition, sink: String?, reloaded: Bool) -> String {
        let place = outOfProcess ? "in its own process" : "inside \(hostName)"
        var line = "\(sink.map { "\($0): " } ?? "")\(reloaded ? "reloaded" : "loaded") plugin \(describe(effect)) \(place) in "
            + String(format: "%.2f s", seconds)
            + " (\(channels) ch at \(Int(sampleRate)) Hz, " + Self.placeText(position) + ")"
        if !outOfProcess { line += "; macOS couldn't run it in a process of its own, so if it crashes, so does \(hostName)" }
        return line
    }

    static func placeText(_ position: ChainPosition) -> String {
        switch position {
        case .source: "before the mix"
        case .bus: "in an Effects node"
        case .mix: "after the mix"
        }
    }

    /// "it couldn't take 8 channels, so it runs on outputs 1–2", or nil when it takes the chain's channels.
    static func fitMessage(_ unit: EffectUnit, position: ChainPosition, numbers: [Int]?) -> String? {
        guard let map = unit.map else { return nil }
        let refused = "it couldn't take \(unit.chainChannels) channel\(unit.chainChannels == 1 ? "" : "s")"
        if Set(map).count < map.count {
            return refused + ", so it runs in stereo with " + channelText(Array(Set(map)), position: position, numbers: numbers)
                + " on both sides, averaged back"
        }
        return refused + ", so it runs on " + channelText(map, position: position, numbers: numbers)
    }

    /// For the inspector, when the unit leaves out channels that carry sound: "It couldn't take 4 channels, so it
    /// runs on outputs 1–2 only; outputs 3–4 pass through unchanged."
    static func skippedMessage(_ unit: EffectUnit, position: ChainPosition, numbers: [Int]?) -> String? {
        let skipped = unit.skipped
        guard !skipped.isEmpty, let map = unit.map else { return nil }
        let other = channelText(skipped, position: position, numbers: numbers)
        return "It couldn't take \(unit.chainChannels) channels, so it runs on "
            + channelText(map, position: position, numbers: numbers) + " only; \(other) "
            + (skipped.count == 1 ? "passes" : "pass") + " through unchanged."
    }

    /// "outputs 1–2, 5" after the mix, "channels 3–4" before it, "output 3" for one; chain channels by `numbers`.
    static func channelText(_ channels: [Int], position: ChainPosition, numbers: [Int]?) -> String {
        let shown = Array(Set(channels.map { channel in
            numbers.flatMap { channel < $0.count ? $0[channel] : nil } ?? channel + 1
        })).sorted()
        var ranges: [String] = []
        var index = 0
        while index < shown.count {
            var end = index
            while end + 1 < shown.count, shown[end + 1] == shown[end] + 1 { end += 1 }
            ranges.append(end > index ? "\(shown[index])–\(shown[end])" : "\(shown[index])")
            index = end + 1
        }
        let word = position == .mix ? "output" : "channel"
        return word + (shown.count == 1 ? " " : "s ") + ranges.joined(separator: ", ")
    }

    /// "AirPods Pro: Space Echo couldn't start (…). The sound passes through it. Tried for 0.05 s (aufx echo ACME)."
    static func failedMessage(_ effect: Effect, problem: String, seconds: TimeInterval, sink: String?, missing: Bool) -> String {
        var line = "\(sink.map { "\($0): " } ?? "")\(problem)"
        if !missing { line += " The sound passes through it. Tried for " + String(format: "%.2f s", seconds) + "." }
        return line + " (\(effect.codes.joined(separator: " ")))"
    }

    /// "Space Echo (Acme)": the effect's name and maker.
    static func describe(_ effect: Effect) -> String {
        guard let vendor = effect.vendor, !vendor.isEmpty, vendor != effect.title else { return effect.title }
        return "\(effect.title) (\(vendor))"
    }

    /// The process that hosts units which can't run in their own: the app, or the helper when it routes.
    static var hostName: String {
        ProcessInfo.processInfo.processName == "JunctionHelper" ? "Junction Helper" : "Junction"
    }

    var count: Int { units.count }

    /// The running unit of an effect (for its plugin window), wherever it runs.
    func unit(_ effect: UUID) -> EffectUnit? {
        units[Key(effect: effect, position: .source)] ?? units[Key(effect: effect, position: .bus)]
            ?? units[Key(effect: effect, position: .mix)]
    }

    /// Every unit by effect.
    var unitsByEffect: [UUID: EffectUnit] {
        Dictionary(units.map { ($0.key.effect, $0.value) }, uniquingKeysWith: { first, _ in first })
    }
}

/// How a plugin that doesn't take all of its chain's channels was fitted: the channels it runs on, and the others it
/// could be set to (`Effect.channels`).
public struct EffectFit: Codable, Hashable, Sendable {
    /// The channel numbers the user sees, by chain channel.
    public var numbers: [Int]
    /// After the mix (a destination's outputs) or before it (a source's channels).
    public var afterMix: Bool
    /// The chain channels it runs on now.
    public var running: [Int]
    /// The chain channels it can be set to run on: pairs of the channels that carry sound for a stereo unit, single
    /// ones for a mono unit.
    public var choices: [[Int]]

    public init(numbers: [Int], afterMix: Bool, running: [Int], choices: [[Int]]) {
        self.numbers = numbers
        self.afterMix = afterMix
        self.running = running
        self.choices = choices
    }

    init(unit: EffectUnit, map: [Int], position: ChainPosition, numbers: [Int]?) {
        let carrying = unit.used.map { Array(Set($0.filter { (0..<unit.chainChannels).contains($0) })).sorted() } ?? []
        var running: [Int] = []
        for channel in map where !running.contains(channel) { running.append(channel) }
        self.init(numbers: (0..<unit.chainChannels).map { channel in
                      numbers.flatMap { channel < $0.count ? $0[channel] : nil } ?? channel + 1
                  },
                  afterMix: position == .mix, running: running,
                  choices: Self.choices(carrying: carrying.isEmpty ? Array(0..<unit.chainChannels) : carrying,
                                        width: running.count))
    }

    /// Consecutive groups of `width` channels, in order (a last one that is short is left out).
    public static func choices(carrying: [Int], width: Int) -> [[Int]] {
        guard width > 0, carrying.count >= width else { return [] }
        return stride(from: 0, through: carrying.count - width, by: width).map { Array(carrying[$0..<$0 + width]) }
    }

    /// "Channels 17–18", "Output 3": chain channels as the user sees them.
    public func title(_ channels: [Int]) -> String {
        let text = EffectPool.channelText(channels, position: afterMix ? .mix : .source, numbers: numbers)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

extension SinkPlan {
    /// The units this sink's chains use.
    var effectKeys: [EffectPool.Key] {
        slots.flatMap { $0.effects.map { EffectPool.Key(effect: $0.id, position: .source) } }
            + buses.flatMap { $0.effects.map { EffectPool.Key(effect: $0.id, position: .bus) } }
            + effects.map { EffectPool.Key(effect: $0.id, position: .mix) }
    }
}

/// A chain as built for a renderer: the kernel's chain, the units in it (kept alive with it), which stage each effect
/// became, and what it was built from.
final class LiveChain {
    let pointer: OpaquePointer
    let units: [EffectUnit]
    /// Stage index per effect (nil: the effect couldn't be made and is left out).
    let stages: [Int32?]
    let effects: [Effect]
    /// For plugins that run on some of the channels only: which, and which they could run on, by effect.
    let channelFits: [UUID: EffectFit]
    /// The channels that carry sound it was built for (units that take only some of the channels render those).
    let used: [Int]?
    let latency: TimeInterval
    /// The rate the chain runs at (Calibration's coefficients are made for it).
    let sampleRate: Double
    /// What each Calibration stage was last given, and blocks it handed back that the audio thread may still read.
    private var corrections: [Int32: CorrectionKey] = [:]
    private var retiredCorrections: [(stage: Int32, block: OpaquePointer, ticket: UInt64)] = []

    private struct CorrectionKey: Equatable {
        var profile: CalibrationProfile?
        var amount: Double
        var map: [Int]?
    }

    /// Builds a chain for `channels` channels, or nil when no effect in it could be made. `used` and `numbers` are
    /// passed to the pool for units that don't take every channel.
    init?(_ effects: [Effect], position: ChainPosition, channels: Int, used: [Int]? = nil, numbers: [Int]? = nil,
          sampleRate: Double, pool: EffectPool, sink: String? = nil) {
        let sampleRate = sampleRate > 0 ? sampleRate : 48_000
        guard !effects.isEmpty, channels > 0,
              let chain = jk_chain_create(UInt32(channels), sampleRate, UInt32(effects.count))
        else { return nil }
        var units: [EffectUnit] = [], stages: [Int32?] = []
        var fits: [UUID: EffectFit] = [:]
        var latency: TimeInterval = 0
        for effect in effects {
            var stage: Int32 = -1
            if let kind = effect.kind?.kernelKind {
                stage = jk_chain_add(chain, kind)
            } else if let unit = pool.unit(for: effect, position: position, channels: channels, used: used,
                                           numbers: numbers, sampleRate: sampleRate, sink: sink) {
                if let map = unit.map {
                    fits[effect.id] = EffectFit(unit: unit, map: map, position: position, numbers: numbers)
                    let channels = map.map { UInt32($0) }
                    stage = channels.withUnsafeBufferPointer {
                        jk_chain_add_unit_channels(chain, unit.kernel, $0.baseAddress!, UInt32($0.count))
                    }
                } else {
                    stage = jk_chain_add_unit(chain, unit.kernel)
                }
                if stage >= 0 {
                    units.append(unit)
                    latency += unit.latency
                }
            }
            stages.append(stage >= 0 ? stage : nil)
        }
        guard stages.contains(where: { $0 != nil }) else {
            jk_chain_destroy(chain)
            return nil
        }
        pointer = chain
        self.units = units
        self.stages = stages
        self.effects = effects
        self.channelFits = fits.filter { $0.value.choices.count > 1 }
        self.used = used
        self.latency = latency
        self.sampleRate = sampleRate
        update(effects, pool: nil, position: position)
    }

    deinit {
        jk_chain_destroy(pointer)
        retiredCorrections.forEach { jk_correction_destroy($0.block) }
    }

    /// Whether `effects` can be applied to this chain without building another (the same effects in the same order,
    /// and for units on some of the channels, the same channels carrying sound and chosen).
    func fits(_ effects: [Effect], used: [Int]? = nil) -> Bool {
        effects.map(\.id) == self.effects.map(\.id) && effects.map(\.codes) == self.effects.map(\.codes)
            && ((used == self.used && effects.map(\.channels) == self.effects.map(\.channels))
                || units.allSatisfy { $0.map == nil })
    }

    /// How long each effect in the chain took to render so far, by effect (left-out ones have none). Takes the peaks.
    func takeTimings() -> [UUID: JKTiming] {
        var result: [UUID: JKTiming] = [:]
        for (effect, stage) in zip(effects, stages) {
            guard let stage else { continue }
            var timing = JKTiming()
            jk_chain_stage_timing(pointer, UInt32(stage), &timing, 1)
            result[effect.id] = timing
        }
        return result
    }

    /// The units in the chain, by effect.
    var unitsByEffect: [UUID: EffectUnit] {
        var result: [UUID: EffectUnit] = [:]
        var unitIndex = 0
        for (effect, stage) in zip(effects, stages) where stage != nil && effect.kind?.isBuiltIn != true {
            guard unitIndex < units.count else { break }
            result[effect.id] = units[unitIndex]
            unitIndex += 1
        }
        return result
    }

    /// Bypass and parameters: atomics for built-in effects, AudioUnitSetParameter for units.
    func update(_ effects: [Effect], pool: EffectPool?, position: ChainPosition) {
        var unitIndex = 0
        for (effect, stage) in zip(effects, stages) {
            guard let stage else { continue }
            jk_chain_set_bypass(pointer, UInt32(stage), effect.bypass ? 1 : 0)
            if let kind = effect.kind, kind.isBuiltIn {
                for (index, value) in Self.kernelParameters(kind, effect).enumerated() {
                    jk_chain_set_parameter(pointer, UInt32(stage), UInt32(index), value)
                }
                if kind == .calibration { correct(stage, effect) }
            } else if unitIndex < units.count {
                units[unitIndex].apply(effect)
                unitIndex += 1
            }
        }
        freeRetiredCorrections()
    }

    /// Gives a Calibration stage coefficients for the chain's rate when its profile or Amount changed: a new block,
    /// which the kernel cross-fades to over one buffer.
    private func correct(_ stage: Int32, _ effect: Effect) {
        let key = CorrectionKey(profile: effect.calibration, amount: effect.value(EffectKind.calibration.parameters[0]),
                                map: effect.channels)
        guard corrections[stage] != key else { return }
        let block = key.profile.flatMap {
            CalibrationKernel.block($0, amount: key.amount / 100, channels: Int(jk_chain_channels(pointer)),
                                    sampleRate: sampleRate,
                                    maxDelayFrames: Int(jk_chain_correction_max_delay(pointer, UInt32(stage))), map: key.map)
        }
        var ticket: UInt64 = 0
        if let old = jk_chain_swap_correction(pointer, UInt32(stage), block, &ticket) {
            retiredCorrections.append((stage, old, ticket))
        }
        corrections[stage] = key
    }

    /// Frees blocks the audio thread can no longer reach (the rest go with the chain).
    private func freeRetiredCorrections() {
        retiredCorrections.removeAll { retired in
            guard jk_chain_is_done_with_correction(pointer, UInt32(retired.stage), retired.ticket) != 0 else { return false }
            jk_correction_destroy(retired.block)
            return true
        }
    }

    /// Blocks handed back and not yet freed, for tests.
    var retiredCorrectionCount: Int { retiredCorrections.count }

    /// A built-in effect's settings as the kernel takes them (linear levels, seconds).
    static func kernelParameters(_ kind: EffectKind, _ effect: Effect) -> [Float] {
        let values = kind.parameters.map { effect.value($0) }
        switch kind {
        case .gain: return [Gain.linear(values[0])]
        case .pan: return [Float(values[0])]
        case .gate: return [Float(pow(10, values[0] / 20)), Float(values[1])]
        default: return []
        }
    }
}
