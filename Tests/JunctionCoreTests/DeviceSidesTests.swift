import Foundation
@testable import JunctionCore
import XCTest

/// A hardware device is two nodes, its inputs and its outputs (`Node.role`), and setups from before (schema 7 and
/// older, one node for both sides) are split on load (`Graph.splitDevices`).
final class DeviceSidesTests: XCTestCase {
    private let card = DeviceRef(uid: "card", name: "Studio Interface", inputChannels: 2, outputChannels: 4)
    private let mic = DeviceRef(uid: "usb-mic", name: "USB Mic", inputChannels: 1, outputChannels: 0)

    // MARK: Sides

    func testEachSideHasOnlyItsOwnChannels() {
        let info = NodeInfo(graph: Graph(), inventory: Inventory())
        let inputs = Node(kind: .device(card), role: .source), outputs = Node(kind: .device(card), role: .output)
        XCTAssertEqual(info.ports(inputs), PortCounts(inputs: 0, outputs: 2), "the inputs feed the virtual device")
        XCTAssertEqual(info.ports(outputs), PortCounts(inputs: 4, outputs: 0), "the outputs play it")
        XCTAssertEqual(info.ports(Node(kind: .device(card))), PortCounts(inputs: 4, outputs: 2), "an old node is both")
        XCTAssertEqual(info.title(inputs), "Studio Interface")
        XCTAssertEqual(info.name(inputs), "Studio Interface inputs")
        XCTAssertEqual(info.name(outputs), "Studio Interface outputs")
        XCTAssertEqual(info.name(Node(kind: .defaultOutput)), "Default Output")
        // Only hardware devices have a side.
        XCTAssertNil(Node(kind: .application(AppRef(bundleID: "a", name: "A")), role: .source).role)
        XCTAssertNil(Node(kind: .defaultOutput, role: .output).role)

        let live = Inventory(devices: [DeviceInfo(uid: "card", name: "Studio Interface", inputChannels: 2, outputChannels: 4)])
        let liveInfo = NodeInfo(graph: Graph(), inventory: live)
        XCTAssertEqual(liveInfo.subtitle(inputs), "Inputs")
        XCTAssertEqual(liveInfo.subtitle(outputs), "Outputs")
        XCTAssertEqual(info.subtitle(inputs), "Not connected")
    }

    func testTemplatesAddMicrophonesAsInputs() {
        var graph = Graph()
        Templates.podcast(&graph, microphones: [Templates.Microphone(kind: .device(card), channel: 1)], call: nil)
        let added = graph.nodes.filter { $0.kind == .device(card) }
        XCTAssertEqual(added.map(\.role), [.source])
        XCTAssertEqual(Templates.Microphone(kind: .device(card), channel: 1).title(Inventory()), "Studio Interface, input 2")
    }

    // MARK: Splitting old setups

    /// A Stream Mix canvas from before schema 8 with the interface wired both ways (its two inputs into the mix, the
    /// mix out of its outputs 1–2), at `x`, with a level, mute, settings, a limiter and Calibration; a USB mic only
    /// feeding; headphones only playing; an unwired interface and an unwired input-only mic. MIDI drives the
    /// interface's mute and both effects' bypass; the monitor has a send for the interface; a scene holds it all.
    private func oldSetup(interfaceAt x: Double, limiter: Bool = true) -> (graph: Graph, device: VirtualDevice, node: Node) {
        var graph = Graph()
        let device = Templates.streamWithoutChat(&graph, excluding: [])
        let mix = graph.deviceNode(device.id)!
        let interface = Node(kind: .device(card), x: x, y: 400, gainDB: -3, isMuted: true, canvas: device.id,
                             bufferFrames: 256, effects: (limiter ? [Effect(.limiter)] : []) + [Effect(.calibration)])
        let usb = Node(kind: .device(mic), x: CanvasColumn.sources, y: 700, canvas: device.id)
        let phonesRef = DeviceRef(uid: "phones", name: "Phones", inputChannels: 0, outputChannels: 2)
        let phones = Node(kind: .device(phonesRef), x: CanvasColumn.outputs, y: 60, canvas: device.id)
        let spare = Node(kind: .device(DeviceRef(uid: "spare", name: "Spare", inputChannels: 8, outputChannels: 8)),
                         x: 900, y: 900, canvas: device.id)
        let unwiredMic = Node(kind: .device(DeviceRef(uid: "mic2", name: "Mic 2", inputChannels: 1, outputChannels: 0)),
                              x: 900, y: 1200, canvas: device.id)
        graph.nodes += [interface, usb, phones, spare, unwiredMic]
        for channel in 0..<2 {
            graph.cables.append(Cable(from: PortRef(node: interface.id, channel: channel), to: PortRef(node: mix.id, channel: channel)))
            graph.cables.append(Cable(from: PortRef(node: mix.id, channel: channel), to: PortRef(node: interface.id, channel: channel),
                                      gainDB: -1.5))
            graph.cables.append(Cable(from: PortRef(node: mix.id, channel: channel), to: PortRef(node: phones.id, channel: channel)))
        }
        graph.cables.append(Cable(from: PortRef(node: usb.id, channel: 0), to: PortRef(node: mix.id, channel: 0)))
        graph.midi = [
            MIDIMapping(target: .nodeMute(interface.id), trigger: .controller(channel: 0, number: 1)),
            MIDIMapping(target: .effectBypass(interface.effects[0].id), trigger: .controller(channel: 0, number: 2)),
            MIDIMapping(target: .effectBypass(interface.effects.last!.id), trigger: .controller(channel: 0, number: 3)),
            MIDIMapping(target: .nodeMute(phones.id), trigger: .controller(channel: 0, number: 4)),
        ]
        graph.monitors = [MonitorMix(device: device.id, output: .defaultOutput, sends: [MonitorSend(node: interface.id, gainDB: -6)])]
        graph.scenes = [RoutingScene(name: "Live", capturing: graph)]
        graph.schema = 7
        return (graph, device, interface)
    }

    func testAnInterfaceWiredBothWaysBecomesItsInputsAndItsOutputs() throws {
        let (old, device, interface) = oldSetup(interfaceAt: CanvasColumn.sources)
        var graph = old
        graph.upgrade()
        XCTAssertEqual(graph.schema, Graph.currentSchema)
        XCTAssertGreaterThanOrEqual(Graph.currentSchema, 8)
        let mix = try XCTUnwrap(graph.deviceNode(device.id))
        let halves = graph.nodes.filter { $0.kind == .device(card) }
        XCTAssertEqual(halves.count, 2)
        let inputs = try XCTUnwrap(graph.node(interface.id), "the inputs keep the node's ID")
        let outputs = try XCTUnwrap(halves.first { $0.id != interface.id })
        XCTAssertEqual(outputs.id, Graph.splitID(interface.id))
        XCTAssertEqual(inputs.role, .source)
        XCTAssertEqual(outputs.role, .output)

        // The cables out of the node stay on its inputs; the ones into it go to its outputs, with their levels. Its
        // Calibration is a calibration node between the mix and them now (schema 11), with the cables' levels, and each
        // half's limiter is in an Effects node (schema 12): after the inputs, and after the calibration.
        let inputEffects = try XCTUnwrap(graph.node(Graph.effectsNodeID(inputs.id)))
        let outputEffects = try XCTUnwrap(graph.node(Graph.effectsNodeID(outputs.id)))
        XCTAssertEqual(graph.cables.filter { $0.from.node == inputs.id }.map(\.to.node), [inputEffects.id, inputEffects.id])
        XCTAssertEqual(graph.cables.filter { $0.from.node == inputEffects.id }.map(\.to.node), [mix.id, mix.id])
        XCTAssertFalse(graph.cables.contains { $0.to.node == inputs.id })
        let calibration = try XCTUnwrap(graph.nodes.first { $0.calibrationID == interface.effects[1].id })
        XCTAssertEqual(graph.cables.filter { $0.to.node == outputs.id }.map(\.from.node), [outputEffects.id, outputEffects.id])
        let into = graph.cables.filter { $0.to.node == outputEffects.id }
        XCTAssertEqual(into.map(\.from.node), [calibration.id, calibration.id])
        XCTAssertEqual(into.map(\.gainDB), [0, 0])
        let feeds = graph.cables.filter { $0.to.node == calibration.id }
        XCTAssertEqual(feeds.map(\.from.node), [mix.id, mix.id])
        XCTAssertEqual(feeds.map(\.gainDB), [-1.5, -1.5])
        XCTAssertTrue(Set(old.cables.map(\.id)).isSubset(of: Set(graph.cables.map(\.id))), "no cable is lost")
        XCTAssertEqual(graph.cables.count, old.cables.count + 6)

        // Level, mute and settings worked on both sides: both keep them. Calibration goes to the outputs only; the
        // limiter worked on both sides, so the outputs get a copy of it.
        for half in [inputs, outputs] {
            XCTAssertEqual(half.gainDB, -3)
            XCTAssertTrue(half.isMuted)
            XCTAssertEqual(half.bufferFrames, 256)
            XCTAssertEqual(half.canvas, device.id)
        }
        XCTAssertEqual(inputs.effects, [])
        XCTAssertEqual(outputs.effects, [])
        XCTAssertEqual(inputEffects.effects, [interface.effects[0]])
        XCTAssertEqual(outputEffects.effects.map(\.kind), [.limiter])
        XCTAssertEqual(outputEffects.effects[0].id, Graph.splitID(interface.effects[0].id))
        XCTAssertEqual(graph.calibration(interface.effects[1].id)?.effect.bypass, interface.effects[1].bypass,
                       "Calibration moves as it is")

        // The canvas is tidied up in the order the sound flows.
        XCTAssertEqual([inputs, inputEffects, mix, calibration, outputEffects, outputs].map(\.x),
                       [40, 330, 620, 910, 1200, 1490])
        assertNothingOverlaps(graph, on: device.id)

        // One-sided nodes just get their side.
        XCTAssertEqual(graph.nodes.first { $0.kind == .device(mic) }?.role, .source)
        XCTAssertEqual(graph.nodes.first { $0.name == "Phones" }?.role, .output)
        XCTAssertEqual(graph.nodes.first { $0.name == "Spare" }?.role, .output, "unwired: its outputs")
        XCTAssertEqual(graph.nodes.first { $0.name == "Mic 2" }?.role, .source, "unwired, inputs only: its inputs")
        XCTAssertFalse(graph.nodes.contains { if case .device = $0.kind { $0.role == nil } else { false } })

        // MIDI: the mute and the limiter's bypass drive both halves; Calibration's bypass still finds it.
        let targets = graph.midi.map(\.target)
        XCTAssertEqual(targets.count, 6)
        XCTAssertTrue(targets.contains(.nodeMute(outputs.id)))
        XCTAssertTrue(targets.contains(.effectBypass(outputEffects.effects[0].id)))
        XCTAssertEqual(graph.midi.first { $0.target == .nodeMute(outputs.id) }?.trigger, .controller(channel: 0, number: 1))
        XCTAssertEqual(Set(graph.midi.map(\.id)).count, 6)

        // The monitor's send still finds the inputs.
        XCTAssertEqual(graph.monitors.first?.sends, [MonitorSend(node: inputs.id, gainDB: -6)])

        // The scene is split into the same nodes and cables.
        let scene = try XCTUnwrap(graph.scenes.first)
        XCTAssertEqual(Set(scene.nodes), Set(graph.nodes))
        XCTAssertEqual(Set(scene.cables), Set(graph.cables))
        XCTAssertTrue(Scenes.isCurrent(scene, in: graph), "the setup still matches its scene")
    }

    func testAnInterfaceOnTheRightKeepsItsOutputsThereAndItsInputsMoveLeft() throws {
        let (old, device, interface) = oldSetup(interfaceAt: CanvasColumn.outputs + 300, limiter: false)
        var graph = old
        graph.upgrade()
        let inputs = try XCTUnwrap(graph.node(interface.id))
        let outputs = try XCTUnwrap(graph.node(Graph.splitID(interface.id)))
        // The interface's Calibration became a node in the outputs' spot, and the outputs moved one column right.
        let calibration = try XCTUnwrap(graph.nodes.first { $0.isCalibration })
        XCTAssertEqual(calibration.x, interface.x)
        XCTAssertEqual(calibration.y, interface.y)
        XCTAssertEqual(outputs.x, interface.x + 290)
        XCTAssertEqual(outputs.y, interface.y)
        XCTAssertEqual(inputs.x, CanvasColumn.sources)
        assertNothingOverlaps(graph, on: device.id)
    }

    func testTheSplitRoutesTheSameCablesAndCalibrationNoLongerReachesTheInputs() throws {
        var (graph, device, interface) = oldSetup(interfaceAt: CanvasColumn.sources)
        graph.isRoutingOn = true
        let inventory = Inventory(devices: [
            DeviceInfo(uid: device.uid, name: device.name, inputChannels: 2, outputChannels: 2, isJunction: true),
            DeviceInfo(uid: "card", name: "Studio Interface", inputChannels: 2, outputChannels: 4),
            DeviceInfo(uid: "usb-mic", name: "USB Mic", inputChannels: 1, outputChannels: 0),
            DeviceInfo(uid: "phones", name: "Phones", inputChannels: 0, outputChannels: 2),
        ])
        let before = Planner.plan(graph, inventory: inventory)
        graph.upgrade()
        let after = Planner.plan(graph, inventory: inventory)
        func routed(_ plan: RoutingPlan) -> Set<String> {
            Set(plan.sinks.flatMap { sink in sink.heard().map { "\(sink.sinkUID):\($0.source.input)>\($0.output)@\($0.gain)" } })
        }
        XCTAssertEqual(routed(after), routed(before))
        XCTAssertTrue(after.idleCables.isEmpty, "every cable carries audio")

        // Into the mix, the interface's inputs: its old Calibration no longer runs on them, and its limiter is an
        // Effects node after it. (The planner reads effects only from Effects nodes, so `before` plays none.)
        func slotEffects(_ plan: RoutingPlan) -> [EffectKind?] {
            plan.sinks.first { $0.sinkUID == device.uid }?.slots.first { $0.node == interface.id }?.effects.map(\.kind) ?? []
        }
        XCTAssertEqual(slotEffects(after), [])
        let mix = try XCTUnwrap(after.sinks.first { $0.sinkUID == device.uid })
        XCTAssertEqual(mix.buses.map { $0.effects.map(\.kind) }, [[.limiter]])
        // Out of the mix, the interface's outputs: the same effects as before, the calibration (now a node) first,
        // then the limiter (an Effects node), on the channels it plays.
        let outputs = try XCTUnwrap(after.sinks.first { $0.sinkUID == "card" })
        XCTAssertEqual(outputs.sinkNode, Graph.splitID(interface.id))
        XCTAssertEqual(outputs.buses.map { $0.effects.map(\.kind) }, [[.calibration], [.limiter]])
        XCTAssertEqual(Set(outputs.routes.filter { $0.fromBus == 1 && $0.bus == nil }.map(\.output)), [0, 1])
        XCTAssertEqual(outputs.effects.map(\.kind), [])
        XCTAssertEqual(outputs.masterGain, before.sinks.first { $0.sinkUID == "card" }?.masterGain)
    }

    func testAnOldFileIsSplitOnLoadAndANewOneLoadsUnchanged() throws {
        let (old, _, interface) = oldSetup(interfaceAt: CanvasColumn.sources)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let oldData = try encoder.encode(old)
        XCTAssertFalse(String(decoding: oldData, as: UTF8.self).contains("\"role\""), "old files have no sides")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("junction-schema8-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store(folder: folder)
        try oldData.write(to: store.graphURL)
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.schema, Graph.currentSchema)
        XCTAssertEqual(loaded.node(interface.id)?.role, .source)
        XCTAssertEqual(loaded.node(Graph.splitID(interface.id))?.role, .output)

        // Saved again, it loads as it was: nothing is split twice.
        try encoder.encode(loaded).write(to: store.graphURL)
        XCTAssertEqual(try XCTUnwrap(store.load()), loaded)
        let saved = String(decoding: try encoder.encode(loaded), as: UTF8.self)
        XCTAssertTrue(saved.contains("\"role\":\"source\"") && saved.contains("\"role\":\"output\""))
    }

    func testTidyUpAndTheMixerPutEachSideOnItsSide() throws {
        var graph = Graph()
        let device = Templates.streamWithoutChat(&graph, excluding: [])
        let inputs = Node(kind: .device(card), role: .source, x: 900, y: 40, canvas: device.id)
        let outputs = Node(kind: .device(card), role: .output, x: 0, y: 40, canvas: device.id)
        graph.nodes += [inputs, outputs]
        Editing.tidyUp(&graph, canvas: device.id, inventory: Inventory())
        XCTAssertEqual(graph.node(inputs.id)?.x, CanvasColumn.sources)
        XCTAssertEqual(graph.node(outputs.id)?.x, CanvasColumn.outputs)
        let strips = Mixer.strips(on: device.id, graph: graph, inventory: Inventory())
        XCTAssertEqual(strips.first { $0.node == inputs.id }?.role, .source)
        XCTAssertEqual(strips.first { $0.node == outputs.id }?.role, .output)
        XCTAssertEqual(graph.describe(.nodeMute(outputs.id), inventory: Inventory()), "Studio Interface outputs · Mute")
    }

    private func assertNothingOverlaps(_ graph: Graph, on canvas: UUID, file: StaticString = #filePath, line: UInt = #line) {
        let info = NodeInfo(graph: graph, inventory: Inventory())
        let frames = graph.nodes(on: canvas).map { (info.name($0), CanvasMetrics.frame($0, info.ports($0))) }
        for (index, (name, frame)) in frames.enumerated() {
            for (other, otherFrame) in frames[(index + 1)...] where frame.intersects(otherFrame) {
                XCTFail("\(name) overlaps \(other)", file: file, line: line)
            }
        }
    }
}

private extension Node {
    var name: String? { if case .device(let ref) = kind { ref.name } else { nil } }
}
