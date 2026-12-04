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
