import XCTest
@testable import JunctionCore

final class SceneTests: XCTestCase {
    /// Stream Mix (system audio without Discord) and Chat (the mic) published, as the driver would.
    private func setup() -> (Graph, Inventory, chatNode: Node, mic: Node) {
        var graph = Graph()
        Templates.streamWithoutChat(&graph, excluding: [Demo.discord])
        let mixID = graph.virtualDevices[0].id
        graph.virtualDevices.append(Demo.chat)
        let chatNode = Node(kind: .virtualDevice(Demo.chat.id), x: CanvasColumn.device, y: 60, canvas: Demo.chat.id)
        let mic = Node(kind: .device(Demo.mic.ref), x: CanvasColumn.sources, y: 60, canvas: Demo.chat.id)
        graph.nodes += [chatNode, mic]
        graph.cables.append(Cable(from: PortRef(node: mic.id, channel: 0), to: PortRef(node: chatNode.id, channel: 0)))
        var inventory = Demo.inventory
        inventory.devices.append(DeviceInfo(uid: VirtualDevice(id: mixID, name: "").uid, name: "Stream Mix",
                                            inputChannels: 2, outputChannels: 2, isJunction: true))
        return (graph, inventory, chatNode, mic)
    }

    private func keys(_ graph: Graph, _ inventory: Inventory) -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: Planner.plan(graph, inventory: inventory).sinks.map { ($0.sinkNode, $0.structureKey) })
    }

    func testSwitchingGivesTheScenesGraphAndRebuildsOnlyChangedSinks() throws {
        var (graph, inventory, chatNode, mic) = setup()
        let mix = graph.virtualDevices[0]
        let mixNode = try XCTUnwrap(graph.deviceNode(mix.id))
        let talk = RoutingScene(name: "Talk", capturing: graph)
        XCTAssertTrue(Scenes.isCurrent(talk, in: graph))
        let talkGraph = graph
        let talkKeys = keys(graph, inventory)
        XCTAssertEqual(talkKeys.count, 2)

        // "Music": Chat also gets the interface, the mic is quieter, Stream Mix's own cables are louder and muted.
        let interface = Node(kind: .device(Demo.interface.ref), x: CanvasColumn.sources, y: 230, canvas: Demo.chat.id)
        graph.nodes.append(interface)
        graph.cables.append(Cable(from: PortRef(node: interface.id, channel: 0), to: PortRef(node: chatNode.id, channel: 1)))
        let micIndex = try XCTUnwrap(graph.nodes.firstIndex { $0.id == mic.id })
        graph.nodes[micIndex].gainDB = -6
        let mixCable = try XCTUnwrap(graph.cables.firstIndex { $0.to.node == mixNode.id })
        graph.cables[mixCable].gainDB = -12
        graph.virtualDevices[0].outputMuted = true
        graph.virtualDevices[0].inputVolume = 0.5
        let music = RoutingScene(name: "Music", capturing: graph)
        XCTAssertFalse(Scenes.isCurrent(talk, in: graph))
        XCTAssertTrue(Scenes.isCurrent(music, in: graph))
        let musicKeys = keys(graph, inventory)

        // Back to Talk: exactly Talk's devices, nodes and cables.
        var switched = graph
        Scenes.apply(talk, to: &switched, inventory: inventory)
        XCTAssertEqual(switched.virtualDevices, talkGraph.virtualDevices)
        XCTAssertEqual(Set(switched.nodes), Set(talkGraph.nodes))
        XCTAssertEqual(Set(switched.cables), Set(talkGraph.cables))
        XCTAssertTrue(Scenes.isCurrent(talk, in: switched))
        XCTAssertEqual(Planner.plan(switched, inventory: inventory), Planner.plan(talkGraph, inventory: inventory))
        // Only Chat's sink changes structure; Stream Mix only gets its level back (the router updates its gains).
        XCTAssertEqual(Scenes.changedCanvases(talk, in: graph), [mix.id, Demo.chat.id])
        let switchedKeys = keys(switched, inventory)
        XCTAssertEqual(switchedKeys[mixNode.id], musicKeys[mixNode.id], "Stream Mix keeps running")
        XCTAssertNotEqual(switchedKeys[chatNode.id], musicKeys[chatNode.id], "Chat is rebuilt")
        XCTAssertEqual(switchedKeys, talkKeys)
        // The mix canvas whose levels didn't change between the scenes isn't touched at all.
        var levelsOnly = graph
        levelsOnly.cables[mixCable].gainDB = 0
        var again = levelsOnly
        Scenes.apply(music, to: &again, inventory: inventory)
        XCTAssertEqual(again.nodes.filter { $0.canvas == mix.id }, graph.nodes.filter { $0.canvas == mix.id })
        XCTAssertEqual(again.cables(on: mix.id), graph.cables(on: mix.id))

        // A scene with a device off: its sink goes, the other is left alone.
        var quiet = switched
        quiet.virtualDevices[1].isEnabled = false
        let off = RoutingScene(name: "Quiet", capturing: quiet)
        var offGraph = switched
        Scenes.apply(off, to: &offGraph, inventory: inventory)
        XCTAssertFalse(try XCTUnwrap(offGraph.virtualDevice(Demo.chat.id)).isEnabled)
        let offKeys = keys(offGraph, inventory)
        XCTAssertNil(offKeys[chatNode.id])
        XCTAssertEqual(offKeys[mixNode.id], talkKeys[mixNode.id])
        XCTAssertEqual(Scenes.changedCanvases(off, in: switched), [], "turning a device off doesn't touch its canvas")
    }

    func testDevicesTheSceneDoesNotKnowAreLeftAlone() throws {
        var (graph, inventory, _, _) = setup()
        let before = RoutingScene(name: "Before", capturing: graph)
        // A device made after the scene, and a device deleted since.
        let later = VirtualDevice(name: "Later")
        graph.virtualDevices.append(later)
        graph.tidyCanvases()
        graph.scenes = [before]
        graph.removeVirtualDevice(Demo.chat.id)
        XCTAssertNil(graph.scenes[0].device(Demo.chat.id), "the deleted device leaves the scene too")
        XCTAssertFalse(graph.scenes[0].nodes.contains { $0.canvas == Demo.chat.id })
        let laterNode = try XCTUnwrap(graph.deviceNode(later.id))
        graph.virtualDevices[0].isEnabled = false
        Scenes.apply(graph.scenes[0], to: &graph, inventory: inventory)
        XCTAssertTrue(graph.virtualDevices[0].isEnabled)
        XCTAssertNil(graph.virtualDevice(Demo.chat.id), "a deleted device isn't brought back")
        XCTAssertEqual(graph.deviceNode(later.id), laterNode)
        inventory.devices.removeAll { $0.uid == Demo.chat.uid }
        XCTAssertEqual(Planner.plan(graph, inventory: inventory).sinks.count, 1)
    }

    func testTheDeviceNodeKeepsItsIdentity() throws {
        // A scene whose device node has another ID (the canvas was rebuilt since): the current one is kept.
        let (graph, inventory, chatNode, mic) = setup()
        var scene = RoutingScene(name: "Old", capturing: graph)
        let oldID = UUID()
        for index in scene.nodes.indices where scene.nodes[index].id == chatNode.id { scene.nodes[index].id = oldID }
        for index in scene.cables.indices where scene.cables[index].to.node == chatNode.id { scene.cables[index].to.node = oldID }
        XCTAssertTrue(Scenes.isCurrent(scene, in: graph))
        var switched = graph
        Scenes.apply(scene, to: &switched, inventory: inventory)
        XCTAssertEqual(switched.activeScene, scene.id, "switching makes the scene the active one")
        switched.activeScene = nil
        XCTAssertEqual(switched, graph)
        XCTAssertEqual(switched.cables(on: Demo.chat.id).first?.from.node, mic.id)
    }

    // MARK: What a scene leaves as it is

    /// Headphones on Chat's canvas, wired from the virtual device through a "Cans" calibration.
    private func calibrated(_ graph: inout Graph, _ inventory: Inventory, chatNode: Node,
                            profile: CalibrationProfile = .empty()) throws -> (phones: Node, calibration: UUID, node: Node) {
        let phones = Node(kind: .defaultOutput, x: CanvasColumn.outputs, y: 60, canvas: Demo.chat.id)
        graph.nodes.append(phones)
        for channel in 0..<2 {
            graph.cables.append(Cable(from: PortRef(node: chatNode.id, channel: channel), to: PortRef(node: phones.id, channel: channel)))
        }
        let cans = graph.addCalibration(named: "Cans", profile: profile)
        let node = Node(kind: .calibration(cans), canvas: Demo.chat.id)
        graph.nodes.append(node)
        XCTAssertNil(Editing.spliceCalibration(node.id, into: phones.id, channels: [0, 1], graph: &graph, inventory: inventory))
        return (phones, cans, try XCTUnwrap(graph.node(node.id)))
    }

    func testPlacesNamesAndCalibrationsDontCountAndStayWhenSwitching() throws {
        var (graph, inventory, chatNode, mic) = setup()
        let preset = ParametricPreset(preamp: -3, filters: [CalibrationFilter(.peaking, frequency: 3_000, gain: -3, q: 2)])
        let (phones, cans, cansNode) = try calibrated(&graph, inventory, chatNode: chatNode,
                                                       profile: CalibrationProfile(name: "Old Cans", preset: preset))
        let talk = RoutingScene(name: "Talk", capturing: graph)
        graph.scenes = [talk]
        graph.activeScene = talk.id

        // Moving a node, naming it, and changing, switching off or renaming a calibration leave the setup in its scene.
        let micIndex = try XCTUnwrap(graph.nodes.firstIndex { $0.id == mic.id })
        graph.nodes[micIndex].x += 140
        graph.nodes[micIndex].name = "Desk Mic"
        graph.updateCalibration(cans) {
            $0.profile = CalibrationProfile(name: "New Cans", preset: preset)
            $0.isOn = false
            $0.name = "Studio Cans"
        }
        let now = try XCTUnwrap(graph.calibration(cans))
        XCTAssertTrue(Scenes.isCurrent(talk, in: graph))
        XCTAssertEqual(Scenes.current(in: graph), talk.id)
        XCTAssertNil(Scenes.changed(in: graph))

        // A level that changes takes the setup out of it: the active scene shows as changed.
        graph.nodes[micIndex].gainDB = -6
        XCTAssertNil(Scenes.current(in: graph))
        XCTAssertEqual(Scenes.changed(in: graph), talk.id)

        // Going back to it brings the level back; the place, the name and the calibration stay as they are now.
        var back = graph
        Scenes.apply(talk, to: &back, inventory: inventory)
        let backMic = try XCTUnwrap(back.node(mic.id))
        XCTAssertEqual(backMic.gainDB, 0)
        XCTAssertEqual(backMic.x, graph.nodes[micIndex].x)
        XCTAssertEqual(backMic.name, "Desk Mic")
        XCTAssertEqual(back.calibration(cans), now)
        XCTAssertEqual(Scenes.current(in: back), talk.id)
        XCTAssertNil(Scenes.changed(in: back))

        // Where a calibration is wired counts: taking its node away wires the device straight to the headphones (the
        // setup leaves the scene), and going back puts the node back, playing the calibration as it is now.
        var unwired = back
        unwired.removeNode(cansNode.id)
        XCTAssertEqual(Set(unwired.cables.filter { $0.to.node == phones.id }.map(\.from.node)), [chatNode.id])
        XCTAssertNil(Scenes.current(in: unwired))
        Scenes.apply(talk, to: &unwired, inventory: inventory)
        XCTAssertEqual(unwired.calibrationNodes(feeding: phones.id).map(\.node.id), [cansNode.id])
        XCTAssertEqual(unwired.calibration(cans), now)
        XCTAssertEqual(Scenes.current(in: unwired), talk.id)

        // A calibration deleted since leaves the scenes too: switching doesn't bring it back, and the headphones play
        // straight from the device.
        var deleted = back
        deleted.removeCalibration(cans)
        XCTAssertFalse(deleted.scenes[0].nodes.contains { $0.isCalibration })
        XCTAssertEqual(Scenes.current(in: deleted), talk.id, "the scene was bridged the same way")
        Scenes.apply(deleted.scenes[0], to: &deleted, inventory: inventory)
        XCTAssertNil(deleted.calibration(cans))
        XCTAssertFalse(deleted.nodes.contains { $0.isCalibration })
        XCTAssertEqual(Set(deleted.cables.filter { $0.to.node == phones.id }.map(\.from.node)), [chatNode.id])
    }

    func testSwitchingBetweenSpeakersAndHeadphonesKeepsBothEQs() throws {
        var (graph, inventory, chatNode, _) = setup()
        let (output, headphones, headphonesNode) = try calibrated(&graph, inventory, chatNode: chatNode)
        let headphonesScene = RoutingScene(name: "Headphones", capturing: graph)
        // The same output through a "Speakers" calibration instead.
        graph.removeNode(headphonesNode.id)
        let speakers = graph.addCalibration(named: "Speakers")
        let speakersNode = Node(kind: .calibration(speakers), canvas: Demo.chat.id)
        graph.nodes.append(speakersNode)
        XCTAssertNil(Editing.spliceCalibration(speakersNode.id, into: output.id, channels: [0, 1], graph: &graph, inventory: inventory))
        let speakersScene = RoutingScene(name: "Speakers", capturing: graph)
        graph.scenes = [headphonesScene, speakersScene]
        XCTAssertEqual(Scenes.current(in: graph), speakersScene.id)

        // With the speakers playing, the headphones' EQ changes (it isn't placed now) and the speakers are switched off.
        var bands = CalibrationProfile.starterBands
        bands[1].isOn = true
        bands[1].gain = -3
        graph.updateCalibration(headphones) { $0.profile = $0.profile.withCustomFilters(bands) }
        graph.updateCalibration(speakers) { $0.isOn = false }
        XCTAssertEqual(Scenes.current(in: graph), speakersScene.id)
        let calibrations = graph.calibrations

        Scenes.apply(headphonesScene, to: &graph, inventory: inventory)
        XCTAssertEqual(Scenes.current(in: graph), headphonesScene.id)
        XCTAssertEqual(graph.calibrations, calibrations)
        XCTAssertEqual(graph.calibrationNodes(feeding: output.id).map(\.node.calibrationID), [headphones])
        let sink = try XCTUnwrap(Planner.plan(graph, inventory: inventory).sinks.first { $0.sinkNode == output.id })
        XCTAssertEqual(sink.buses.first?.effects.first?.id, headphones,
                       "the headphones' correction plays, with the EQ changed meanwhile")
        XCTAssertEqual(sink.buses.first?.effects.first?.calibration?.customFilters, bands)

        Scenes.apply(speakersScene, to: &graph, inventory: inventory)
        XCTAssertEqual(graph.calibrations, calibrations)
        XCTAssertEqual(graph.calibrationNodes(feeding: output.id).map(\.node.calibrationID), [speakers])
        XCTAssertEqual(graph.calibration(speakers)?.isOn, false)
    }

    func testTheActiveSceneWinsAmongScenesThatMatch() throws {
        var (graph, _, _, _) = setup()
        let first = RoutingScene(name: "First", capturing: graph), second = RoutingScene(name: "Second", capturing: graph)
        graph.scenes = [first, second]
        XCTAssertEqual(Scenes.current(in: graph), first.id)
        graph.activeScene = second.id
        XCTAssertEqual(Scenes.current(in: graph), second.id)
        XCTAssertNil(Scenes.changed(in: graph))
        // No active scene: a changed setup shows no scene at all.
        graph.activeScene = nil
        graph.virtualDevices[0].outputVolume = 0.3
        XCTAssertNil(Scenes.current(in: graph))
        XCTAssertNil(Scenes.changed(in: graph))
    }

    func testSchema9FilesLoadUnchangedAndTheActiveSceneAndPluginChannelsAreKept() throws {
        var (graph, _, _, _) = setup()
        graph.scenes = [RoutingScene(name: "Talk", capturing: graph)]
        graph.schema = 9
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let old = try encoder.encode(graph)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("junction-schema10-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store(folder: folder)
        try old.write(to: store.graphURL)
        var loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.schema, Graph.currentSchema)
        XCTAssertNil(loaded.activeScene)
        loaded.schema = 9
        XCTAssertEqual(loaded, graph, "nothing else changes")
        XCTAssertEqual(try encoder.encode(loaded), old)

        var current = graph
        current.schema = Graph.currentSchema
        current.activeScene = current.scenes[0].id
        var plugin = Effect(type: "aufx", subtype: "jst2", manufacturer: "Jtst")
        plugin.channels = [2, 3]
        current.nodes[0].effects.append(plugin)
        try store.save(current)
        XCTAssertEqual(store.load()?.activeScene, current.scenes[0].id)
        XCTAssertEqual(store.load()?.nodes[0].effects.last?.channels, [2, 3], "a plugin keeps the channels chosen for it")
        // An active scene that is gone (edited by hand) is dropped on load.
        current.activeScene = UUID()
        try store.save(current)
        XCTAssertNil(store.load()?.activeScene)
    }

    func testScenesAreSavedInSchema4AndOlderFilesHaveNone() throws {
        var (graph, _, _, _) = setup()
        graph.scenes = [RoutingScene(name: Scenes.newName(in: graph), capturing: graph)]
        XCTAssertEqual(graph.scenes[0].name, "Scene")
        XCTAssertEqual(Scenes.newName(in: graph), "Scene 2")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("junction-scenes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store(folder: folder)
        try store.save(graph)
        XCTAssertEqual(store.load(), graph)

        // A schema 4 file written before scenes has no "scenes" key.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(graph)) as? [String: Any])
        object["scenes"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: store.graphURL)
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.scenes, [])
        XCTAssertEqual(loaded.cables, graph.cables)

        // A scene naming a device that is gone (edited by hand) loses that part on load.
        var stale = graph
        stale.virtualDevices.removeAll { $0.id == Demo.chat.id }
        try store.save(stale)
        let cleaned = try XCTUnwrap(store.load())
        XCTAssertNil(cleaned.scenes[0].device(Demo.chat.id))
        XCTAssertFalse(cleaned.scenes[0].nodes.contains { $0.canvas == Demo.chat.id })
    }

    // MARK: Templates (as `testStreamWithoutChatTemplate`)

    /// The inventory with a template's device published as an input only, with its companion.
    private func publishing(_ device: VirtualDevice, in inventory: Inventory = Demo.inventory) -> Inventory {
        var inventory = inventory
        inventory.devices += [
            DeviceInfo(uid: device.uid, name: device.name, inputChannels: device.channels, outputChannels: 0, isJunction: true),
            DeviceInfo(uid: device.companionUID, name: device.name + " (Junction routing)", inputChannels: 0,
                       outputChannels: device.channels, isJunction: true),
        ]
        return inventory
    }

    func testPodcastTemplate() throws {
        let zoom = AppRef(bundleID: "us.zoom.xos", name: "zoom.us")
        let microphones = Templates.podcastMicrophones(Demo.inventory)
        XCTAssertEqual(microphones.map { $0.title(Demo.inventory) }, ["MacBook Pro Microphone", "Scarlett 2i2, input 1"])
        XCTAssertEqual(Templates.microphones(Demo.inventory).count, 4, "default input, the mic, two interface inputs")
        var graph = Graph()
        let device = Templates.podcast(&graph, microphones: microphones, call: zoom)
        XCTAssertEqual(graph.virtualDevices.count, 1)
        XCTAssertEqual(device.channels, 6)
        XCTAssertEqual(device.direction, .inputOnly)
        XCTAssertEqual(device.channelNames, ["Mic 1", "Mic 1", "Mic 2", "Mic 2", "Call L", "Call R"])
        XCTAssertEqual(graph.nodes.count, 4)
        XCTAssertEqual(graph.cables.count, 6)
        XCTAssertEqual(graph.nodes(on: device.id).count, 4, "every node on the device's canvas")
        var tidy = graph
        tidy.tidyCanvases()
        XCTAssertEqual(tidy, graph, "the template makes a consistent canvas")
        let plan = Planner.plan(graph, inventory: publishing(device))
        XCTAssertEqual(plan.sinks.count, 1)
        let sink = try XCTUnwrap(plan.sinks.first)
        XCTAssertEqual(sink.sinkUID, device.companionUID, "fed through its companion")
        XCTAssertEqual(sink.taps.map(\.mode), [.only(["us.zoom.xos"])])
        // Each source on its own pair of the recorder's channels.
        XCTAssertEqual(sink.routes.map(\.output).sorted(), [0, 1, 2, 3, 4, 5])
        func outputs(_ input: Int) -> [Int] { sink.routes.filter { $0.input == input }.map(\.output).sorted() }
        XCTAssertEqual(Set(sink.routes.map(\.input)).count, 4, "the mic, one interface input and the call's two")
        XCTAssertTrue(plan.idleCables.isEmpty)
        let micInput = try XCTUnwrap(sink.routes.first { $0.output == 0 }?.input)
        XCTAssertEqual(outputs(micInput), [0, 1])
        let interfaceInput = try XCTUnwrap(sink.routes.first { $0.output == 2 }?.input)
        XCTAssertEqual(outputs(interfaceInput), [2, 3])
        XCTAssertEqual(sink.routes.filter { $0.output >= 4 }.count, 2)

        // Two inputs of one interface share its node.
        var shared = Graph()
        let interface = Templates.Microphone(kind: .device(Demo.interface.ref), channel: 0)
        Templates.podcast(&shared, microphones: [interface, Templates.Microphone(kind: interface.kind, channel: 1)], call: nil)
        XCTAssertEqual(shared.nodes.count, 2)
        XCTAssertEqual(shared.virtualDevices[0].channels, 4)
        XCTAssertEqual(shared.cables.map(\.from.channel), [0, 0, 1, 1])
        XCTAssertEqual(shared.cables.map(\.to.channel), [0, 1, 2, 3])
    }

    func testDAWIntoCallTemplate() throws {
        let logic = Templates.dawApps[0]
        var graph = Graph()
        let device = Templates.dawIntoCall(&graph, daw: logic, microphone: Templates.Microphone(kind: .defaultInput))
        XCTAssertEqual(device.name, "DAW to Call")
        XCTAssertEqual(device.channels, 2)
        XCTAssertEqual(device.direction, .inputOnly)
        XCTAssertEqual(graph.nodes.count, 3)
        XCTAssertEqual(graph.cables.count, 4)
        XCTAssertEqual(graph.nodes(on: device.id).count, 3)
        var tidy = graph
        tidy.tidyCanvases()
        XCTAssertEqual(tidy, graph)
        let plan = Planner.plan(graph, inventory: publishing(device))
        let sink = try XCTUnwrap(plan.sinks.first)
        XCTAssertEqual(sink.sinkUID, device.companionUID)
        XCTAssertEqual(sink.taps.map(\.mode), [.only([logic.bundleID])])
        XCTAssertEqual(sink.routes.map(\.output).sorted(), [0, 0, 1, 1], "the music and the mic on both channels")
        XCTAssertTrue(plan.idleCables.isEmpty)

        // Again, without a mic, onto the same device: it's reused and turned on.
        graph.virtualDevices[0].isEnabled = false
        let again = Templates.dawIntoCall(&graph, daw: logic, microphone: nil)
        XCTAssertEqual(again.id, device.id)
        XCTAssertTrue(graph.virtualDevices[0].isEnabled)
        XCTAssertEqual(graph.virtualDevices.count, 1)
        XCTAssertEqual(graph.nodes(on: device.id).count, 4)
    }

    func testCallIntoDAWTemplate() throws {
        var graph = Graph()
        let device = Templates.callIntoDAW(&graph, call: Demo.discord)
        XCTAssertEqual(device.name, "Call to DAW")
        XCTAssertEqual(device.channelNames, ["Call L", "Call R"])
        XCTAssertEqual(graph.nodes.count, 2)
        XCTAssertEqual(graph.cables.count, 2)
        XCTAssertEqual(graph.nodes(on: device.id).count, 2)
        var tidy = graph
        tidy.tidyCanvases()
        XCTAssertEqual(tidy, graph)
        let plan = Planner.plan(graph, inventory: publishing(device))
        let sink = try XCTUnwrap(plan.sinks.first)
        XCTAssertEqual(sink.taps.map(\.mode), [.only(["com.hnc.Discord"])])
        // The companion's own inputs come first, then the tap: L and R land on its channels 1 and 2.
        XCTAssertEqual(sink.routes.map(\.output), [0, 1])
        XCTAssertEqual(sink.routes.map(\.input), [sink.inputChannels - 2, sink.inputChannels - 1])
        XCTAssertTrue(plan.idleCables.isEmpty)
    }

    func testTemplateAppChoices() {
        let logic = Templates.dawApps[0]
        let music = AppRef(bundleID: "com.apple.Music", name: "Music")
        let candidates = Templates.appCandidates(usingAudio: [music], installed: [logic])
        XCTAssertEqual(candidates.map(\.name), ["Music", "Logic Pro"])
        XCTAssertEqual(Templates.likelyApp(in: candidates, known: Templates.dawApps), logic)
        XCTAssertEqual(Templates.likelyApp(in: [music], known: Templates.dawApps), music)
        XCTAssertNil(Templates.likelyApp(in: [], known: Templates.chatApps))
    }
}
