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

/// `--self-test`'s check of the Calibration view at the window's minimum size, beside the sidebar and the inspector at
/// their usual widths (making the window smaller doesn't narrow them): laid out off screen for a headphone preset with
/// a target and filters, the same with a filter selected and the range limited, measured speakers with a limited
/// range, and an output without a correction. Returns those that need more room: the widest of the content's narrowest
/// width and the view's minimum and ideal widths (the window sizes its columns from those), and the content's height
/// at the width there is.
@MainActor
enum CalibrationLayoutCheck {
    /// The detail area at the window's minimum size (980 × 560): the sidebar at its usual 260 pt plus its inset, the
    /// inspector at its usual width, and the toolbar.
    static let size = CGSize(width: 980 - 270 - InspectorView.ideal, height: 560 - 52)

    static func overflows() -> [(name: String, size: CGSize)] {
        NSApplication.shared.setActivationPolicy(.prohibited)
        EventLog.shared.keepInMemoryOnly()
        let model = AppModel(demo: true)
        Demo.load(into: model)
        guard let output = model.calibrationOutputs.first,
              let index = model.graph.nodes.firstIndex(where: { $0.id == output.id }) else { return [("an output", .zero)] }
        func limited(_ effect: Effect) -> Effect {
            var effect = effect
            effect.calibration = effect.calibration?.limited(from: nil, to: 2_000)
            return effect
        }
        let cases: [(String, [Effect], Int?)] = [
            ("headphone preset with a target", [Demo.targetCalibration], nil),
            ("a filter selected, range limited", [limited(Demo.targetCalibration)], 1),
            ("measured speakers, range limited", [limited(Demo.speakerCalibration)], nil),
            ("no correction", [], nil),
        ]
        var overflowing: [(String, CGSize)] = []
        for (name, effects, filter) in cases {
            model.graph.nodes[index].effects = effects
            model.showCalibration(output.id)
            model.calibrationFilter = filter.map { (output.id, $0) }
            // The window lays its columns out from the view's widths; the content must fit in the narrowest of them.
            let view = NSHostingController(rootView: CalibrationView().environment(model))
            view.sizingOptions = [.intrinsicContentSize, .minSize]
            let content = NSHostingController(rootView: CalibrationContent().environment(model))
            let narrowest = max(content.sizeThatFits(in: CGSize(width: 0, height: size.height)).width,
                                view.sizeThatFits(in: CGSize(width: 0, height: size.height)).width,
                                view.view.intrinsicContentSize.width, CalibrationView.width)
            let height = content.sizeThatFits(in: CGSize(width: size.width, height: 0)).height
            if narrowest > size.width + 0.5 || height > size.height + 0.5 {
                overflowing.append((name, CGSize(width: narrowest, height: height)))
            }
        }
        return overflowing
    }
}
