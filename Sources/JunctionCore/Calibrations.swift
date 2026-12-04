import Foundation

// Calibrations as nodes. A calibration ("Speakers", "Headphones") is kept once in the graph (`Graph.calibrations`) and
// placed on any canvas as a node (`NodeKind.calibration`) between the virtual device and an output: the device's
// channels go into it, and it plays out to some of the output's channels, so one interface can play speakers on
// outputs 1–2 and headphones on outputs 3–4, each with its own correction. Its correction, On and Amount belong to the
// calibration, wherever it is placed. Scenes keep where it is placed and how it is wired, never what it holds.
//
// A calibration node is a processing node, like an Effects node (see EffectsNodes.swift): the planner makes it a bus
// whose chain runs its correction, with the node's own level and mute after it, and it chains with Effects nodes on
// the outputs' side of the device. Taking a calibration node away wires what went into it straight to the output
// again, at the same level.

/// A speaker or headphone correction placed as nodes on the canvases.
public struct Calibration: Codable, Identifiable, Hashable, Sendable {
    /// Its correction, On (not bypassed) and Amount, as a Calibration effect: how the kernel and MIDI see it. The
    /// effect's ID is the calibration's.
    public var effect: Effect
    public var name: String
    /// The channels going into and out of its nodes.
    public var channels: Int

    public static let channelRange = 1...64

    public var id: UUID { effect.id }

    public init(id: UUID = UUID(), name: String, channels: Int = 2, profile: CalibrationProfile = .empty()) {
        var effect = Effect(.calibration)
        effect.id = id
        effect.calibration = profile
        self.init(effect: effect, name: name, channels: channels)
    }

    public init(effect: Effect, name: String, channels: Int) {
        self.effect = effect
        self.name = Node.customName(name) ?? "Calibration"
        self.channels = min(max(channels, Self.channelRange.lowerBound), Self.channelRange.upperBound)
        if self.effect.calibration == nil { self.effect.calibration = .empty() }
        self.effect.channels = nil
    }

    /// What it plays: a correction and the user's own EQ, or the EQ alone.
    public var profile: CalibrationProfile {
        get { effect.calibration ?? .empty() }
        set { effect.calibration = newValue }
    }

    /// Off: every channel passes through it untouched (the effect bypassed).
    public var isOn: Bool {
        get { !effect.bypass }
        set { effect.bypass = !newValue }
    }

    /// Amount, 0…100 %.
    public var amount: Double { effect.value(EffectKind.calibration.parameters[0]) }
}

extension Node {
    /// The calibration a calibration node stands for.
    public var calibrationID: UUID? {
        if case .calibration(let id) = kind { id } else { nil }
    }

    public var isCalibration: Bool { calibrationID != nil }
}

extension Graph {
    public func calibration(_ id: UUID) -> Calibration? { calibrations.first { $0.id == id } }

    /// Changes a calibration (nothing when there is none with this ID).
    public mutating func updateCalibration(_ id: UUID, _ change: (inout Calibration) -> Void) {
        guard let index = calibrations.firstIndex(where: { $0.id == id }) else { return }
        change(&calibrations[index])
        calibrations[index].effect.channels = nil
    }

    /// Where a calibration is placed: its nodes on the canvases (not in scenes).
    public func placements(of id: UUID) -> [Node] { nodes.filter { $0.calibrationID == id } }

    /// An output's channels that play a calibration (through Effects nodes after it, if any): output channel → the
    /// channel of the calibration node nearest the output that plays into it.
    public func calibratedChannels(of output: UUID) -> [Int: PortRef] {
        var result: [Int: PortRef] = [:]
        for cable in cables where node(cable.from.node)?.isCalibration == true {
            for reached in destinations(of: cable.from, throughCalibrations: false) where reached.node == output {
                result[reached.channel] = cable.from
            }
        }
        return result
    }

    /// The calibration nodes playing into an output, in the order of the output channels they play, each with those
    /// channels.
    public func calibrationNodes(feeding output: UUID) -> [(node: Node, outputs: [Int])] {
        var order: [UUID] = [], outputs: [UUID: [Int]] = [:]
        for (channel, port) in calibratedChannels(of: output).sorted(by: { $0.key < $1.key }) {
            if outputs[port.node] == nil { order.append(port.node) }
            outputs[port.node, default: []].append(channel)
        }
        return order.compactMap { id in node(id).map { ($0, outputs[id] ?? []) } }
    }

    /// Where a calibration plays: the first of its nodes that plays into an output (one on `canvas` first, when given;
    /// through Effects nodes after it, if any), that output, and the output channel each of its channels plays (nil for
    /// a channel wired nowhere). Nil when no
    /// node of it plays anywhere.
    public func calibrationWiring(_ id: UUID, preferring canvas: UUID? = nil) -> (node: Node, output: Node, channels: [Int?])? {
        guard let calibration = calibration(id) else { return nil }
        let placed = placements(of: id)
        for placement in placed.filter({ $0.canvas == canvas }) + placed.filter({ $0.canvas != canvas }) {
            let reached = (0..<calibration.channels).map { k in
                destinations(of: PortRef(node: placement.id, channel: k), throughCalibrations: false)
                    .sorted { $0.channel < $1.channel }
            }
            guard let first = reached.lazy.compactMap(\.first).first, let output = node(first.node) else { continue }
            let channels = reached.map { ports in ports.first { $0.node == output.id }?.channel }
            return (placement, output, channels)
        }
        return nil
    }

    /// A new calibration named `name` (made unique among the calibrations), starting as an empty EQ.
    @discardableResult
    public mutating func addCalibration(named name: String, channels: Int = 2, profile: CalibrationProfile = .empty()) -> UUID {
        let calibration = Calibration(name: uniqueCalibrationName(name), channels: channels, profile: profile)
        calibrations.append(calibration)
        return calibration.id
    }

    /// `name`, or "name 2", "name 3"… when a calibration already has it.
    public func uniqueCalibrationName(_ name: String, except id: UUID? = nil) -> String {
        let base = Node.customName(name) ?? "Calibration"
        let taken = Set(calibrations.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    /// Deletes a calibration: its nodes go from every canvas and scene, the device wired straight to their outputs
    /// again at the same levels, and so do MIDI mappings of its On switch.
    public mutating func removeCalibration(_ id: UUID) {
        let placed = Set(nodes.filter { $0.calibrationID == id }.map(\.id))
        cables = Self.bridging(placed, cables, levels: processingLevels)
        nodes.removeAll { placed.contains($0.id) }
        for index in scenes.indices {
            let inScene = Set(scenes[index].nodes.filter { $0.calibrationID == id }.map(\.id))
            let levels = Dictionary(scenes[index].nodes.filter(\.isProcessing).map { ($0.id, $0.gainDB) },
                                    uniquingKeysWith: { first, _ in first })
            scenes[index].cables = Self.bridging(inScene, scenes[index].cables, levels: levels)
            scenes[index].nodes.removeAll { inScene.contains($0.id) }
        }
        calibrations.removeAll { $0.id == id }
        pruneMIDI()
    }

    /// Two cables' levels as one: added in dB (multiplied), silent when either is.
    static func combinedLevel(_ a: Double, _ b: Double) -> Double {
        guard a > Gain.floorDB, b > Gain.floorDB else { return Gain.floorDB }
        return min(max(a + b, Gain.floorDB), Gain.ceilingDB)
    }

    /// An ID made from two others, the same every time (a cable made from two, a calibration node made for an
    /// output's Calibration effect), so the graph and its scenes make the same one.
    static func combinedID(_ a: UUID, _ b: UUID) -> UUID {
        let pattern: [UInt8] = [0xC4, 0x1B, 0x7E, 0x52, 0x93, 0x0F, 0xA6, 0x38, 0x6D, 0xE1, 0x24, 0x8B, 0x57, 0xF2, 0x09, 0xBD]
        var bytes = a.uuid
        var other = b.uuid
        withUnsafeMutableBytes(of: &bytes) { raw in
            withUnsafeBytes(of: &other) { second in
                for index in 0..<16 { raw[index] ^= second[index] ^ pattern[index] }
            }
        }
        return UUID(uuid: bytes)
    }

    /// Keeps the calibrations consistent: each one once, with its effect a Calibration with a profile, and a channel
    /// count within range.
    mutating func tidyCalibrations() {
        var seen = Set<UUID>()
        calibrations.removeAll { $0.effect.kind != .calibration || !seen.insert($0.id).inserted }
        for index in calibrations.indices {
            let calibration = calibrations[index]
            calibrations[index] = Calibration(effect: calibration.effect, name: calibration.name, channels: calibration.channels)
        }
    }
}

// MARK: Placing calibrations

extension Editing {
    /// An output's channels the virtual device plays straight into (not through a calibration), or through the Effects
    /// node in front of it, in groups a calibration can take: pairs 1–2, 3–4… by output channel, or a channel on its
    /// own where its pair isn't wired.
    public static func calibrationGroups(_ output: UUID, graph: Graph) -> [[Int]] {
        guard let node = graph.node(output), let canvas = node.canvas, let device = graph.deviceNode(canvas),
              node.id != device.id else { return [] }
        var wired = Set(graph.cables.filter { $0.from.node == device.id && $0.to.node == output }.map(\.to.channel))
        if !node.isProcessing, let effects = graph.attachedEffects(of: output), graph.side(of: effects.id) == [.output] {
            let fed = Set(graph.cables.filter { $0.from.node == device.id && $0.to.node == effects.id }.map(\.to.channel))
            for cable in graph.cables where cable.from.node == effects.id && cable.to.node == output
                && fed.contains(cable.from.channel) {
                wired.insert(cable.to.channel)
            }
        }
        var groups: [Int: [Int]] = [:]
        for channel in wired.sorted() { groups[channel / 2, default: []].append(channel) }
        return groups.keys.sorted().map { groups[$0]! }
    }

    /// "Outputs 3–4", "Output 5", "Outputs 1, 3": output channels as the menus name them.
    public static func outputsTitle(_ channels: [Int]) -> String {
        let numbers = channels.sorted().map { $0 + 1 }
        guard let first = numbers.first, let last = numbers.last else { return "No Outputs" }
        if numbers.count == 1 { return "Output \(first)" }
        if numbers == Array(first...last) { return "Outputs \(first)\u{2013}\(last)" }
        return "Outputs " + numbers.map(String.init).joined(separator: ", ")
    }

    /// Puts an unwired calibration node between the virtual device and some of an output's channels: calibration
    /// channel k takes what the device plays into `channels[k]` (those cables, levels and all, now go into the
    /// calibration) and plays out to it. The output channels must have cables from the device and none from a
    /// calibration; when the device plays into them through the Effects node in front of the output, the calibration
    /// goes in front of that node instead, on its channels. The node goes where the output was, and the output moves
    /// right when there's no room. Returns the problem, leaving the graph unchanged, when it can't.
    @discardableResult
    public static func spliceCalibration(_ node: UUID, into output: UUID, channels: [Int], graph: inout Graph,
                                         inventory: Inventory) -> Rules.Problem? {
        guard let calibrationNode = graph.node(node), let id = calibrationNode.calibrationID,
              let calibration = graph.calibration(id), let target = graph.node(output),
              let canvas = target.canvas, calibrationNode.canvas == canvas, let device = graph.deviceNode(canvas),
              !channels.isEmpty, Set(channels).count == channels.count
        else { return .noSuchPort }
        guard !graph.cables.contains(where: { $0.from.node == node || $0.to.node == node }) else { return .alreadyConnected }
        guard channels.count <= calibration.channels else { return .calibrationTooNarrow }
        if !target.isProcessing,
           !channels.contains(where: { channel in graph.cables.contains { $0.from.node == device.id && $0.to == PortRef(node: output, channel: channel) } }),
           let effects = graph.attachedEffects(of: output), graph.side(of: effects.id) == [.output] {
            let through = channels.compactMap { channel in
                graph.cables.first { $0.from.node == effects.id && $0.to == PortRef(node: output, channel: channel) }?.from.channel
            }
            guard through.count == channels.count else { return .noSuchPort }
            var working = graph
            if let problem = spliceCalibration(node, into: effects.id, channels: through, graph: &working, inventory: inventory) {
                return problem
            }
            if let moved = working.node(effects.id), let index = working.nodes.firstIndex(where: { $0.id == output }) {
                let step = CanvasColumn.outputs - CanvasColumn.device
                working.nodes[index].x = max(working.nodes[index].x, moved.x + step)
            }
            graph = working
            return nil
        }
        var working = graph
        for (k, channel) in channels.enumerated() {
            let feeds = working.cables.indices.filter {
                working.cables[$0].to == PortRef(node: output, channel: channel)
            }
            guard !feeds.isEmpty, feeds.allSatisfy({ working.cables[$0].from.node == device.id }) else {
                return feeds.isEmpty ? .noSuchPort : .calibratedChannel
            }
            for index in feeds { working.cables[index].to = PortRef(node: node, channel: k) }
            working.cables.append(Cable(id: Mixer.derivedID(node, channel), from: PortRef(node: node, channel: k),
                                        to: PortRef(node: output, channel: channel)))
        }
        place(node, before: output, in: &working, inventory: inventory)
        graph = working
        return nil
    }

    /// Puts a calibration node to the left of the output it plays into, under the other calibrations there; the output
    /// moves right when the calibration would sit on the virtual device.
    static func place(_ node: UUID, before output: UUID, in graph: inout Graph, inventory: Inventory) {
        guard let index = graph.nodes.firstIndex(where: { $0.id == node }),
              let outputIndex = graph.nodes.firstIndex(where: { $0.id == output }),
              let canvas = graph.nodes[outputIndex].canvas, let device = graph.deviceNode(canvas) else { return }
        let step = CanvasColumn.outputs - CanvasColumn.device
        let x = max(graph.nodes[outputIndex].x - step, device.x + step)
        graph.nodes[outputIndex].x = max(graph.nodes[outputIndex].x, x + step)
        let info = NodeInfo(graph: graph, inventory: inventory)
        let others = graph.calibrationNodes(feeding: output).map(\.node).filter { $0.id != node }
        let below = others.map { $0.y + CanvasMetrics.height($0, info.ports($0)) + CanvasMetrics.gap }.max()
        graph.nodes[index].x = x
        graph.nodes[index].y = below ?? graph.nodes[outputIndex].y
    }
}

// MARK: Calibration effects become calibrations (schema 11)

extension Graph {
    /// Before schema 11 Calibration was an effect in an output's chain. Each output's Calibration becomes a calibration
    /// (with the effect's ID, so MIDI mappings of its On switch carry on) and a node between the virtual device and the
    /// output, wired in the graph and in every scene to the output channels the device played into: calibration
    /// channel k is the output's k-th wired channel (a per-channel correction is renumbered to match). Scenes keep the
    /// Calibration the setup has now, as switching to them did, so a scene that matched still matches. Any other
    /// Calibration effect (a second one on an output, one on a source or the virtual device, one on an output nothing
    /// is wired to) becomes an unwired calibration node beside it: nothing is lost. Node and cable IDs are made from
    /// the ones they come from (`combinedID`, `Mixer.derivedID`), so the graph and its scenes make the same ones.
    mutating func convertCalibrationNodes() {
        func isOutput(_ node: Node, _ nodes: [Node], _ cables: [Cable]) -> Bool {
            guard let canvas = node.canvas, node.kind != .virtualDevice(canvas),
                  let device = nodes.first(where: { $0.kind == .virtualDevice(canvas) }) else { return false }
            return cables.contains { $0.from.node == device.id && $0.to.node == node.id }
        }
        func deviceChannels(_ node: Node, _ nodes: [Node], _ cables: [Cable]) -> Set<Int> {
            guard let canvas = node.canvas, let device = nodes.first(where: { $0.kind == .virtualDevice(canvas) }) else { return [] }
            return Set(cables.filter { $0.from.node == device.id && $0.to.node == node.id }.map(\.to.channel))
        }

        // Scenes keep the Calibration the setup has now: the same node's, or the same device's output's.
        for index in scenes.indices {
            for n in scenes[index].nodes.indices {
                let node = scenes[index].nodes[n]
                guard let now = nodes.first(where: { $0.id == node.id })
                        ?? nodes.first(where: { $0.canvas == node.canvas && $0.kind == node.kind && $0.role == node.role })
                else { continue }
                let calibration = now.calibrationEffect
                if let at = node.effects.firstIndex(where: { $0.kind == .calibration }) {
                    if let calibration { scenes[index].nodes[n].effects[at] = calibration } else { scenes[index].nodes[n].effects.remove(at: at) }
                } else if let calibration {
                    let at = min(now.effects.firstIndex { $0.kind == .calibration } ?? node.effects.count, node.effects.count)
                    scenes[index].nodes[n].effects.insert(calibration, at: at)
                }
            }
        }

        // The output channels each calibrated output is wired to, in the graph and its scenes together.
        var wired: [UUID: Set<Int>] = [:]
        for (list, wires) in [(nodes, cables)] + scenes.map({ ($0.nodes, $0.cables) }) {
            for node in list where node.calibrationEffect != nil && isOutput(node, list, wires) {
                wired[node.id, default: []].formUnion(deviceChannels(node, list, wires))
            }
        }

        // The calibrations: what the setup has now, or what the first scene that has it had.
        var made: [UUID: Calibration] = [:], order: [UUID] = []
        let info = NodeInfo(graph: self, inventory: Inventory())
        for (list, wires, isGraph) in [(nodes, cables, true)] + scenes.map({ ($0.nodes, $0.cables, false) }) {
            for node in list {
                for (n, effect) in node.effects.enumerated() where effect.kind == .calibration && made[effect.id] == nil {
                    // One that had no correction yet becomes an empty EQ, the same one every time the file loads.
                    var profile = effect.calibration ?? {
                        var empty = CalibrationProfile.empty(date: Date(timeIntervalSinceReferenceDate: 0))
                        empty.id = Self.combinedID(effect.id, effect.id)
                        return empty
                    }()
                    let first = node.effects.firstIndex { $0.kind == .calibration } == n
                    let channels: Int
                    if first, isOutput(node, list, wires), let outputs = wired[node.id].map({ $0.sorted() }), !outputs.isEmpty {
                        channels = outputs.count
                        if isGraph || !nodes.contains(where: { $0.id == node.id }) {
                            profile = Self.renumbered(profile, to: outputs)
                        }
                    } else {
                        channels = profile.channels.count > 1 ? profile.channels.count : min(2, max(1, info.ports(node).inputs))
                    }
                    var calibrationEffect = effect
                    calibrationEffect.calibration = profile
                    let name = node.name ?? info.originalTitle(node)
                    made[effect.id] = Calibration(effect: calibrationEffect, name: name, channels: channels)
                    order.append(effect.id)
                }
            }
        }
        guard !order.isEmpty else { return }
        var names = Set(calibrations.map { $0.name.lowercased() })
        for id in order {
            var calibration = made[id]!
            var name = calibration.name, number = 2
            while names.contains(name.lowercased()) {
                name = "\(calibration.name) \(number)"
                number += 1
            }
            names.insert(name.lowercased())
            calibration.name = name
            calibrations.append(calibration)
        }

        func convert(_ nodes: inout [Node], _ cables: inout [Cable]) {
            var added: [Node] = []
            for index in nodes.indices {
                let holder = nodes[index]
                let effects = holder.effects.filter { $0.kind == .calibration }
                guard !effects.isEmpty, let canvas = holder.canvas else { continue }
                nodes[index].effects.removeAll { $0.kind == .calibration }
                let spliced = isOutput(holder, nodes, cables)
                let outputs = wired[holder.id].map { $0.sorted() } ?? []
                for (n, effect) in effects.enumerated() {
                    var node = Node(id: Self.combinedID(holder.id, effect.id), kind: .calibration(effect.id), canvas: canvas)
                    if n == 0, spliced, let device = nodes.first(where: { $0.kind == .virtualDevice(canvas) }) {
                        for c in cables.indices where cables[c].from.node == device.id && cables[c].to.node == holder.id {
                            guard let k = outputs.firstIndex(of: cables[c].to.channel) else { continue }
                            let channel = cables[c].to.channel
                            cables[c].to = PortRef(node: node.id, channel: k)
                            if !cables.contains(where: { $0.from.node == node.id && $0.to.channel == channel && $0.to.node == holder.id }) {
                                cables.append(Cable(id: Mixer.derivedID(node.id, channel), from: PortRef(node: node.id, channel: k),
                                                    to: PortRef(node: holder.id, channel: channel)))
                            }
                        }
                        node.x = holder.x
                        node.y = holder.y
                        nodes[index].x = holder.x + (CanvasColumn.outputs - CanvasColumn.device)
                    } else {
                        node.x = holder.x
                        node.y = holder.y + CanvasMetrics.height(holder, info.ports(holder)) + CanvasMetrics.gap
                            + Double(spliced ? n - 1 : n) * (CanvasMetrics.header + 2 * CanvasMetrics.row + CanvasMetrics.gap + 40)
                    }
                    added.append(node)
                }
            }
            nodes += added
        }
        convert(&nodes, &cables)
        for index in scenes.indices {
            var scene = scenes[index]
            convert(&scene.nodes, &scene.cables)
            scenes[index] = scene
        }
    }

    /// A correction made per device output channel, renumbered for a calibration whose channel k plays output
    /// `outputs[k]`: its channels, measurements and arrivals follow. A correction for every channel stays as it is.
    static func renumbered(_ profile: CalibrationProfile, to outputs: [Int]) -> CalibrationProfile {
        guard profile.channels.count > 1, outputs != Array(0..<outputs.count) else { return profile }
        var result = profile
        // An output past the correction's channels had only its preamp: it gets a channel with no filters.
        func pick(_ channels: [CalibrationChannel]) -> [CalibrationChannel] {
            outputs.map { $0 < channels.count ? channels[$0] : CalibrationChannel(filters: []) }
        }
        result.channels = pick(profile.channels)
        if let full = profile.fullRange { result.fullRange = FullRangePreset(channels: pick(full.channels), preamp: full.preamp) }
        let measured = profile.measuredChannels
        result.measurements = profile.measurements.compactMap { measurement in
            guard let k = outputs.firstIndex(of: measurement.channel) else { return nil }
            var renumbered = measurement
            renumbered.channel = k
            return renumbered
        }
        if let alignment = profile.alignment, alignment.arrivals.count == measured.count {
            let kept = result.measuredChannels
            result.alignment = CalibrationAlignment(arrivals: kept.compactMap { k in
                measured.firstIndex(of: outputs[k]).map { alignment.arrivals[$0] }
            }, isOn: alignment.isOn)
        }
        return result
    }
}
