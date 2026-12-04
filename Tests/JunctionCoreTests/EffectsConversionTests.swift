import Foundation
import XCTest
@testable import JunctionCore

// Schema 12: every node's own effects become an Effects node of their own, playing the same.
final class EffectsConversionTests: XCTestCase {
    static let desk = DeviceInfo(uid: "DeskInterface", name: "Desk Interface", inputChannels: 4, outputChannels: 4)

    private struct Old {
        var graph: Graph
        let inventory: Inventory
        let device, mic, deskInputs, system, discord, deskOutputs, speakers, calibration: Node
        let gate, plugin, gain, compressor, limiter: Effect
    }

    /// A schema 11 Stream Mix canvas: the mic (a gate) on both device channels, the desk interface's inputs 3–4 (a
    /// plugin picked onto input 4) and system audio into the mix (a compressor), Discord (a gain) wired to nothing;
    /// the mix out to the desk's outputs 1–2, through a calibration to its outputs 3–4 (a limiter on all of them), and
    /// to the speakers. MIDI drives the limiter's bypass and the mic's mute; a scene holds it all.
    private func old() -> Old {
        var graph = Graph()
        graph.virtualDevices = [Demo.streamMix]
        let canvas = Demo.streamMix.id
        let gate = Effect(.gate), gain = Effect(.gain), compressor = Effect(.dynamics), limiter = Effect(.limiter)
        let plugin = Effect(type: "aufx", subtype: "Tst1", manufacturer: "Demo", parameters: ["0": 0.5],
                            state: Data([1, 2, 3]), name: "Test Plugin", vendor: "Maker", channels: [3])
        let device = Node(kind: .virtualDevice(canvas), x: CanvasColumn.device, y: 60, canvas: canvas, effects: [compressor])
        let mic = Node(kind: .device(Demo.mic.ref), role: .source, x: CanvasColumn.sources, y: 60, canvas: canvas,
                       effects: [gate])
        let deskInputs = Node(kind: .device(Self.desk.ref), role: .source, x: CanvasColumn.sources, y: 200,
                              canvas: canvas, effects: [plugin])
        let system = Node(kind: .systemAudio(excluding: []), x: CanvasColumn.sources, y: 420, canvas: canvas)
        let discord = Node(kind: .application(Demo.discord), x: CanvasColumn.sources, y: 560, canvas: canvas, effects: [gain])
        let deskOutputs = Node(kind: .device(Self.desk.ref), role: .output, x: CanvasColumn.outputsAfterCalibrations,
                               y: 60, canvas: canvas, effects: [limiter])
        let speakers = Node(kind: .defaultOutput, x: CanvasColumn.outputsAfterCalibrations, y: 420, canvas: canvas)
        let calibration = Node(kind: .calibration(graph.addCalibration(named: "Headphones")), x: CanvasColumn.calibrations,
                               y: 200, canvas: canvas)
        graph.nodes = [device, mic, deskInputs, system, discord, deskOutputs, speakers, calibration]
        func wire(_ a: Node, _ x: Int, _ b: Node, _ y: Int, _ gainDB: Double = 0) {
            graph.cables.append(Cable(from: PortRef(node: a.id, channel: x), to: PortRef(node: b.id, channel: y), gainDB: gainDB))
        }
        wire(mic, 0, device, 0)
        wire(mic, 0, device, 1)
        wire(deskInputs, 2, device, 0, -3)
        wire(deskInputs, 3, device, 1, -3)
        wire(system, 0, device, 0)
        wire(system, 1, device, 1)
        wire(device, 0, deskOutputs, 0)
        wire(device, 1, deskOutputs, 1)
        wire(device, 0, calibration, 0, -2)
        wire(device, 1, calibration, 1, -2)
        wire(calibration, 0, deskOutputs, 2)
        wire(calibration, 1, deskOutputs, 3)
        wire(device, 0, speakers, 0)
        wire(device, 1, speakers, 1)
        graph.midi = [MIDIMapping(target: .effectBypass(limiter.id), trigger: .note(channel: 0, number: 40)),
                      MIDIMapping(target: .nodeMute(mic.id), trigger: .controller(channel: 0, number: 7))]
        graph.scenes = [RoutingScene(name: "Desk", capturing: graph)]
        graph.schema = 11
        var inventory = Demo.inventory
        inventory.devices.append(Self.desk)
        return Old(graph: graph, inventory: inventory, device: device, mic: mic, deskInputs: deskInputs, system: system,
                   discord: discord, deskOutputs: deskOutputs, speakers: speakers, calibration: calibration, gate: gate,
                   plugin: plugin, gain: gain, compressor: compressor, limiter: limiter)
    }

    /// What each sink hears from each source channel, through every bus, with the gains.
    private func heard(_ graph: Graph, _ inventory: Inventory) -> [String: [String]] {
        let info = NodeInfo(graph: graph, inventory: inventory)
        var result: [String: [String]] = [:]
        for sink in Planner.plan(graph, inventory: inventory).sinks {
            result[sink.sinkUID] = sink.heard().map {
                "\(graph.node($0.source.source.node).map(info.title) ?? "?"):\($0.source.source.channel)>\($0.output)@"
                    + String(format: "%.4f", $0.gain)
            }.sorted()
        }
        return result
    }

    private func effects(of holder: Node, in graph: Graph) throws -> Node {
        try XCTUnwrap(graph.node(Graph.effectsNodeID(holder.id)), "\(holder.kind) has an Effects node")
    }

    func testEveryNodesEffectsBecomeAnEffectsNodeThatPlaysTheSame() throws {
        let old = old()
        var graph = old.graph
        graph.upgrade()
        XCTAssertEqual(graph.schema, 12)
        XCTAssertEqual(heard(graph, old.inventory), heard(old.graph, old.inventory), "the same routes at the same levels")
        XCTAssertFalse(graph.nodes.contains { !$0.isEffects && !$0.effects.isEmpty }, "only Effects nodes hold effects")

        // Each becomes an Effects node with the same effects, named after its node, on the channels it used.
        let mic = try effects(of: old.mic, in: graph), desk = try effects(of: old.deskInputs, in: graph)
        let mix = try effects(of: old.device, in: graph), discord = try effects(of: old.discord, in: graph)
        let outputs = try effects(of: old.deskOutputs, in: graph)
        XCTAssertEqual(mic.effects, [old.gate])
        XCTAssertEqual(mix.effects, [old.compressor])
        XCTAssertEqual(discord.effects, [old.gain])
        XCTAssertEqual(outputs.effects, [old.limiter])
        var plugin = old.plugin
        plugin.channels = [1]
        XCTAssertEqual(desk.effects, [plugin], "the plugin keeps its state and the input it was picked onto")
        XCTAssertEqual([mic, desk, mix, discord, outputs].map(\.kind),
                       [.effects(channels: 1), .effects(channels: 2), .effects(channels: 2), .effects(channels: 2),
                        .effects(channels: 4)])
        let info = NodeInfo(graph: graph, inventory: old.inventory)
        XCTAssertEqual(info.title(mic), "MacBook Pro Microphone Effects")
        XCTAssertEqual(info.title(outputs), "Desk Interface Effects")
        XCTAssertNil(graph.node(Graph.effectsNodeID(old.system.id)), "nothing for a node without effects")

        // Sources' effects run before the mix, the device's on it, and the output's after the calibration.
        let plan = Planner.plan(graph, inventory: old.inventory)
        let into = try XCTUnwrap(plan.sinks.first { $0.sinkNode == old.device.id })
        XCTAssertEqual(Set(into.buses.prefix(2).map(\.node)), [mic.id, desk.id])
        XCTAssertEqual(into.buses.last?.node, mix.id)
        XCTAssertTrue(into.slots.allSatisfy(\.effects.isEmpty))
        XCTAssertEqual(into.effects, [])
        let out = try XCTUnwrap(plan.sinks.first { $0.sinkNode == old.deskOutputs.id })
        XCTAssertEqual(out.buses.map(\.node), [old.calibration.id, outputs.id])
        XCTAssertEqual(out.effects, [])
        XCTAssertEqual(plan.idleCables, Planner.plan(old.graph, inventory: old.inventory).idleCables)

        // The cables keep their IDs and levels, now through the Effects nodes; the rules keep every one.
        XCTAssertTrue(Set(old.graph.cables.map(\.id)).isSubset(of: Set(graph.cables.map(\.id))))
        XCTAssertEqual(graph.cables.count, old.graph.cables.count + 1 + 2 + 2 + 4)
        XCTAssertEqual(graph.cables.filter { $0.from.node == desk.id }.map(\.gainDB), [-3, -3])
        XCTAssertEqual(graph.cables.filter { $0.to.node == old.deskOutputs.id }.map(\.from), (0..<4).map {
            PortRef(node: outputs.id, channel: $0)
        })
        var tidied = graph
        tidied.tidyCanvases()
        XCTAssertEqual(tidied.cables, graph.cables)
        XCTAssertFalse(graph.cables.contains { $0.from.node == discord.id || $0.to.node == discord.id })

        // MIDI still switches the limiter and mutes the mic.
        XCTAssertEqual(graph.midi, old.graph.midi)
        var switched = graph
        XCTAssertTrue(MIDIAction.effectBypass(old.limiter.id, true).apply(to: &switched, inventory: old.inventory))
        XCTAssertEqual(switched.node(outputs.id)?.effects.first?.bypass, true)

        // Tidied up as the sound flows: sources, their Effects nodes (Discord's unwired one just before the device),
        // the device's, the device, the calibration, the outputs' Effects node, the outputs.
        func x(_ node: Node) -> Double? { graph.node(node.id)?.x }
        XCTAssertEqual([old.mic, old.deskInputs, old.system, old.discord].map(x), [40, 40, 40, 40])
        XCTAssertEqual([mic, desk].map(x), [330, 330])
        XCTAssertEqual([mix, discord].map(x), [620, 620])
        XCTAssertEqual(x(old.device), 910)
        XCTAssertEqual(x(old.calibration), 1200)
        XCTAssertEqual(x(outputs), 1490)
        XCTAssertEqual([old.deskOutputs, old.speakers].map(x), [1780, 1780])
        let frames = graph.nodes.map { CanvasMetrics.frame($0, info.ports($0)) }
        for (index, frame) in frames.enumerated() {
            XCTAssertFalse(frames[(index + 1)...].contains { $0.intersects(frame) }, "nothing overlaps")
        }
        var again = graph
        Editing.tidyUp(&again, canvas: old.device.canvas!, inventory: old.inventory)
        XCTAssertEqual(again.nodes, graph.nodes, "tidying up again moves nothing")
    }

    func testScenesConvertTheSameWayAndLoadingAgainChangesNothing() throws {
        let old = old()
        var graph = old.graph
        graph.upgrade()
        let scene = try XCTUnwrap(graph.scenes.first)
        XCTAssertEqual(Set(scene.nodes), Set(graph.nodes), "the same nodes, IDs and places")
        XCTAssertEqual(Set(scene.cables), Set(graph.cables))
        XCTAssertEqual(Scenes.current(in: graph), scene.id)
        var switched = graph
        Scenes.apply(scene, to: &switched, inventory: old.inventory)
        XCTAssertEqual(heard(switched, old.inventory), heard(graph, old.inventory))

        // The IDs come from the nodes they were made for: converting again makes the same graph, and a schema 12 file
        // loads as it was saved.
        var again = old.graph
        again.upgrade()
        XCTAssertEqual(again, graph)
        var twice = graph
        twice.upgrade()
        XCTAssertEqual(twice, graph)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("junction-schema12-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store(folder: folder)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(old.graph).write(to: store.graphURL)
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded, graph)
        try encoder.encode(loaded).write(to: store.graphURL)
        XCTAssertEqual(try XCTUnwrap(store.load()), loaded)
    }

    func testCalibrationsAreFoundThroughEffectsNodesAfterThem() throws {
        let old = old()
        var graph = old.graph
        graph.upgrade()
        let calibration = try XCTUnwrap(old.calibration.calibrationID)
        XCTAssertEqual(graph.calibratedChannels(of: old.deskOutputs.id),
                       [2: PortRef(node: old.calibration.id, channel: 0), 3: PortRef(node: old.calibration.id, channel: 1)])
        XCTAssertEqual(graph.calibrationNodes(feeding: old.deskOutputs.id).map(\.outputs), [[2, 3]])
        let wiring = try XCTUnwrap(graph.calibrationWiring(calibration))
        XCTAssertEqual(wiring.output.id, old.deskOutputs.id)
        XCTAssertEqual(wiring.channels, [2, 3])
        XCTAssertEqual(graph.destinations(of: PortRef(node: old.device.id, channel: 0)).filter { $0.node == old.deskOutputs.id },
                       [PortRef(node: old.deskOutputs.id, channel: 0), PortRef(node: old.deskOutputs.id, channel: 2)])
    }

    func testNodesCopiedBeforeSchema12PasteWithAnEffectsNode() throws {
        let old = old()
        let clipboard = Clipboard(nodes: [old.mic], cables: [old.graph.cables[0]], device: old.device.id)
        var graph = Graph()
        graph.virtualDevices = [Demo.streamMix]
        let canvas = Demo.streamMix.id
        let device = Node(kind: .virtualDevice(canvas), x: CanvasColumn.device, y: 60, canvas: canvas)
        graph.nodes = [device]
        let pasted = Editing.paste(clipboard, into: &graph, canvas: canvas, inventory: old.inventory)
        XCTAssertEqual(pasted.count, 2)
        let mic = try XCTUnwrap(graph.nodes.first { pasted.contains($0.id) && !$0.isEffects })
        let effects = try XCTUnwrap(graph.nodes.first { pasted.contains($0.id) && $0.isEffects })
        XCTAssertEqual(mic.effects, [])
        XCTAssertEqual(effects.effects.map(\.kind), [.gate])
        XCTAssertNotEqual(effects.effects.first?.id, old.gate.id, "its own units, not the original's")
        XCTAssertEqual(graph.cables.map { [$0.from.node, $0.to.node] }, [[effects.id, device.id], [mic.id, effects.id]])
        XCTAssertEqual(graph.side(of: effects.id), [.source])
    }
}
