import AppKit
import JunctionCore
import SwiftUI

/// `--self-test`'s layout check: lays out the inspector off screen (no window, nothing captured) for every node of the
/// made-up setup, and for audio interfaces with many channels and Effects nodes on all of them with full chains, at the
/// inspector's narrowest width. Returns those whose content is wider than that: the inspector would cut them off at both sides.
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
        // A headphone preset with an adjustment, a range and the most custom filters, so every control shows, under a
        // long name.
        var profile = Demo.adjustedPreset
        profile.limits.highFrequency = 2_000
        profile.customFilters = (0..<CalibrationProfile.maximumCustomFilters).map { index in
            var filter = CalibrationFilter.custom([.peaking, .lowShelf, .highShelf][index % 3], frequency: 12_500, gain: -12.5)
            filter.isOn = index != 1
            return filter
        }
        let delay = PluginInfo(subtype: "dely", manufacturer: "appl", name: "AUDelay", vendor: "Apple")
        guard let device = graph.deviceNode(canvas) else { return [("made-up setup", 0)] }
        for channels in interfaceChannels {
            let info = DeviceInfo(uid: "check.\(channels)", name: "Studio Interface \(channels)", inputChannels: channels,
                                  outputChannels: channels, sampleRate: 44_100, sampleRates: Demo.interfaceRates)
            inventory.devices.append(info)
            let effects = [Effect(.equalizer), Effect(.limiter), Effect(plugin: delay)]
            let node = Node(kind: .device(info.ref), role: .output, x: 1200, y: Double(channels) * 20, canvas: canvas)
            graph.nodes.append(node)
            // An Effects node on every channel of the interface but the last two, which play a calibration.
            let chain = Node(kind: .effects(channels: channels), x: 900, y: Double(channels) * 20, canvas: canvas,
                             effects: effects, name: "Effects for the Studio Interface \(channels)")
            graph.nodes.append(chain)
            for channel in 0..<channels - 2 {
                graph.cables.append(Cable(from: PortRef(node: device.id, channel: channel % 2), to: PortRef(node: chain.id, channel: channel)))
                graph.cables.append(Cable(from: PortRef(node: chain.id, channel: channel), to: PortRef(node: node.id, channel: channel)))
            }
            for channel in [channels - 2, channels - 1] {
                graph.cables.append(Cable(from: PortRef(node: device.id, channel: channel % 2), to: PortRef(node: node.id, channel: channel)))
            }
            Demo.place(Demo.calibration("Headphones on the Studio Interface \(channels)", profile, amount: 80), into: node,
                       channels: [channels - 2, channels - 1], graph: &graph, inventory: inventory)
            // Its inputs, with an Effects node on all of them.
            let inputs = Node(kind: .device(info.ref), role: .source, x: 0, y: Double(channels) * 20, canvas: canvas)
            graph.nodes.append(inputs)
            for effect in [Effect(.equalizer), Effect(plugin: delay)] {
                Editing.addEffect(effect, to: inputs.id, graph: &graph, inventory: inventory)
            }
            let costs = Dictionary(uniqueKeysWithValues: effects.map {
                ($0.id, EffectCost(load: 0.012, peak: 0.3, stalls: 0, latency: 0.002, outOfProcess: $0.isPlugin))
            })
            statuses[node.id] = SinkStatus(state: .running, latency: 0.0123, bufferFrames: 512,
                                           effectLatencies: [chain.id: 0.002], overloads: 3, load: 0.2, effectCosts: costs)
        }
        model.graph = graph
        model.setDemoState(inventory: inventory, statuses: statuses, meters: [:])

        var wide: [(String, CGFloat)] = []
        // Every node with its connection rows closed, then opened (their patch grids and each cable's fader).
        let opened = Set(model.graph.nodes.flatMap { ConnectionGroup.groups(of: $0.id, in: model.graph).map(\.id) })
        for expanded in [Set<String>(), opened] {
            model.expandedConnections = expanded
            for node in model.graph.nodes {
                model.selection = .node(node.id)
                let host = NSHostingController(rootView: InspectorContent().environment(model))
                let width = host.sizeThatFits(in: CGSize(width: InspectorView.narrowest, height: 100_000)).width
                if width > InspectorView.narrowest + 0.5 {
                    wide.append((model.info.name(node) + (expanded.isEmpty ? "" : ", connections opened"), width))
                }
            }
        }
        return wide
    }
}

/// `--self-test`'s check of the Calibration view at the window's minimum size, beside the sidebar and the inspector at
/// their usual widths (making the window smaller doesn't narrow them): laid out off screen for a headphone preset with
/// a target and filters, the same with a filter selected and the range limited, measured speakers with a limited
/// range, and a calibration without a correction (the own EQ's starter bands), also with a band selected. Returns those that need more room: the widest of the content's narrowest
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
        guard let output = model.canvasNodes.first(where: { model.isOutputNode($0) }),
              let id = model.calibrate(output.id, channels: [0, 1]) else { return [("an output", .zero)] }
        let cases: [(String, CalibrationProfile, Int?)] = [
            ("headphone preset with a target", Demo.targetProfile, nil),
            ("a filter selected, range limited", Demo.targetProfile.limited(from: nil, to: 2_000), 1),
            ("measured speakers, range limited", Demo.speakerProfile.limited(from: nil, to: 2_000), nil),
            ("own EQ, no correction", .empty(), nil),
            ("own EQ, a band selected", .empty(), 2),
        ]
        var overflowing: [(String, CGSize)] = []
        let device = model.currentDevice(output)
        for (name, made, filter) in cases {
            // Made for the device it plays on: no warning that it may not suit it.
            var profile = made
            if profile.hasCorrection { (profile.deviceUID, profile.deviceName) = (device?.uid, device?.name) }
            model.graph.updateCalibration(id) { $0.profile = profile }
            model.showCalibration(id)
            model.calibrationFilter = filter.map { (id, $0) }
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
