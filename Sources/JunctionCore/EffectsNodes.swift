import Foundation

// Effects nodes. An Effects node (`NodeKind.effects`) holds a chain of effects (`Node.effects`) with its own level,
// mute and MIDI mute, on as many channels as it is given. Placed between sources and the virtual device, it processes a
// sub-mix of everything wired into it before the device's mix; placed between the device and outputs, it processes
// part of what an output plays, such as the speakers on outputs 1–2 of an interface and not the headphones on 3–4.
// Effects and calibration nodes are "processing" nodes: channel k in plays channel k out, and they chain in any order
// on one side of the device (`Rules.shapeProblem`).
//
// The planner makes each processing node a bus of the kernel (a sub-mix with its own chain, see `BusPlan`) in every
// sink it plays into; the loop guard looks through them to the devices on either side (`flattenedEdges`), and so do
// dry monitors and solo (`origins`). Taking one away wires what went into it straight to where it played
// (`bridging`).

extension Node {
    /// An Effects node.
    public var isEffects: Bool {
        if case .effects = kind { true } else { false }
    }

    /// Audio goes through it, channel k in to channel k out: an Effects or a calibration node.
    public var isProcessing: Bool { isEffects || isCalibration }

    public static let effectsChannelRange = 1...64
}

/// Which side of its canvas's virtual device a processing node is on, from how it is wired.
public enum ProcessingSide: Hashable, Sendable {
    /// Between sources and the device.
    case source
    /// Between the device and outputs.
    case output
}

extension Graph {
    /// The levels of the Effects and calibration nodes, for `bridging`.
    var processingLevels: [UUID: Double] {
        Dictionary(nodes.filter(\.isProcessing).map { ($0.id, $0.gainDB) }, uniquingKeysWith: { first, _ in first })
    }

    /// The ports of real nodes (not Effects or calibration nodes) that play into `port`, looking through processing
    /// nodes, each with the levels of the cables on the way added up. The processing nodes' own levels, mutes and
    /// effects are left out, as a dry monitor hears them.
    public func origins(of port: PortRef) -> [(port: PortRef, gainDB: Double)] {
        var result: [(port: PortRef, gainDB: Double)] = []
        func walk(_ port: PortRef, _ level: Double, _ seen: Set<UUID>) {
            for cable in cables where cable.to == port {
                let level = Self.combinedLevel(level, cable.gainDB)
                if let from = node(cable.from.node), from.isProcessing {
                    guard !seen.contains(from.id) else { continue }
                    walk(PortRef(node: from.id, channel: cable.from.channel), level, seen.union([from.id]))
                } else {
                    result.append((cable.from, level))
                }
            }
        }
        walk(port, 0, [port.node])
        return result
    }

    /// The ports of real nodes that `port` (a node's output channel) plays into, looking through Effects nodes, and
    /// calibration nodes too unless `throughCalibrations` is false (then the path stops at them), each channel to the
    /// same channel.
    public func destinations(of port: PortRef, throughCalibrations: Bool = true) -> [PortRef] {
        var result: [PortRef] = []
        func walk(_ port: PortRef, _ seen: Set<UUID>) {
            for cable in cables where cable.from == port {
                guard let to = node(cable.to.node) else { continue }
                if to.isEffects || (throughCalibrations && to.isCalibration) {
                    guard !seen.contains(to.id) else { continue }
                    walk(PortRef(node: to.id, channel: cable.to.channel), seen.union([to.id]))
                } else if !to.isCalibration {
                    result.append(cable.to)
                }
            }
        }
        walk(port, [port.node])
        return result
    }

    /// The Effects node holding a source's, the virtual device's or an output's effects: for a source, one its cables
    /// go into that nothing else feeds; for an output, one that plays into it and nothing else; for the device, one
    /// that plays into it and nothing else, that the whole mix goes through (every cable into the device comes from it)
    /// and that isn't what a single source plays through; for a node wired to nothing, the Effects node made for it,
    /// if it is wired to nothing too. The one made for a node comes first; one made for another node is never its.
    public func attachedEffects(of id: UUID) -> Node? {
        guard let holder = node(id), !holder.isProcessing, let canvas = holder.canvas else { return nil }
        let preferred = Self.effectsNodeID(id)
        let device = deviceNode(canvas)?.id
        let isSource = id != device && Self.feedsDevice(holder, device: device, cables: cables,
                                                        info: NodeInfo(graph: self, inventory: Inventory()))
        let ends = Set(cables.filter { isSource ? $0.from.node == id : $0.to.node == id }
            .map { isSource ? $0.to.node : $0.from.node })
        let madeForOthers = Set(nodes(on: canvas).filter { $0.id != id && !$0.isProcessing }.map { Self.effectsNodeID($0.id) })
        let candidates = ends.compactMap(node).filter { effects in
            guard effects.isEffects, !madeForOthers.contains(effects.id), cables.allSatisfy({ cable in
                isSource ? (cable.to.node != effects.id || cable.from.node == id)
                         : (cable.from.node != effects.id || cable.to.node == id)
            }) else { return false }
            guard id == device, effects.id != preferred else { return true }
            let feeders = Set(cables.filter { $0.to.node == effects.id }.map(\.from.node))
            let singleSource = feeders.count == 1 && feeders.first.flatMap(node).map { !$0.isProcessing } == true
            return !singleSource && cables.allSatisfy { $0.to.node != id || $0.from.node == effects.id }
        }
        if let made = candidates.first(where: { $0.id == preferred }) { return made }
        if let first = candidates.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }).first { return first }
        guard ends.isEmpty, let made = node(preferred), made.isEffects, made.canvas == canvas,
              !cables.contains(where: { $0.from.node == preferred || $0.to.node == preferred }) else { return nil }
        return made
    }

    /// Which side of its device a processing node is on (empty while it's wired to neither; both is not allowed).
    public func side(of node: UUID) -> Set<ProcessingSide> {
        guard let found = self.node(node), let canvas = found.canvas, let device = deviceNode(canvas) else { return [] }
        let byID = Dictionary(nodes(on: canvas).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Rules.sides(of: node, cables: cables(on: canvas), nodes: byID, device: device.id).sides
    }

    /// The cables with these processing nodes taken out: their own cables go, and what went into them goes straight to
    /// where they played, each channel to the same channel, at the levels of the cables and the nodes on the way
    /// together (`levels`, by node; none: 0 dB). Chains of them are bridged as one.
    static func bridging(_ removed: Set<UUID>, _ cables: [Cable], levels: [UUID: Double] = [:]) -> [Cable] {
        guard !removed.isEmpty else { return cables }
        var result = cables.filter { !removed.contains($0.from.node) && !removed.contains($0.to.node) }
        /// What reaches a removed node's input port from outside the removed nodes: the port, the level on the way,
        /// and the cables, upstream first.
        func feeds(_ port: PortRef, _ seen: Set<UUID>) -> [(from: PortRef, level: Double, ids: [UUID])] {
            var found: [(from: PortRef, level: Double, ids: [UUID])] = []
            let through = levels[port.node] ?? 0
            for feed in cables where feed.to == port {
                if removed.contains(feed.from.node) {
                    guard !seen.contains(feed.from.node) else { continue }
                    for inner in feeds(feed.from, seen.union([feed.from.node])) {
                        found.append((inner.from, combinedLevel(combinedLevel(inner.level, feed.gainDB), through),
                                      inner.ids + [feed.id]))
                    }
                } else {
                    found.append((feed.from, combinedLevel(feed.gainDB, through), [feed.id]))
                }
            }
            return found
        }
        for out in cables where removed.contains(out.from.node) && !removed.contains(out.to.node) {
            for feed in feeds(out.from, [out.from.node]) {
                guard !result.contains(where: { $0.from == feed.from && $0.to == out.to }) else { continue }
                let id = (feed.ids.dropFirst() + [out.id]).reduce(feed.ids[0]) { combinedID($0, $1) }
                result.append(Cable(id: id, from: feed.from, to: out.to, gainDB: combinedLevel(feed.level, out.gainDB)))
            }
        }
        return result
    }

    /// Which real nodes play into which, looking through Effects and calibration nodes: the loop guard's view.
    func flattenedEdges(_ cables: [Cable]) -> [UUID: Set<UUID>] {
        var out: [UUID: Set<UUID>] = [:]
        for cable in cables { out[cable.from.node, default: []].insert(cable.to.node) }
        var edges: [UUID: Set<UUID>] = [:]
        for cable in cables where node(cable.from.node)?.isProcessing != true {
            edges[cable.from.node, default: []].formUnion(reals(downstreamOf: cable.to.node, out: out))
        }
        return edges
    }

    /// The real nodes a node plays into, through processing nodes (itself, if it's real).
    func reals(downstreamOf start: UUID, out: [UUID: Set<UUID>]) -> Set<UUID> {
        var result = Set<UUID>(), seen = Set<UUID>(), stack = [start]
        while let id = stack.popLast() {
            guard seen.insert(id).inserted else { continue }
            if node(id)?.isProcessing == true { stack.append(contentsOf: out[id] ?? []) } else { result.insert(id) }
        }
        return result
    }

    /// The real nodes that play into a node, through processing nodes (itself, if it's real).
    func reals(upstreamOf start: UUID, in cables: [Cable]) -> Set<UUID> {
        var into: [UUID: Set<UUID>] = [:]
        for cable in cables { into[cable.to.node, default: []].insert(cable.from.node) }
        var result = Set<UUID>(), seen = Set<UUID>(), stack = [start]
        while let id = stack.popLast() {
            guard seen.insert(id).inserted else { continue }
            if node(id)?.isProcessing == true { stack.append(contentsOf: into[id] ?? []) } else { result.insert(id) }
        }
        return result
    }
}

extension Rules {
    /// What's wrong with a cable from `a` to `b` on a canvas whose device node is `device`, whatever else is wired: the
    /// device into itself, or a cable with neither end on the device or a processing node.
    static func cableProblem(_ a: Node, _ b: Node, device: UUID) -> Problem? {
        let fromDevice = a.id == device, toDevice = b.id == device
        if fromDevice && toDevice { return .feedback }
        if !fromDevice && !toDevice && !a.isProcessing && !b.isProcessing { return .bypassesDevice }
        return nil
    }

    /// The sides a processing node is on, from its wiring through other processing nodes, and the real nodes it plays
    /// into on the output side.
    static func sides(of node: UUID, cables: [Cable], nodes: [UUID: Node], device: UUID)
        -> (sides: Set<ProcessingSide>, outputs: Set<UUID>) {
        var into: [UUID: [UUID]] = [:], out: [UUID: [UUID]] = [:]
        for cable in cables {
            into[cable.to.node, default: []].append(cable.from.node)
            out[cable.from.node, default: []].append(cable.to.node)
        }
        var sides = Set<ProcessingSide>(), outputs = Set<UUID>()
        var seen = Set<UUID>(), stack = [node]
        while let id = stack.popLast() {
            guard seen.insert(id).inserted else { continue }
            for from in into[id] ?? [] {
                if from == device { sides.insert(.output) }
                else if nodes[from]?.isProcessing == true { stack.append(from) }
                else if nodes[from] != nil { sides.insert(.source) }
            }
        }
        seen = []
        stack = [node]
        while let id = stack.popLast() {
            guard seen.insert(id).inserted else { continue }
            for to in out[id] ?? [] {
                if to == device { sides.insert(.source) }
                else if nodes[to]?.isProcessing == true { stack.append(to) }
                else if nodes[to] != nil {
                    sides.insert(.output)
                    outputs.insert(to)
                }
            }
        }
        return (sides, outputs)
    }

    /// What's wrong with a canvas's cables around its Effects and calibration nodes (nil: nothing). Each one sits on
    /// one side of the device: between sources and the device, or between the device and outputs; a calibration only on
    /// the outputs' side. They chain in any order but never in a loop, and an Effects node after the device plays into
    /// one output (each plugin runs in one place). `Rules.check` and `Graph.tidyCanvases` both use this.
    public static func shapeProblem(_ cables: [Cable], nodes: [UUID: Node], device: UUID) -> Problem? {
        var processing: [UUID] = []
        for cable in cables {
            for id in [cable.from.node, cable.to.node] where nodes[id]?.isProcessing == true && !processing.contains(id) {
                processing.append(id)
            }
        }
        guard !processing.isEmpty else { return nil }
        // A loop among processing nodes.
        var next: [UUID: [UUID]] = [:]
        for cable in cables where nodes[cable.from.node]?.isProcessing == true && nodes[cable.to.node]?.isProcessing == true {
            next[cable.from.node, default: []].append(cable.to.node)
        }
        var done = Set<UUID>(), onPath = Set<UUID>()
        func loops(_ id: UUID) -> Bool {
            if onPath.contains(id) { return true }
            guard done.insert(id).inserted else { return false }
            onPath.insert(id)
            defer { onPath.remove(id) }
            return (next[id] ?? []).contains(where: loops)
        }
        if processing.contains(where: loops) { return .effectsLoop }
        for id in processing {
            guard let node = nodes[id] else { continue }
            let (sides, outputs) = Self.sides(of: id, cables: cables, nodes: nodes, device: device)
            if node.isCalibration {
                if sides.contains(.source) { return .calibrationPlacement }
            } else {
                if sides.count > 1 { return .effectsSides }
                if sides == [.output], outputs.count > 1 { return .effectsOutputs }
            }
        }
        return nil
    }
}

// MARK: Effects on nodes become Effects nodes (schema 12)

extension Graph {
    /// The Effects node made for a node's own effects: the same every time, so the graph and its scenes agree.
    static func effectsNodeID(_ holder: UUID) -> UUID {
        combinedID(holder, UUID(uuidString: "EFFEC750-12E0-4E77-8C12-000000000012")!)
    }

    /// Before schema 12 a node held its own effects: a source's ran on its channels before the device's mix, the
    /// virtual device's on the mix, an output's on what it played (after its calibrations). Each becomes an Effects
    /// node with those effects, in the graph and every scene (see `movingEffectsToNodes`). Canvases that got one are
    /// tidied up, and their nodes in scenes moved to the same places.
    mutating func convertEffectsNodes() {
        let info = NodeInfo(graph: self, inventory: Inventory())
        let changed = Self.movingEffectsToNodes(&nodes, &cables, info: info)
        for index in scenes.indices {
            var scene = scenes[index]
            _ = Self.movingEffectsToNodes(&scene.nodes, &scene.cables, info: info)
            scenes[index] = scene
        }
        for canvas in changed { Editing.tidyUp(&self, canvas: canvas, inventory: Inventory()) }
        // Scenes don't count where nodes sit; theirs follow the tidied canvases, so they look the same.
        let placed = Dictionary(nodes.filter { $0.canvas.map(changed.contains) ?? false }.map { ($0.id, ($0.x, $0.y)) },
                                uniquingKeysWith: { first, _ in first })
        for index in scenes.indices {
            for n in scenes[index].nodes.indices {
                guard let (x, y) = placed[scenes[index].nodes[n].id] else { continue }
                scenes[index].nodes[n].x = x
                scenes[index].nodes[n].y = y
            }
        }
    }

    /// Moves the effects of nodes other than Effects and calibration nodes (or only of `only`) into Effects nodes of
    /// their own, with the same effect IDs (so MIDI mappings, settings and plugin channels carry over): sources first,
    /// then virtual devices, then outputs, so the order stays: source effects, the mix, the device's effects,
    /// calibrations, the output's effects.
    ///
    /// - A source's goes after it, on the channels its cables use (in order): those cables now leave the Effects node.
    /// - The virtual device's goes in front of it, an output's in front of it after any calibration, on the channels
    ///   cables play: those cables now go into the Effects node, which plays the same channels.
    /// - One on a node wired to nothing goes beside it, unwired, on all its channels.
    ///
    /// Levels stay on their nodes: a source's level now comes before its effects, and a device's or output's after
    /// them. The Effects node goes under the node it came from; node and cable IDs are made from the ones they come
    /// from. Returns the canvases that changed.
    static func movingEffectsToNodes(_ nodes: inout [Node], _ cables: inout [Cable], info: NodeInfo,
                                     only: Set<UUID>? = nil) -> Set<UUID> {
        var changed = Set<UUID>()
        func isSource(_ node: Node) -> Bool {
            let device = node.canvas.flatMap { canvas in
                nodes.first { $0.kind == .virtualDevice(canvas) && $0.canvas == canvas }?.id
            }
            return feedsDevice(node, device: device, cables: cables, info: info)
        }
        let holders = nodes.filter { !$0.effects.isEmpty && !$0.isProcessing && $0.canvas != nil
            && (only?.contains($0.id) ?? true) }
        let sources = holders.filter(isSource)
        let ordered = sources + holders.filter { $0.isVirtualDevice && !isSource($0) }
            + holders.filter { !$0.isVirtualDevice && !isSource($0) }
        for holder in ordered {
            guard let canvas = holder.canvas, let index = nodes.firstIndex(where: { $0.id == holder.id }) else { continue }
            let effects = nodes[index].effects
            nodes[index].effects = []
            insertEffectsNode(for: holder, source: sources.contains { $0.id == holder.id }, effects: effects,
                              wireUnwired: false, nodes: &nodes, cables: &cables, info: info)
            changed.insert(canvas)
        }
        return changed
    }

    /// Whether a node is on the sources' side of its canvas's device (`device`): it plays into the device, or plays
    /// into something and receives nothing, or (wired to nothing) only provides audio.
    static func feedsDevice(_ node: Node, device: UUID?, cables: [Cable], info: NodeInfo) -> Bool {
        guard let device, node.id != device else { return false }
        if cables.contains(where: { $0.from.node == node.id && $0.to.node == device }) { return true }
        if cables.contains(where: { $0.to.node == node.id }) { return false }
        if cables.contains(where: { $0.from.node == node.id }) { return true }
        let ports = info.ports(node)
        return ports.inputs == 0 && ports.outputs > 0
    }

    /// Puts an Effects node holding `effects` after a source (`source`: on the channels its cables use, in order;
    /// those cables then leave the Effects node) or in front of the virtual device or an output (on the channels its
    /// cables play; those cables then go into it, and it plays the same channels). Plugins picked onto some channels
    /// keep them. A node wired to nothing gets one on all its channels, unwired or (`wireUnwired`) wired to it. The new
    /// node goes under the holder, named after it; its ID is `effectsNodeID(holder)` unless a node has that one already,
    /// and its cables' IDs are made from it. Returns its ID.
    @discardableResult
    static func insertEffectsNode(for holder: Node, source: Bool, effects: [Effect], wireUnwired: Bool,
                                  nodes: inout [Node], cables: inout [Cable], info: NodeInfo) -> UUID {
        let preferred = effectsNodeID(holder.id)
        let id = nodes.contains { $0.id == preferred } ? UUID() : preferred
        let ports = info.ports(holder)
        // The holder's channels the Effects node carries, in order: Effects channel k is the holder's used[k].
        let wired = source ? cables.filter { $0.from.node == holder.id }.map(\.from.channel)
                           : cables.filter { $0.to.node == holder.id }.map(\.to.channel)
        let all = Array(0..<min(max(source ? ports.outputs : ports.inputs, 1), 64))
        let used = wired.isEmpty ? (wireUnwired ? all : []) : Array(Set(wired).sorted().prefix(64))
        let channels = used.isEmpty ? all : used
        var effects = effects
        for e in effects.indices {
            effects[e].channels = effects[e].channels.flatMap { picked in
                let mapped = picked.compactMap { channels.firstIndex(of: $0) }
                return mapped.isEmpty ? nil : mapped
            }
        }
        var made = Node(id: id, kind: .effects(channels: channels.count), canvas: holder.canvas, effects: effects,
                        name: "\(info.title(holder)) Effects")
        made.x = holder.x
        made.y = holder.y + CanvasMetrics.height(holder, ports) + CanvasMetrics.gap
        nodes.append(made)
        for c in cables.indices {
            if source, cables[c].from.node == holder.id, let k = used.firstIndex(of: cables[c].from.channel) {
                cables[c].from = PortRef(node: id, channel: k)
            } else if !source, cables[c].to.node == holder.id, let k = used.firstIndex(of: cables[c].to.channel) {
                cables[c].to = PortRef(node: id, channel: k)
            }
        }
        for (k, channel) in used.enumerated() {
            let holderPort = PortRef(node: holder.id, channel: channel), port = PortRef(node: id, channel: k)
            cables.append(Cable(id: Mixer.derivedID(id, k), from: source ? holderPort : port, to: source ? port : holderPort))
        }
        return id
    }
}
