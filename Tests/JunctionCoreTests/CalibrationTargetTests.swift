import Foundation
@testable import JunctionCore
import XCTest

/// Low cuts, the target (tilt, bass, treble and the user's own filters) and saved targets (`CalibrationTargets.swift`),
/// range edges dragged on the graph, node names, and schema 9.
final class CalibrationTargetTests: XCTestCase {
    private let rate = 48_000.0
    private let grid = CalibrationGrid.frequencies

    private let preset = ParametricPreset(preamp: -4.5, filters: [
        CalibrationFilter(.lowShelf, frequency: 105, gain: 4.5, q: 0.7),
        CalibrationFilter(.peaking, frequency: 3_200, gain: -4.1, q: 3.5),
    ])
    private var headphones: CalibrationProfile { CalibrationProfile(name: "Studio Cans", preset: preset) }

    /// A room with a mode at 60 Hz and a dull top end, as a measured profile.
    private var room: CalibrationProfile {
        let shape = [CalibrationFilter(.peaking, frequency: 60, gain: 8, q: 4),
                     CalibrationFilter(.highShelf, frequency: 6_000, gain: -4)]
        let curve = CalibrationCurve(levels: CalibrationFilter.response(of: shape, sampleRate: rate, at: grid))
        return CalibrationProfile.imported(name: "Room", measurement: curve, sampleRate: rate)
    }

    // MARK: Low cuts

    func testHighPassMatchesTheCookbook() throws {
        // Worked out separately from the published formulae.
        let cases: [(CalibrationFilter, Double, [Double])] = [
            (CalibrationFilter(.highPass, frequency: 1000, gain: 0), 48_000,
             [0.911586668013, -1.823173336026, 0.911586668013, -1.815341082705, 0.831005589347]),
            (CalibrationFilter(.highPass, frequency: 80, gain: 0), 44_100,
             [0.991972739803, -1.983945479605, 0.991972739803, -1.983881041661, 0.984009917550]),
            (CalibrationFilter(.highPass, frequency: 200, gain: 0, q: 0.5), 96_000,
             [0.987037245430, -1.974074490861, 0.987037245430, -1.973989925363, 0.974159056359]),
        ]
        for (filter, sampleRate, expected) in cases {
            let biquad = try XCTUnwrap(filter.coefficients(sampleRate: sampleRate))
            for (value, known) in zip([biquad.b0, biquad.b1, biquad.b2, biquad.a1, biquad.a2], expected) {
                XCTAssertEqual(value, known, accuracy: 1e-9, "\(filter.frequency) Hz at \(sampleRate) Hz")
            }
        }
        // Flat above, −3 dB at the cutoff (Q 0.707), 12 dB per octave below; its gain plays no part.
        let cut = try XCTUnwrap(cases[0].0.coefficients(sampleRate: rate))
        XCTAssertEqual(cut.gain(at: 20_000, sampleRate: rate), 0, accuracy: 0.01)
        XCTAssertEqual(cut.gain(at: 1000, sampleRate: rate), 20 * log10(1 / 2.0.squareRoot()), accuracy: 1e-9)
        XCTAssertEqual(cut.gain(at: 125, sampleRate: rate) - cut.gain(at: 250, sampleRate: rate), -12, accuracy: 0.2)
        XCTAssertEqual(CalibrationFilter(.highPass, frequency: 1000, gain: 6).coefficients(sampleRate: rate), cut)
        XCTAssertTrue(CalibrationFilter.Kind.highPass.isCut)
        XCTAssertFalse(CalibrationFilter.Kind.highShelf.isCut)
        // Amount 0 switches cuts off rather than leaving them half there.
        var profile = headphones
        profile.channels[0].filters.append(CalibrationFilter(.highPass, frequency: 30, gain: 0))
        XCTAssertEqual(profile.scaled(by: 0).channels[0].filters.last?.isOn, false)
        XCTAssertEqual(profile.scaled(by: 0.5).channels[0].filters.last, CalibrationFilter(.highPass, frequency: 30, gain: 0))
    }

    func testEQFilesReadAndWriteLowCuts() throws {
        let text = """
        Preamp: -2 dB
        Filter 1: ON HP Fc 25 Hz
        Filter 2: ON HPQ Fc 40 Hz Q 0.9
        Filter 3: OFF HP 12dB Fc 30 Hz
        Filter 4: OFF HP 24dB Fc 30 Hz
        """
        let preset = try ParametricPreset(text: text, name: "Cuts.txt")
        XCTAssertEqual(preset.filters, [CalibrationFilter(.highPass, frequency: 25, gain: 0),
                                        CalibrationFilter(.highPass, frequency: 40, gain: 0, q: 0.9),
                                        CalibrationFilter(.highPass, frequency: 30, gain: 0, isOn: false)],
                       "a switched-off 24 dB/octave cut is left out")
        XCTAssertThrowsError(try ParametricPreset(text: "Filter 1: ON HP 24dB Fc 30 Hz\n", name: "HP.txt")) {
            XCTAssertEqual($0 as? CalibrationFileError, .unsupportedFilter("HP.txt", line: 1, type: "24 dB/octave HP"))
        }
        XCTAssertEqual(preset.text, """
        Preamp: -2 dB
        Filter 1: ON HPQ Fc 25 Hz Q 0.71
        Filter 2: ON HPQ Fc 40 Hz Q 0.90
        Filter 3: OFF HPQ Fc 30 Hz Q 0.71

        """)
        XCTAssertEqual(try ParametricPreset(text: preset.text, name: "Back.txt").filters.map(\.kind), [.highPass, .highPass, .highPass])
        // The headphone library's high-pass bands load the same way.
        XCTAssertEqual(try HeadphoneLibrary.filter(["type": "high_pass", "frequency": 20.0]).get(),
                       CalibrationFilter(.highPass, frequency: 20, gain: 0))
    }

    func testCustomCutsHaveNoGainAndAGentleQ() {
        let cut = CalibrationFilter.custom(.highPass, frequency: 40)
        XCTAssertEqual(cut.gain, 0)
        XCTAssertEqual(cut.q, 1 / 2.0.squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(cut.kindTitle, "Low cut")
        XCTAssertEqual(CalibrationFilter.custom(.lowPass, frequency: 15_000).kindTitle, "High cut")
        XCTAssertEqual(CalibrationFilter.customKinds.map(\.title), ["Bell", "Low shelf", "High shelf", "Low cut", "High cut"])
        let wild = CalibrationFilter(.highPass, frequency: 5, gain: 9, q: 8).clampedForCustom()
        XCTAssertEqual(wild, CalibrationFilter(.highPass, frequency: 20, gain: 0, q: CalibrationFilter.cutQRange.upperBound))
        // Changing a filter's kind keeps where it is and starts the new kind sensibly.
        var bell = CalibrationFilter.custom(.peaking, frequency: 500, gain: -4)
        bell.isOn = false
        let asCut = bell.changed(to: .highPass)
        XCTAssertEqual(asCut, CalibrationFilter(.highPass, frequency: 500, gain: 0, q: 1 / 2.0.squareRoot(), isOn: false))
        XCTAssertEqual(asCut.changed(to: .peaking).gain, 3, "a bell from a cut starts 3 dB up")
        XCTAssertEqual(bell.changed(to: .lowShelf).gain, -4)
        XCTAssertEqual(bell.changed(to: .peaking), bell)
    }

    // MARK: Target

    func testAHeadphoneTargetIsItsAdjustmentAndFilters() {
        let shape = CalibrationTarget(tilt: -0.5, lowShelf: .init(frequency: 105, gain: 3))
        let bell = CalibrationFilter.custom(.peaking, frequency: 2_000, gain: -2)
        var off = CalibrationFilter.custom(.highShelf, frequency: 9_000, gain: 4)
        off.isOn = false
        let profile = headphones.retargeted(shape).withCustomFilters([bell, off])
        XCTAssertEqual(profile.adjustment, shape, "a preset plays its target on top")
        XCTAssertEqual(profile.channels, headphones.channels)
        XCTAssertEqual(profile.targetShape, shape)
        let target = profile.targetCurve(sampleRate: rate)
        let bellCurve = CalibrationFilter.response(of: [bell], sampleRate: rate, at: grid)
        for (index, frequency) in grid.enumerated() {
            XCTAssertEqual(target[index], shape.level(at: frequency) + bellCurve[index], accuracy: 1e-9)
        }
        // What plays is the preset plus (about) the target.
        let played = profile.curve(channel: 0, sampleRate: rate), alone = headphones.curve(channel: 0, sampleRate: rate)
        let difference = zip(played, alone).map { $0 - $1 }
        let offset = difference[grid.firstIndex { $0 >= 1000 }!] - target[grid.firstIndex { $0 >= 1000 }!]
        for (index, frequency) in grid.enumerated() where frequency > 30 && frequency < 16_000 {
            XCTAssertEqual(difference[index] - offset, target[index], accuracy: 0.5, "\(frequency) Hz")
        }
        XCTAssertFalse(profile.hasFlatTarget)
        XCTAssertTrue(headphones.hasFlatTarget)
        XCTAssertTrue(headphones.withCustomFilters([off]).hasFlatTarget, "a switched-off filter changes nothing")
    }

    func testAMeasuredProfileIsFittedToItsTargetAndKeepsItsFilters() {
        let bell = CalibrationFilter.custom(.peaking, frequency: 400, gain: -3)
        let measured = room.limited(from: nil, to: 5_000, sampleRate: rate).withCustomFilters([bell])
        let shape = CalibrationTarget(tilt: -1, highShelf: .init(frequency: 8_000, gain: 0))
        let retargeted = measured.retargeted(shape, sampleRate: rate)
        XCTAssertEqual(retargeted.target, shape.normalized, "fitted to it")
        XCTAssertNil(retargeted.adjustment, "not played on top")
        XCTAssertNotEqual(retargeted.channels, measured.channels)
        XCTAssertEqual(retargeted.customFilters, [bell])
        XCTAssertEqual(retargeted.limits, measured.limits, "the range stays")
        XCTAssertEqual(retargeted, measured.refitted(target: shape.normalized, limits: measured.limits, alignsSpeakers: true,
                                                     sampleRate: rate))
        XCTAssertEqual(retargeted.targetShape, shape.normalized)
        let target = retargeted.targetCurve(sampleRate: rate)
        XCTAssertEqual(target[0], shape.level(at: grid[0]), accuracy: 0.01, "the bell is far from 20 Hz")
        // A profile without measurements or a preset's adjustment has no shape to change.
        let plain = CalibrationProfile(name: "Plain", kind: .imported, channels: [], preamp: 0)
        XCTAssertFalse(plain.hasTargetShape)
        XCTAssertEqual(plain.retargeted(shape), plain)
        XCTAssertEqual(plain.targetShape, .flat)
    }

    func testSavedTargetsGoOnAnyProfileAndAreRecognised() throws {
        let shape = CalibrationTarget(tilt: -0.8, lowShelf: .init(frequency: 105, gain: 4),
                                      highShelf: .init(frequency: 8_000, gain: 0))
        let filters = [CalibrationFilter.custom(.highPass, frequency: 25), .custom(.peaking, frequency: 3_000, gain: -2)]
        let tuned = headphones.retargeted(shape).withCustomFilters(filters)

        var library = TargetLibrary()
        XCTAssertEqual(library.name(for: tuned), "Custom")
        XCTAssertEqual(library.name(for: headphones), "Flat")
        let saved = library.save("  Warm  ", profile: tuned)
        XCTAssertEqual(saved.name, "Warm")
        XCTAssertEqual(saved.shape, shape.normalized, "a shelf that changes nothing isn't kept")
        XCTAssertEqual(library.matching(tuned), saved)
        XCTAssertEqual(library.name(for: tuned), "Warm")

        // On another preset and on a measured profile: the same target.
        let other = CalibrationProfile(name: "Other", preset: ParametricPreset(preamp: -2, filters: []))
        let onOther = saved.applied(to: other)
        XCTAssertEqual(onOther.adjustment, shape.normalized)
        XCTAssertEqual(onOther.customFilters, filters)
        XCTAssertEqual(library.name(for: onOther), "Warm")
        let room = self.room
        let onRoom = saved.applied(to: room, sampleRate: rate)
        XCTAssertEqual(onRoom.target, shape.normalized)
        XCTAssertEqual(library.name(for: onRoom), "Warm")
        XCTAssertTrue(onRoom.flattened(sampleRate: rate).hasFlatTarget)
        XCTAssertEqual(onRoom.flattened(sampleRate: rate),
                       room.refitted(target: .flat, limits: room.limits, alignsSpeakers: true, sampleRate: rate),
                       "back to the flat fit")

        // Saving under a name that exists replaces it; renaming can't take another's name.
        var brighter = tuned
        brighter.adjustment?.tilt = 0.5
        XCTAssertEqual(library.save("warm", profile: brighter).id, saved.id)
        XCTAssertEqual(library.targets.count, 1)
        XCTAssertEqual(library.targets[0].shape.tilt, 0.5)
        let flat = library.save("Bright", profile: headphones.withCustomFilters([.custom(.highShelf, frequency: 9_000)]))
        XCTAssertEqual(library.targets.map(\.name), ["Bright", "warm"])
        XCTAssertFalse(library.rename(flat.id, to: "WARM"))
        XCTAssertFalse(library.rename(flat.id, to: " "))
        XCTAssertTrue(library.rename(flat.id, to: "Airy"))
        XCTAssertEqual(library.targets.map(\.name), ["Airy", "warm"])

        // Kept beside the graph; a file that can't be read is put aside, not lost.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("junction-targets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(TargetLibrary.load(from: folder), TargetLibrary())
        try library.save(to: folder)
        XCTAssertEqual(TargetLibrary.load(from: folder), library)
        library.delete(flat.id)
        XCTAssertEqual(library.targets.map(\.name), ["warm"])
        try Data("not json".utf8).write(to: folder.appendingPathComponent(TargetLibrary.fileName))
        XCTAssertEqual(TargetLibrary.load(from: folder), TargetLibrary())
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("targets.json.unreadable").path))
    }

    // MARK: Range on the graph

    func testDraggedRangeEdgesRoundAndKeepApart() {
        XCTAssertEqual(CalibrationLimits.rounded(43.7), 44)
        XCTAssertEqual(CalibrationLimits.rounded(1_234), 1_200)
        XCTAssertEqual(CalibrationLimits.rounded(12_345), 12_000)
        XCTAssertEqual(CalibrationLimits.rounded(187), 190)
        typealias Range = (low: Double?, high: Double)
        func drag(_ edge: CalibrationLimits.Edge, _ hertz: Double, _ range: Range) -> Range {
            CalibrationLimits.dragged(edge, to: hertz, low: range.low, high: range.high)
        }
        let whole: Range = (nil, 20_000)
        XCTAssertEqual(drag(.low, 61.3, whole).low, 61)
        XCTAssertNil(drag(.low, 21, whole).low, "near 20 Hz: the whole range")
        XCTAssertEqual(drag(.high, 18_500, (40, 200)).high, 20_000, "near 20 kHz: the whole range")
        XCTAssertEqual(drag(.high, 183, (40, 20_000)).high, 180)
        // The top stays at least 1.5 times the bottom, whichever edge moves.
        XCTAssertEqual(drag(.low, 190, (nil, 200)).low, 130)
        XCTAssertEqual(drag(.high, 50, (100, 1_000)).high, 150)
        XCTAssertEqual(drag(.high, 5, (nil, 1_000)).high, 30)
        XCTAssertEqual(drag(.low, 99_999, whole).low, 13_000)
    }

    // MARK: Node names

    func testNodesCanHaveTheirOwnName() throws {
        var graph = Graph()
        let device = Templates.streamWithoutChat(&graph, excluding: [])
        let interface = DeviceRef(uid: "usb-1", name: "Studio Interface", inputChannels: 2, outputChannels: 2)
        var speakers = Node(kind: .device(interface), role: .output, canvas: device.id, name: "  Desk Speakers \n")
        XCTAssertEqual(speakers.name, "Desk Speakers", "trimmed")
        let inventory = Inventory(devices: [DeviceInfo(uid: "usb-1", name: "Studio Interface", inputChannels: 2,
                                                       outputChannels: 2)])
        let info = NodeInfo(graph: graph, inventory: inventory)
        XCTAssertEqual(info.title(speakers), "Desk Speakers")
        XCTAssertEqual(info.name(speakers), "Desk Speakers", "used as it is, without the side")
        XCTAssertEqual(info.subtitle(speakers), "Studio Interface · Outputs", "what it really is stays in sight")
        XCTAssertEqual(info.originalTitle(speakers), "Studio Interface")
        speakers.name = Node.customName("   ")
        XCTAssertNil(speakers.name)
        XCTAssertEqual(info.name(speakers), "Studio Interface outputs")
        XCTAssertEqual(info.subtitle(speakers), "Outputs")

        // An app keeps its kind in the subtitle; a virtual device's name is the device's own.
        let app = Node(kind: .application(AppRef(bundleID: "com.example.player", name: "Player")), name: "Music")
        XCTAssertEqual(info.subtitle(app), "Player · App audio")
        var mix = try XCTUnwrap(graph.deviceNode(device.id))
        mix.name = "Ignored"
        XCTAssertEqual(info.title(mix), "Stream Mix")
        XCTAssertEqual(info.subtitle(mix), "Virtual device")

        // Saved only when set.
        let json = try JSONEncoder().encode(speakers)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any]).keys
        XCTAssertFalse(keys.contains("name"))
        speakers.name = "Desk"
        XCTAssertEqual(try JSONDecoder().decode(Node.self, from: JSONEncoder().encode(speakers)).name, "Desk")
    }

    // MARK: Schema 9

    func testSchema8FilesLoadUnchangedAndADevelopmentBuildsNamesAndCutsGo() throws {
        var graph = Graph()
        let device = Templates.streamWithoutChat(&graph, excluding: [])
        var output = Node(kind: .defaultOutput, canvas: device.id)
        output.setCalibration(headphones.withCustomFilters([.custom(.peaking, frequency: 1_000)]))
        graph.nodes.append(output)
        graph.scenes = [RoutingScene(name: "Streaming", capturing: graph)]
        graph.schema = 8
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let old = try encoder.encode(graph)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("junction-schema9-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store(folder: folder)
        try old.write(to: store.graphURL)
        var loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.schema, Graph.currentSchema)
        loaded.schema = 8
        XCTAssertEqual(loaded, graph.convertingCalibrations(), "nothing else changes")
        XCTAssertEqual(loaded.calibrations.first?.profile, output.calibrationEffect?.calibration)
        XCTAssertEqual(try encoder.encode(loaded), try encoder.encode(graph.convertingCalibrations()))

        // A schema 8 file from a development build with names and low cuts loses them, in the scenes too.
        var development = graph
        let index = development.nodes.count - 1
        development.nodes[index].name = "Speakers"
        let calibration = try XCTUnwrap(development.nodes[index].effects.firstIndex { $0.kind == .calibration })
        let original = try XCTUnwrap(development.nodes[index].effects[calibration].calibration)
        var cut = original.withCustomFilters((original.customFilters ?? []) + [.custom(.highPass, frequency: 30)])
        cut.channels[0].filters.append(CalibrationFilter(.highPass, frequency: 20, gain: 0))
        development.nodes[index].effects[calibration].calibration = cut
        development.scenes = [RoutingScene(name: "Streaming", capturing: development)]
        let effect = development.nodes[index].effects[calibration].id
        development.upgrade()
        XCTAssertEqual(development.schema, Graph.currentSchema)
        XCTAssertNil(development.nodes[index].name)
        XCTAssertEqual(development.calibration(effect)?.profile, original)
        XCTAssertNil(development.scenes[0].nodes.first { $0.id == output.id }?.name)

        // From schema 9 on they stay.
        var current = development
        current.nodes[index].name = "Speakers"
        current.updateCalibration(effect) { $0.profile = cut }
        current.upgrade()
        XCTAssertEqual(current.nodes[index].name, "Speakers")
        XCTAssertEqual(current.calibration(effect)?.profile, cut)
    }
}
