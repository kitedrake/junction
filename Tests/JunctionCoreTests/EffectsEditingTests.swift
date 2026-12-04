import Foundation
import XCTest
@testable import JunctionCore

// Editing with Effects nodes: Add Effect, dropping one on a cable, and the mixer, where they have no strips.
final class EffectsEditingTests: XCTestCase {
    static let desk = DeviceInfo(uid: "DeskInterface", name: "Desk Interface", inputChannels: 2, outputChannels: 4)

    private struct Setup {
        var graph: Graph
        let inventory: Inventory
        let device, mic, system, discord, desk: Node
        var canvas: UUID { device.canvas! }

        func heard() -> [String] {
            let info = NodeInfo(graph: graph, inventory: inventory)
            return Planner.plan(graph, inventory: inventory).sinks.flatMap { sink in
                sink.heard().map {
                    "\(sink.sinkUID) \(graph.node($0.source.source.node).map(info.title) ?? "?"):\($0.source.source.channel)"
                        + ">\($0.output)@" + String(format: "%.3f", $0.gain)
                }
            }.sorted()
        }

        /// Every cable the canvas's rules keep on load, and (`placed`) no two nodes overlap.
        func assertTidy(placed: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
            var tidied = graph
            tidied.tidyCanvases()
            XCTAssertEqual(tidied.cables, graph.cables, "the rules keep every cable", file: file, line: line)
            guard placed else { return }
            let info = NodeInfo(graph: graph, inventory: inventory)
            let frames = graph.nodes(on: canvas).map { CanvasMetrics.frame($0, info.ports($0)) }
            for (index, frame) in frames.enumerated() where frames[(index + 1)...].contains(where: { $0.intersects(frame) }) {
                XCTFail("nodes overlap", file: file, line: line)
            }
        }
    }

    /// Stream Mix: the mic on both channels and system audio into the device, Discord wired to nothing; the device
    /// out to the desk interface's outputs 1–2 and 3–4.
    private func setup() -> Setup {
        var graph = Graph()
        graph.virtualDevices = [Demo.streamMix]
        let canvas = Demo.streamMix.id
        let device = Node(kind: .virtualDevice(canvas), x: CanvasColumn.device, y: 60, canvas: canvas)
        let mic = Node(kind: .device(Demo.mic.ref), role: .source, x: CanvasColumn.sources, y: 60, canvas: canvas)
        let system = Node(kind: .systemAudio(excluding: []), x: CanvasColumn.sources, y: 200, canvas: canvas)
        let discord = Node(kind: .application(Demo.discord), x: CanvasColumn.sources, y: 340, canvas: canvas)
        let desk = Node(kind: .device(Self.desk.ref), role: .output, x: CanvasColumn.outputs + 290, y: 60, canvas: canvas)
        graph.nodes = [device, mic, system, discord, desk]
        func wire(_ a: Node, _ x: Int, _ b: Node, _ y: Int, _ gainDB: Double = 0) {
            graph.cables.append(Cable(from: PortRef(node: a.id, channel: x), to: PortRef(node: b.id, channel: y), gainDB: gainDB))
        }
        wire(mic, 0, device, 0, -3)
        wire(mic, 0, device, 1, -3)
        wire(system, 0, device, 0)
        wire(system, 1, device, 1)
        for channel in 0..<4 { wire(device, channel % 2, desk, channel) }
        var inventory = Demo.inventory
        inventory.devices.append(Self.desk)
        return Setup(graph: graph, inventory: inventory, device: device, mic: mic, system: system, discord: discord, desk: desk)
    }

    /// A source's Effects node isn't the device's, even when the whole mix goes through it, so the device's strip and
    /// inspector don't show its effects; Add Effect on the device puts one in for the whole mix. An output's isn't the
    /// device's either.
    func testEachEffectsNodeBelongsToOneNode() throws {
        var setup = setup()
        let mic = setup.mic.id
        setup.graph.cables.removeAll { $0.from.node == mic }  // system audio alone into the device
        let limiter = Effect(.limiter)
        let fx = try XCTUnwrap(Editing.addEffect(limiter, to: setup.system.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(setup.graph.attachedEffects(of: setup.system.id)?.id, fx)
        XCTAssertNil(setup.graph.attachedEffects(of: setup.device.id), "system audio's, though the whole mix goes through it")

        // The same with one dragged in from the sidebar (an ID of its own).
        var dragged = setup.graph
        let other = UUID()
        for index in dragged.nodes.indices where dragged.nodes[index].id == fx { dragged.nodes[index].id = other }
        for index in dragged.cables.indices {
            if dragged.cables[index].from.node == fx { dragged.cables[index].from.node = other }
            if dragged.cables[index].to.node == fx { dragged.cables[index].to.node = other }
        }
        XCTAssertEqual(dragged.attachedEffects(of: setup.system.id)?.id, other)
        XCTAssertNil(dragged.attachedEffects(of: setup.device.id))

        let gain = Effect(.gain)
        let mix = try XCTUnwrap(Editing.addEffect(gain, to: setup.device.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(mix, Graph.effectsNodeID(setup.device.id))
        XCTAssertEqual(setup.graph.node(fx)?.effects, [limiter], "system audio's chain is untouched")
        XCTAssertEqual(setup.graph.node(mix)?.effects, [gain])
        XCTAssertEqual(setup.graph.attachedEffects(of: setup.device.id)?.id, mix)
        XCTAssertEqual(setup.graph.attachedEffects(of: setup.system.id)?.id, fx, "the device's isn't system audio's")
        XCTAssertTrue(setup.graph.cables.contains { $0.from.node == fx && $0.to.node == mix })
        setup.assertTidy()

        // A device with nothing wired in, playing to an output through an Effects node.
        var silent = self.setup()
        let out = try XCTUnwrap(Editing.addEffect(Effect(.gain), to: silent.desk.id, graph: &silent.graph,
                                                  inventory: silent.inventory))
        let device = silent.device.id
        silent.graph.cables.removeAll { $0.to.node == device }
        XCTAssertEqual(silent.graph.attachedEffects(of: silent.desk.id)?.id, out)
        XCTAssertNil(silent.graph.attachedEffects(of: silent.device.id), "the desk's, not the device's")
    }

    func testAddEffectPutsAnEffectsNodeAfterASourceAndReusesIt() throws {
        var setup = setup()
        let before = setup.heard()
        let gate = Effect(.gate), gain = Effect(.gain)
        let fx = try XCTUnwrap(Editing.addEffect(gate, to: setup.mic.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(fx, Graph.effectsNodeID(setup.mic.id))
        XCTAssertEqual(Editing.addEffect(gain, to: setup.mic.id, graph: &setup.graph, inventory: setup.inventory), fx,
                       "the next one goes into the same node")
        let node = try XCTUnwrap(setup.graph.node(fx))
        XCTAssertEqual(node.effects, [gate, gain])
        XCTAssertEqual(node.kind, .effects(channels: 1), "the mic's one channel")
        XCTAssertEqual(setup.graph.node(setup.mic.id)?.effects, [])
        XCTAssertEqual(setup.graph.attachedEffects(of: setup.mic.id)?.id, fx)
        XCTAssertEqual(setup.heard(), before, "the same routes at the same levels")
        XCTAssertEqual(setup.graph.cables.filter { $0.from.node == fx }.map(\.gainDB), [-3, -3], "levels stay on the cables")
        let sink = try XCTUnwrap(Planner.plan(setup.graph, inventory: setup.inventory).sinks.first { $0.sinkNode == setup.device.id })
        XCTAssertEqual(sink.buses.map(\.effects), [[gate, gain]])
        // Beside the mic, toward the device, where nothing else is.
        XCTAssertEqual(node.x, setup.mic.x)
        setup.assertTidy()

        // An effect added to the Effects node itself goes into it.
        XCTAssertEqual(Editing.addEffect(Effect(.limiter), to: fx, graph: &setup.graph, inventory: setup.inventory), fx)
        XCTAssertEqual(setup.graph.node(fx)?.effects.count, 3)
        XCTAssertNil(Editing.addEffect(Effect(.gain), to: UUID(), graph: &setup.graph, inventory: setup.inventory))

        // Taking it away wires the mic straight to the device again, at the same levels.
        XCTAssertTrue(Editing.remove([fx], from: &setup.graph))
        XCTAssertEqual(setup.heard(), before)
        XCTAssertEqual(setup.graph.cables.filter { $0.from.node == setup.mic.id }.map(\.gainDB), [-3, -3])
    }

    func testAddEffectOnTheDeviceAnOutputAndAnUnwiredSource() throws {
        var setup = setup()
        let before = setup.heard()
        let compressor = Effect(.dynamics), limiter = Effect(.limiter), gain = Effect(.gain)

        // The device's goes in front of it, taking everything that goes into it.
        let mix = try XCTUnwrap(Editing.addEffect(compressor, to: setup.device.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(setup.graph.cables.filter { $0.to.node == setup.device.id }.map(\.from.node), [mix, mix])
        XCTAssertEqual(Set(setup.graph.cables.filter { $0.to.node == mix }.map(\.from.node)), [setup.mic.id, setup.system.id])
        XCTAssertEqual(setup.graph.side(of: mix), [.source])

        // An output's goes in front of it, on the channels it plays.
        let out = try XCTUnwrap(Editing.addEffect(limiter, to: setup.desk.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(setup.graph.node(out)?.kind, .effects(channels: 4))
        XCTAssertEqual(setup.graph.side(of: out), [.output])
        XCTAssertEqual(setup.graph.cables.filter { $0.to.node == setup.desk.id }.map(\.from),
                       (0..<4).map { PortRef(node: out, channel: $0) })
        XCTAssertEqual(setup.heard(), before)
        let plan = Planner.plan(setup.graph, inventory: setup.inventory)
        XCTAssertEqual(plan.sinks.first { $0.sinkNode == setup.desk.id }?.buses.map(\.effects), [[limiter]])
        XCTAssertEqual(plan.sinks.first { $0.sinkNode == setup.device.id }?.buses.map(\.effects), [[compressor]])

        // Discord, wired to nothing, gets one wired to its channels, which plays once it is wired to the device.
        let chat = try XCTUnwrap(Editing.addEffect(gain, to: setup.discord.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(setup.graph.cables.filter { $0.to.node == chat }.map(\.from),
                       [PortRef(node: setup.discord.id, channel: 0), PortRef(node: setup.discord.id, channel: 1)])
        XCTAssertEqual(setup.graph.attachedEffects(of: setup.discord.id)?.id, chat)
        XCTAssertEqual(Editing.addEffect(Effect(.gate), to: setup.discord.id, graph: &setup.graph, inventory: setup.inventory), chat)
        setup.assertTidy()

        // A calibration takes no effects; an Effects node shared by two sources belongs to neither.
        let calibration = Node(kind: .calibration(setup.graph.addCalibration(named: "Speakers")), canvas: setup.canvas)
        setup.graph.nodes.append(calibration)
        XCTAssertNil(Editing.addEffect(Effect(.gain), to: calibration.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertNil(setup.graph.attachedEffects(of: setup.mic.id), "the device's takes the system audio too")
    }

    func testDroppingAnEffectsNodeOnACableTakesTheRunsChannels() throws {
        var setup = setup()
        let before = setup.heard()
        func drop(on a: Node, _ b: Node, toChannel: Int) -> (UUID, Rules.Problem?) {
            let fx = Node(kind: .effects(channels: 2), canvas: setup.canvas)
            setup.graph.nodes.append(fx)
            let cable = setup.graph.cables.first { $0.from.node == a.id && $0.to.node == b.id && $0.to.channel == toChannel }!
            return (fx.id, Editing.insert(fx.id, onto: cable.id, graph: &setup.graph, inventory: setup.inventory))
        }

        // Onto the cables to the desk's outputs: the headphones on 3–4, two channels into it and out to the same two.
        let (phones, problem) = drop(on: setup.device, setup.desk, toChannel: 2)
        XCTAssertNil(problem)
        XCTAssertEqual(setup.graph.node(phones)?.kind, .effects(channels: 4), "the run is every cable between the two")
        XCTAssertEqual(setup.heard(), before)
        setup.assertTidy(placed: false)  // dropped nodes land where they are let go

        // Onto the mic's run into the device: one channel (the mic's), feeding both device channels at their levels.
        let (voice, refused) = drop(on: setup.mic, setup.device, toChannel: 0)
        XCTAssertNil(refused)
        XCTAssertEqual(setup.graph.node(voice)?.kind, .effects(channels: 1))
        XCTAssertEqual(setup.graph.cables.filter { $0.from.node == voice }.map(\.gainDB), [-3, -3])
        XCTAssertEqual(setup.graph.cables.filter { $0.to.node == voice }.map(\.from), [PortRef(node: setup.mic.id, channel: 0)])
        XCTAssertEqual(setup.heard(), before)

        // Onto the cables out of an output-side Effects node: chained after it.
        let (after, chained) = drop(on: try XCTUnwrap(setup.graph.node(phones)), setup.desk, toChannel: 2)
        XCTAssertNil(chained)
        XCTAssertEqual(setup.graph.side(of: after), [.output])
        XCTAssertEqual(setup.heard(), before)
        setup.assertTidy(placed: false)

        // An Effects node already wired stays where it is.
        let cable = try XCTUnwrap(setup.graph.cables.first { $0.from.node == setup.system.id })
        XCTAssertEqual(Editing.insert(voice, onto: cable.id, graph: &setup.graph, inventory: setup.inventory), .alreadyConnected)
    }

    func testAnOutputBehindAnEffectsNodeIsCalibratedInFrontOfIt() throws {
        var setup = setup()
        let before = setup.heard()
        let fx = try XCTUnwrap(Editing.addEffect(Effect(.limiter), to: setup.desk.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(Editing.calibrationGroups(setup.desk.id, graph: setup.graph), [[0, 1], [2, 3]])
        let calibration = Node(kind: .calibration(setup.graph.addCalibration(named: "Headphones")), canvas: setup.canvas)
        setup.graph.nodes.append(calibration)
        XCTAssertNil(Editing.spliceCalibration(calibration.id, into: setup.desk.id, channels: [2, 3], graph: &setup.graph,
                                               inventory: setup.inventory))
        // Device → calibration → Effects node → the desk's outputs 3–4; outputs 1–2 still straight through the node.
        XCTAssertEqual(setup.graph.cables.filter { $0.to.node == calibration.id }.map(\.from.node), [setup.device.id, setup.device.id])
        XCTAssertEqual(setup.graph.cables.filter { $0.from.node == calibration.id }.map(\.to),
                       [PortRef(node: fx, channel: 2), PortRef(node: fx, channel: 3)])
        XCTAssertEqual(setup.graph.calibrationNodes(feeding: setup.desk.id).map(\.outputs), [[2, 3]])
        XCTAssertEqual(Editing.calibrationGroups(setup.desk.id, graph: setup.graph), [[0, 1]])
        XCTAssertEqual(setup.heard(), before)
        let sink = try XCTUnwrap(Planner.plan(setup.graph, inventory: setup.inventory).sinks.first { $0.sinkNode == setup.desk.id })
        XCTAssertEqual(sink.buses.map(\.node), [calibration.id, fx])
        XCTAssertLessThan(try XCTUnwrap(setup.graph.node(fx)).x, try XCTUnwrap(setup.graph.node(setup.desk.id)).x)
        setup.assertTidy(placed: false)
    }

    func testEffectsNodesHaveNoMixerStrips() throws {
        var setup = setup()
        let voice = try XCTUnwrap(Editing.addEffect(Effect(.gate), to: setup.mic.id, graph: &setup.graph, inventory: setup.inventory))
        let more = Node(kind: .effects(channels: 2), canvas: setup.canvas)
        setup.graph.nodes.append(more)
        let cable = try XCTUnwrap(setup.graph.cables.first { $0.from.node == voice && $0.to.node == setup.device.id })
        XCTAssertNil(Editing.insert(more.id, onto: cable.id, graph: &setup.graph, inventory: setup.inventory))
        XCTAssertNotNil(Editing.addEffect(Effect(.limiter), to: setup.desk.id, graph: &setup.graph, inventory: setup.inventory))
        let strips = Mixer.strips(on: setup.canvas, graph: setup.graph, inventory: setup.inventory)
        XCTAssertEqual(strips.map(\.node), [setup.mic.id, setup.system.id, setup.discord.id, setup.device.id, setup.desk.id],
                       "sources, the device and outputs only: Effects nodes are edited on the canvas")
        XCTAssertEqual(strips.map(\.role), [.source, .source, .source, .device, .output])

        // Speakers on the desk's outputs 1–2 and headphones on 3–4, each through its own Effects node: still one strip
        // for the desk.
        var split = self.setup()
        let speakers = Node(kind: .effects(channels: 2), y: 0, canvas: split.canvas)
        let phones = Node(kind: .effects(channels: 2), y: 200, canvas: split.canvas)
        split.graph.nodes += [phones, speakers]
        for index in split.graph.cables.indices where split.graph.cables[index].to.node == split.desk.id {
            let to = split.graph.cables[index].to
            let fx = PortRef(node: to.channel < 2 ? speakers.id : phones.id, channel: to.channel % 2)
            split.graph.cables[index].to = fx
            split.graph.cables.append(Cable(from: fx, to: to))
        }
        XCTAssertEqual(Mixer.strips(on: split.canvas, graph: split.graph, inventory: split.inventory).map(\.node),
                       [split.mic.id, split.system.id, split.discord.id, split.device.id, split.desk.id])
    }

    /// Pan through Effects nodes: a mono mic through its own mono Effects node pans with that node's cables to the
    /// device; stereo sources sharing one Effects node each pan with their own cables into it; an output pans with
    /// the cables arriving at it from its Effects node.
    func testPanThroughEffectsNodes() throws {
        var setup = setup()
        let voice = try XCTUnwrap(Editing.addEffect(Effect(.gate), to: setup.mic.id, graph: &setup.graph, inventory: setup.inventory))
        let into = setup.graph.cables.filter { $0.to.node == voice }
        XCTAssertEqual(into.count, 1, "the mono mic plays into a mono Effects node")
        let strips = Mixer.strips(on: setup.canvas, graph: setup.graph, inventory: setup.inventory)
        XCTAssertEqual(strips.first { $0.node == setup.mic.id }?.hasPan, true)
        XCTAssertEqual(try XCTUnwrap(Mixer.pan(setup.mic.id, graph: setup.graph)), 0, accuracy: 1e-9)
        Mixer.setPan(-0.5, of: setup.mic.id, in: &setup.graph)
        let (left, right) = try XCTUnwrap(Mixer.panCables(setup.mic.id, graph: setup.graph))
        XCTAssertEqual(Set((left + right).map(\.from.node)), [voice], "the Effects node's cables to the device")
        XCTAssertEqual(left.map(\.to), [PortRef(node: setup.device.id, channel: 0)])
        XCTAssertEqual(right[0].gainDB - left[0].gainDB, 20 * log10(0.5), accuracy: 1e-9)
        XCTAssertEqual(setup.graph.cables.filter { $0.to.node == voice }, into, "what goes into it stays")
        XCTAssertEqual(try XCTUnwrap(Mixer.pan(setup.mic.id, graph: setup.graph)), -0.5, accuracy: 1e-9)

        // System audio and Discord share one stereo Effects node.
        let shared = Node(kind: .effects(channels: 2), canvas: setup.canvas)
        setup.graph.nodes.append(shared)
        for index in setup.graph.cables.indices where setup.graph.cables[index].from.node == setup.system.id {
            setup.graph.cables[index].to = PortRef(node: shared.id, channel: setup.graph.cables[index].to.channel)
        }
        for channel in 0..<2 {
            setup.graph.cables.append(Cable(from: PortRef(node: shared.id, channel: channel),
                                            to: PortRef(node: setup.device.id, channel: channel)))
            setup.graph.cables.append(Cable(from: PortRef(node: setup.discord.id, channel: channel),
                                            to: PortRef(node: shared.id, channel: channel)))
        }
        setup.assertTidy(placed: false)
        Mixer.setPan(0.5, of: setup.system.id, in: &setup.graph)
        XCTAssertEqual(try XCTUnwrap(Mixer.pan(setup.system.id, graph: setup.graph)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(Mixer.panCables(setup.system.id, graph: setup.graph)?.left.map(\.to.node), [shared.id])
        XCTAssertEqual(Mixer.pan(setup.discord.id, graph: setup.graph), 0, "Discord's cables are its own")
        XCTAssertEqual(setup.graph.cables.filter { $0.from.node == shared.id }.map(\.gainDB), [0, 0],
                       "the shared node's cables stay")
        XCTAssertEqual(Mixer.strips(on: setup.canvas, graph: setup.graph, inventory: setup.inventory).map(\.hasPan),
                       [true, true, true, false, true])

        // The device and Effects nodes have none, nor does a source whose channel the Effects node spreads over both
        // sides when another source plays into it too.
        XCTAssertNil(Mixer.panCables(setup.device.id, graph: setup.graph))
        XCTAssertNil(Mixer.panCables(shared.id, graph: setup.graph))
        XCTAssertNil(Mixer.panCables(voice, graph: setup.graph))
        setup.graph.cables.append(Cable(from: PortRef(node: setup.discord.id, channel: 0), to: PortRef(node: voice, channel: 0)))
        XCTAssertNil(Mixer.panCables(setup.mic.id, graph: setup.graph))

        // The desk's outputs 1–2 through its Effects node.
        var output = self.setup()
        let deskFX = try XCTUnwrap(Editing.addEffect(Effect(.limiter), to: output.desk.id, graph: &output.graph,
                                                     inventory: output.inventory))
        let (deskLeft, deskRight) = try XCTUnwrap(Mixer.panCables(output.desk.id, graph: output.graph))
        XCTAssertEqual(Set((deskLeft + deskRight).map(\.from.node)), [deskFX])
    }
}
