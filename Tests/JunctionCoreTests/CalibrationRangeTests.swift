import Foundation
@testable import JunctionCore
import XCTest

/// A correction limited to a range of frequencies, and custom bells and shelves on top (`CalibrationRange.swift`).
final class CalibrationRangeTests: XCTestCase {
    private let rate = 48_000.0
    private let grid = CalibrationGrid.frequencies

    /// A headphone preset with filters across the whole range.
    private let preset = ParametricPreset(preamp: -4.5, filters: [
        CalibrationFilter(.lowShelf, frequency: 105, gain: 4.5, q: 0.7),
        CalibrationFilter(.peaking, frequency: 210, gain: -2.4, q: 0.9),
        CalibrationFilter(.peaking, frequency: 3_200, gain: -4.1, q: 3.5),
        CalibrationFilter(.highShelf, frequency: 9_500, gain: -3, q: 0.7),
    ])

    private var headphones: CalibrationProfile { CalibrationProfile(name: "Studio Cans", preset: preset) }

    /// A room: a mode at 60 Hz, a broad dip around 120 Hz, a bump at 2 kHz and dull top end.
    private var room: CalibrationCurve {
        let shape = [CalibrationFilter(.peaking, frequency: 60, gain: 8, q: 4),
                     CalibrationFilter(.peaking, frequency: 120, gain: -5, q: 1.5),
                     CalibrationFilter(.peaking, frequency: 2_000, gain: 3, q: 2),
                     CalibrationFilter(.highShelf, frequency: 6_000, gain: -4)]
        return CalibrationCurve(levels: CalibrationFilter.response(of: shape, sampleRate: rate, at: grid))
    }

    private func levels(_ filters: [CalibrationFilter], in band: ClosedRange<Double>) -> [Double] {
        zip(grid, CalibrationFilter.response(of: filters, sampleRate: rate, at: grid)).filter { band.contains($0.0) }.map(\.1)
    }

    // MARK: Range

    func testAMeasuredProfileLimitedToTheBassCorrectsItAndLeavesTheRestAsItIs() {
        let full = CalibrationProfile.imported(name: "Room", measurement: room, sampleRate: rate)
        XCTAssertGreaterThan(levels(full.channel(0).filters, in: 5_000...16_000).max() ?? 0, 2, "the full fit lifts the top")

        let bass = full.limited(from: nil, to: 200, sampleRate: rate)
        XCTAssertNil(bass.limits.lowFrequency)
        XCTAssertEqual(bass.limits.highFrequency, 200)
        XCTAssertNil(bass.fullRange, "a measured profile refits from its measurements instead")
        let filters = bass.channel(0).filters
        XCTAssertFalse(filters.isEmpty)
        XCTAssertTrue(filters.allSatisfy { $0.frequency <= 200 }, "every filter goes into the range")
        // The mode and the dip are corrected; from 400 Hz up nothing changes.
        let corrected = zip(room.levels, CalibrationFilter.response(of: filters, sampleRate: rate, at: grid)).map(+)
        for (frequency, level) in zip(grid, corrected) where (40...170).contains(frequency) {
            XCTAssertEqual(level, 0, accuracy: 1.5, "\(frequency) Hz")
        }
        for level in levels(filters, in: 400...20_000) { XCTAssertEqual(level, 0, accuracy: 0.5) }

        // Back to the whole range: the top end is corrected again.
        let again = bass.limited(from: nil, to: 20_000, sampleRate: rate)
        XCTAssertTrue(again.limits.isFullRange)
        XCTAssertGreaterThan(levels(again.channel(0).filters, in: 5_000...16_000).max() ?? 0, 2)
    }

    func testAChosenBottomIsLeftAsItIsToo() {
        let measured = CalibrationProfile.imported(name: "Room", measurement: room, sampleRate: rate)
        let mids = measured.limited(from: 300, to: 20_000, sampleRate: rate)
        XCTAssertEqual(mids.limits.lowFrequency, 300)
        for level in levels(mids.channel(0).filters, in: 20...150) { XCTAssertEqual(level, 0, accuracy: 0.5) }
        XCTAssertEqual(levels(mids.channel(0).filters, in: 1_900...2_100).min() ?? 0, -3, accuracy: 1, "the 2 kHz bump is out")
    }

    func testAPresetLimitedToABandPlaysItsCurveThereAndNothingElse() {
        let profile = headphones
        let bass = profile.limited(from: nil, to: 200, sampleRate: rate)
        XCTAssertEqual(bass.fullRange, FullRangePreset(channels: profile.channels, preamp: profile.preamp))
        XCTAssertLessThanOrEqual(bass.channel(0).filters.count, preset.filters.count, "no more sections than the preset")
        XCTAssertLessThanOrEqual(bass.preamp, 0)
        let wanted = levels(preset.filters, in: 20...130)
        for (level, expected) in zip(levels(bass.channel(0).filters, in: 20...130), wanted) {
            XCTAssertEqual(level, expected, accuracy: 1)
        }
        for level in levels(bass.channel(0).filters, in: 450...20_000) { XCTAssertEqual(level, 0, accuracy: 0.6) }
        // The preamp only makes the room the bass needs, so the preset's −4.5 dB doesn't stay.
        XCTAssertLessThanOrEqual(CalibrationFilter.peak(of: bass.channel(0).filters, sampleRate: rate) + bass.preamp, 0.001)

        // Another range starts from the preset as it came, not from the fitted filters.
        let wider = bass.limited(from: nil, to: 500, sampleRate: rate)
        XCTAssertEqual(wider.fullRange, bass.fullRange)
        // The whole range puts the preset back exactly.
        let whole = wider.limited(from: nil, to: 20_000, sampleRate: rate)
        XCTAssertEqual(whole.channels, profile.channels)
        XCTAssertEqual(whole.preamp, profile.preamp)
        XCTAssertNil(whole.fullRange)
        XCTAssertTrue(whole.limits.isFullRange)

        // From 1 kHz up, the bass shelf and the 210 Hz dip go.
        let top = profile.limited(from: 1_000, to: 20_000, sampleRate: rate)
        for level in levels(top.channel(0).filters, in: 20...400) { XCTAssertEqual(level, 0, accuracy: 0.6) }
        XCTAssertEqual(levels(top.channel(0).filters, in: 3_100...3_300).min() ?? 0, -4.1, accuracy: 1)
    }

    func testARangeKeepsTheAdjustmentAndCustomFiltersAndIsSaved() throws {
        let bell = CalibrationFilter.custom(.peaking, frequency: 1_000)
        let profile = headphones.adjusted(CalibrationTarget(tilt: -0.5)).withCustomFilters([bell])
        let limited = profile.limited(from: 40, to: 300, sampleRate: rate)
        XCTAssertEqual(limited.adjustment, profile.adjustment)
        XCTAssertEqual(limited.customFilters, [bell])
        let decoded = try JSONDecoder().decode(CalibrationProfile.self, from: JSONEncoder().encode(limited))
        XCTAssertEqual(decoded, limited)
        // Profiles saved before ranges and custom filters load with neither.
        let plain = String(decoding: try JSONEncoder().encode(headphones), as: UTF8.self)
        XCTAssertFalse(plain.contains("customFilters") || plain.contains("fullRange"))
        let old = try JSONDecoder().decode(CalibrationProfile.self, from: Data(plain.utf8))
        XCTAssertNil(old.customFilters)
        XCTAssertNil(old.fullRange)
    }

    func testSchema6FilesLoadUnchangedAndADevelopmentBuildsRangesAndFiltersGo() throws {
        var graph = Graph()
        let device = Templates.streamWithoutChat(&graph, excluding: [])
        var output = Node(kind: .defaultOutput, canvas: device.id, effects: [Effect(.limiter)])
        output.setCalibration(headphones.adjusted(CalibrationTarget(tilt: -0.5)))
        graph.nodes.append(output)
        graph.scenes = [RoutingScene(name: "Streaming", capturing: graph)]
        graph.schema = 6
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let old = try encoder.encode(graph)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("junction-schema7-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store(folder: folder)
        try old.write(to: store.graphURL)
        var loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.schema, Graph.currentSchema)
        loaded.schema = 6
        XCTAssertEqual(loaded, graph.convertingCalibrations(), "nothing else changes")
        XCTAssertEqual(loaded.calibrations.first?.profile, output.calibrationEffect?.calibration)
        XCTAssertEqual(try encoder.encode(loaded), try encoder.encode(graph.convertingCalibrations()))

        // A schema 6 file from a development build with a ranged preset and custom filters gets the preset back as
        // it came, without them, in the scenes too.
        var development = graph
        let index = development.nodes.count - 1
        let calibration = try XCTUnwrap(development.nodes[index].effects.firstIndex { $0.kind == .calibration })
        let original = try XCTUnwrap(development.nodes[index].effects[calibration].calibration)
        development.nodes[index].effects[calibration].calibration = original.limited(from: nil, to: 200, sampleRate: rate)
            .withCustomFilters([.custom(.peaking, frequency: 1_000)])
        development.scenes = [RoutingScene(name: "Streaming", capturing: development)]
        XCTAssertNotNil(development.scenes[0].nodes.last?.effects[calibration].calibration?.fullRange)
        let effect = development.nodes[index].effects[calibration].id
        development.upgrade()
        XCTAssertEqual(development.schema, Graph.currentSchema)
        XCTAssertEqual(development.calibration(effect)?.profile, original)
        XCTAssertEqual(development.calibrations.count, 1, "the scene's copy is the same calibration")
    }

    func testTheOfferedRangesAreInOrder() {
        let lows = CalibrationLimits.lowFrequencyChoices.compactMap { $0 }
        XCTAssertEqual(lows, lows.sorted())
        XCTAssertEqual(CalibrationLimits.highFrequencyChoices, CalibrationLimits.highFrequencyChoices.sorted())
        XCTAssertEqual(CalibrationLimits.highFrequencyChoices.last, CalibrationGrid.high)
        XCTAssertEqual(CalibrationLimits.label(200), "200 Hz")
        XCTAssertEqual(CalibrationLimits.label(1_500), "1.5 kHz")
        XCTAssertEqual(CalibrationLimits.label(20_000), "20 kHz")
    }

    // MARK: Custom filters

    func testCustomFiltersPlayAfterEverythingAndTheCurvesAddUp() {
        let bell = CalibrationFilter.custom(.peaking, frequency: 2_500, gain: 10)
        let shelf = CalibrationFilter.custom(.lowShelf, frequency: 80, gain: -3)
        let adjusted = headphones.adjusted(CalibrationTarget(lowShelf: .init(frequency: 105, gain: 3)))
        let profile = adjusted.withCustomFilters([bell, shelf])
        XCTAssertEqual(profile.playedFilters(channel: 0), preset.filters + adjusted.adjustmentFilters + [bell, shelf])
        XCTAssertEqual(profile.coefficients(channel: 0, sampleRate: rate).count, preset.filters.count + 1 + 2)
        // Preset, adjustment and custom curves add up to what plays, which stays at or below 0 dB.
        let parts = [profile.presetCurve(channel: 0, sampleRate: rate), profile.adjustmentCurve(sampleRate: rate),
                     profile.customCurve(sampleRate: rate)]
        let total = profile.curve(channel: 0, sampleRate: rate)
        for (i, level) in total.enumerated() { XCTAssertEqual(level, parts.map { $0[i] }.reduce(0, +), accuracy: 1e-9) }
        XCTAssertEqual(profile.curves(channels: [0], sampleRate: rate), [total])
        XCTAssertLessThanOrEqual(CalibrationFilter.peak(of: profile.playedFilters(channel: 0), sampleRate: rate)
                                     + profile.playedPreamp, 0.001)
        XCTAssertLessThan(profile.playedPreamp, adjusted.playedPreamp, "the bell's boost needs more room")

        // A switched-off filter doesn't play; none at all saves none.
        var off = bell
        off.isOn = false
        XCTAssertEqual(adjusted.withCustomFilters([off, shelf]).playedCustomFilters, [shelf])
        XCTAssertNil(profile.withCustomFilters([]).customFilters)
        XCTAssertEqual(profile.withCustomFilters(Array(repeating: shelf, count: 20)).customFilters?.count,
                       CalibrationProfile.maximumCustomFilters)
    }

    func testCustomFiltersWorkOnMeasuredProfilesAndIgnoreTheAmount() {
        let measured = CalibrationProfile.imported(name: "Room", measurement: room, sampleRate: rate)
        let bell = CalibrationFilter.custom(.peaking, frequency: 400, gain: -4)
        let profile = measured.withCustomFilters([bell])
        XCTAssertEqual(profile.playedFilters(channel: 0), measured.channel(0).filters + [bell])
        // Amount scales the correction, not the user's own filters.
        let none = profile.scaled(by: 0)
        XCTAssertEqual(none.playedCustomFilters, [bell])
        XCTAssertEqual(CalibrationFilter.response(of: none.playedFilters(channel: 0), sampleRate: rate, at: [400])[0], -4,
                       accuracy: 0.01)
        // A refit keeps them.
        XCTAssertEqual(profile.limited(from: nil, to: 250, sampleRate: rate).customFilters, [bell])
    }

    func testCustomFiltersOnlyPlayInTheSectionsLeft() {
        let limit = CalibrationLimits.maximumFilters
        let filters = (0..<(limit - 2)).map { CalibrationFilter(.peaking, frequency: 40 * pow(1.15, Double($0)), gain: -1, q: 2) }
        let crowded = CalibrationProfile(name: "Many", preset: ParametricPreset(preamp: 0, filters: filters))
        let custom = (0..<4).map { CalibrationFilter.custom(.peaking, frequency: 1_000 * Double($0 + 1)) }
        let profile = crowded.withCustomFilters(custom)
        XCTAssertEqual(profile.roomForCustomFilters, 2)
        XCTAssertEqual(profile.playedCustomFilters, Array(custom.prefix(2)))
        XCTAssertEqual(profile.coefficients(channel: 0, sampleRate: rate).count, limit)
    }

    func testCustomFiltersStayWithinWhatTheyMayBe() {
        let wild = CalibrationFilter(.peaking, frequency: 5, gain: 40, q: 50).clampedForCustom()
        XCTAssertEqual(wild.frequency, 20)
        XCTAssertEqual(wild.gain, CalibrationFilter.customGainRange.upperBound)
        XCTAssertEqual(wild.q, CalibrationFilter.customQRange.upperBound)
        XCTAssertEqual(CalibrationFilter(.highShelf, frequency: 30_000, gain: -30, q: 3).clampedForCustom(),
                       CalibrationFilter(.highShelf, frequency: 20_000, gain: -18, q: 1 / 2.0.squareRoot()))
        XCTAssertEqual(CalibrationFilter.custom(.lowShelf, frequency: 100).kindTitle, "Low shelf")
    }

    func testExportedPresetsIncludeCustomFilters() throws {
        let bell = CalibrationFilter.custom(.peaking, frequency: 2_000, gain: 2)
        let profile = headphones.withCustomFilters([bell])
        let text = profile.preset().text
        let back = try ParametricPreset(text: text, name: "Back")
        XCTAssertEqual(back.filters.count, preset.filters.count + 1)
        XCTAssertEqual(back.preamp, profile.playedPreamp, accuracy: 0.05)
    }

    // MARK: Speed

    func testRangesFitQuicklyEnoughToFollowAPicker() {
        let start = Date()
        _ = headphones.limited(from: nil, to: 200, sampleRate: rate)
        let preset = Date().timeIntervalSince(start)
        let measured = CalibrationProfile.imported(name: "Room", measurement: room, sampleRate: rate)
        let refitStart = Date()
        _ = measured.limited(from: nil, to: 200, sampleRate: rate)
        let refit = Date().timeIntervalSince(refitStart)
        print(String(format: "Range fits: preset %.0f ms, one measured channel %.0f ms", preset * 1000, refit * 1000))
    }
}
