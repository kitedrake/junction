import JunctionCore
import SwiftUI

/// Settings for whatever is selected on the canvas.
struct InspectorView: View {
    /// The inspector column's widths. Its content has to fit the narrowest (`--self-test` checks).
    static let narrowest: CGFloat = 260, ideal: CGFloat = 300, widest: CGFloat = 400

    var body: some View {
        ScrollView { InspectorContent() }
    }
}

/// The inspector's content, without its scroll view (so `--self-test` can measure it).
struct InspectorContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch model.selection {
            case .node(let id):
                if let node = model.node(id) {
                    if node.isCalibration { CalibrationInspector(node: node) } else { NodeInspector(node: node) }
                } else {
                    Overview()
                }
            case .nodes(let ids):
                SelectionInspector(nodes: model.canvasNodes.filter { ids.contains($0.id) })
            case .cable(let id):
                if let cable = model.graph.cables.first(where: { $0.id == id }) { CableInspector(cable: cable) } else { Overview() }
            case .cables(let ids):
                CablesInspector(cables: model.canvasCables.filter { ids.contains($0.id) })
            case nil:
                Overview()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Overview: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Routing").font(.title3.weight(.semibold))
            if !model.graph.isRoutingOn {
                Text("Routing is off. Virtual devices stay available but receive silence.")
                    .foregroundStyle(.secondary)
            } else {
                let running = model.runningSinkCount, failing = model.failingSinkCount
                Text(running == 0 && failing == 0 ? "Nothing is connected yet."
                     : "\(running) destination\(running == 1 ? "" : "s") running" + (failing > 0 ? ", \(failing) with problems." : "."))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Help(symbol: "rectangle.stack", text: "Each virtual device has its own canvas: pick it in the sidebar. Sources on the left feed it; outputs on the right play it.")
                Help(symbol: "contextualmenu.and.cursorarrow", text: "Right-click the canvas, or drag from the sidebar, to add a source or an output; it connects to the device by itself.")
                Help(symbol: "hand.draw", text: "Drag from a channel on the right of a node to a channel on the left of another to change the wiring.")
                Help(symbol: "line.3.horizontal", text: "Drag the bar beside a node's title onto another node to connect all channels at once.")
                Help(symbol: "rectangle.dashed", text: "⌘- or ⇧-drag a box on empty canvas, or ⌘- or ⇧-click nodes, to select several: move, copy, duplicate or remove them together. Paste works on any device's canvas. Over cables only, the box (or ⌘-clicks) selects cables: ⌫ disconnects them.")
                Help(symbol: "magnifyingglass", text: "Scroll or drag empty canvas to move around; pinch, ⌘-scroll, ⌘+ or ⌘− to zoom. The minimap shows where you are.")
                Help(symbol: "cursorarrow.click", text: "To remove a cable, drag it off the channel it plugs into and let go on empty canvas, or click it and press Delete.")
                Help(symbol: "mic", text: "Apps see each virtual device as a microphone (what you send into it) and as a speaker; its inspector can make it one or the other, or hide it.")
            }
            Menu("Templates") { TemplateMenuItems() }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .fixedSize()
        }
    }
}

private struct Help: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A calibration node: its calibration's name, On, Amount, channels and correction (the same wherever it is placed),
/// where it plays, and the ways to take it away.
private struct CalibrationInspector: View {
    @Environment(AppModel.self) private var model
    let node: Node
    @State private var deleting = false

    var body: some View {
        let info = model.info
        let calibration = node.calibrationID.flatMap(model.graph.calibration)
        HStack(spacing: 10) {
            NodeIcon(kind: node.kind, ports: info.ports(node), size: 34)
            VStack(alignment: .leading) {
                NodeTitle(node: node, font: .title3.weight(.semibold), inInspector: true) {
                    model.renaming = NodeRenaming(node: node.id, inInspector: true)
                }
                Text(calibration.map { model.calibrationPlace($0.id) } ?? "Deleted calibration")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let calibration {
            let parameter = EffectKind.calibration.parameters[0]
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Toggle("On", isOn: Binding(get: { calibration.isOn },
                                                   set: { model.setCalibrationOn(calibration.id, $0) }))
                        Spacer()
                        MIDILearnButton(target: .effectBypass(calibration.id))
                    }
                    EffectSlider(parameter: parameter, value: calibration.amount,
                                 fader: AppModel.effectKey(calibration.id, parameter)) { value in
                        model.setCalibrationAmount(calibration.id, value)
                    }
                    Divider()
                    GainSlider(title: "Level", dB: node.gainDB, fader: AppModel.levelKey(node: node.id)) { value in
                        model.moveLevel(node: node.id, to: value)
                    }
                    HStack {
                        Toggle("Mute", isOn: Binding(get: { node.isMuted }, set: { value in model.updateNode(node.id, value ? "Mute" : "Unmute") { $0.isMuted = value } }))
                        Spacer()
                        MIDILearnButton(target: .nodeMute(node.id))
                    }
                    Divider()
                    Stepper(value: Binding(get: { calibration.channels }, set: { model.setCalibrationChannels(calibration.id, $0) }),
                            in: model.minimumCalibrationChannels(calibration.id)...Calibration.channelRange.upperBound) {
                        LabeledContent("Channels", value: "\(calibration.channels)")
                    }
                    .help("The channels going through it: 2 for a pair of speakers or headphones. It can't have fewer than its cables use.")
                    Divider()
                    CalibrationSummary(calibration: calibration)
                }
            }
            let canvases = Set(model.graph.placements(of: calibration.id).compactMap(\.canvas))
            Text(canvases.count > 1
                 ? "Placed on \(canvases.count) canvases. Its correction, On and Amount are the same on all of them."
                 : "Its correction, On and Amount are the same wherever it is placed. Scenes keep how it is wired, not its EQ.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Remove from Canvas") { model.removeNode(node.id) }
                    .help("Takes this node away; the outputs it played get the sound straight from the virtual device again. The calibration stays in the list.")
                Spacer()
                Button("Delete\u{2026}", role: .destructive) { deleting = true }
                    .help("Deletes the calibration from every canvas and scene")
            }
            .controlSize(.small)
            .confirmationDialog("Delete the calibration \u{201C}\(calibration.name)\u{201D}?", isPresented: $deleting) {
                Button("Delete", role: .destructive) { model.deleteCalibration(calibration.id) }
            } message: {
                Text(CalibrationDeletion.message(calibration, graph: model.graph))
            }
        } else {
            Text("Its calibration was deleted. Remove this node, or Undo to bring the calibration back.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Remove from Canvas") { model.removeNode(node.id) }
        }
    }
}

private struct NodeInspector: View {
    @Environment(AppModel.self) private var model
    let node: Node

    var body: some View {
        let info = model.info
        let ports = info.ports(node)
        HStack(spacing: 10) {
            NodeIcon(kind: node.kind, ports: ports, size: 34)
            VStack(alignment: .leading) {
                NodeTitle(node: node, font: .title3.weight(.semibold), inInspector: true) {
                    model.renaming = NodeRenaming(node: node.id, inInspector: true)
                }
                Text(info.subtitle(node)).font(.callout).foregroundStyle(.secondary)
            }
        }

        let issues = model.issues(for: node.id)
        if !issues.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(issues, id: \.self) { issue in
                    Label(issue, systemImage: model.isFailing(node.id) ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(model.isFailing(node.id) ? .red : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.silentTaps.contains(node.id) {
                    Button("Open Privacy Settings…") { model.openPrivacySettings(.systemAudio) }
                        .controlSize(.small)
                }
            }
        }

        if case .virtualDevice(let id) = node.kind, let device = model.graph.virtualDevice(id) {
            VirtualDeviceSettings(device: device)
            VirtualDeviceLevels(device: device)
        }

        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                GainSlider(title: ports.outputs > 0 && ports.inputs == 0 ? "Level sent" : "Level", dB: node.gainDB,
                           fader: AppModel.levelKey(node: node.id)) { value in
                    model.moveLevel(node: node.id, to: value)
                }
                HStack {
                    Toggle("Mute", isOn: Binding(get: { node.isMuted }, set: { value in model.updateNode(node.id, value ? "Mute" : "Unmute") { $0.isMuted = value } }))
                    Spacer()
                    MIDILearnButton(target: .nodeMute(node.id))
                }
                if node.kind.isTap {
                    Toggle(isOn: Binding(get: { node.mutesOriginal }, set: { value in model.updateNode(node.id, "Only Through Junction") { $0.mutesOriginal = value } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Only through Junction")
                            Text("Takes this audio away from the speakers it normally plays on while Junction captures it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(6)
        }

        // Effects live only in Effects nodes: other nodes don't list or add any.
        if node.isEffects { EffectsSection(node: node) }

        if case .effects(let channels) = node.kind {
            GroupBox {
                Stepper(value: Binding(get: { channels }, set: { model.setEffectsChannels(node.id, $0) }),
                        in: model.minimumEffectsChannels(node.id)...Node.effectsChannelRange.upperBound) {
                    LabeledContent("Channels", value: "\(channels)")
                }
                .help("The channels going through it, each one out where it came in. It can't have fewer than its cables use.")
                .padding(6)
            }
        }

        if case .systemAudio(let excluded) = node.kind {
            ExcludedApps(node: node, excluded: excluded)
        }

        if !node.isProcessing, ports.inputs > 0 || info.sampleRate(node) != nil {
            SampleRateSettings(node: node, receives: ports.inputs > 0)
        }

        if !node.isProcessing, ports.inputs > 0 {
            SinkTiming(node: node)
        }

        Connections(node: node)

        HStack {
            Button(model.isDeviceNode(node) ? "Disconnect Everything" : "Disconnect") { model.disconnectAll(node.id) }
                .disabled(model.linkedNodes(node.id).isEmpty)
            Spacer()
            if !model.isDeviceNode(node) {
                Button("Remove", role: .destructive) { model.removeNode(node.id) }
            }
        }
    }
}

/// Several nodes selected: what they are, and what can be done to all of them.
private struct SelectionInspector: View {
    @Environment(AppModel.self) private var model
    let nodes: [Node]

    var body: some View {
        let info = model.info
        Text("\(nodes.count) Nodes Selected").font(.title3.weight(.semibold))
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(nodes) { node in
                    HStack(spacing: 8) {
                        NodeIcon(kind: node.kind, ports: info.ports(node), size: 18)
                        Text(info.name(node)).lineLimit(1)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Text("Drag any of them to move them together. Copy and paste carry the cables between them, onto this canvas or another device's.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Duplicate") { model.duplicateSelection() }
                .disabled(!model.canCopy)
            Button("Tidy Up") { model.tidyUp() }
            Spacer()
            Button("Remove", role: .destructive) { model.deleteSelection() }
                .disabled(!model.canCopy)
        }
    }
}

private struct VirtualDeviceSettings: View {
    @Environment(AppModel.self) private var model
    let device: VirtualDevice

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                SettingRow("On", info: "When off, the device is taken off the Mac: apps can't use it and its canvas doesn't route. Its settings and canvas are kept. The sidebar switch does the same.") {
                    MIDILearnButton(target: .deviceEnabled(device.id))
                    Toggle("On", isOn: Binding(
                        get: { device.isEnabled },
                        set: { value in model.updateVirtualDevice(device.id, value ? "Turn On" : "Turn Off") { $0.isEnabled = value } }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                Divider()
                SettingRow("Channels") {
                    ValueMenu("Channels", selection: Binding(
                        get: { device.channels },
                        set: { value in model.updateVirtualDevice(device.id, "Change Channels") { $0.channels = value } }),
                              choices: VirtualDevice.channelChoices) { "\($0)" }
                }
                SettingRow("Sample rate", info: "The rate apps use with it. 48 kHz suits streaming and video. Devices running at another rate are converted, so they don't have to match.") {
                    ValueMenu("Sample rate", selection: Binding(
                        get: { device.sampleRate },
                        set: { value in model.updateVirtualDevice(device.id, "Change Sample Rate") { $0.sampleRate = value } }),
                              choices: VirtualDevice.sampleRateChoices, label: formatRate)
                }
                SettingRow("Apps see it as", info: AppsSee.explanation) {
                    ValueMenu("Apps see it as", selection: Binding(
                        get: { AppsSee(device) },
                        set: { model.setAppsSee(device.id, $0) }),
                              choices: AppsSee.all) { $0.title }
                }
                SettingRow("Icon", info: "The picture for it in Junction (sidebar, canvas and mixer), and in apps that show device pictures, such as Audio MIDI Setup.") {
                    Menu {
                        Picker("Icon", selection: Binding(
                            get: { device.icon },
                            set: { value in model.updateVirtualDevice(device.id, "Change Icon") { $0.icon = value } })) {
                            ForEach(DeviceIcon.allCases, id: \.self) { icon in
                                Label(icon.title, systemImage: icon.symbol).tag(icon)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Label(device.icon.title, systemImage: device.icon.symbol)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    .fixedSize()
                    .accessibilityLabel("Icon")
                    .accessibilityValue(device.icon.title)
                }
                Divider()
                Button("Delete Virtual Device…", role: .destructive) { model.deviceToDelete = device.id }
                    .controlSize(.small)
            }
            .padding(6)
        }
    }
}

/// A virtual device's volume and mute per side apps see (Sound settings and the volume keys change them too), and
/// its channel names.
private struct VirtualDeviceLevels: View {
    @Environment(AppModel.self) private var model
    let device: VirtualDevice

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if device.showsOutput {
                    side("Played into it", volume: device.outputVolume, muted: device.outputMuted,
                         fader: AppModel.volumeKey(device: device.id, input: false),
                         setVolume: { value in model.moveVolume(device: device.id, input: false, to: value) },
                         setMuted: { value in model.updateVirtualDevice(device.id, "Mute") { $0.outputMuted = value } })
                }
                if device.showsInput {
                    side("Recorded from it", volume: device.inputVolume, muted: device.inputMuted,
                         fader: AppModel.volumeKey(device: device.id, input: true),
                         setVolume: { value in model.moveVolume(device: device.id, input: true, to: value) },
                         setMuted: { value in model.updateVirtualDevice(device.id, "Mute") { $0.inputMuted = value } })
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            TitleWithInfo(title: "Volume", info: "The same volume and mute apps and Sound settings show for “\(device.name)”: the volume keys change them too, when it is the Mac's output.")
        }
        GroupBox("Channel names") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<min(device.channels, 16), id: \.self) { channel in
                    ChannelNameField(device: device, channel: channel)
                }
                if device.channels > 16 {
                    Text("Channels after 16 keep their numbers.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func side(_ title: String, volume: Double, muted: Bool, fader: String, setVolume: @escaping (Double) -> Void,
                      setMuted: @escaping (Bool) -> Void) -> some View {
        VolumeSide(title: title, volume: volume, muted: muted, fader: fader, setVolume: setVolume, setMuted: setMuted)
    }
}

/// One side's volume and mute.
private struct VolumeSide: View {
    @Environment(AppModel.self) private var model
    let title: String
    let volume: Double
    let muted: Bool
    let fader: String
    let setVolume: (Double) -> Void
    let setMuted: (Bool) -> Void

    var body: some View {
        let volume = model.fader(fader).value ?? volume
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Toggle("Mute", isOn: Binding(get: { muted }, set: setMuted))
                    .controlSize(.small)
            }
            Slider(value: Binding(get: { volume }, set: { setVolume(($0 * 100).rounded() / 100) }), in: 0...1,
                   onEditingChanged: { if !$0 { model.endEditing() } })
                .controlSize(.small)
                .disabled(muted)
        }
    }
}

private struct ChannelNameField: View {
    @Environment(AppModel.self) private var model
    let device: VirtualDevice
    let channel: Int
    @State private var text = ""

    var body: some View {
        LabeledContent(channelLabels(device.channels)[channel]) {
            TextField("Name", text: $text, prompt: Text("None"))
                .onSubmit { commit() }
                .onChange(of: device.id, initial: true) { text = device.channelName(channel) ?? "" }
                .onDisappear { commit() }
        }
    }

    private func commit() {
        guard text != (device.channelName(channel) ?? "") else { return }
        model.updateVirtualDevice(device.id, "Rename Channel") { device in
            while device.channelNames.count <= channel { device.channelNames.append("") }
            device.channelNames[channel] = text
        }
    }
}

/// A device node's effective rate and, for a receiving node, whether devices at other rates are converted.
private struct SampleRateSettings: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let receives: Bool

    var body: some View {
        let device = model.info.externalDevice(node)
        let choices = device?.sampleRateChoices ?? []
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if let device, choices.count > 1 {
                    SettingRow("Device rate", info: Self.deviceRateInfo) {
                        ValueMenu("Device rate", selection: Binding(
                            get: { device.sampleRate },
                            set: { model.setDeviceSampleRate(device, $0) }),
                                  choices: choices, label: formatRate)
                    }
                    if let conversion = model.plan.conversions[node.id] {
                        Text(conversion.text).font(.callout)
                    }
                } else if let text = model.info.rateText(node, plan: model.plan) {
                    Text(text).font(.callout)
                }
                if receives {
                    SettingRow("Conversion") {
                        ValueMenu("Conversion", selection: Binding(
                            get: { node.rateConversion },
                            set: { value in model.updateNode(node.id, "Change Conversion") { $0.rateConversion = value } }),
                                  choices: [RateConversion.automatic, .off]) { $0 == .automatic ? "Automatic" : "Off" }
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            if receives {
                TitleWithInfo(title: "Sample rate", info: """
                    Automatic: devices at another rate than this one are converted, so they can stay at the rate they \
                    run best at. Conversion adds about one buffer of each device to the delay, and a little work for \
                    the Mac.
                    Off: devices at another rate are combined as they are and can sound off; set them to the same rate \
                    (select a device and choose its Device rate).
                    """)
            } else {
                Text("Sample rate")
            }
        }
    }
}

extension SampleRateSettings {
    static let deviceRateInfo = "The rate the device runs at, the same setting as in Audio MIDI Setup. It changes for "
        + "every app that uses the device, and macOS keeps it. Junction converts devices at other rates, so they don't "
        + "have to match."
}

/// The buffer size of a receiving node's routing, and the delay it ends up with.
private struct SinkTiming: View {
    @Environment(AppModel.self) private var model
    let node: Node

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                SettingRow("Buffer size") {
                    ValueMenu("Buffer size", selection: Binding(
                        get: { node.bufferFrames ?? 0 },
                        set: { value in model.updateNode(node.id, "Change Buffer Size") { $0.bufferFrames = value == 0 ? nil : value } }),
                              choices: [0] + Node.bufferChoices) { $0 == 0 ? "Automatic" : "\($0) frames" }
                }
                Text(summary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            TitleWithInfo(title: "Delay", info: "Smaller buffers mean less delay but more work for the Mac. Choose a bigger one if you hear crackles. Automatic uses macOS's own size.")
        }
    }

    private var summary: String {
        guard let status = model.statuses[node.id], status.state == .running, let latency = status.latency else {
            return "Shown while audio flows into it."
        }
        var text = "About \(formatDelay(latency)) from its sources to here"
        if let frames = status.bufferFrames { text += " (buffer: \(frames) frames)" }
        text += "."
        if let overloads = status.overloads, overloads > 0 {
            text += " \(overloads) overload\(overloads == 1 ? "" : "s"): buffers its routing didn't finish in time."
        }
        return text
    }
}

/// An Effects node's chain: add, reorder, bypass and adjust effects, with the levels after the chain (on its way out)
/// and the delay it adds.
private struct EffectsSection: View {
    @Environment(AppModel.self) private var model
    let node: Node

    var body: some View {
        let chain = node
        let channels = model.info.ports(chain).outputs
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(chain.effects.enumerated()), id: \.element.id) { index, effect in
                    if index > 0 { Divider() }
                    EffectRow(node: chain, effect: effect, isFirst: index == 0, isLast: index == chain.effects.count - 1)
                }
                HStack {
                    Menu("Add Effect") { AddEffectItems(node: node.id) }
                        .fixedSize()
                    Spacer()
                    if !chain.effects.isEmpty, let latency = model.effectLatency(chain.id) {
                        Text(latency > 0.0005 ? "Adds \(formatDelay(latency))" : "No added delay")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Included in the delay shown for the destination")
                    }
                }
                if !chain.effects.isEmpty, channels > 0 {
                    HStack(alignment: .top, spacing: 8) {
                        Text("After effects").font(.caption).foregroundStyle(.secondary)
                            .fixedSize()
                        AfterEffectsMeters(node: chain.id, output: true, channels: channels)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            TitleWithInfo(title: "Effects", info: explanation)
        }
    }

    private var explanation: String {
        "Effects here process everything wired into this node, channel by channel: before the virtual device, a sub-mix of its sources; after it, part of what an output plays. They run in order, top to bottom: the arrows move one, the switch bypasses it."
    }
}

/// The effects a menu offers to add to an Effects node (see `AppModel.addEffect`).
struct AddEffectItems: View {
    @Environment(AppModel.self) private var model
    let node: UUID

    var body: some View {
        Section("Built in") {
            ForEach([EffectKind.gain, .pan, .mono, .gate], id: \.self) { kind in
                Button(kind.title, systemImage: kind.symbol) { model.addEffect(kind, to: node) }
            }
        }
        Section("Audio Units") {
            ForEach([EffectKind.highPass, .equalizer, .dynamics, .limiter], id: \.self) { kind in
                Button(kind.title, systemImage: kind.symbol) { model.addEffect(kind, to: node) }
            }
        }
        Section("Plugins") {
            Button("Audio Unit…", systemImage: "puzzlepiece.extension") { model.showPluginPicker(for: node) }
        }
    }
}

/// A meter per channel after a node's effects, up to eight to a row: they share the row's width, so an interface
/// with many channels takes more rows instead of widening the inspector.
private struct AfterEffectsMeters: View {
    @Environment(AppModel.self) private var model
    let node: UUID
    let output: Bool
    let channels: Int

    static let perRow = 8

    var body: some View {
        let columns = min(channels, Self.perRow)
        Grid(horizontalSpacing: 4, verticalSpacing: 5) {
            ForEach(Array(stride(from: 0, to: channels, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(start..<min(start + columns, channels), id: \.self) { channel in
                        LevelBar(level: model.level(node, output: output, channel: channel), tint: .green,
                                 label: "Level after effects, channel \(channel + 1)", width: nil)
                            .frame(minWidth: 6, maxWidth: 44)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, 5)
    }
}

private struct EffectRow: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let effect: Effect
    let isFirst: Bool
    let isLast: Bool

    var body: some View {
        let kind = effect.kind
        let installed = model.isInstalled(effect)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: kind?.symbol ?? (effect.isPlugin ? "puzzlepiece.extension" : "questionmark.square.dashed"))
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(effect.title).lineLimit(1)
                    if let vendor = effect.vendor {
                        Text(vendor).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                MIDILearnButton(target: .effectBypass(effect.id))
                Toggle("On", isOn: Binding(get: { !effect.bypass },
                                           set: { model.setEffectBypass(effect.id, in: node.id, !$0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .help(effect.bypass ? "Bypassed: turn on" : "On: bypass")
                Button { model.moveEffect(effect.id, in: node.id, by: -1) } label: { Image(systemName: "chevron.up") }
                    .disabled(isFirst)
                    .help("Move earlier in the chain")
                Button { model.moveEffect(effect.id, in: node.id, by: 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(isLast)
                    .help("Move later in the chain")
                Button { model.removeEffect(effect.id, from: node.id) } label: { Image(systemName: "minus.circle") }
                    .help("Remove")
            }
            .buttonStyle(.borderless)
            if !installed {
                Label("Not installed on this Mac: the audio passes through it. Its settings are kept for when it's back.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let problem = model.effectProblem(effect.id) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if installed, let fit = model.effectFit(effect.id) {
                let picked = effect.channels.flatMap { fit.choices.contains($0) ? $0 : nil }
                SettingRow("Runs on", info: "It can't take all of these channels, so it runs on some of them and the others pass through unchanged. Choose which; Automatic takes the first that carry sound.") {
                    ValueMenu("Runs on", selection: Binding(
                        get: { picked },
                        set: { model.setEffectChannels(effect.id, in: node.id, $0) }),
                              choices: [nil] + fit.choices.map { Optional($0) },
                              current: fit.title(fit.running)) { $0.map(fit.title) ?? "Automatic" }
                }
                .font(.callout)
            }
            if installed, model.isStalling(effect) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Holding up the audio: it often takes over half of each buffer's time. Bypass it if you hear dropouts.",
                          systemImage: "gauge.with.dots.needle.100percent")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Bypass") { model.setEffectBypass(effect.id, in: node.id, true) }
                        Button("Keep Running") { model.keepStallingEffect(effect.id) }
                    }
                    .controlSize(.small)
                }
            }
            if effect.isPlugin, installed {
                HStack {
                    Button("Open Window", systemImage: "macwindow") { model.openPluginWindow(effect, in: node.id) }
                        .controlSize(.small)
                        .help("Opens the plugin's own window; its settings are saved with your setup")
                    Spacer()
                    if let cost = model.effectCost(effect.id) { CostText(cost: cost) }
                }
            } else if let cost = model.effectCost(effect.id), !effect.bypass {
                HStack {
                    Spacer()
                    CostText(cost: cost)
                }
            }
            if let kind, !effect.bypass {
                ForEach(kind.parameters) { parameter in
                    EffectSlider(parameter: parameter, value: effect.value(parameter),
                                 fader: AppModel.effectKey(effect.id, parameter)) { value in
                        model.setEffectParameter(effect.id, in: node.id, parameter, value)
                    }
                }
            }
        }
        .opacity(effect.bypass ? 0.6 : 1)
    }
}

private struct CostText: View {
    let cost: EffectCost

    var body: some View {
        var parts = [String(format: cost.load < 0.1 ? "CPU %.1f %%" : "CPU %.0f %%", cost.load * 100)]
        if cost.latency > 0.0005 { parts.append("adds \(formatDelay(cost.latency))") }
        if cost.outOfProcess { parts.append("own process") }
        return Text(parts.joined(separator: " · "))
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .help(String(format: "Share of one CPU core it used lately; its slowest buffer took %.0f %% of the buffer's time.", cost.peak * 100))
    }
}

/// One effect parameter. Frequencies and times move along a logarithmic scale.
private struct EffectSlider: View {
    @Environment(AppModel.self) private var model
    let parameter: EffectParameter
    let value: Double
    /// What it moves (`AppModel.effectKey`): while it moves it shows that value, before the graph has it.
    let fader: String
    let onChange: (Double) -> Void

    var body: some View {
        let value = model.fader(fader).value ?? value
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(parameter.name).font(.callout)
                Spacer()
                Text(parameter.text(value)).monospacedDigit().foregroundStyle(.secondary).font(.callout)
            }
            Slider(value: Binding(get: { position(value) }, set: { onChange(parameterValue(at: $0)) }), in: 0...1,
                   onEditingChanged: { if !$0 { model.endEditing() } })
                .controlSize(.small)
                .onTapGesture(count: 2) {
                    onChange(parameter.defaultValue)
                    model.endEditing()
                }
                .accessibilityLabel(parameter.name)
                .accessibilityValue(parameter.text(value))
                .help("Double-click to reset to \(parameter.text(parameter.defaultValue))")
        }
    }

    private func position(_ value: Double) -> Double {
        let range = parameter.range
        if parameter.isLogarithmic {
            return log(value / range.lowerBound) / log(range.upperBound / range.lowerBound)
        }
        return (value - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    private func parameterValue(at position: Double) -> Double {
        let range = parameter.range, position = min(max(position, 0), 1)
        let raw = parameter.isLogarithmic
            ? range.lowerBound * pow(range.upperBound / range.lowerBound, position)
            : range.lowerBound + position * (range.upperBound - range.lowerBound)
        // Round to what the label shows.
        switch parameter.unit {
        case .decibels: return (raw * 2).rounded() / 2
        case .hertz: return raw >= 1000 ? (raw / 100).rounded() * 100 : raw.rounded()
        case .seconds: return raw < 0.01 ? (raw * 10_000).rounded() / 10_000 : (raw * 1000).rounded() / 1000
        case .balance: return (raw * 100).rounded() / 100
        case .percent: return raw.rounded()
        }
    }
}

/// Milliseconds, rounded, at least 1.
func formatDelay(_ seconds: TimeInterval) -> String {
    "\(max(1, Int((seconds * 1000).rounded()))) ms"
}

private struct ExcludedApps: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let excluded: [AppRef]

    var body: some View {
        GroupBox("Leave out") {
            VStack(alignment: .leading, spacing: 8) {
                if excluded.isEmpty {
                    Text("Nothing: every app is included (except Junction).").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(excluded) { app in
                    HStack {
                        NodeIcon(kind: .application(app), ports: PortCounts(inputs: 0, outputs: 2), size: 18)
                        Text(app.name)
                        Spacer()
                        Button {
                            set(excluded.filter { $0 != app })
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Menu("Leave Out an App") {
                    let running = model.inventory.apps.map(\.ref).filter { !excluded.contains($0) }
                    if !running.isEmpty {
                        Section("Using audio now") {
                            ForEach(running) { app in Button(app.name) { set(excluded + [app]) } }
                        }
                    }
                    let chat = model.installedChatApps.filter { app in !excluded.contains(app) && !running.contains(app) }
                    if !chat.isEmpty {
                        Section("Chat apps") {
                            ForEach(chat) { app in Button(app.name) { set(excluded + [app]) } }
                        }
                    }
                    if !excluded.contains(where: { $0.bundleID == AppRef.alertSounds.bundleID }) {
                        Section("macOS") {
                            Button("Alert Sounds") { set(excluded + [.alertSounds]) }
                        }
                    }
                    Divider()
                    Button("Choose App…") {
                        if let app = model.chooseApp(), !excluded.contains(where: { $0.bundleID == app.bundleID }) { set(excluded + [app]) }
                    }
                    .disabled(model.isDemo)
                }
                .fixedSize()
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func set(_ apps: [AppRef]) {
        model.updateNode(node.id, "Change Apps Left Out") { $0.kind = .systemAudio(excluding: apps) }
    }
}

/// The node's cables, one row per node at the other end (`ConnectionGroup`).
private struct Connections: View {
    @Environment(AppModel.self) private var model
    let node: Node

    var body: some View {
        let groups = ConnectionGroup.groups(of: node.id, in: model.graph)
        if !groups.isEmpty {
            GroupBox("Connections") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groups) { group in
                        if group.id != groups.first?.id { Divider() }
                        ConnectionRow(group: group)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// The cables between the inspected node and one other: that node, the wiring in a few words and one fader for all of
/// them; opened, a patch grid of their channels and each cable's own fader.
private struct ConnectionRow: View {
    @Environment(AppModel.self) private var model
    let group: ConnectionGroup

    var body: some View {
        let info = model.info
        let source = model.node(group.source), target = model.node(group.target)
        let sourceLabels = source.map { info.channelLabels($0, outputs: true) } ?? []
        let targetLabels = target.map { info.channelLabels($0, outputs: false) } ?? []
        let other = model.node(group.other).map(info.title) ?? "?"
        let summary = group.summary(sourceLabels: sourceLabels, targetLabels: targetLabels)
        // The cables' levels as they are heard, faders moving included.
        let levels = group.cables.map { model.fader(AppModel.levelKey(cable: $0.id)).value ?? $0.gainDB }
        let loudest = levels.max() ?? 0, quietest = levels.min() ?? 0
        let expanded = model.expandedConnections.contains(group.id)
        let idle = group.cables.allSatisfy { model.plan.idleCables.contains($0.id) }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { toggleExpanded() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .frame(width: 10)
                        Image(systemName: group.outgoing ? "arrow.right" : "arrow.left")
                            .font(.caption)
                        Text(other).font(.callout.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide the channels" : "Show which channels connect, and each cable's level")
                .accessibilityLabel(group.outgoing ? "To \(other)" : "From \(other)")
                .accessibilityValue(summary)
                .accessibilityHint(expanded ? "Hides the channels" : "Shows which channels connect, and each cable's level")
                .accessibilityAddTraits(expanded ? .isSelected : [])
                Spacer(minLength: 4)
                Button {
                    if let source, let target { model.disconnect(source.id, target.id) }
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(group.cables.count == 1 ? "Disconnect" : "Disconnect all \(group.cables.count) cables")
                .accessibilityLabel(group.cables.count == 1 ? "Disconnect" : "Disconnect all \(group.cables.count) cables")
            }
            HStack(alignment: .bottom, spacing: 6) {
                GainSlider(title: summary, dB: loudest, fader: nil,
                           valueText: quietest == loudest ? nil : Gain.rangeText(quietest, loudest)) { value in
                    model.moveLevels(group, to: value)
                }
                .help(group.cables.count == 1 ? summary
                      : "\(summary): \(group.cables.count) cables. The loudest follows the fader; the others keep their distance from it.")
                // One cable: its own MIDI control, as its row had before rows held several. Several: a sign that MIDI
                // drives some of them, which opens the row to show which.
                if group.cables.count == 1, let cable = group.cables.first {
                    MIDILearnButton(target: .cableLevel(cable.id))
                } else {
                    let mapped = group.cables.filter { model.midiMapping(for: .cableLevel($0.id)) != nil }.count
                    if mapped > 0 {
                        let text = "MIDI controls \(mapped == 1 ? "one of these cables" : "\(mapped) of these cables")"
                        Button { model.expandedConnections.insert(group.id) } label: {
                            Image(systemName: "pianokeys").foregroundStyle(.tint)
                        }
                        .buttonStyle(.borderless)
                        .help(expanded ? text : "\(text). Click to show which.")
                        .accessibilityLabel(text)
                    }
                }
            }
            if expanded, let source, let target {
                PatchGrid(group: group, source: source, target: target, sourceLabels: sourceLabels, targetLabels: targetLabels)
                    .padding(.top, 4)
                if group.cables.count > 1 {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(group.cables) { cable in
                            CableLevelRow(cable: cable, title: Self.pair(cable, sourceLabels, targetLabels))
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .opacity(idle ? 0.6 : 1)
    }

    private func toggleExpanded() {
        if model.expandedConnections.contains(group.id) {
            model.expandedConnections.remove(group.id)
        } else {
            model.expandedConnections.insert(group.id)
        }
    }

    static func pair(_ cable: Cable, _ sourceLabels: [String], _ targetLabels: [String]) -> String {
        func label(_ labels: [String], _ channel: Int) -> String { channel < labels.count ? labels[channel] : "\(channel + 1)" }
        return "\(label(sourceLabels, cable.from.channel)) → \(label(targetLabels, cable.to.channel))"
    }
}

/// One cable in an opened connection row: its channels, level, MIDI control and Disconnect, on one line.
private struct CableLevelRow: View {
    @Environment(AppModel.self) private var model
    let cable: Cable
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            GainSlider(title: title, dB: cable.gainDB, fader: AppModel.levelKey(cable: cable.id), inline: true) { value in
                model.moveLevel(cable: cable.id, to: value)
            }
            MIDILearnButton(target: .cableLevel(cable.id))
            Button {
                model.removeCable(cable.id)
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Disconnect \(title)")
            .accessibilityLabel("Disconnect \(title)")
        }
        .opacity(model.plan.idleCables.contains(cable.id) ? 0.6 : 1)
    }
}

/// Which channels of two nodes connect: the source's channels down the side, the destination's along the top, a dot
/// where a cable joins them. Clicking a square connects or disconnects those channels; pointing at one names them.
private struct PatchGrid: View {
    @Environment(AppModel.self) private var model
    let group: ConnectionGroup
    let source: Node, target: Node
    let sourceLabels: [String], targetLabels: [String]
    @State private var hovered: Square?
    @State private var refusal: String?
    @State private var refusalTask: Task<Void, Never>?

    /// Up to this many channels a side the grid fits the inspector at its narrowest; with more, the canvas wires them.
    static let mostChannels = 16
    /// The width the grid may take, its channel names included, at the inspector's narrowest.
    static let width: CGFloat = 190

    struct Square: Hashable {
        let row: Int, column: Int
    }

    var body: some View {
        let rows = sourceLabels.count, columns = targetLabels.count
        let info = model.info
        let sourceTitle = info.title(source), targetTitle = info.title(target)
        if rows == 0 || columns == 0 {
            EmptyView()
        } else if rows > Self.mostChannels || columns > Self.mostChannels {
            Text("Too many channels to show here: drag cables on the canvas to change which channels connect.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let cell = min(20, (Self.width / CGFloat(max(rows, columns) + 1)).rounded(.down))
            let cables = Dictionary(group.cables.map { (Square(row: $0.from.channel, column: $0.to.channel), $0) },
                                    uniquingKeysWith: { first, _ in first })
            let tint = NodeStyle.tint(source.kind)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: cell, height: cell)
                        ForEach(0..<columns, id: \.self) { column in
                            label(targetLabels, column, cell: cell, lit: hovered?.column == column)
                        }
                    }
                    .accessibilityHidden(true)
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            label(sourceLabels, row, cell: cell, lit: hovered?.row == row)
                                .accessibilityHidden(true)
                            ForEach(0..<columns, id: \.self) { column in
                                square(Square(row: row, column: column), cable: cables[Square(row: row, column: column)],
                                       cell: cell, tint: tint, sourceTitle: sourceTitle, targetTitle: targetTitle)
                            }
                        }
                    }
                }
                caption(cables: cables, sourceTitle: sourceTitle, targetTitle: targetTitle)
            }
        }
    }

    /// A channel's name over its column or beside its row: L, R or a number (a longer name shows when pointing at it).
    private func label(_ labels: [String], _ index: Int, cell: CGFloat, lit: Bool) -> some View {
        let name = labels[index]
        return Text(name.count <= 2 ? name : "\(index + 1)")
            .font(.system(size: min(11, cell * 0.62)).monospacedDigit())
            .foregroundStyle(lit ? .primary : .secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: cell, height: cell)
    }

    private func square(_ square: Square, cable: Cable?, cell: CGFloat, tint: Color, sourceTitle: String,
                        targetTitle: String) -> some View {
        let lit = hovered == square
        let idle = cable.map { model.plan.idleCables.contains($0.id) } ?? false
        let silent = cable.map { (model.fader(AppModel.levelKey(cable: $0.id)).value ?? $0.gainDB) <= Gain.floorDB } ?? false
        let name = "\(sourceTitle) \(sourceLabels[square.row]) to \(targetTitle) \(targetLabels[square.column])"
        return Button { toggle(square) } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(lit ? Color.primary.opacity(0.1) : (square.row + square.column).isMultiple(of: 2) ? Color.primary.opacity(0.03) : .clear)
                if cable != nil {
                    // A silenced cable is a ring: connected, but nothing plays through it.
                    if silent {
                        Circle().strokeBorder(tint, lineWidth: 1.5).frame(width: cell * 0.55, height: cell * 0.55)
                    } else {
                        Circle().fill(tint).frame(width: cell * 0.55, height: cell * 0.55)
                    }
                } else {
                    Circle().fill(Color.secondary.opacity(lit ? 0.6 : 0.3)).frame(width: max(3, cell * 0.18), height: max(3, cell * 0.18))
                }
            }
            .opacity(idle ? 0.5 : 1)
            .frame(width: cell, height: cell)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = square } else if hovered == square { hovered = nil }
        }
        .accessibilityLabel(name)
        .accessibilityValue(cable.map { "Connected, \(Gain.text($0.gainDB))" } ?? "Not connected")
        .accessibilityHint(cable == nil ? "Connects these channels" : "Disconnects these channels")
        .accessibilityAddTraits(cable == nil ? [] : .isSelected)
    }

    /// Under the grid: why a click couldn't connect, the channels pointed at, or which side is which.
    private func caption(cables: [Square: Cable], sourceTitle: String, targetTitle: String) -> some View {
        let text: String
        var warning = false
        if let refusal {
            text = refusal
            warning = true
        } else if let hovered {
            let pair = "\(sourceLabels[hovered.row]) → \(targetLabels[hovered.column])"
            if let cable = cables[hovered] {
                text = "\(pair): \(Gain.text(model.fader(AppModel.levelKey(cable: cable.id)).value ?? cable.gainDB)). Click to disconnect."
            } else {
                text = "\(pair): not connected. Click to connect."
            }
        } else {
            text = "\(sourceTitle) down the side, \(targetTitle) along the top."
        }
        return Text(text)
            .font(.caption)
            .foregroundStyle(warning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            // The same height while pointing from square to square; a refusal may need more.
            .lineLimit(refusal == nil ? 2 : 5, reservesSpace: true)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(refusal == nil)
    }

    private func toggle(_ square: Square) {
        let from = PortRef(node: source.id, channel: square.row), to = PortRef(node: target.id, channel: square.column)
        if let problem = model.toggleCable(from: from, to: to) { refuse(problem.message) } else { refusal = nil }
    }

    private func refuse(_ message: String) {
        refusal = message
        refusalTask?.cancel()
        refusalTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            refusal = nil
        }
    }
}

private struct CableInspector: View {
    @Environment(AppModel.self) private var model
    let cable: Cable

    var body: some View {
        Text("Cable").font(.title3.weight(.semibold))
        Text(cableTitle(cable, model: model)).foregroundStyle(.secondary)
        if model.plan.idleCables.contains(cable.id) {
            Label("Not carrying audio: one of its ends isn't available, or routing is off.", systemImage: "pause.circle")
                .font(.callout)
                .foregroundStyle(.orange)
        } else if let status = model.statuses[cable.to.node], status.state == .running, let latency = status.latency {
            Label("About \(formatDelay(latency)) delay", systemImage: "clock")
                .font(.callout)
                .foregroundStyle(.secondary)
                .help("From the start of the cable to the end, including the buffers on both sides")
        }
        GroupBox {
            HStack(alignment: .bottom, spacing: 6) {
                GainSlider(title: "Level", dB: cable.gainDB, fader: AppModel.levelKey(cable: cable.id)) { value in
                    model.moveLevel(cable: cable.id, to: value)
                }
                MIDILearnButton(target: .cableLevel(cable.id))
            }
            .padding(6)
        }
        Button("Disconnect", role: .destructive) { model.removeCable(cable.id) }
    }
}

/// Several cables, selected with ⇧- or ⌘-clicks or a drag box over cables: what they connect, and Disconnect.
private struct CablesInspector: View {
    @Environment(AppModel.self) private var model
    let cables: [Cable]

    var body: some View {
        Text("\(cables.count) Cables Selected").font(.title3.weight(.semibold))
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(cables) { cable in
                    Text(cableTitle(cable, model: model)).lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Text("Delete (⌫) disconnects them all.")
            .font(.callout)
            .foregroundStyle(.secondary)
        Button("Disconnect", role: .destructive) { model.deleteSelection() }
    }
}

@MainActor private func cableTitle(_ cable: Cable, model: AppModel) -> String {
    let info = model.info
    func end(_ port: PortRef, output: Bool) -> String {
        guard let node = model.node(port.node) else { return "?" }
        let labels = info.channelLabels(node, outputs: output)
        let label = port.channel < labels.count ? labels[port.channel] : "\(port.channel + 1)"
        return "\(info.title(node)) \(label)"
    }
    return "\(end(cable.from, output: true)) → \(end(cable.to, output: false))"
}

/// A level fader. Option- or Command-click (or double-click) puts it back to 0 dB.
struct GainSlider: View {
    @Environment(AppModel.self) private var model
    let title: String?
    let dB: Double
    /// What it moves (`AppModel.levelKey`): while it moves it shows that value, before the graph has it. Nil when `dB`
    /// already is the value to show (a connection row's fader, worked out from its cables' faders).
    let fader: String?
    /// Shown in place of the level ("−6.0 to 0 dB" for a connection row's cables).
    var valueText: String? = nil
    /// The title, slider and level on one line, for lists of cables.
    var inline = false
    let onChange: (Double) -> Void
    /// Option or Command is held: a click on the fader resets it instead of moving it.
    @State private var resetArmed = false

    var body: some View {
        let dB = fader.flatMap { model.fader($0).value } ?? dB
        let value = Text(valueText ?? Gain.text(dB))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .font(.callout)
        if inline {
            HStack(spacing: 6) {
                if let title {
                    Text(title)
                        .font(.callout)
                        .lineLimit(1)
                        .frame(maxWidth: 70, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                slider(dB)
                value.lineLimit(1).frame(minWidth: 46, alignment: .trailing)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    if let title { Text(title).lineLimit(1) }
                    Spacer()
                    value
                }
                slider(dB)
            }
        }
    }

    private func slider(_ dB: Double) -> some View {
        Slider(value: Binding(get: { dB }, set: { onChange(($0 * 2).rounded() / 2) }), in: Gain.floorDB...Gain.ceilingDB,
               onEditingChanged: { if !$0 { model.endEditing() } })
            .controlSize(.small)
            .onTapGesture(count: 2) { reset() }
            .overlay {
                // The slider handles its own clicks, so while a modifier is down a clear layer takes them.
                if resetArmed {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { reset() }
                }
            }
            .onModifierKeysChanged(mask: [.option, .command]) { _, keys in resetArmed = !keys.isEmpty }
            .help("Option-click or Command-click to reset to 0 dB")
            .accessibilityLabel(title ?? "Level")
            .accessibilityValue(valueText ?? Gain.text(dB))
    }

    private func reset() {
        onChange(0)
        model.endEditing()
    }
}
