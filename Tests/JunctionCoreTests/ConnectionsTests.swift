import XCTest
@testable import JunctionCore

final class ConnectionsTests: XCTestCase {
    private let a = UUID(), b = UUID()

    private func cable(_ from: Int, _ to: Int, _ dB: Double = 0) -> Cable {
        Cable(from: PortRef(node: a, channel: from), to: PortRef(node: b, channel: to), gainDB: dB)
    }

    private func summary(_ cables: [Cable], _ sources: [String], _ targets: [String]) -> String {
        ConnectionGroup(node: a, other: b, outgoing: true, cables: cables).summary(sourceLabels: sources, targetLabels: targets)
    }

    func testSummariesNameTheWiringInAFewWords() {
        let eight = channelLabels(8), stereo = channelLabels(2), mono = channelLabels(1)
        XCTAssertEqual(summary((0..<8).map { cable($0, $0) }, eight, eight), "1–8 → 1–8", "side by side, in any order given")
        XCTAssertEqual(summary((0..<8).reversed().map { cable($0, $0) }, eight, eight), "1–8 → 1–8")
        XCTAssertEqual(summary([cable(6, 0), cable(7, 1)], eight, stereo), "7–8 → L R")
        XCTAssertEqual(summary([cable(0, 0), cable(1, 1)], stereo, stereo), "L R → L R")
        XCTAssertEqual(summary([cable(0, 0)], mono, stereo), "1 → L")
        XCTAssertEqual(summary([cable(0, 0), cable(0, 1)], mono, stereo), "1 → L R", "one channel to both sides")
        XCTAssertEqual(summary([cable(0, 0), cable(1, 0)], stereo, mono), "L R → 1", "both sides into one")
        XCTAssertEqual(summary([cable(0, 1), cable(1, 0)], stereo, stereo), "L → R, R → L", "crossed")
        XCTAssertEqual(summary([cable(0, 2), cable(1, 3), cable(2, 4)], eight, eight), "1–3 → 3–5")
        XCTAssertEqual(summary([cable(0, 0), cable(2, 2)], eight, eight), "1 3 → 1 3", "gaps aren't a run")
        var crossed = (0..<8).map { cable($0, $0) }
        crossed[5] = cable(5, 4)
        XCTAssertEqual(summary(crossed, eight, eight), "8 cables", "the grid shows the rest")
    }

    func testSummariesUseChannelNamesUnlessTheyRepeat() {
        let recording = ["Voice", "Voice", "Chat L", "Chat R"], stereo = channelLabels(2)
        XCTAssertEqual(summary([cable(0, 2), cable(1, 3)], stereo, recording), "L R → Chat L, Chat R")
        XCTAssertEqual(summary([cable(0, 0), cable(0, 1)], ["1"], recording), "1 → 1–2", "two channels both called Voice")
        let drums = ["Kick", "Snare", "Tom", "Room"]
        XCTAssertEqual(summary((0..<4).map { cable($0, $0) }, drums, channelLabels(4)), "Kick–Room → 1–4")
    }

    func testGroupsAreTheNodesAtTheOtherEndSourcesFirstTopDown() {
        let device = Node(kind: .virtualDevice(Demo.streamMix.id), x: 600, y: 100, canvas: Demo.streamMix.id)
        let lower = Node(kind: .device(Demo.mic.ref), x: 40, y: 300, canvas: Demo.streamMix.id)
        let upper = Node(kind: .systemAudio(excluding: []), x: 40, y: 40, canvas: Demo.streamMix.id)
        let speakers = Node(kind: .device(Demo.speakers.ref), role: .output, x: 900, y: 100, canvas: Demo.streamMix.id)
        func wire(_ x: Node, _ xc: Int, _ y: Node, _ yc: Int) -> Cable {
            Cable(from: PortRef(node: x.id, channel: xc), to: PortRef(node: y.id, channel: yc))
        }
        let graph = Graph(virtualDevices: [Demo.streamMix], nodes: [device, lower, upper, speakers],
                          cables: [wire(device, 1, speakers, 1), wire(lower, 0, device, 0), wire(upper, 1, device, 1),
                                   wire(lower, 0, device, 1), wire(upper, 0, device, 0), wire(device, 0, speakers, 0)])
        let groups = ConnectionGroup.groups(of: device.id, in: graph)
        XCTAssertEqual(groups.map(\.other), [upper.id, lower.id, speakers.id])
        XCTAssertEqual(groups.map(\.outgoing), [false, false, true])
        XCTAssertEqual(groups[0].cables.map(\.from.channel), [0, 1], "by channel")
        XCTAssertEqual(groups[1].cables.map(\.to.channel), [0, 1])
        // The same group from the other end: opened in one inspector, it's open in the other.
        let fromSpeakers = ConnectionGroup.groups(of: speakers.id, in: graph)
        XCTAssertEqual(fromSpeakers.map(\.other), [device.id])
        XCTAssertEqual(fromSpeakers[0].id, groups[2].id)
        XCTAssertEqual(fromSpeakers[0].source, device.id)
    }

    func testTheGroupFaderKeepsTheCablesApart() {
        let group = ConnectionGroup(node: a, other: b, outgoing: true,
                                    cables: [cable(0, 0, -6), cable(1, 1, 0), cable(2, 2, Gain.floorDB)])
        let ids = group.cables.map(\.id)
        XCTAssertEqual(group.loudestDB, 0)
        let down = group.levels(movingTo: -10)
        XCTAssertEqual(ids.map { down[$0] }, [-16, -10, Gain.floorDB], "the loudest goes to the fader; a silenced one stays silent")
        let up = group.levels(movingTo: Gain.ceilingDB)
        XCTAssertEqual(ids.map { up[$0] }, [Gain.ceilingDB - 6, Gain.ceilingDB, Gain.floorDB])
        let bottom = group.levels(movingTo: -58)
        XCTAssertEqual(ids.map { bottom[$0] }, [Gain.floorDB, -58, Gain.floorDB], "within the faders' range")

        let silent = ConnectionGroup(node: a, other: b, outgoing: true,
                                     cables: [cable(0, 0, Gain.floorDB), cable(1, 1, Gain.floorDB)])
        XCTAssertEqual(Set(silent.levels(movingTo: -12).values), [-12], "all silent: they all come up")
    }

    func testRangeText() {
        XCTAssertEqual(Gain.rangeText(-6, 0), "−6.0 to 0 dB")
        XCTAssertEqual(Gain.rangeText(Gain.floorDB, -3), "−∞ to −3.0 dB")
        XCTAssertEqual(Gain.rangeText(-3, -3), "−3.0 dB")
    }

    func testTheGridConnectsAndDisconnectsChannels() {
        let canvas = Demo.streamMix.id
        let device = Node(kind: .virtualDevice(canvas), x: 600, y: 100, canvas: canvas)
        let system = Node(kind: .systemAudio(excluding: []), x: 40, y: 40, canvas: canvas)
        let speakers = Node(kind: .device(Demo.speakers.ref), role: .output, x: 900, y: 100, canvas: canvas)
        var graph = Graph(virtualDevices: [Demo.streamMix], nodes: [device, system, speakers],
                          cables: [Cable(from: PortRef(node: system.id, channel: 0), to: PortRef(node: device.id, channel: 0), gainDB: -9),
                                   Cable(from: PortRef(node: system.id, channel: 1), to: PortRef(node: device.id, channel: 1), gainDB: -12)])
        let inventory = Demo.inventory
        let left = PortRef(node: system.id, channel: 0), right = PortRef(node: system.id, channel: 1)

        // A new cable plays as loud as the loudest one already there.
        XCTAssertNil(Editing.toggleCable(from: left, to: PortRef(node: device.id, channel: 1), in: &graph, inventory: inventory))
        XCTAssertEqual(graph.cables.count, 3)
        XCTAssertEqual(graph.cables.last?.gainDB, -9)

        // Clicking a connected square disconnects it.
        XCTAssertNil(Editing.toggleCable(from: right, to: PortRef(node: device.id, channel: 1), in: &graph, inventory: inventory))
        XCTAssertEqual(graph.cables.count, 2)
        XCTAssertFalse(graph.cables.contains { $0.from == right })

        // Not allowed: the graph stays as it was.
        let before = graph
        XCTAssertEqual(Editing.toggleCable(from: left, to: PortRef(node: speakers.id, channel: 0), in: &graph, inventory: inventory),
                       .bypassesDevice)
        XCTAssertEqual(graph, before)

        // Into a node with no cables from this one yet: 0 dB.
        XCTAssertNil(Editing.toggleCable(from: PortRef(node: device.id, channel: 0), to: PortRef(node: speakers.id, channel: 0),
                                         in: &graph, inventory: inventory))
        XCTAssertEqual(graph.cables.last?.gainDB, 0)
    }
}
