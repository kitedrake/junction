import Foundation
@testable import JunctionCore
import XCTest

/// A hardware device's rate can be changed from its node (the inspector's Device rate): the rates come from what
/// Core Audio reports, and Junction's own devices are left to the virtual device's own setting.
final class DeviceRateTests: XCTestCase {
    func testRatesFromAListOfSingleRates() {
        let spans = [(44_100.0, 44_100.0), (48_000, 48_000), (96_000, 96_000), (48_000, 48_000)]
        XCTAssertEqual(DeviceInfo.sampleRates(spans: spans.map { (minimum: $0.0, maximum: $0.1) }),
                       [44_100, 48_000, 96_000], "each rate once, lowest first")
    }

    func testRatesFromASpanAreTheCommonOnesInIt() {
        XCTAssertEqual(DeviceInfo.sampleRates(spans: [(minimum: 44_100, maximum: 192_000)]),
                       [44_100, 48_000, 88_200, 96_000, 176_400, 192_000])
        XCTAssertEqual(DeviceInfo.sampleRates(spans: [(minimum: 8_000, maximum: 48_000), (minimum: 96_000, maximum: 96_000)]),
                       [8_000, 11_025, 16_000, 22_050, 32_000, 44_100, 48_000, 96_000])
    }

    func testNonsenseSpansAreIgnored() {
        XCTAssertEqual(DeviceInfo.sampleRates(spans: [(minimum: 0, maximum: 0), (minimum: 96_000, maximum: 48_000)]), [])
        XCTAssertEqual(DeviceInfo.sampleRates(spans: []), [])
    }

    func testTheCurrentRateIsAlwaysAChoice() {
        var device = DeviceInfo(uid: "card", name: "Card", inputChannels: 2, outputChannels: 2, sampleRate: 48_000,
                                sampleRates: [44_100, 48_000])
        XCTAssertEqual(device.sampleRateChoices, [44_100, 48_000])
        device.sampleRate = 32_000
        XCTAssertEqual(device.sampleRateChoices, [32_000, 44_100, 48_000], "a rate it runs at but doesn't list")
        device.sampleRate = 0
        XCTAssertEqual(device.sampleRateChoices, [44_100, 48_000], "no rate known")
    }

    func testOnlyHardwareNodesOfferTheirRate() {
        let virtual = VirtualDevice(name: "Stream")
        let card = DeviceInfo(uid: "card", name: "Card", inputChannels: 2, outputChannels: 2, sampleRates: [44_100, 48_000])
        let junction = DeviceInfo(uid: virtual.uid, name: virtual.name, inputChannels: 2, outputChannels: 2, isJunction: true,
                                  sampleRates: [44_100, 48_000])
        var graph = Graph()
        graph.virtualDevices = [virtual]
        let inventory = Inventory(devices: [card, junction], defaultOutputUID: card.uid, defaultInputUID: junction.uid)
        let info = NodeInfo(graph: graph, inventory: inventory)

        XCTAssertEqual(info.externalDevice(Node(kind: .device(card.ref), role: .output))?.uid, "card")
        XCTAssertEqual(info.externalDevice(Node(kind: .device(card.ref), role: .source))?.uid, "card")
        XCTAssertEqual(info.externalDevice(Node(kind: .defaultOutput))?.uid, "card", "the default output is the card")
        XCTAssertNil(info.externalDevice(Node(kind: .defaultInput)), "the default input is Junction's own")
        XCTAssertNil(info.externalDevice(Node(kind: .virtualDevice(virtual.id))), "set on the virtual device instead")
        XCTAssertNil(info.externalDevice(Node(kind: .application(AppRef(bundleID: "a", name: "A")))))
        let unplugged = DeviceRef(uid: "gone", name: "Gone", inputChannels: 2, outputChannels: 2)
        XCTAssertNil(info.externalDevice(Node(kind: .device(unplugged), role: .output)), "not connected")
    }
}
