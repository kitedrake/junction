import AudioToolbox
import AVFoundation
import JunctionKernel
import XCTest
@testable import JunctionCore

/// A stand-in for most third-party plugins: it takes stereo only (any other channel count is refused with
/// kAudioUnitErr_FormatNotSupported, -10868) and halves the sound on both channels.
private final class StereoOnlyUnit: AUAudioUnit {
    static let plugin = PluginInfo(subtype: "jst2", manufacturer: "Jtst", name: "Stereo Only", vendor: "Junction Tests")
    static let registered: Void = {
        let description = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: fourCC("jst2"),
                                                    componentManufacturer: fourCC("Jtst"), componentFlags: 0,
                                                    componentFlagsMask: 0)
        AUAudioUnit.registerSubclass(StereoOnlyUnit.self, as: description, name: "Junction Tests: Stereo Only", version: 1)
    }()

    private var inputs: AUAudioUnitBusArray!
    private var outputs: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let input = try AUAudioUnitBus(format: format), output = try AUAudioUnitBus(format: format)
        for bus in [input, output] {
            bus.supportedChannelCounts = [2]
            bus.maximumChannelCount = 2
        }
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [input])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [output])
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var channelCapabilities: [NSNumber]? { [2, 2] }

    override var internalRenderBlock: AUInternalRenderBlock {
        { _, timestamp, frames, _, output, _, pullInput in
            guard let pullInput else { return kAudioUnitErr_NoConnection }
            var flags = AudioUnitRenderActionFlags()
            let status = pullInput(&flags, timestamp, frames, 0, output)
            guard status == noErr else { return status }
            for buffer in UnsafeMutableAudioBufferListPointer(output) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for frame in 0..<Int(frames) { data[frame] *= 0.5 }
            }
            return noErr
        }
    }
}

/// Plugins that don't take a chain's channel count run on the channels that carry sound, or a stereo pair of them
/// (`EffectUnit.channelChoices`, `jk_chain_add_unit_channels`).
final class PluginChannelsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StereoOnlyUnit.registered
    }

    private var stereoOnly: Effect { Effect(plugin: StereoOnlyUnit.plugin) }

    func testTheChoicesStartWithEveryChannelThenThoseThatCarrySound() {
        func choices(_ channels: Int, _ used: [Int]?) -> [String] {
            EffectUnit.channelChoices(channels: channels, used: used).map { "\($0.count):\($0.map.map { "\($0)" } ?? "all")" }
        }
        XCTAssertEqual(choices(2, nil), ["2:all"], "stereo is never split into one channel")
        XCTAssertEqual(choices(2, [0, 1]), ["2:all"])
        XCTAssertEqual(choices(8, [2, 3]), ["8:all", "2:[2, 3]"], "an interface's outputs: the pair the cables play")
        XCTAssertEqual(choices(8, nil), ["8:all", "2:[0, 1]"])
        XCTAssertEqual(choices(8, [0, 1, 4, 5]), ["8:all", "4:[0, 1, 4, 5]", "2:[0, 1]"])
        XCTAssertEqual(choices(8, [5]), ["8:all", "1:[5]", "2:[5, 5]"], "one output: mono, or both sides of stereo")
        XCTAssertEqual(choices(1, nil), ["1:all", "2:[0, 0]"], "a mono source through a stereo-only plugin")
        XCTAssertEqual(choices(8, [9, 3, 3]), ["8:all", "1:[3]", "2:[3, 3]"], "out of range and repeats are dropped")
        XCTAssertEqual(choices(0, nil).count, 0)
    }

    func testAStereoOnlyPluginTakesWhatItCanInsteadOfFailing() throws {
        // On its own terms: two channels.
        XCTAssertNil(try EffectUnit(stereoOnly, channels: 2, sampleRate: 48_000, loading: .inProcess).map)
        // An interface's 8 outputs, the cables playing outputs 3–4: it renders those.
        let outputs = try EffectUnit(stereoOnly, channels: 8, used: [2, 3], sampleRate: 48_000, loading: .inProcess)
        XCTAssertEqual(outputs.channels, 2)
        XCTAssertEqual(outputs.chainChannels, 8)
        XCTAssertEqual(outputs.map, [2, 3])
        XCTAssertEqual(outputs.skipped, [])
        // Outputs 1–4 played: it can take only 1–2.
        let four = try EffectUnit(stereoOnly, channels: 8, used: [0, 1, 2, 3], sampleRate: 48_000, loading: .inProcess)
        XCTAssertEqual(four.map, [0, 1])
        XCTAssertEqual(four.skipped, [2, 3])
        // A mono source: both of its sides.
        XCTAssertEqual(try EffectUnit(stereoOnly, channels: 1, sampleRate: 48_000, loading: .inProcess).map, [0, 0])
        // Apple's units take any count, so they keep every channel as before.
        XCTAssertNil(try EffectUnit(Effect(.equalizer), channels: 8, used: [2, 3], sampleRate: 48_000).map)
    }

    func testOnlyTheMappedChannelsAreRendered() throws {
        let pool = EffectPool()
        let frames = 256
        func render(_ chain: LiveChain, channels: Int) -> [Float] {
            let buffers = (0..<channels).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: frames) }
            defer { buffers.forEach { $0.deallocate() } }
            for (index, buffer) in buffers.enumerated() { buffer.initialize(repeating: Float(index + 1), count: frames) }
            buffers.withUnsafeBufferPointer { jk_chain_process(chain.pointer, $0.baseAddress!, UInt32(channels), UInt32(frames)) }
            return buffers.map { $0[frames - 1] }
        }
        // After the mix on 8 outputs, cables into outputs 3–4: those are halved, the rest pass through.
        let plugin = stereoOnly
        let mix = try XCTUnwrap(LiveChain([plugin], position: .mix, channels: 8, used: [2, 3], sampleRate: 48_000,
                                          pool: pool))
        XCTAssertEqual(mix.stages, [0])
        XCTAssertEqual(render(mix, channels: 8), [1, 2, 1.5, 2, 5, 6, 7, 8])
        XCTAssertNil(pool.problems[plugin.id], "every channel that carries sound goes through it")
        XCTAssertTrue(mix.fits([plugin], used: [2, 3]))
        XCTAssertFalse(mix.fits([plugin], used: [0, 1]), "other outputs played: build it again for those")

        // A mono source through it: both sides averaged back, so the one channel is halved.
        let mono = try XCTUnwrap(LiveChain([stereoOnly], position: .source, channels: 1, sampleRate: 48_000, pool: pool))
        XCTAssertEqual(render(mono, channels: 1), [0.5])

        // Four outputs played: it takes 1–2, and the inspector says so.
        let effect = stereoOnly
        let four = try XCTUnwrap(LiveChain([effect], position: .mix, channels: 8, used: [0, 1, 2, 3], sampleRate: 48_000,
                                           pool: pool))
        XCTAssertEqual(render(four, channels: 8), [0.5, 1, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(pool.problems[effect.id],
                       "It couldn't take 8 channels, so it runs on outputs 1–2 only; outputs 3–4 pass through unchanged.")
    }

    func testTheChannelsChosenForItComeBeforeTheAutomaticPair() {
        func choices(_ channels: Int, _ used: [Int]?, _ picked: [Int]?) -> [String] {
            EffectUnit.channelChoices(channels: channels, used: used, picked: picked)
                .map { "\($0.count):\($0.map.map { "\($0)" } ?? "all")" }
        }
        XCTAssertEqual(choices(10, nil, [4, 5]), ["10:all", "2:[4, 5]"])
        XCTAssertEqual(choices(8, [0, 1, 4, 5], [4, 5]), ["8:all", "4:[0, 1, 4, 5]", "2:[4, 5]"],
                       "every channel that carries sound first, if it takes them")
        XCTAssertEqual(choices(8, nil, [6]), ["8:all", "1:[6]", "2:[6, 6]"], "one channel: mono, or both sides")
        XCTAssertEqual(choices(8, [0, 1, 2, 3], [6, 7]), ["8:all", "4:[0, 1, 2, 3]", "2:[0, 1]"],
                       "channels that no longer carry sound are ignored")
        XCTAssertEqual(choices(8, nil, [9, 10]), ["8:all", "2:[0, 1]"], "out of range")
        XCTAssertEqual(choices(8, nil, [3, 3]), ["8:all", "2:[0, 1]"], "repeats")
    }

    func testAPluginRunsOnTheChannelsChosenForIt() throws {
        let pool = EffectPool()
        let frames = 256
        func render(_ chain: LiveChain, channels: Int) -> [Float] {
            let buffers = (0..<channels).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: frames) }
            defer { buffers.forEach { $0.deallocate() } }
            for (index, buffer) in buffers.enumerated() { buffer.initialize(repeating: Float(index + 1), count: frames) }
            buffers.withUnsafeBufferPointer { jk_chain_process(chain.pointer, $0.baseAddress!, UInt32(channels), UInt32(frames)) }
            return buffers.map { $0[frames - 1] }
        }
        // A source of 6 channels (its channels 17–22): automatically it runs on the first pair, and says which else.
        var effect = stereoOnly
        let numbers = Array(17...22)
        let first = try XCTUnwrap(LiveChain([effect], position: .source, channels: 6, numbers: numbers,
                                            sampleRate: 48_000, pool: pool))
        XCTAssertEqual(render(first, channels: 6), [0.5, 1, 3, 4, 5, 6])
        let fit = try XCTUnwrap(first.channelFits[effect.id])
        XCTAssertEqual(fit.running, [0, 1])
        XCTAssertEqual(fit.choices, [[0, 1], [2, 3], [4, 5]])
        XCTAssertEqual(fit.choices.map(fit.title), ["Channels 17–18", "Channels 19–20", "Channels 21–22"])

        // Channels 19–20 chosen: the chain no longer fits, and the new one runs on them.
        effect.channels = [2, 3]
        XCTAssertFalse(first.fits([effect]))
        let chosen = try XCTUnwrap(LiveChain([effect], position: .source, channels: 6, numbers: numbers,
                                             sampleRate: 48_000, pool: pool))
        XCTAssertEqual(render(chosen, channels: 6), [1, 2, 1.5, 2, 5, 6])
        XCTAssertEqual(chosen.channelFits[effect.id]?.running, [2, 3])
        XCTAssertTrue(chosen.fits([effect]))
        XCTAssertEqual(pool.problems[effect.id],
                       "It couldn't take 6 channels, so it runs on channels 19–20 only; channels 17–18, 21–22 pass through unchanged.")

        // Groups: pairs, a short one left out; single channels for a mono unit.
        XCTAssertEqual(EffectFit.choices(carrying: [0, 1, 2, 3, 4], width: 2), [[0, 1], [2, 3]])
        XCTAssertEqual(EffectFit.choices(carrying: [2, 5], width: 1), [[2], [5]])
        XCTAssertEqual(EffectFit.choices(carrying: [2], width: 2), [])
    }

    func testChannelsAreNamedTheWayTheNodeShowsThem() {
        XCTAssertEqual(EffectPool.channelText([0, 1], position: .mix, numbers: nil), "outputs 1–2")
        XCTAssertEqual(EffectPool.channelText([4], position: .mix, numbers: nil), "output 5")
        XCTAssertEqual(EffectPool.channelText([0, 1, 4, 5, 7], position: .mix, numbers: nil), "outputs 1–2, 5–6, 8")
        XCTAssertEqual(EffectPool.channelText([0, 1], position: .source, numbers: [3, 4]), "channels 3–4",
                       "a source's lanes by the source's own channels")
        XCTAssertEqual(HAL.describe(kAudioUnitErr_FormatNotSupported),
                       "it doesn't take this number of channels or this format")
    }
}
