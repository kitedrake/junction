import Foundation
import XCTest
@testable import JunctionCore

// A calibration with no correction: the user's own EQ, starting with five bands switched off and flat, and the
// correction (a preset, a measurement, an import) going under the user's filters rather than replacing them.

final class EmptyCalibrationTests: XCTestCase {
    private func preset() -> CalibrationProfile {
        CalibrationProfile(name: "Studio Cans", kind: .headphones,
                           channels: [CalibrationChannel(filters: [CalibrationFilter(.lowShelf, frequency: 105, gain: 4, q: 0.7),
                                                                   CalibrationFilter(.peaking, frequency: 3_000, gain: -5, q: 3)])],
                           preamp: -4)
    }

    private func measured() -> CalibrationProfile {
        CalibrationProfile(name: "Desk", kind: .speakers,
                           channels: [CalibrationChannel(filters: [CalibrationFilter(.peaking, frequency: 60, gain: -8, q: 3)]),
                                      CalibrationChannel(filters: [CalibrationFilter(.peaking, frequency: 90, gain: -4, q: 2)])],
                           preamp: 0, target: CalibrationTarget(tilt: -0.5),
                           measurements: [CalibrationMeasurement(channel: 0, position: nil, curve: CalibrationCurve(levels: CalibrationGrid.frequencies.map { _ in 0 }))])
    }

    func testANewCalibrationIsAFlatEQWithFiveBandsSwitchedOff() {
        let profile = CalibrationProfile.empty()
        XCTAssertEqual(profile.kind, .manual)
        XCTAssertFalse(profile.hasCorrection)
        XCTAssertTrue(profile.isAdjustable, "tilt, bass and treble work on the user's own EQ")
        XCTAssertTrue(profile.hasFlatTarget)
        let bands = profile.customFilters ?? []
        XCTAssertEqual(bands.map(\.kind), [.lowShelf, .peaking, .peaking, .peaking, .highShelf])
        XCTAssertEqual(bands.map(\.frequency), [100, 250, 1_000, 4_000, 8_000])
        XCTAssertEqual(bands.map(\.q), [1 / 2.0.squareRoot(), 1.41, 1.41, 1.41, 1 / 2.0.squareRoot()])
        XCTAssertTrue(bands.allSatisfy { !$0.isOn && $0.gain == 0 })
        XCTAssertEqual(bands, bands.map { $0.clampedForCustom() }, "within what a custom filter may be")
        // It plays every channel exactly as it is.
        XCTAssertEqual(profile.correctedChannels(of: 4), 4)
        for channel in 0..<4 {
            XCTAssertTrue(profile.coefficients(channel: channel, sampleRate: 48_000).isEmpty)
            XCTAssertEqual(profile.channel(channel).delay, 0)
            XCTAssertEqual(profile.channel(channel).level, 0)
        }
        XCTAssertEqual(profile.playedPreamp, 0)
        XCTAssertTrue(profile.curve(channel: 0, sampleRate: 48_000).allSatisfy { $0 == 0 })
    }

    func testASwitchedOnBandPlaysOnEveryChannel() {
        var bands = CalibrationProfile.starterBands
        bands[2].isOn = true
        bands[2].gain = 6
        let profile = CalibrationProfile.empty().withCustomFilters(bands)
        XCTAssertFalse(profile.hasFlatTarget)
        XCTAssertLessThan(profile.playedPreamp, -5, "the preamp makes room for the boost")
        for channel in [0, 3] {
            let curve = profile.curve(channel: channel, sampleRate: 48_000, at: [100, 1_000])
            XCTAssertEqual(curve[1] - curve[0], 6, accuracy: 0.3)
            XCTAssertEqual(profile.coefficients(channel: channel, sampleRate: 48_000).count, 1)
        }
    }

    func testTiltBassAndTrebleShapeTheOwnEQ() {
        let profile = CalibrationProfile.empty().retargeted(CalibrationTarget(tilt: -1))
        XCTAssertEqual(profile.kind, .manual)
        XCTAssertEqual(profile.targetShape.tilt, -1)
        let curve = profile.curve(channel: 0, sampleRate: 48_000, at: [100, 10_000])
        XCTAssertGreaterThan(curve[0] - curve[1], 4, "warmer: the bass above the treble")
    }

    func testACorrectionGoesUnderTheOwnFiltersAndTarget() {
        var bands = CalibrationProfile.starterBands
        bands[0].isOn = true
        bands[0].gain = 2
        let own = CalibrationProfile.empty().withCustomFilters(bands).adjusted(CalibrationTarget(tilt: -0.5))

        let headphones = own.replacingCorrection(with: preset())
        XCTAssertEqual(headphones.kind, .headphones)
        XCTAssertEqual(headphones.channels, preset().channels)
        XCTAssertEqual(headphones.customFilters, bands)
        XCTAssertEqual(headphones.adjustment, own.adjustment, "the tilt stays on a preset")

        let speakers = own.replacingCorrection(with: measured())
        XCTAssertEqual(speakers.kind, .speakers)
        XCTAssertEqual(speakers.customFilters, bands)
        XCTAssertEqual(speakers.target, measured().target, "a measurement keeps the target it was fitted to")

        var bringsItsOwn = preset()
        bringsItsOwn.customFilters = [CalibrationFilter.custom(.peaking, frequency: 500)]
        XCTAssertEqual(own.replacingCorrection(with: bringsItsOwn).customFilters, bringsItsOwn.customFilters,
                       "Adjust… brings the filters it was opened with")

        var node = Node(kind: .defaultOutput)
        node.setCalibration(own)
        node.useCorrection(preset())
        XCTAssertEqual(node.calibrationEffect?.calibration?.customFilters, bands)
        XCTAssertEqual(node.calibrationEffect?.calibration?.kind, .headphones)
    }

    func testRemovingTheCorrectionKeepsTheOwnEQ() {
        let filters = [CalibrationFilter.custom(.highShelf, frequency: 9_000, gain: -2)]
        let headphones = preset().withCustomFilters(filters).adjusted(CalibrationTarget(tilt: 0.5))
        let own = headphones.withoutCorrection()
        XCTAssertEqual(own.kind, .manual)
        XCTAssertEqual(own.channels, [CalibrationChannel(filters: [])])
        XCTAssertEqual(own.preamp, 0)
        XCTAssertEqual(own.customFilters, filters)
        XCTAssertEqual(own.adjustment?.tilt, 0.5)

        let speakers = measured().withCustomFilters(filters).withoutCorrection()
        XCTAssertEqual(speakers.kind, .manual)
        XCTAssertTrue(speakers.measurements.isEmpty)
        XCTAssertEqual(speakers.adjustment?.tilt, -0.5, "the target a measurement was fitted to stays as the EQ's tilt")
    }

    func testTheEmptyProfileRoundTripsThroughJSON() throws {
        let profile = CalibrationProfile.empty(date: Date(timeIntervalSinceReferenceDate: 800_000_000))
        let decoded = try JSONDecoder().decode(CalibrationProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded, profile)
    }
}

extension Graph {
    /// What schemas 11 and 12 make of an older graph's effects, and nothing else (see `convertCalibrationNodes` and
    /// `convertEffectsNodes`): what an older file loads as, apart from the conversions for older schemas.
    func convertingCalibrations() -> Graph {
        var graph = self
        graph.convertCalibrationNodes()
        graph.convertEffectsNodes()
        graph.tidyCalibrations()
        graph.tidyCanvases()
        return graph
    }
}
