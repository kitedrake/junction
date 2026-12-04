import Foundation
import XCTest
@testable import JunctionCore

// Calibrations as nodes (schema 11): one interface playing speakers on outputs 1–2 and headphones on outputs 3–4, each
// through its own calibration, the rules that keep a calibration between the virtual device and outputs, the levels
// of the two cables around it, taking it away, and older files' Calibration effects becoming calibrations.

final class CalibrationNodeTests: XCTestCase {
    static let desk = DeviceInfo(uid: "DeskInterface", name: "Desk Interface", inputChannels: 2, outputChannels: 4)

    private struct Setup {
        var graph: Graph
        var inventory: Inventory
        let device: Node
        let system: Node
        let output: Node
        var canvas: UUID { device.canvas! }
    }

    /// Stream Mix plays system audio into all four outputs of a desk interface: device L/R into outputs 1–2 and 3–4.
    private func setup() -> Setup {
        var graph = Graph()
        graph.virtualDevices = [Demo.streamMix, Demo.chat]
        let canvas = Demo.streamMix.id
        let device = Node(kind: .virtualDevice(canvas), x: CanvasColumn.device, y: 60, canvas: canvas)
        let system = Node(kind: .systemAudio(excluding: []), x: CanvasColumn.sources, y: 60, canvas: canvas)
        let output = Node(kind: .device(Self.desk.ref), x: CanvasColumn.outputs, y: 60, canvas: canvas)
        graph.nodes = [device, system, output]
        for channel in 0..<2 {
            graph.cables.append(Cable(from: PortRef(node: system.id, channel: channel), to: PortRef(node: device.id, channel: channel)))
        }
        for channel in 0..<4 {
            graph.cables.append(Cable(from: PortRef(node: device.id, channel: channel % 2), to: PortRef(node: output.id, channel: channel)))
        }
        graph.tidyCanvases()
        var inventory = Demo.inventory
        inventory.devices.append(Self.desk)
        return Setup(graph: graph, inventory: inventory, device: device, system: system, output: output)
    }

    /// A calibration node for `calibration` on the setup's canvas, unwired.
    private func place(_ calibration: UUID, in setup: inout Setup) -> Node {
        let node = Node(kind: .calibration(calibration), canvas: setup.canvas)
        setup.graph.nodes.append(node)
        return node
    }

    /// The sink's sound as "device channel > output channel @ gain", through whatever calibrations it plays through.
    private func routes(_ graph: Graph, _ inventory: Inventory, into output: UUID) -> [String] {
        let plan = Planner.plan(graph, inventory: inventory)
        let sink = plan.sinks.first { $0.sinkNode == output }
        return (sink?.heard() ?? []).map {
            "\(graph.node($0.source.source.node).map { NodeInfo(graph: graph, inventory: inventory).title($0) } ?? "?"):\($0.source.source.channel)"
                + ">\($0.output)@" + String(format: "%.4f", $0.gain)
        }.sorted()
    }

    // MARK: Two calibrations on one interface

    func testSpeakersAndHeadphonesOnOneInterfaceEachCorrectTheirOwnOutputs() throws {
        var setup = setup()
        let before = routes(setup.graph, setup.inventory, into: setup.output.id)
        XCTAssertEqual(before.count, 4)
        XCTAssertEqual(Editing.calibrationGroups(setup.output.id, graph: setup.graph), [[0, 1], [2, 3]])
        XCTAssertEqual(Editing.calibrationGroups(setup.output.id, graph: setup.graph).map(Editing.outputsTitle),
                       ["Outputs 1\u{2013}2", "Outputs 3\u{2013}4"])

        let speakers = setup.graph.addCalibration(named: "Speakers")
        let headphones = setup.graph.addCalibration(named: "Headphones")
        let speakersNode = place(speakers, in: &setup), headphonesNode = place(headphones, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(speakersNode.id, into: setup.output.id, channels: [0, 1],
                                               graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(Editing.calibrationGroups(setup.output.id, graph: setup.graph), [[2, 3]])
        XCTAssertNil(Editing.spliceCalibration(headphonesNode.id, into: setup.output.id, channels: [2, 3],
                                               graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(Editing.calibrationGroups(setup.output.id, graph: setup.graph), [], "every output is calibrated")

        // The device plays into each calibration, and each plays its own two outputs.
        let feeding = setup.graph.calibrationNodes(feeding: setup.output.id)
        XCTAssertEqual(feeding.map(\.node.calibrationID), [speakers, headphones])
        XCTAssertEqual(feeding.map(\.outputs), [[0, 1], [2, 3]])
        XCTAssertEqual(Set(setup.graph.cables.filter { $0.to.node == headphonesNode.id }.map(\.from)),
                       [PortRef(node: setup.device.id, channel: 0), PortRef(node: setup.device.id, channel: 1)])
        XCTAssertEqual(setup.graph.calibrationWiring(headphones)?.channels, [2, 3])
        XCTAssertNil(setup.graph.calibrationWiring(setup.graph.addCalibration(named: "Spare")), "not placed")

        // The sound goes the same way, and each correction runs on its own outputs only.
        XCTAssertEqual(routes(setup.graph, setup.inventory, into: setup.output.id), before)
        let plan = Planner.plan(setup.graph, inventory: setup.inventory)
        XCTAssertTrue(plan.idleCables.isEmpty)
        let sink = try XCTUnwrap(plan.sinks.first { $0.sinkNode == setup.output.id })
        XCTAssertEqual(sink.buses.map(\.node), [speakersNode.id, headphonesNode.id], "each a sub-mix with its correction")
        XCTAssertEqual(sink.buses.map { $0.effects.map(\.id) }, [[speakers], [headphones]])
        XCTAssertEqual(sink.buses.map(\.channels), [2, 2])
        XCTAssertEqual(sink.routes.filter { $0.fromBus == 1 }.map(\.output), [2, 3], "the headphones' outputs")
        XCTAssertTrue(sink.effects.isEmpty)
        XCTAssertNil(plan.sinks.first { $0.sinkNode == speakersNode.id }, "a calibration isn't a device of its own")

        // The calibrations sit between the device and the output, one under the other; the output moved right.
        let info = NodeInfo(graph: setup.graph, inventory: setup.inventory)
        let placedSpeakers = try XCTUnwrap(setup.graph.node(speakersNode.id))
        let placedHeadphones = try XCTUnwrap(setup.graph.node(headphonesNode.id))
        XCTAssertEqual(placedSpeakers.x, CanvasColumn.outputs)
        XCTAssertEqual(placedHeadphones.x, CanvasColumn.outputs)
        XCTAssertEqual(placedSpeakers.y, setup.output.y)
        XCTAssertEqual(placedHeadphones.y, placedSpeakers.y + CanvasMetrics.height(placedSpeakers, info.ports(placedSpeakers))
                           + CanvasMetrics.gap)
        XCTAssertEqual(setup.graph.node(setup.output.id)?.x, CanvasColumn.outputsAfterCalibrations)
    }

    func testAOneEntryCorrectionPlaysOnEveryChannelOfItsCalibration() throws {
        var setup = setup()
        let preset = ParametricPreset(preamp: -3, filters: [CalibrationFilter(.peaking, frequency: 3_000, gain: -3, q: 2)])
        let cans = setup.graph.addCalibration(named: "Cans", profile: CalibrationProfile(name: "Cans", preset: preset))
        let node = place(cans, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [2, 3], graph: &setup.graph,
                                               inventory: setup.inventory))
        let sink = try XCTUnwrap(Planner.plan(setup.graph, inventory: setup.inventory).sinks.first { $0.sinkNode == setup.output.id })
        XCTAssertEqual(sink.buses.first?.channels, 2)
        XCTAssertNil(sink.buses.first?.effects.first?.channels, "its channels one to one")
        XCTAssertEqual(sink.buses.first?.effects.first?.calibration?.correctedChannels(of: 2), 2)
    }

    // MARK: Levels

    func testTheLevelsIntoAndOutOfACalibrationMultiplyAndStayWhenItGoes() throws {
        var setup = setup()
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &setup.graph,
                                               inventory: setup.inventory))
        let feed = try XCTUnwrap(setup.graph.cables.firstIndex { $0.to == PortRef(node: node.id, channel: 0) })
        let out = try XCTUnwrap(setup.graph.cables.firstIndex { $0.from == PortRef(node: node.id, channel: 0) })
        setup.graph.cables[feed].gainDB = -6
        setup.graph.cables[out].gainDB = -3
        func gain(_ graph: Graph, output channel: Int) -> Float? {
            Planner.plan(graph, inventory: setup.inventory).sinks.first { $0.sinkNode == setup.output.id }?
                .heard().first { $0.output == channel }?.gain
        }
        XCTAssertEqual(try XCTUnwrap(gain(setup.graph, output: 0)), Gain.linear(-9), accuracy: 1e-5)
        XCTAssertEqual(gain(setup.graph, output: 1), 1)

        // Either cable at its lowest is silence, as it would be on its own.
        var silent = setup.graph
        silent.cables[out].gainDB = Gain.floorDB
        XCTAssertEqual(gain(silent, output: 0), 0)
        silent = setup.graph
        silent.cables[feed].gainDB = Gain.floorDB
        XCTAssertEqual(gain(silent, output: 0), 0)

        // A muted device mutes what plays through the calibration too.
        var muted = setup.graph
        let deviceIndex = try XCTUnwrap(muted.nodes.firstIndex { $0.id == setup.device.id })
        muted.nodes[deviceIndex].isMuted = true
        XCTAssertEqual(gain(muted, output: 0), 0)

        // So does muting the calibration node (its speaker button), on every channel it plays, and only there.
        muted = setup.graph
        let nodeIndex = try XCTUnwrap(muted.nodes.firstIndex { $0.id == node.id })
        muted.nodes[nodeIndex].isMuted = true
        XCTAssertEqual(gain(muted, output: 0), 0)
        XCTAssertEqual(gain(muted, output: 1), 0)
        XCTAssertEqual(gain(muted, output: 2), 1, "outputs it doesn't play keep their sound")
        muted.nodes[nodeIndex].isMuted = false
        XCTAssertEqual(try XCTUnwrap(gain(muted, output: 0)), Gain.linear(-9), accuracy: 1e-5)

        // Taking the calibration away wires the device straight to the outputs at both cables' levels together:
        // the same sound, uncorrected.
        let with = routes(setup.graph, setup.inventory, into: setup.output.id)
        var removed = setup.graph
        removed.removeNode(node.id)
        XCTAssertEqual(routes(removed, setup.inventory, into: setup.output.id), with)
        let bridged = removed.cables.filter { $0.from.node == setup.device.id && $0.to.node == setup.output.id }
        XCTAssertEqual(bridged.sorted { $0.to.channel < $1.to.channel }.map(\.gainDB), [-9, 0, 0, 0])
        var edited = setup.graph
        XCTAssertTrue(Editing.remove([node.id], from: &edited))
        XCTAssertEqual(Set(edited.cables), Set(removed.cables), "deleting the node on the canvas does the same")
        var floored = setup.graph
        floored.cables[out].gainDB = Gain.floorDB
        floored.removeNode(node.id)
        XCTAssertEqual(floored.cables.first { $0.to == PortRef(node: setup.output.id, channel: 0) }?.gainDB, Gain.floorDB)
        XCTAssertEqual(Graph.combinedLevel(-20, -10), -30)
        XCTAssertEqual(Graph.combinedLevel(-30, -40), Gain.floorDB)
        XCTAssertEqual(Graph.combinedLevel(20, 20), Gain.ceilingDB)
    }

    // MARK: Rules

    func testACalibrationGoesBetweenTheVirtualDeviceAndOutputs() throws {
        var setup = setup()
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let other = setup.graph.addCalibration(named: "Other")
        let node = place(speakers, in: &setup), second = place(other, in: &setup)
        func check(_ from: Node, _ a: Int, _ to: Node, _ b: Int) -> Rules.Problem? {
            Rules.check(from: PortRef(node: from.id, channel: a), to: PortRef(node: to.id, channel: b),
                        graph: setup.graph, inventory: setup.inventory)
        }
        XCTAssertNil(check(setup.device, 0, node, 0), "the virtual device into it")
        XCTAssertEqual(check(setup.system, 0, node, 0), .calibrationPlacement, "a source straight into it")
        XCTAssertEqual(check(node, 0, setup.device, 0), .calibrationPlacement, "it back into the device")
        XCTAssertNil(check(node, 0, second, 0), "one calibration into another, after the device")
        XCTAssertNil(check(node, 0, setup.output, 0), "an output channel the device already plays: they mix")
        let output4 = PortRef(node: setup.output.id, channel: 3)
        setup.graph.cables.removeAll { $0.to == output4 }
        XCTAssertNil(check(node, 0, setup.output, 3), "a free output channel")
        XCTAssertEqual(check(node, 2, setup.output, 3), .noSuchPort, "a stereo calibration has two channels")

        // Once an output channel plays a calibration, other cables may still play into it.
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &setup.graph,
                                               inventory: setup.inventory))
        XCTAssertNil(check(setup.device, 0, setup.output, 0))
        setup.graph.cables.append(Cable(from: PortRef(node: setup.device.id, channel: 0), to: PortRef(node: second.id, channel: 0)))
        XCTAssertNil(check(second, 0, setup.output, 1))
        XCTAssertNil(check(second, 0, setup.output, 3))
        XCTAssertNil(check(second, 0, node, 1), "calibrations chain")

        // Another canvas's calibration can't play here.
        let chatDevice = try XCTUnwrap(setup.graph.deviceNode(Demo.chat.id))
        let elsewhere = Node(kind: .calibration(other), canvas: Demo.chat.id)
        setup.graph.nodes.append(elsewhere)
        XCTAssertEqual(check(elsewhere, 0, setup.output, 3), .bypassesDevice)
        XCTAssertNil(check(chatDevice, 0, elsewhere, 0))

        for problem in [Rules.Problem.calibrationPlacement, .calibratedChannel, .calibrationTooNarrow] {
            XCTAssertTrue(problem.message.contains("calibration"), problem.message)
        }
    }

    func testSplicingRefusesWhatItCantDoAndLeavesTheGraphAsItWas() throws {
        var setup = setup()
        let mono = setup.graph.addCalibration(named: "Mono", channels: 1)
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let narrow = place(mono, in: &setup), node = place(speakers, in: &setup)
        let start = setup.graph
        func splice(_ node: Node, _ channels: [Int]) -> Rules.Problem? {
            Editing.spliceCalibration(node.id, into: setup.output.id, channels: channels, graph: &setup.graph,
                                      inventory: setup.inventory)
        }
        XCTAssertEqual(splice(narrow, [0, 1]), .calibrationTooNarrow)
        XCTAssertEqual(splice(node, []), .noSuchPort)
        XCTAssertEqual(splice(node, [0, 0]), .noSuchPort)
        var unwiredOutput = setup.graph
        unwiredOutput.cables.removeAll { $0.to == PortRef(node: setup.output.id, channel: 1) }
        XCTAssertEqual(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &unwiredOutput,
                                                 inventory: setup.inventory), .noSuchPort, "output 2 plays nothing")
        XCTAssertEqual(setup.graph, start)

        XCTAssertNil(splice(narrow, [3]))
        XCTAssertEqual(splice(narrow, [2]), .alreadyConnected, "a node that's wired already")
        XCTAssertEqual(splice(node, [2, 3]), .calibratedChannel, "output 4 plays the mono calibration")

        // Dropped on a cable from the device to an output, a calibration takes that output's pair.
        var dropped = start
        let cable = try XCTUnwrap(dropped.cables.first { $0.from.node == setup.device.id && $0.to == PortRef(node: setup.output.id, channel: 3) })
        XCTAssertNil(Editing.insert(node.id, onto: cable.id, graph: &dropped, inventory: setup.inventory))
        XCTAssertEqual(dropped.calibrationWiring(speakers)?.channels, [2, 3])
        let intoDevice = try XCTUnwrap(dropped.cables.first { $0.to.node == setup.device.id })
        XCTAssertEqual(Editing.insert(narrow.id, onto: intoDevice.id, graph: &dropped, inventory: setup.inventory), .calibrationPlacement)
    }

    func testTheLoopGuardCountsACalibrationAsItsDevice() throws {
        var setup = setup()
        // On Chat's canvas, Chat plays into Stream Mix.
        let chatDevice = try XCTUnwrap(setup.graph.deviceNode(Demo.chat.id))
        let mixOnChat = Node(kind: .device(Demo.inventory.device(Demo.streamMix.uid)!.ref), x: CanvasColumn.outputs, y: 60,
                             canvas: Demo.chat.id)
        setup.graph.nodes.append(mixOnChat)
        setup.graph.cables.append(Cable(from: PortRef(node: chatDevice.id, channel: 0), to: PortRef(node: mixOnChat.id, channel: 0)))
        // On Stream Mix's canvas, a calibration playing into Chat, or into Stream Mix itself, would ring forever.
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        setup.graph.cables.append(Cable(from: PortRef(node: setup.device.id, channel: 0), to: PortRef(node: node.id, channel: 0)))
        let chatOnMix = Node(kind: .device(Demo.inventory.device(Demo.chat.uid)!.ref), x: CanvasColumn.outputs, y: 300,
                             canvas: setup.canvas)
        let mixOnMix = Node(kind: .device(Demo.inventory.device(Demo.streamMix.uid)!.ref), x: CanvasColumn.outputs, y: 500,
                            canvas: setup.canvas)
        setup.graph.nodes += [chatOnMix, mixOnMix]
        XCTAssertEqual(Rules.check(from: PortRef(node: node.id, channel: 0), to: PortRef(node: chatOnMix.id, channel: 0),
                                   graph: setup.graph, inventory: setup.inventory), .feedback)
        XCTAssertEqual(Rules.check(from: PortRef(node: node.id, channel: 0), to: PortRef(node: mixOnMix.id, channel: 0),
                                   graph: setup.graph, inventory: setup.inventory), .feedback)
        // A cable into a calibration plays nowhere by itself: it closes no loop.
        XCTAssertNil(Rules.check(from: PortRef(node: chatDevice.id, channel: 1), to: PortRef(node: mixOnChat.id, channel: 1),
                                 graph: setup.graph, inventory: setup.inventory))

        // The planner, in step: a loop written into the file anyway isn't played.
        let loop = Cable(from: PortRef(node: node.id, channel: 0), to: PortRef(node: chatOnMix.id, channel: 0))
        setup.graph.cables.append(loop)
        let plan = Planner.plan(setup.graph, inventory: setup.inventory)
        XCTAssertTrue(plan.idleCables.contains(loop.id))
        XCTAssertTrue((plan.issues[chatOnMix.id] ?? []).contains { $0.contains("feed its own audio back") })
    }

    // MARK: What plays nowhere

    func testCablesAroundACalibrationThatPlaysNowhereAreIdle() throws {
        var setup = setup()
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        let feed = Cable(from: PortRef(node: setup.device.id, channel: 0), to: PortRef(node: node.id, channel: 0))
        setup.graph.cables.append(feed)
        XCTAssertTrue(Planner.plan(setup.graph, inventory: setup.inventory).idleCables.contains(feed.id), "it plays into nothing")

        // Out to an output, but with nothing going into it on that channel.
        let output4 = PortRef(node: setup.output.id, channel: 3)
        setup.graph.cables.removeAll { $0.to == output4 }
        let out = Cable(from: PortRef(node: node.id, channel: 1), to: PortRef(node: setup.output.id, channel: 3))
        setup.graph.cables.append(out)
        let plan = Planner.plan(setup.graph, inventory: setup.inventory)
        XCTAssertTrue(plan.idleCables.contains(out.id))
        XCTAssertTrue(plan.idleCables.contains(feed.id))
        let sink = try XCTUnwrap(plan.sinks.first { $0.sinkNode == setup.output.id })
        XCTAssertTrue(sink.buses.isEmpty, "a calibration that plays nothing runs nowhere")

        // A node of a deleted calibration goes when the file loads.
        var deleted = setup.graph
        deleted.calibrations = []
        XCTAssertEqual(NodeInfo(graph: deleted, inventory: setup.inventory).originalTitle(node), "Deleted Calibration")
        deleted.tidyCanvases()
        XCTAssertNil(deleted.node(node.id))
        XCTAssertFalse(deleted.cables.contains { $0.id == feed.id || $0.id == out.id })
    }

    func testTidyKeepsCalibrationsBetweenTheDeviceAndOutputs() throws {
        var setup = setup()
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &setup.graph,
                                               inventory: setup.inventory))
        let good = setup.graph
        // Cables no editor would make, as a hand-edited file might have them.
        let fromSource = Cable(from: PortRef(node: setup.system.id, channel: 0), to: PortRef(node: node.id, channel: 1))
        let backIntoDevice = Cable(from: PortRef(node: node.id, channel: 0), to: PortRef(node: setup.device.id, channel: 0))
        let alongside = Cable(from: PortRef(node: setup.device.id, channel: 1), to: PortRef(node: setup.output.id, channel: 0))
        setup.graph.cables += [fromSource, backIntoDevice, alongside]
        setup.graph.tidyCanvases()
        XCTAssertEqual(Set(setup.graph.cables), Set(good.cables + [alongside]), "a cable alongside it mixes with it")
    }

    // MARK: Mixer

    func testTheMixerShowsNoStripForACalibrationAndSoloHearsThroughIt() throws {
        var setup = setup()
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &setup.graph,
                                               inventory: setup.inventory))
        let feed = try XCTUnwrap(setup.graph.cables.firstIndex { $0.to == PortRef(node: node.id, channel: 0) })
        setup.graph.cables[feed].gainDB = -6
        XCTAssertEqual(Mixer.strips(on: setup.canvas, graph: setup.graph, inventory: setup.inventory).map(\.node),
                       [setup.system.id, setup.device.id, setup.output.id])
        XCTAssertNotNil(Mixer.panCables(setup.output.id, graph: setup.graph), "the output's pan balances what arrives at it")
        XCTAssertNil(Mixer.panCables(node.id, graph: setup.graph))

        // Listening to the output's first channel hears the device channel going into the calibration, at its level.
        let monitor = MonitorMix(device: setup.canvas, output: .device(Demo.speakers.ref),
                                 listening: [PortRef(node: setup.output.id, channel: 0)])
        let (_, cables) = try XCTUnwrap(Mixer.monitorSink(monitor, graph: setup.graph, inventory: setup.inventory))
        XCTAssertEqual(cables.map(\.from), [PortRef(node: setup.device.id, channel: 0), PortRef(node: setup.device.id, channel: 0)])
        XCTAssertEqual(cables.map(\.gainDB), [-6, -6])
    }

    // MARK: Copying, deleting, MIDI, returning devices

    func testAPastedCalibrationNodePlaysTheSameCalibration() throws {
        var setup = setup()
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &setup.graph,
                                               inventory: setup.inventory))
        let clipboard = try XCTUnwrap(Editing.copy([node.id, setup.output.id], from: setup.graph))
        var pasted = setup.graph
        let ids = Editing.paste(clipboard, into: &pasted, canvas: Demo.chat.id, inventory: setup.inventory)
        let copy = try XCTUnwrap(pasted.nodes.first { ids.contains($0.id) && $0.isCalibration })
        XCTAssertEqual(copy.calibrationID, speakers)
        XCTAssertEqual(pasted.calibrations, setup.graph.calibrations, "no new calibration")
        XCTAssertEqual(pasted.placements(of: speakers).count, 2)
        let output = try XCTUnwrap(pasted.nodes.first { ids.contains($0.id) && !$0.isCalibration })
        XCTAssertEqual(pasted.calibrationNodes(feeding: output.id).map(\.node.id), [copy.id])

        // Once the calibration is deleted, its node isn't pasted.
        var later = setup.graph
        later.removeCalibration(speakers)
        let none = Editing.paste(clipboard, into: &later, canvas: Demo.chat.id, inventory: setup.inventory)
        XCTAssertEqual(none.count, 1, "only the output")
        XCTAssertFalse(later.nodes.contains { $0.isCalibration })
    }

    func testDeletingACalibrationTakesItFromEveryCanvasSceneAndMIDIControl() throws {
        var setup = setup()
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &setup.graph,
                                               inventory: setup.inventory))
        let scene = RoutingScene(name: "Desk", capturing: setup.graph)
        setup.graph.scenes = [scene]
        let mapping = MIDIMapping(target: .effectBypass(speakers), trigger: .note(channel: 0, number: 40))
        setup.graph.midi = [mapping]

        // MIDI switches it off and on wherever it is placed.
        XCTAssertTrue(MIDIAction.effectBypass(speakers, true).apply(to: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(setup.graph.calibration(speakers)?.isOn, false)
        XCTAssertEqual(MIDIControl.isOn(.effectBypass(speakers), in: setup.graph), true)
        XCTAssertEqual(setup.graph.describe(.effectBypass(speakers), inventory: setup.inventory),
                       "Calibration \u{201C}Speakers\u{201D} · Bypass")
        setup.graph.pruneMIDI()
        XCTAssertEqual(setup.graph.midi, [mapping])
        XCTAssertEqual(Scenes.current(in: setup.graph), scene.id, "switching it off doesn't change the scene")

        setup.graph.removeCalibration(speakers)
        XCTAssertNil(setup.graph.calibration(speakers))
        XCTAssertTrue(setup.graph.placements(of: speakers).isEmpty)
        XCTAssertFalse(setup.graph.scenes[0].nodes.contains { $0.isCalibration })
        XCTAssertTrue(setup.graph.midi.isEmpty)
        XCTAssertEqual(Scenes.current(in: setup.graph), scene.id)
        XCTAssertEqual(setup.graph.cables.filter { $0.to.node == setup.output.id }.count, 4, "the outputs play again")
    }

    func testAReturningDeviceTakesItsCalibrationsWithIt() {
        var graph = Graph()
        var profile = CalibrationProfile.empty()
        profile.deviceUID = "OldDesk"
        graph.calibrations = [Calibration(name: "Speakers", profile: profile)]
        graph.adopt(["OldDesk": Self.desk])
        XCTAssertEqual(graph.calibrations[0].profile.deviceUID, Self.desk.uid)
    }

    // MARK: Older files

    /// What schema 10 saved: the output with a Calibration (a per-channel correction for outputs 3–4, then a limiter and
    /// a second Calibration), a Calibration on system audio and one on an output nothing plays into, a MIDI control
    /// on the first, and a scene of it all.
    private func schema10() throws -> (graph: Graph, inventory: Inventory, output: Node, first: Effect, others: [Effect]) {
        var setup = setup()
        let outputID = setup.output.id
        setup.graph.cables.removeAll { $0.to.node == outputID && $0.to.channel < 2 }
        let feed = try XCTUnwrap(setup.graph.cables.firstIndex { $0.to == PortRef(node: setup.output.id, channel: 2) })
        setup.graph.cables[feed].gainDB = -4
        let curve = CalibrationCurve(levels: CalibrationGrid.frequencies.map { _ in 0 })
        let measured = CalibrationProfile(
            name: "Desk", kind: .speakers,
            channels: (0..<4).map { CalibrationChannel(filters: [CalibrationFilter(.peaking, frequency: 100 * Double($0 + 1), gain: -3, q: 2)],
                                                       delay: Double($0), level: -Double($0)) },
            preamp: -2, measurements: [2, 3].map { CalibrationMeasurement(channel: $0, position: nil, curve: curve) })
        var first = Effect(.calibration)
        first.calibration = measured
        var second = Effect(.calibration)
        second.calibration = CalibrationProfile.empty(date: Date(timeIntervalSinceReferenceDate: 1))
        let index = try XCTUnwrap(setup.graph.nodes.firstIndex { $0.id == setup.output.id })
        setup.graph.nodes[index].effects = [first, Effect(.limiter), second]
        let onSource = Effect(.calibration)  // never given a correction
        let systemIndex = try XCTUnwrap(setup.graph.nodes.firstIndex { $0.id == setup.system.id })
        setup.graph.nodes[systemIndex].effects = [onSource]
        var unwired = Node(kind: .device(Demo.speakers.ref), x: CanvasColumn.outputs, y: 400, canvas: setup.canvas)
        var third = Effect(.calibration)
        third.calibration = CalibrationProfile.empty(date: Date(timeIntervalSinceReferenceDate: 2))
        unwired.effects = [third]
        setup.graph.nodes.append(unwired)
        setup.graph.midi = [MIDIMapping(target: .effectBypass(first.id), trigger: .note(channel: 0, number: 40))]
        setup.graph.scenes = [RoutingScene(name: "Desk", capturing: setup.graph)]
        setup.graph.schema = 10
        return (setup.graph, setup.inventory, setup.output, first, [second, onSource, third])
    }

    func testOlderCalibrationEffectsBecomeCalibrationNodesThatPlayTheSame() throws {
        let (old, inventory, output, first, others) = try schema10()
        let before = routes(old, inventory, into: output.id)
        var graph = old
        graph.upgrade()
        XCTAssertEqual(graph.schema, Graph.currentSchema)
        XCTAssertEqual(Set(graph.calibrations.map(\.id)), Set([first.id] + others.map(\.id)), "nothing is lost")
        XCTAssertFalse(graph.nodes.contains { $0.effects.contains { $0.kind == .calibration } })
        // The output's limiter is in an Effects node of its own (schema 12), after the calibration.
        XCTAssertEqual(graph.node(output.id)?.effects, [])
        let effects = try XCTUnwrap(graph.node(Graph.effectsNodeID(output.id)))
        XCTAssertEqual(effects.effects.map(\.kind), [.limiter])

        // The output's first Calibration plays outputs 3–4 through a node, the per-channel correction renumbered.
        let calibration = try XCTUnwrap(graph.calibration(first.id))
        XCTAssertEqual(calibration.channels, 2)
        XCTAssertEqual(calibration.name, "Desk Interface")
        XCTAssertEqual(calibration.profile.channels, Array(first.calibration!.channels[2...3]))
        XCTAssertEqual(calibration.profile.measurements.map(\.channel), [0, 1])
        XCTAssertEqual(calibration.profile.preamp, -2)
        let feeding = graph.calibrationNodes(feeding: output.id)
        XCTAssertEqual(feeding.map(\.node.calibrationID), [first.id])
        XCTAssertEqual(feeding.map(\.outputs), [[2, 3]])
        let node = feeding[0].node
        let device = try XCTUnwrap(graph.deviceNode(output.canvas!))
        XCTAssertEqual([device.x, node.x, effects.x, graph.node(output.id)?.x], [330, 620, 910, 1200], "in flow order")
        XCTAssertEqual(graph.cables.first { $0.to == PortRef(node: node.id, channel: 0) }?.gainDB, -4, "levels kept")

        // The same routes, and the correction on the same outputs (now before the limiter).
        XCTAssertEqual(routes(graph, inventory, into: output.id), before)
        let sink = try XCTUnwrap(Planner.plan(graph, inventory: inventory).sinks.first { $0.sinkNode == output.id })
        XCTAssertEqual(sink.buses.map { $0.effects.map(\.kind) }, [[.calibration], [.limiter]])
        XCTAssertEqual(sink.buses.map(\.channels), [2, 2], "the outputs it plays")
        XCTAssertEqual(sink.effects.map(\.kind), [])

        // The others are calibration nodes beside where they were, wired to nothing.
        for effect in others {
            let placed = graph.placements(of: effect.id)
            XCTAssertEqual(placed.count, 1)
            XCTAssertFalse(graph.cables.contains { $0.from.node == placed[0].id || $0.to.node == placed[0].id })
        }
        XCTAssertEqual(graph.calibration(others[1].id)?.profile.kind, .manual, "one with no correction is an empty EQ")
        XCTAssertEqual(graph.calibration(others[0].id)?.name, "Desk Interface 2")
        XCTAssertEqual(Set(graph.calibrations.map { $0.name.lowercased() }).count, graph.calibrations.count, "names are unique")

        // MIDI still switches it, the scene still matches, and loading again makes the same graph.
        XCTAssertEqual(graph.midi.count, 1)
        var switched = graph
        MIDIAction.effectBypass(first.id, true).apply(to: &switched, inventory: inventory)
        XCTAssertEqual(switched.calibration(first.id)?.isOn, false)
        XCTAssertEqual(Scenes.current(in: graph), graph.scenes[0].id)
        XCTAssertEqual(graph.scenes[0].nodes.filter(\.isCalibration).count, 4)
        var again = old
        again.upgrade()
        XCTAssertEqual(again, graph)
    }

    func testAConvertedSceneKeepsTheCalibrationTheSetupHasNow() throws {
        var (old, inventory, output, first, _) = try schema10()
        // The scene was captured with an older correction; switching to it kept the current one, and still does.
        let index = try XCTUnwrap(old.nodes.firstIndex { $0.id == output.id })
        var newer = first.calibration!
        newer.preamp = -6
        old.nodes[index].effects[0].calibration = newer
        var graph = old
        graph.upgrade()
        XCTAssertEqual(graph.calibration(first.id)?.profile.preamp, -6)
        XCTAssertEqual(Scenes.current(in: graph), graph.scenes[0].id)
        var switched = graph
        Scenes.apply(graph.scenes[0], to: &switched, inventory: inventory)
        XCTAssertEqual(switched.calibrations, graph.calibrations)
        XCTAssertEqual(routes(switched, inventory, into: output.id), routes(graph, inventory, into: output.id))
    }

    func testAFileSavesItsCalibrationsAndOneWithoutAnyHasNoKey() throws {
        var setup = setup()
        let encoder = JSONEncoder()
        XCTAssertFalse(String(decoding: try encoder.encode(setup.graph), as: UTF8.self).contains("calibrations"))
        let speakers = setup.graph.addCalibration(named: "Speakers")
        let node = place(speakers, in: &setup)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: setup.output.id, channels: [0, 1], graph: &setup.graph,
                                               inventory: setup.inventory))
        setup.graph.updateCalibration(speakers) { $0.isOn = false }
        let decoded = try JSONDecoder().decode(Graph.self, from: encoder.encode(setup.graph))
        XCTAssertEqual(decoded, setup.graph)
        XCTAssertEqual(Graph.currentSchema, 12)
    }
}
