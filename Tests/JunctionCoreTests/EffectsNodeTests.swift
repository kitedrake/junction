import Foundation
import JunctionKernel
import XCTest
@testable import JunctionCore

// Effects nodes: a chain of effects on its own node, as a sub-mix between sources and the virtual device, or between the
// device and outputs, chained with calibrations in either order. The planner makes each one a bus of the kernel; the
// rules keep them on one side of the device and out of loops, tidying agrees with the rules, dry monitors and solo
// hear through them, and the router runs a chain per bus.

extension SinkPlan {
    /// What each sink channel plays, followed back through buses to the routes from real sources: that route, the sink
    /// channel and the gains on the way multiplied.
    func heard() -> [(source: Route, output: Int, gain: Float)] {
        func resolve(_ route: Route) -> [(Route, Float)] {
            guard let bus = route.fromBus else { return [(route, route.gain)] }
            return routes.filter { $0.bus == bus && $0.output == route.input }.flatMap { inner in
                resolve(inner).map { ($0.0, $0.1 * route.gain) }
            }
        }
        return routes.filter { $0.bus == nil }.flatMap { route in resolve(route).map { ($0.0, route.output, $0.1) } }
    }
}

final class EffectsNodeTests: XCTestCase {
    static let desk = DeviceInfo(uid: "DeskInterface", name: "Desk Interface", inputChannels: 2, outputChannels: 4)

    private struct Setup {
        var graph: Graph
        var inventory: Inventory
        let device: Node
        let mic: Node
        let system: Node
        let discord: Node
        let desk: Node
        var canvas: UUID { device.canvas! }

        /// Adds an Effects node with these effects, unwired.
        mutating func effects(_ effects: [Effect] = [], channels: Int = 2, name: String? = nil) -> Node {
            let node = Node(kind: .effects(channels: channels), canvas: canvas, effects: effects, name: name)
            graph.nodes.append(node)
            return node
        }

        /// A cable, added if the rules allow it; returns the problem otherwise.
        @discardableResult
        mutating func wire(_ a: Node, _ x: Int, _ b: Node, _ y: Int, gainDB: Double = 0) -> Rules.Problem? {
            let from = PortRef(node: a.id, channel: x), to = PortRef(node: b.id, channel: y)
            if let problem = Rules.check(from: from, to: to, graph: graph, inventory: inventory) { return problem }
            graph.cables.append(Cable(from: from, to: to, gainDB: gainDB))
            return nil
        }

        func cable(_ a: Node, _ x: Int, _ b: Node, _ y: Int) -> Cable? {
            graph.cables.first { $0.from == PortRef(node: a.id, channel: x) && $0.to == PortRef(node: b.id, channel: y) }
        }

        mutating func update(_ node: Node, _ change: (inout Node) -> Void) {
            guard let index = graph.nodes.firstIndex(where: { $0.id == node.id }) else { return }
            change(&graph.nodes[index])
        }

        var plan: RoutingPlan { Planner.plan(graph, inventory: inventory) }

        func sink(_ node: Node) -> SinkPlan? { plan.sinks.first { $0.sinkNode == node.id } }

        /// A sink's sound as "source:channel>output@gain", through its buses.
        func heard(_ node: Node) -> [String] {
            let info = NodeInfo(graph: graph, inventory: inventory)
            return (sink(node)?.heard() ?? []).map {
                "\(graph.node($0.source.source.node).map(info.title) ?? "?"):\($0.source.source.channel)>\($0.output)@"
                    + String(format: "%.3f", $0.gain)
            }.sorted()
        }
    }

    /// Stream Mix's canvas: the mic, system audio and Discord as sources, nothing wired yet, and a desk interface with
    /// four outputs the device plays nothing into yet.
    private func setup() -> Setup {
        var graph = Graph()
        graph.virtualDevices = [Demo.streamMix, Demo.chat]
        let canvas = Demo.streamMix.id
        let device = Node(kind: .virtualDevice(canvas), x: CanvasColumn.device, y: 60, canvas: canvas)
        let mic = Node(kind: .device(Demo.mic.ref), role: .source, x: CanvasColumn.sources, y: 60, canvas: canvas)
        let system = Node(kind: .systemAudio(excluding: []), x: CanvasColumn.sources, y: 200, canvas: canvas)
        let discord = Node(kind: .application(Demo.discord), x: CanvasColumn.sources, y: 340, canvas: canvas)
        let desk = Node(kind: .device(Self.desk.ref), role: .output, x: CanvasColumn.outputs, y: 60, canvas: canvas)
        graph.nodes = [device, mic, system, discord, desk]
        graph.tidyCanvases()
        var inventory = Demo.inventory
        inventory.devices.append(Self.desk)
        return Setup(graph: graph, inventory: inventory, device: device, mic: mic, system: system, discord: discord, desk: desk)
    }

    // MARK: Before the device

    func testASubMixOfSourcesRunsThroughOneChainBeforeTheDevice() throws {
        var setup = setup()
        let gate = Effect(.gate), gain = Effect(.gain)
        let fx = setup.effects([gate, gain], name: "Voice")
        XCTAssertNil(setup.wire(setup.mic, 0, fx, 0))
        XCTAssertNil(setup.wire(setup.mic, 0, fx, 1))
        XCTAssertNil(setup.wire(setup.system, 0, fx, 0, gainDB: -6))
        XCTAssertNil(setup.wire(setup.system, 1, fx, 1, gainDB: -6))
        XCTAssertNil(setup.wire(fx, 0, setup.device, 0))
        XCTAssertNil(setup.wire(fx, 1, setup.device, 1))
        XCTAssertNil(setup.wire(setup.discord, 0, setup.device, 0))
        XCTAssertNil(setup.wire(setup.discord, 1, setup.device, 1))
        XCTAssertEqual(setup.graph.side(of: fx.id), [.source])

        let plan = setup.plan
        XCTAssertTrue(plan.idleCables.isEmpty)
        let sink = try XCTUnwrap(setup.sink(setup.device))
        XCTAssertEqual(sink.buses, [BusPlan(node: fx.id, name: "Voice", channels: 2, effects: [gate, gain], used: [0, 1])])
        XCTAssertEqual(sink.routes.filter { $0.bus == 0 }.count, 4, "the mic and system audio mix into the bus")
        XCTAssertEqual(sink.routes.filter { $0.fromBus == 0 }.map(\.output), [0, 1])
        XCTAssertEqual(sink.routes.filter { $0.bus == nil && $0.fromBus == nil }.count, 2, "Discord plays straight in")
        XCTAssertEqual(sink.allEffects, [gate, gain])
        // Lanes: the sources' slots, then the bus's two lanes; routes from the bus read those.
        XCTAssertEqual(sink.busBase, sink.laneBase + sink.slots.reduce(0) { $0 + $1.inputs.count })
        XCTAssertEqual(sink.routes.filter { $0.fromBus == 0 }.map(\.lane), [sink.busBase, sink.busBase + 1])
        XCTAssertEqual(sink.routes.filter { $0.bus == 0 }.map { sink.destination($0) }.sorted(), [2, 2, 3, 3])
        XCTAssertEqual(setup.heard(setup.device), [
            "Discord:0>0@1.000", "Discord:1>1@1.000", "MacBook Pro Microphone:0>0@1.000", "MacBook Pro Microphone:0>1@1.000",
            "System Audio:0>0@0.501", "System Audio:1>1@0.501",
        ])

        // Its level and mute work on what comes out of it, MIDI included; the sources' own before it.
        setup.update(fx) { $0.gainDB = -6 }
        setup.update(setup.mic) { $0.gainDB = -6 }
        XCTAssertTrue(setup.heard(setup.device).contains("MacBook Pro Microphone:0>0@0.251"))
        XCTAssertTrue(setup.heard(setup.device).contains("Discord:0>0@1.000"))
        let before = try XCTUnwrap(setup.sink(setup.device))
        XCTAssertTrue(MIDIAction.nodeMute(fx.id, true).apply(to: &setup.graph, inventory: setup.inventory))
        let muted = try XCTUnwrap(setup.sink(setup.device))
        XCTAssertEqual(muted.routes.filter { $0.fromBus == 0 }.map(\.gain), [0, 0])
        XCTAssertEqual(muted.routes.filter { $0.bus == 0 }.map(\.gain), before.routes.filter { $0.bus == 0 }.map(\.gain))
        XCTAssertTrue(setup.heard(setup.device).contains("Discord:0>0@1.000"), "the rest plays on")

        // Levels, mutes and effects don't change the sink's structure; another bus does.
        setup.update(fx) { $0.effects.reverse() }
        XCTAssertEqual(try XCTUnwrap(setup.sink(setup.device)).structureKey, before.structureKey)
        let second = setup.effects()
        XCTAssertNil(setup.wire(setup.discord, 0, second, 0))
        XCTAssertNil(setup.wire(second, 0, setup.device, 0))
        XCTAssertNotEqual(try XCTUnwrap(setup.sink(setup.device)).structureKey, before.structureKey)
    }

    func testEffectsNodesChainBeforeTheDevice() throws {
        var setup = setup()
        let first = setup.effects([Effect(.gate)], channels: 1), second = setup.effects([Effect(.limiter)])
        XCTAssertNil(setup.wire(setup.mic, 0, first, 0))
        XCTAssertNil(setup.wire(first, 0, second, 0))
        XCTAssertNil(setup.wire(first, 0, second, 1))
        XCTAssertNil(setup.wire(second, 0, setup.device, 0))
        XCTAssertNil(setup.wire(second, 1, setup.device, 1))
        let sink = try XCTUnwrap(setup.sink(setup.device))
        XCTAssertEqual(sink.buses.map(\.node), [first.id, second.id], "the one read first")
        XCTAssertEqual(sink.buses.map(\.channels), [1, 2])
        XCTAssertEqual(sink.routes.filter { $0.fromBus == 0 }.map(\.bus), [1, 1])
        XCTAssertEqual(setup.heard(setup.device), ["MacBook Pro Microphone:0>0@1.000", "MacBook Pro Microphone:0>1@1.000"])
        XCTAssertTrue(setup.plan.idleCables.isEmpty)
    }

    // MARK: After the device

    /// Speakers on outputs 1–2 through an Effects node then a calibration, headphones on outputs 3–4 through a
    /// calibration then an Effects node.
    private func speakersAndHeadphones(_ setup: inout Setup) -> (speakersFX: Node, speakers: Node, headphones: Node,
                                                                 headphonesFX: Node) {
        for channel in 0..<2 { setup.wire(setup.system, channel, setup.device, channel) }
        let speakersFX = setup.effects([Effect(.limiter)], name: "Speakers FX")
        let headphonesFX = setup.effects([Effect(.gain)], name: "Headphones FX")
        let speakers = Node(kind: .calibration(setup.graph.addCalibration(named: "Speakers")), canvas: setup.canvas)
        let headphones = Node(kind: .calibration(setup.graph.addCalibration(named: "Headphones")), canvas: setup.canvas)
        setup.graph.nodes += [speakers, headphones]
        for channel in 0..<2 {
            XCTAssertNil(setup.wire(setup.device, channel, speakersFX, channel))
            XCTAssertNil(setup.wire(speakersFX, channel, speakers, channel))
            XCTAssertNil(setup.wire(speakers, channel, setup.desk, channel))
            XCTAssertNil(setup.wire(setup.device, channel, headphones, channel))
            XCTAssertNil(setup.wire(headphones, channel, headphonesFX, channel))
            XCTAssertNil(setup.wire(headphonesFX, channel, setup.desk, channel + 2))
        }
        return (speakersFX, speakers, headphones, headphonesFX)
    }

    func testAnOutputsSpeakersAndHeadphonesEachGetTheirOwnChainAndMute() throws {
        var setup = setup()
        let (speakersFX, speakers, headphones, headphonesFX) = speakersAndHeadphones(&setup)
        XCTAssertEqual(setup.graph.side(of: speakersFX.id), [.output])
        XCTAssertEqual(setup.graph.side(of: headphones.id), [.output])
        XCTAssertTrue(setup.plan.idleCables.isEmpty)
        let sink = try XCTUnwrap(setup.sink(setup.desk))
        // Each node a bus, each before the one that reads it; a calibration's chain is its correction.
        XCTAssertEqual(Set(sink.buses.map(\.node)), [speakersFX.id, speakers.id, headphones.id, headphonesFX.id])
        let order = sink.buses.map(\.node)
        XCTAssertLessThan(order.firstIndex(of: speakersFX.id)!, order.firstIndex(of: speakers.id)!)
        XCTAssertLessThan(order.firstIndex(of: headphones.id)!, order.firstIndex(of: headphonesFX.id)!)
        let calibrationBus = try XCTUnwrap(sink.buses.first { $0.node == speakers.id })
        XCTAssertEqual(calibrationBus.effects.map(\.id), [try XCTUnwrap(speakers.calibrationID)])
        XCTAssertNil(calibrationBus.effects[0].channels, "on its own channels, one to one")
        XCTAssertTrue(sink.effects.isEmpty)
        XCTAssertEqual(setup.heard(setup.desk), [
            "Stream Mix:0>0@1.000", "Stream Mix:0>2@1.000", "Stream Mix:1>1@1.000", "Stream Mix:1>3@1.000",
        ])

        // MIDI mutes the speakers and not the headphones on the same interface.
        XCTAssertTrue(MIDIAction.nodeMute(speakersFX.id, true).apply(to: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(setup.heard(setup.desk), [
            "Stream Mix:0>0@0.000", "Stream Mix:0>2@1.000", "Stream Mix:1>1@0.000", "Stream Mix:1>3@1.000",
        ])
        // A calibration node's own mute does the same for what plays through it.
        XCTAssertTrue(MIDIAction.nodeMute(speakersFX.id, false).apply(to: &setup.graph, inventory: setup.inventory))
        XCTAssertTrue(MIDIAction.nodeMute(headphones.id, true).apply(to: &setup.graph, inventory: setup.inventory))
        XCTAssertEqual(setup.heard(setup.desk), [
            "Stream Mix:0>0@1.000", "Stream Mix:0>2@0.000", "Stream Mix:1>1@1.000", "Stream Mix:1>3@0.000",
        ])
    }

    func testOutputSideNodesPlayAlongsideOtherCablesAndOnlyWhereFed() throws {
        var setup = setup()
        let (speakersFX, speakers, _, _) = speakersAndHeadphones(&setup)
        // Another cable into a channel a calibration plays mixes with it (buses mix like anything else).
        XCTAssertNil(setup.wire(setup.device, 0, setup.desk, 0, gainDB: -6))
        XCTAssertTrue(setup.heard(setup.desk).contains("Stream Mix:0>0@0.501"))
        XCTAssertTrue(setup.heard(setup.desk).contains("Stream Mix:0>0@1.000"))

        // A calibration channel nothing goes into plays nothing: its cable out is idle.
        setup.graph.cables.removeAll { $0.from.node == speakersFX.id && $0.from.channel == 1 }
        let plan = setup.plan
        XCTAssertTrue(plan.idleCables.contains(try XCTUnwrap(setup.cable(speakers, 1, setup.desk, 1)).id))
        XCTAssertFalse(plan.idleCables.contains(try XCTUnwrap(setup.cable(speakers, 0, setup.desk, 0)).id))
        // An Effects node's channels may mix inside it, so all of them play while any is fed.
        XCTAssertFalse(plan.idleCables.contains(try XCTUnwrap(setup.cable(speakersFX, 0, speakers, 0)).id))

        // Fed by nothing, or playing nowhere: idle, and no bus.
        var unfed = setup
        unfed.graph.cables.removeAll { $0.to.node == speakersFX.id }
        XCTAssertTrue(unfed.plan.idleCables.contains(try XCTUnwrap(unfed.cable(speakers, 0, unfed.desk, 0)).id))
        XCTAssertFalse(try XCTUnwrap(unfed.sink(unfed.desk)).buses.contains { $0.node == speakersFX.id })
        var nowhere = setup
        nowhere.graph.cables.removeAll { $0.from.node == speakers.id }
        XCTAssertTrue(nowhere.plan.idleCables.contains(try XCTUnwrap(nowhere.cable(setup.device, 0, speakersFX, 0)).id))
    }

    // MARK: Rules

    func testEffectsNodesStayOnOneSideOfTheDeviceAndOutOfLoops() throws {
        var setup = setup()
        let fx = setup.effects(), other = setup.effects(), third = setup.effects()
        let speakers = Node(kind: .calibration(setup.graph.addCalibration(named: "Speakers")), canvas: setup.canvas)
        setup.graph.nodes.append(speakers)
        let speakersOut = Node(kind: .device(Demo.speakers.ref), role: .output, x: CanvasColumn.outputs, y: 400,
                               canvas: setup.canvas)
        setup.graph.nodes.append(speakersOut)

        // Fed by a source, it can't also play into an output, nor be fed by the device.
        XCTAssertNil(setup.wire(setup.mic, 0, fx, 0))
        XCTAssertEqual(setup.wire(fx, 0, setup.desk, 0), .effectsSides)
        XCTAssertEqual(setup.wire(setup.device, 0, fx, 1), .effectsSides)
        XCTAssertEqual(setup.wire(fx, 0, speakers, 0), .calibrationPlacement, "a calibration only after the device")
        // In a chain, the whole chain counts.
        XCTAssertNil(setup.wire(fx, 0, other, 0))
        XCTAssertNil(setup.wire(other, 0, setup.device, 0))
        XCTAssertEqual(setup.wire(other, 1, setup.desk, 1), .effectsSides)
        // Never in a loop.
        XCTAssertEqual(setup.wire(other, 1, fx, 1), .effectsLoop)
        XCTAssertEqual(setup.wire(fx, 1, fx, 1), .effectsLoop)
        // After the device, an Effects node plays into one output; a calibration may play into several.
        XCTAssertNil(setup.wire(setup.device, 0, third, 0))
        XCTAssertNil(setup.wire(third, 0, setup.desk, 0))
        XCTAssertEqual(setup.wire(third, 1, speakersOut, 1), .effectsOutputs)
        XCTAssertNil(setup.wire(third, 1, speakers, 1))
        XCTAssertEqual(setup.wire(speakers, 1, speakersOut, 1), .effectsOutputs, "the Effects node before it would")
        XCTAssertNil(setup.wire(speakers, 1, setup.desk, 1))
        var lone = setup
        let solo = Node(kind: .calibration(lone.graph.addCalibration(named: "Shared")), canvas: lone.canvas)
        lone.graph.nodes.append(solo)
        XCTAssertNil(lone.wire(lone.device, 0, solo, 0))
        XCTAssertNil(lone.wire(solo, 0, lone.desk, 2))
        XCTAssertNil(lone.wire(solo, 0, speakersOut, 0))
        // Still nothing straight from a source to an output, and the device never into itself through them.
        XCTAssertEqual(setup.wire(setup.mic, 0, setup.desk, 3), .bypassesDevice)
        for problem in [Rules.Problem.effectsSides, .effectsLoop, .effectsOutputs] {
            XCTAssertFalse(problem.message.isEmpty)
        }
        XCTAssertTrue(Rules.Problem.effectsOutputs.message.contains("one output"))
    }

    func testTheLoopGuardLooksThroughEffectsNodes() throws {
        var setup = setup()
        // On Chat's canvas, Chat plays into Stream Mix.
        let chatDevice = try XCTUnwrap(setup.graph.deviceNode(Demo.chat.id))
        let mixOnChat = Node(kind: .device(Demo.inventory.device(Demo.streamMix.uid)!.ref), role: .output,
                             x: CanvasColumn.outputs, y: 60, canvas: Demo.chat.id)
        setup.graph.nodes.append(mixOnChat)
        setup.graph.cables.append(Cable(from: PortRef(node: chatDevice.id, channel: 0), to: PortRef(node: mixOnChat.id, channel: 0)))
        // On Stream Mix's canvas, an Effects node playing into Chat would ring forever, from either end.
        let chatOnMix = Node(kind: .device(Demo.inventory.device(Demo.chat.uid)!.ref), role: .output,
                             x: CanvasColumn.outputs, y: 300, canvas: setup.canvas)
        setup.graph.nodes.append(chatOnMix)
        let fx = setup.effects()
        XCTAssertNil(setup.wire(setup.device, 0, fx, 0))
        XCTAssertEqual(setup.wire(fx, 0, chatOnMix, 0), .feedback)
        var other = setup
        other.graph.cables.removeAll { $0.to.node == fx.id }
        XCTAssertNil(other.wire(fx, 0, chatOnMix, 0), "fed by nothing yet")
        XCTAssertEqual(other.wire(other.device, 0, fx, 0), .feedback, "the cable that would close the loop")
        // On the sources' side too: with Stream Mix playing into Chat (and Chat no longer into Stream Mix), Chat's own
        // audio can't go into Stream Mix through an Effects node.
        var sources = setup
        sources.graph.cables.removeAll { $0.to.node == mixOnChat.id }
        XCTAssertNil(sources.wire(sources.device, 0, chatOnMix, 0))
        let chatSource = Node(kind: .device(Demo.inventory.device(Demo.chat.uid)!.ref), role: .source,
                              x: CanvasColumn.sources, y: 500, canvas: setup.canvas)
        sources.graph.nodes.append(chatSource)
        let voice = sources.effects()
        XCTAssertNil(sources.wire(chatSource, 0, voice, 0))
        XCTAssertEqual(sources.wire(voice, 0, sources.device, 0), .feedback)

        // The planner, in step: a loop written into the file anyway isn't played.
        let loop = Cable(from: PortRef(node: fx.id, channel: 0), to: PortRef(node: chatOnMix.id, channel: 0))
        setup.graph.cables.append(loop)
        let plan = setup.plan
        XCTAssertTrue(plan.idleCables.contains(loop.id))
        XCTAssertTrue((plan.issues[chatOnMix.id] ?? []).contains { $0.contains("feed its own audio back") })
    }

    func testTidyingKeepsWhatTheRulesAllow() throws {
        // Random cables among sources, Effects nodes, calibrations, the device and outputs: what the editor accepts one
        // by one is exactly what tidying keeps from all of them.
        var seed: UInt64 = 0x5EED_CAB1E
        func next(_ below: Int) -> Int {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Int(seed % UInt64(below))
        }
        var kept = 0, refused = 0, throughEffects = 0
        for _ in 0..<40 {
            var setup = setup()
            let fx = [setup.effects(), setup.effects(), setup.effects(channels: 1)]
            let calibration = Node(kind: .calibration(setup.graph.addCalibration(named: "Room")), canvas: setup.canvas)
            setup.graph.nodes.append(calibration)
            let info = NodeInfo(graph: setup.graph, inventory: setup.inventory)
            let nodes = [setup.mic, setup.system, setup.discord, setup.device, setup.desk, calibration] + fx
            var candidates: [Cable] = []
            while candidates.count < 14 {
                let a = nodes[next(nodes.count)], b = nodes[next(nodes.count)]
                let outs = info.ports(a).outputs, ins = info.ports(b).inputs
                guard outs > 0, ins > 0 else { continue }
                let cable = Cable(from: PortRef(node: a.id, channel: next(outs)), to: PortRef(node: b.id, channel: next(ins)))
                guard !candidates.contains(where: { $0.from == cable.from && $0.to == cable.to }) else { continue }
                candidates.append(cable)
            }
            var accepted = setup.graph
            for cable in candidates where Rules.check(from: cable.from, to: cable.to, graph: accepted,
                                                      inventory: setup.inventory) == nil {
                accepted.cables.append(cable)
            }
            var tidied = setup.graph
            tidied.cables = candidates
            tidied.tidyCanvases()
            XCTAssertEqual(tidied.cables.map(\.id), accepted.cables.map(\.id))
            kept += accepted.cables.count
            refused += candidates.count - accepted.cables.count
            throughEffects += accepted.cables.filter { cable in fx.contains { $0.id == cable.from.node } }.count
        }
        XCTAssertGreaterThan(kept, 40)
        XCTAssertGreaterThan(refused, 40)
        XCTAssertGreaterThan(throughEffects, 10, "the cases include Effects nodes that play")
    }

    // MARK: Taking one away, monitors, the router

    func testTakingAnEffectsNodeAwayWiresThroughAtItsLevel() throws {
        var setup = setup()
        let first = setup.effects(), second = setup.effects()
        XCTAssertNil(setup.wire(setup.mic, 0, first, 0, gainDB: -3))
        XCTAssertNil(setup.wire(first, 0, second, 1, gainDB: -2))
        XCTAssertNil(setup.wire(second, 1, setup.device, 1, gainDB: -1))
        setup.update(first) { $0.gainDB = -4 }
        setup.update(second) { $0.gainDB = 0 }
        let heard = setup.heard(setup.device)

        var one = setup.graph
        one.removeNode(second.id)
        XCTAssertEqual(one.cables.filter { $0.to.node == setup.device.id }.map(\.from), [PortRef(node: first.id, channel: 0)])
        XCTAssertEqual(one.cables.first { $0.to.node == setup.device.id }?.gainDB, -3)

        var both = setup.graph
        XCTAssertTrue(Editing.remove([first.id, second.id], from: &both))
        let bridged = try XCTUnwrap(both.cables.first { $0.to.node == setup.device.id })
        XCTAssertEqual(bridged.from, PortRef(node: setup.mic.id, channel: 0))
        XCTAssertEqual(bridged.to, PortRef(node: setup.device.id, channel: 1))
        XCTAssertEqual(bridged.gainDB, -10, "the cables' levels and the nodes' together")
        var after = setup
        after.graph = both
        XCTAssertEqual(after.heard(after.device), heard, "the same sound, without the effects")
    }

    func testMonitorsAndSoloHearSourcesThroughEffectsNodesDry() throws {
        var setup = setup()
        let fx = setup.effects([Effect(.gain)])
        XCTAssertNil(setup.wire(setup.mic, 0, fx, 0, gainDB: -6))
        XCTAssertNil(setup.wire(fx, 0, setup.device, 0))
        XCTAssertNil(setup.wire(setup.discord, 1, setup.device, 1))
        setup.update(fx) { $0.isMuted = true }
        var monitor = MonitorMix(device: setup.canvas, output: .device(Demo.speakers.ref))
        monitor.setSend(MonitorSend(node: setup.mic.id, gainDB: -3))
        let (_, cables) = try XCTUnwrap(Mixer.monitorSink(monitor, graph: setup.graph, inventory: setup.inventory))
        XCTAssertEqual(Set(cables.map(\.from)), [PortRef(node: setup.mic.id, channel: 0), PortRef(node: setup.discord.id, channel: 1)])
        XCTAssertEqual(cables.first { $0.from.node == setup.mic.id }?.gainDB, -9, "the mic at its send, before the Effects node")
        setup.graph.monitors = [monitor]
        let monitorSink = try XCTUnwrap(setup.plan.sinks.first { $0.sinkNode == monitor.id })
        XCTAssertTrue(monitorSink.buses.isEmpty)
        XCTAssertTrue(monitorSink.allEffects.isEmpty)

        // Solo on the Effects node hears what goes into it.
        let solo = MonitorMix(device: setup.canvas, output: .device(Demo.speakers.ref), listening: [PortRef(node: fx.id, channel: 0)])
        let (_, heard) = try XCTUnwrap(Mixer.monitorSink(solo, graph: setup.graph, inventory: setup.inventory))
        XCTAssertEqual(Set(heard.map(\.from)), [PortRef(node: setup.mic.id, channel: 0)])
        XCTAssertEqual(heard.map(\.gainDB), [-6, -6])
    }

    func testTheRouterRunsAChainPerBusAndSwapsOnlyWhatChanged() throws {
        var setup = setup()
        let gate = Effect(.gate), gain = Effect(.gain)
        let fx = setup.effects([gate, gain])
        XCTAssertNil(setup.wire(setup.mic, 0, fx, 0))
        XCTAssertNil(setup.wire(fx, 0, setup.device, 0))
        XCTAssertNil(setup.wire(fx, 1, setup.device, 1))
        let pool = EffectPool()
        let plan = try XCTUnwrap(setup.sink(setup.device))
        let runner = try XCTUnwrap(SinkRunner(plan: plan, pool: pool))
        let chains = runner.chainPointers
        XCTAssertEqual(chains.count, plan.slots.count + 1 + 1, "slots, after the mix, the bus")
        let busChain = try XCTUnwrap(chains.last ?? nil)
        XCTAssertEqual(jk_chain_count(busChain), 2)
        XCTAssertEqual(jk_chain_channels(busChain), 2)
        XCTAssertEqual(Set(runner.effectLatencies.keys), [fx.id])
        XCTAssertEqual(runner.effectIDs, [gate.id, gain.id])
        XCTAssertEqual(Set(plan.effectKeys), [EffectPool.Key(effect: gate.id, position: .bus),
                                              EffectPool.Key(effect: gain.id, position: .bus)])

        // Bypass: the same chain. Reordered: a new chain for the bus only.
        var tweaked = plan
        tweaked.buses[0].effects[1].bypass = true
        runner.update(tweaked, pool: pool)
        XCTAssertEqual(runner.chainPointers, chains)
        XCTAssertEqual(jk_chain_bypassed(busChain, 1), 1)
        var reordered = tweaked
        reordered.buses[0].effects.reverse()
        runner.update(reordered, pool: pool)
        XCTAssertNotEqual(runner.chainPointers.last, chains.last)
        XCTAssertEqual(Array(runner.chainPointers.dropLast()), Array(chains.dropLast()))
        var emptied = reordered
        emptied.buses[0].effects = []
        runner.update(emptied, pool: pool)
        XCTAssertNil(runner.chainPointers.last ?? nil)
    }
}
