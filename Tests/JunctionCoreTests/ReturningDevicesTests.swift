import Foundation
@testable import JunctionCore
import XCTest

/// A hardware device that comes back under a new ID (a USB device without a serial number, plugged into another
/// port) takes its old place in the setup (`Graph.returnedDevices`, `Graph.adopt`).
final class ReturningDevicesTests: XCTestCase {
    private let old = DeviceRef(uid: "usb-14100000", name: "Studio Interface", inputChannels: 2, outputChannels: 4)
    private func interface(_ uid: String, name: String = "Studio Interface") -> DeviceInfo {
        DeviceInfo(uid: uid, name: name, inputChannels: 2, outputChannels: 4)
    }

    /// Stream Mix with the interface's inputs feeding it and its outputs playing it (with Calibration made for it),
    /// its monitor on the interface, and a scene of it all.
    private func setup() -> (graph: Graph, device: VirtualDevice, inputs: Node, outputs: Node) {
        var graph = Graph()
        let device = Templates.streamWithoutChat(&graph, excluding: [])
        let mix = graph.deviceNode(device.id)!
        var calibration = Effect(.calibration)
        calibration.calibration = CalibrationProfile(name: "Desk", kind: .imported, deviceUID: old.uid, deviceName: old.name,
                                                     channels: [], preamp: 0)
        let inputs = Node(kind: .device(old), role: .source, x: CanvasColumn.sources, y: 400, canvas: device.id)
        let outputs = Node(kind: .device(old), role: .output, x: CanvasColumn.outputs, y: 400, gainDB: -4, canvas: device.id,
                           effects: [calibration])
        graph.nodes += [inputs, outputs]
        for channel in 0..<2 {
            graph.cables.append(Cable(from: PortRef(node: inputs.id, channel: channel), to: PortRef(node: mix.id, channel: channel)))
            graph.cables.append(Cable(from: PortRef(node: mix.id, channel: channel), to: PortRef(node: outputs.id, channel: channel)))
        }
        graph.monitors = [MonitorMix(device: device.id, output: .device(old), sends: [MonitorSend(node: inputs.id)])]
        graph.scenes = [RoutingScene(name: "Live", capturing: graph)]
        graph.isRoutingOn = true
        return (graph, device, inputs, outputs)
    }

    private func inventory(_ device: VirtualDevice, _ hardware: [DeviceInfo]) -> Inventory {
        Inventory(devices: [DeviceInfo(uid: device.uid, name: device.name, inputChannels: 2, outputChannels: 2, isJunction: true)]
                  + hardware)
    }

    func testADeviceBackUnderANewIDTakesItsOldPlace() throws {
        var (graph, device, inputs, outputs) = setup()
        let before = graph
        let unplugged = inventory(device, [])
        XCTAssertEqual(NodeInfo(graph: graph, inventory: unplugged).subtitle(outputs), "Not connected")

        // Back, in another port: a new ID, and two more outputs in this mode.
        var back = interface("usb-14200000")
        back.outputChannels = 6
        let now = inventory(device, [back])
        let returned = graph.returnedDevices(in: now, previous: unplugged)
        XCTAssertEqual(returned, [old.uid: back])
        graph.adopt(returned)

        let info = NodeInfo(graph: graph, inventory: now)
        XCTAssertEqual(info.subtitle(try XCTUnwrap(graph.node(inputs.id))), "Inputs")
        XCTAssertEqual(info.subtitle(try XCTUnwrap(graph.node(outputs.id))), "Outputs")
        XCTAssertEqual(graph.nodes.filter { $0.kind == .device(back.ref) }.map(\.id), [inputs.id, outputs.id],
                       "the same nodes, now naming the new ID and its channels")
        XCTAssertEqual(graph.cables, before.cables)
        XCTAssertEqual(graph.node(outputs.id)?.gainDB, -4)
        XCTAssertEqual(graph.node(outputs.id)?.calibrationEffect?.calibration?.deviceUID, back.uid,
                       "Calibration made for it measures it again")
        XCTAssertEqual(graph.monitors.first?.output, .device(back.ref))
        XCTAssertEqual(graph.monitors.first?.sends, before.monitors.first?.sends)
        XCTAssertFalse(graph.deviceRefs.contains { $0.uid == old.uid }, "nothing names the old ID")
        let scene = try XCTUnwrap(graph.scenes.first)
        XCTAssertTrue(Scenes.isCurrent(scene, in: graph), "the scene follows")

        // It plays again: every cable is routed, out of and into the new ID.
        let plan = Planner.plan(graph, inventory: now)
        XCTAssertTrue(Set(graph.cables.map(\.id)).isSubset(of: plan.sinks.flatMap(\.routes).map(\.cable)))
        XCTAssertEqual(plan.sinks.first { $0.sinkNode == graph.monitors[0].id }?.sinkUID, back.uid, "the monitor plays on it")
        XCTAssertEqual(plan.sinks.first { $0.sinkNode == outputs.id }?.sinkUID, back.uid)
        XCTAssertNil(plan.issues[outputs.id], "no longer reported as not connected")

        XCTAssertEqual(graph.returnedDevices(in: now, previous: unplugged), [:], "once is enough")
    }

    func testAtLaunchEveryDeviceCountsAsJustAppeared() {
        let (graph, device, _, _) = setup()
        let back = interface("usb-14200000")
        XCTAssertEqual(graph.returnedDevices(in: inventory(device, [back]), previous: Inventory()), [old.uid: back])
    }

    func testANameThatSettlesAfterTheDeviceAppearsStillCounts() {
        let (graph, device, _, _) = setup()
        let back = interface("usb-14200000")
        let early = inventory(device, [interface("usb-14200000", name: "USB Audio")])
        XCTAssertEqual(graph.returnedDevices(in: early, previous: inventory(device, [])), [:])
        XCTAssertEqual(graph.returnedDevices(in: inventory(device, [back]), previous: early), [old.uid: back])
    }

    func testOnlyAnUnmistakableMatchIsTaken() {
        let (graph, device, _, _) = setup()
        func returned(_ now: [DeviceInfo], previous: [DeviceInfo] = []) -> [String: DeviceInfo] {
            graph.returnedDevices(in: inventory(device, now), previous: inventory(device, previous))
        }
        // Still connected: nothing to do, even with an identical one appearing.
        XCTAssertEqual(returned([interface(old.uid), interface("usb-2")]), [:])
        // Another name.
        XCTAssertEqual(returned([interface("usb-2", name: "Other Interface")]), [:])
        // An identical device that was already plugged in isn't taken over when the one in use goes.
        let spare = interface("usb-spare")
        XCTAssertEqual(returned([spare], previous: [interface(old.uid), spare]), [:])
        // Two identical devices appear: which one was it?
        XCTAssertEqual(returned([interface("usb-2"), interface("usb-3")]), [:])
        // Junction's own devices never stand in for hardware.
        XCTAssertEqual(returned([DeviceInfo(uid: "junction.x", name: old.name, inputChannels: 2, outputChannels: 4,
                                            isJunction: true)]), [:])

        // A device the setup already uses isn't taken.
        var using = graph
        let other = interface("usb-2")
        using.nodes.append(Node(kind: .device(other.ref), role: .output, canvas: device.id))
        XCTAssertEqual(using.returnedDevices(in: inventory(device, [other]), previous: Inventory()), [:])

        // Two missing devices with the same name (two identical interfaces): left alone.
        var twins = graph
        twins.nodes.append(Node(kind: .device(DeviceRef(uid: "usb-twin", name: old.name, inputChannels: 2, outputChannels: 4)),
                                role: .output, canvas: device.id))
        XCTAssertEqual(twins.returnedDevices(in: inventory(device, [interface("usb-2")]), previous: Inventory()), [:])
    }

    func testADeviceOnlyInAMonitorOrASceneIsFoundToo() {
        var graph = Graph()
        let device = Templates.streamWithoutChat(&graph, excluding: [])
        var scene = RoutingScene(name: "Old", capturing: graph)
        scene.nodes.append(Node(kind: .device(old), role: .output, canvas: device.id))
        graph.scenes = [scene]
        let back = interface("usb-14200000")
        var adopted = graph
        adopted.adopt(graph.returnedDevices(in: inventory(device, [back]), previous: Inventory()))
        XCTAssertEqual(adopted.scenes[0].nodes.last?.kind, .device(back.ref))

        var monitored = Graph()
        let mixDevice = Templates.streamWithoutChat(&monitored, excluding: [])
        monitored.monitors = [MonitorMix(device: mixDevice.id, output: .device(old))]
        monitored.adopt(monitored.returnedDevices(in: inventory(mixDevice, [back]), previous: Inventory()))
        XCTAssertEqual(monitored.monitors[0].output, .device(back.ref))
    }
}
