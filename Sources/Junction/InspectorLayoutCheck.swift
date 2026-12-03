import AppKit
import JunctionCore
import SwiftUI

/// `--self-test`'s layout check: lays out the inspector off screen (no window, nothing captured) for every node of the
/// made-up setup, and for audio interfaces with many channels and a full chain of effects, at the inspector's narrowest
/// width. Returns those whose content is wider than that: the inspector would cut them off at both sides.
@MainActor
enum InspectorLayoutCheck {
    /// Interfaces added to the made-up setup, by channel count.
    static let interfaceChannels = [4, 10, 18, 64]

    static func overflows() -> [(name: String, width: CGFloat)] {
        NSApplication.shared.setActivationPolicy(.prohibited)  // lays out views without becoming the active app
        EventLog.shared.keepInMemoryOnly()  // the made-up setup logs a few events
        let model = AppModel(demo: true)
        Demo.load(into: model)
        var inventory = model.inventory, statuses = model.statuses, graph = model.graph
        guard let canvas = graph.virtualDevices.first?.id else { return [("made-up setup", 0)] }
        // A headphone preset with an adjustment, a range and the most custom filters, so every control shows.
        func calibration() -> Effect {
            var effect = Demo.adjustedCalibration  // a new effect each time
            effect.calibration?.limits.highFrequency = 2_000
            effect.calibration?.customFilters = (0..<CalibrationProfile.maximumCustomFilters).map { index in
                var filter = CalibrationFilter.custom([.peaking, .lowShelf, .highShelf][index % 3], frequency: 12_500,
                                                      gain: -12.5)
                filter.isOn = index != 1
                return filter
            }
            return effect
        }
        let delay = PluginInfo(subtype: "dely", manufacturer: "appl", name: "AUDelay", vendor: "Apple")
        for channels in interfaceChannels {
            let device = DeviceInfo(uid: "check.\(channels)", name: "Studio Interface \(channels)", inputChannels: channels,
                                    outputChannels: channels)
            inventory.devices.append(device)
            let effects = [calibration(), Effect(.equalizer), Effect(.limiter), Effect(plugin: delay)]
            let node = Node(kind: .device(device.ref), role: .output, x: 900, y: Double(channels) * 20, canvas: canvas,
                            effects: effects)
            graph.nodes.append(node)
            graph.nodes.append(Node(kind: .device(device.ref), role: .source, x: 0, y: Double(channels) * 20, canvas: canvas,
                                    effects: [Effect(.equalizer), Effect(plugin: delay)]))
            let costs = Dictionary(uniqueKeysWithValues: effects.map {
                ($0.id, EffectCost(load: 0.012, peak: 0.3, stalls: 0, latency: 0.002, outOfProcess: $0.isPlugin))
            })
            statuses[node.id] = SinkStatus(state: .running, latency: 0.0123, bufferFrames: 512,
                                           effectLatencies: [node.id: 0.002], overloads: 3, load: 0.2, effectCosts: costs)
        }
        model.graph = graph
        model.setDemoState(inventory: inventory, statuses: statuses, meters: [:])

        var wide: [(String, CGFloat)] = []
        for node in model.graph.nodes {
            model.selection = .node(node.id)
            let host = NSHostingController(rootView: InspectorContent().environment(model))
            let width = host.sizeThatFits(in: CGSize(width: InspectorView.narrowest, height: 100_000)).width
            if width > InspectorView.narrowest + 0.5 { wide.append((model.info.name(node), width)) }
        }
        return wide
    }
}
