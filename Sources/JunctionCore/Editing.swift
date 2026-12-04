import Foundation
import Observation

// Canvas editing that doesn't depend on the window: what is selected, copying and pasting nodes with their cables,
// removing a selection, tidying a canvas, and undo and redo of every edit.

/// What is selected on the shown canvas: one node, several nodes, one cable or several cables.
public enum CanvasSelection: Hashable, Sendable {
    case node(UUID)
    /// Two or more nodes (a drag box, or ⇧- or ⌘-clicks).
    case nodes(Set<UUID>)
    case cable(UUID)
    /// Two or more cables (⇧- or ⌘-clicks, or a drag box over cables only).
    case cables(Set<UUID>)

    /// One node as `.node`, several as `.nodes`, none as nil.
    public static func of(_ nodes: Set<UUID>) -> CanvasSelection? {
        switch nodes.count {
        case 0: nil
        case 1: .node(nodes.first!)
        default: .nodes(nodes)
        }
    }

    /// One cable as `.cable`, several as `.cables`, none as nil.
    public static func of(cables: Set<UUID>) -> CanvasSelection? {
        switch cables.count {
        case 0: nil
        case 1: .cable(cables.first!)
        default: .cables(cables)
        }
    }

    /// The selected nodes (none for cables).
    public var nodeIDs: Set<UUID> {
        switch self {
        case .node(let id): [id]
        case .nodes(let ids): ids
        case .cable, .cables: []
        }
    }

    /// The selected cables (none for nodes).
    public var cableIDs: Set<UUID> {
        switch self {
        case .cable(let id): [id]
        case .cables(let ids): ids
        case .node, .nodes: []
        }
    }

    public func contains(node id: UUID) -> Bool { nodeIDs.contains(id) }

    public func contains(cable id: UUID) -> Bool { cableIDs.contains(id) }

    /// ⇧- or ⌘-click on a node: adds it to the selection, or takes it out if it was in. Selected cables are replaced.
    public static func toggling(_ node: UUID, in selection: CanvasSelection?) -> CanvasSelection? {
        var ids = selection?.nodeIDs ?? []
        if ids.remove(node) == nil { ids.insert(node) }
        return of(ids)
    }

    /// ⇧- or ⌘-click on a cable: adds it to the selected cables, or takes it out if it was in. Selected nodes are
    /// replaced.
    public static func toggling(cable: UUID, in selection: CanvasSelection?) -> CanvasSelection? {
        var ids = selection?.cableIDs ?? []
        if ids.remove(cable) == nil { ids.insert(cable) }
        return of(cables: ids)
    }

    /// A drag box: the nodes it touches or, when it touches none, the cables it crosses. `selection` is what they are
    /// added to (⇧ held; nil otherwise): nodes join selected nodes, cables join selected cables, and a box of cables
    /// leaves selected nodes as they are.
    public static func boxed(_ nodes: Set<UUID>, cables: Set<UUID> = [], extending selection: CanvasSelection?) -> CanvasSelection? {
        if !nodes.isEmpty { return of(nodes.union(selection?.nodeIDs ?? [])) }
        if !cables.isEmpty, selection?.nodeIDs.isEmpty ?? true { return of(cables: cables.union(selection?.cableIDs ?? [])) }
        return selection
    }

    /// The same selection without the nodes and cables that are gone from `graph`.
    public func pruned(to graph: Graph) -> CanvasSelection? {
        switch self {
        case .cable, .cables:
            let cables = Set(graph.cables.map(\.id))
            return CanvasSelection.of(cables: cableIDs.filter(cables.contains))
        default: return CanvasSelection.of(nodeIDs.filter { graph.node($0) != nil })
        }
    }
}

/// Node geometry on a canvas, shared by the window (drawing, hit-testing) and by tidying up.
public enum CanvasMetrics {
    public static let nodeWidth = 236.0
    public static let header = 54.0
    public static let row = 24.0
    public static let topPadding = 6.0
    public static let bottomPadding = 10.0
    /// The row of effect labels under the channels, on nodes that have effects.
    public static let effectsRow = 24.0
    /// The Calibration line under a calibration node's channels.
    public static let calibrationRow = 24.0
    /// Space left between nodes stacked in a column.
    public static let gap = 30.0
    /// Where the first node of a column starts.
    public static let top = 40.0

    public static func rows(_ ports: PortCounts) -> Int { max(1, max(ports.inputs, ports.outputs)) }

    public static func height(_ node: Node, _ ports: PortCounts) -> Double {
        header + topPadding + Double(rows(ports)) * row + bottomPadding + (node.isCalibration ? calibrationRow : 0)
            + (node.effects.isEmpty ? 0 : effectsRow)
    }

    public static func frame(_ node: Node, _ ports: PortCounts) -> CGRect {
        CGRect(x: node.x, y: node.y, width: nodeWidth, height: height(node, ports))
    }
}

/// Nodes and the cables between them, copied off a canvas. The canvas's own virtual device is never copied: cables
/// into or out of it are kept, and plug into the device of the canvas they are pasted onto.
public struct Clipboard: Codable, Equatable, Sendable {
    public var nodes: [Node]
    public var cables: [Cable]
    /// The device node the cables to and from the canvas's device used.
    public var device: UUID?

    public static let pasteboardType = "com.kitedrake.junction.nodes"

    public init(nodes: [Node], cables: [Cable], device: UUID?) {
        self.nodes = nodes
        self.cables = cables
        self.device = device
    }
}

public enum Editing {
    /// How far each paste moves from nodes that are already in the same place.
    public static let pasteStep = 30.0

    /// Whether a node is the virtual device its canvas stands for (it can't be copied or removed from the canvas).
    public static func isDeviceNode(_ node: Node) -> Bool {
        if case .virtualDevice = node.kind { return true }
        return false
    }

    /// Copies the selected nodes (their canvas's virtual device left out) with the cables between them and to or from
    /// that device. Nil when nothing copyable is selected.
    public static func copy(_ ids: Set<UUID>, from graph: Graph) -> Clipboard? {
        let nodes = graph.nodes.filter { ids.contains($0.id) && !isDeviceNode($0) }
        guard let canvas = nodes.first?.canvas else { return nil }
        let picked = nodes.filter { $0.canvas == canvas }
        let device = graph.deviceNode(canvas)?.id
        let kept = Set(picked.map(\.id)).union(device.map { [$0] } ?? [])
        let cables = graph.cables.filter { kept.contains($0.from.node) && kept.contains($0.to.node) }
        return Clipboard(nodes: picked, cables: cables, device: device)
    }

    /// Pastes onto a canvas: every node and cable gets a new ID, cables to the copied device go to this canvas's
    /// device, and cables that Rules.check refuses here (a missing channel, a loop) are dropped. A pasted calibration
    /// node plays the same calibration as the copied one. The nodes move down
    /// and right while they would land exactly on nodes already there. Returns the new nodes' IDs.
    @discardableResult
    public static func paste(_ clipboard: Clipboard, into graph: inout Graph, canvas: UUID, inventory: Inventory) -> Set<UUID> {
        guard let device = graph.deviceNode(canvas), !clipboard.nodes.isEmpty else { return [] }
        let existing = graph.nodes(on: canvas)
        func occupied(_ offset: Double) -> Bool {
            clipboard.nodes.contains { node in
                existing.contains { abs($0.x - (node.x + offset)) < 1 && abs($0.y - (node.y + offset)) < 1 }
            }
        }
        var offset = 0.0
        while occupied(offset) { offset += pasteStep }
        var ids: [UUID: UUID] = [:]
        if let copied = clipboard.device { ids[copied] = device.id }
        // A calibration deleted since it was copied isn't pasted.
        for node in clipboard.nodes where node.calibrationID.map({ graph.calibration($0) != nil }) ?? true {
            var copy = node
            copy.id = UUID()
            copy.canvas = canvas
            copy.x = max(0, node.x + offset)
            copy.y = max(0, node.y + offset)
            for index in copy.effects.indices { copy.effects[index].id = UUID() }  // its own units, not the original's
            ids[node.id] = copy.id
            graph.nodes.append(copy)
        }
        for cable in clipboard.cables {
            guard let from = ids[cable.from.node], let to = ids[cable.to.node] else { continue }
            let pasted = Cable(from: PortRef(node: from, channel: cable.from.channel),
                               to: PortRef(node: to, channel: cable.to.channel), gainDB: cable.gainDB)
            guard Rules.check(from: pasted.from, to: pasted.to, graph: graph, inventory: inventory) == nil else { continue }
            graph.cables.append(pasted)
        }
        // Copied by a Junction before schema 12: a node's own effects go into an Effects node of their own.
        let held = Set(clipboard.nodes.filter { !$0.effects.isEmpty && !$0.isProcessing }.compactMap { ids[$0.id] })
        var made = Set<UUID>()
        if !held.isEmpty {
            _ = Graph.movingEffectsToNodes(&graph.nodes, &graph.cables, info: NodeInfo(graph: graph, inventory: inventory),
                                           only: held)
            made = Set(held.map(Graph.effectsNodeID).filter { graph.node($0) != nil })
        }
        return Set(clipboard.nodes.compactMap { ids[$0.id] }).union(made)
    }

    /// Removes the selected nodes and their cables, with their MIDI mappings; a canvas's virtual device stays (deleting
    /// it is a separate, confirmed step). The device channels that went into a calibration node go straight to the
    /// outputs it played. Returns whether anything went.
    @discardableResult
    public static func remove(_ ids: Set<UUID>, from graph: inout Graph) -> Bool {
        let gone = Set(graph.nodes.filter { ids.contains($0.id) && !isDeviceNode($0) }.map(\.id))
        guard !gone.isEmpty else { return false }
        graph.cables = Graph.bridging(Set(graph.nodes.filter { gone.contains($0.id) && $0.isProcessing }.map(\.id)),
                                      graph.cables, levels: graph.processingLevels)
        graph.nodes.removeAll { gone.contains($0.id) }
        graph.cables.removeAll { gone.contains($0.from.node) || gone.contains($0.to.node) }
        graph.pruneMIDI()
        return true
    }

    /// Puts a node onto a cable it was dropped on. The cable stands for its whole run: every cable between the same two
    /// nodes (a stereo pair). Where Rules.check allows each half, the node goes into the run's path (A → node → B, the
    /// run removed). Otherwise it joins the run on the device's side: a node dropped on cables into the device feeds
    /// the same device channels, one dropped on cables out of it plays the same channels. Cables that are already
    /// there are skipped; any other refusal (a missing side, a feedback loop) leaves the graph unchanged and is
    /// returned. A calibration goes onto a cable from the virtual device to an output only, taking the output channel
    /// the cable plays and the other one of its pair (see `spliceCalibration`); an Effects node goes into the run's
    /// path on as many channels as the run has (see `spliceEffects`).
    @discardableResult
    public static func insert(_ node: UUID, onto cable: UUID, graph: inout Graph, inventory: Inventory) -> Rules.Problem? {
        guard let hit = graph.cables.first(where: { $0.id == cable }), let dropped = graph.node(node),
              let canvas = dropped.canvas, graph.node(hit.from.node)?.canvas == canvas
        else { return .noSuchPort }
        let a = hit.from.node, b = hit.to.node
        if node == a || node == b { return .alreadyConnected }
        if dropped.isEffects {
            return spliceEffects(node, onto: graph.cables.filter { $0.from.node == a && $0.to.node == b }, graph: &graph,
                                 inventory: inventory)
        }
        if dropped.isCalibration {
            guard a == graph.deviceNode(canvas)?.id,
                  let group = calibrationGroups(b, graph: graph).first(where: { $0.contains(hit.to.channel) })
            else { return .calibrationPlacement }
            return spliceCalibration(node, into: b, channels: group, graph: &graph, inventory: inventory)
        }
        let run = graph.cables.filter { $0.from.node == a && $0.to.node == b }
        let ports = NodeInfo(graph: graph, inventory: inventory).ports(dropped)

        /// Adds cables one at a time, each checked against the ones before; all or nothing.
        func adding(_ pairs: [(from: PortRef, to: PortRef, gainDB: Double)], to start: Graph) -> (Graph?, Rules.Problem?) {
            var working = start
            var added = false
            for pair in pairs {
                switch Rules.check(from: pair.from, to: pair.to, graph: working, inventory: inventory) {
                case nil:
                    working.cables.append(Cable(from: pair.from, to: pair.to, gainDB: pair.gainDB))
                    added = true
                case .alreadyConnected?: continue
                case let problem?: return (nil, problem)
                }
            }
            return added ? (working, nil) : (nil, .alreadyConnected)
        }

        // Into the path: A → node → B, with the run's levels kept on the first half.
        var spliceProblem: Rules.Problem = .noSuchPort
        if ports.inputs > 0, ports.outputs > 0 {
            var without = graph
            without.cables.removeAll { run.map(\.id).contains($0.id) }
            var pairs: [(from: PortRef, to: PortRef, gainDB: Double)] = []
            for cable in run {
                let input = min(cable.to.channel, ports.inputs - 1), output = min(cable.to.channel, ports.outputs - 1)
                pairs.append((cable.from, PortRef(node: node, channel: input), cable.gainDB))
                pairs.append((PortRef(node: node, channel: output), cable.to, 0))
            }
            let (spliced, problem) = adding(pairs, to: without)
            if let spliced {
                graph = spliced
                return nil
            }
            spliceProblem = problem ?? .noSuchPort
        }

        // Alongside, on the device's side of the run.
        guard let device = graph.deviceNode(canvas)?.id, a == device || b == device else { return spliceProblem }
        var pairs: [(from: PortRef, to: PortRef, gainDB: Double)] = []
        if b == device {
            guard ports.outputs > 0 else { return .noSuchPort }
            pairs = run.map { (PortRef(node: node, channel: min($0.from.channel, ports.outputs - 1)), $0.to, 0) }
        } else {
            guard ports.inputs > 0 else { return .noSuchPort }
            pairs = run.map { ($0.from, PortRef(node: node, channel: min($0.to.channel, ports.inputs - 1)), 0) }
        }
        let (joined, problem) = adding(pairs, to: graph)
        guard let joined else { return problem }
        graph = joined
        return nil
    }

    // MARK: Effects nodes

    /// Adds an effect: to an Effects node's own chain, or for a source, the virtual device or an output, to the
    /// Effects node attached to it (`Graph.attachedEffects`), put in first when there is none (see `attachEffects`).
    /// Returns the Effects node it went into (nil for a calibration node, or a node that isn't there).
    @discardableResult
    public static func addEffect(_ effect: Effect, to id: UUID, graph: inout Graph, inventory: Inventory) -> UUID? {
        guard let node = graph.node(id), !node.isCalibration else { return nil }
        guard let target = node.isEffects ? id : graph.attachedEffects(of: id)?.id
                ?? attachEffects(to: id, graph: &graph, inventory: inventory),
              let index = graph.nodes.firstIndex(where: { $0.id == target }) else { return nil }
        // One wired to nothing gets the node it was made for (see `Graph.attachedEffects`).
        if !graph.cables.contains(where: { $0.from.node == target || $0.to.node == target }),
           !graph.cables.contains(where: { $0.from.node == id || $0.to.node == id }) {
            wireUnwired(target, to: id, graph: &graph, inventory: inventory)
        }
        graph.nodes[index].effects.append(effect)
        return target
    }

    /// Puts an empty Effects node after a source, on the channels its cables use (they then leave the Effects node),
    /// or in front of the virtual device or an output, on the channels its cables play (they then go into it); a node
    /// wired to nothing gets one wired to all its channels. It goes beside the node, toward the device, where there is
    /// room. Returns its ID.
    @discardableResult
    public static func attachEffects(to id: UUID, graph: inout Graph, inventory: Inventory) -> UUID? {
        guard let holder = graph.node(id), !holder.isProcessing, let canvas = holder.canvas,
              let device = graph.deviceNode(canvas) else { return nil }
        let info = NodeInfo(graph: graph, inventory: inventory)
        let source = Graph.feedsDevice(holder, device: device.id, cables: graph.cables, info: info)
        let made = Graph.insertEffectsNode(for: holder, source: source, effects: [], wireUnwired: true,
                                           nodes: &graph.nodes, cables: &graph.cables, info: info)
        place(made, beside: holder, source: source, graph: &graph, inventory: inventory)
        return made
    }

    /// Wires an unwired Effects node to a node wired to nothing: after it on all its channels for a source, in front of
    /// it otherwise (as many channels as both have).
    private static func wireUnwired(_ effects: UUID, to id: UUID, graph: inout Graph, inventory: Inventory) {
        guard let holder = graph.node(id), let node = graph.node(effects), let canvas = holder.canvas else { return }
        let info = NodeInfo(graph: graph, inventory: inventory)
        let source = Graph.feedsDevice(holder, device: graph.deviceNode(canvas)?.id, cables: graph.cables, info: info)
        let count = min(source ? info.ports(holder).outputs : info.ports(holder).inputs, info.ports(node).inputs)
        for k in 0..<max(count, 0) {
            let holderPort = PortRef(node: id, channel: k), port = PortRef(node: effects, channel: k)
            graph.cables.append(Cable(id: Mixer.derivedID(effects, k), from: source ? holderPort : port,
                                      to: source ? port : holderPort))
        }
    }

    /// Moves a new node next to another, one column toward the device (right of a source, left of an output) when the
    /// gap there is wide enough, else just under it (under the device, for the device's own); then down until it
    /// overlaps nothing.
    static func place(_ id: UUID, beside other: Node, source: Bool, graph: inout Graph, inventory: Inventory) {
        guard let index = graph.nodes.firstIndex(where: { $0.id == id }), let canvas = other.canvas,
              let device = graph.deviceNode(canvas) else { return }
        let info = NodeInfo(graph: graph, inventory: inventory)
        let step = CanvasColumn.device - CanvasColumn.sources
        var x = other.x, y = other.y + CanvasMetrics.height(other, info.ports(other)) + CanvasMetrics.gap
        if other.id != device.id {
            if source, device.x - other.x >= 2 * step { (x, y) = (other.x + step, other.y) }
            if !source, other.x - device.x >= 2 * step { (x, y) = (other.x - step, other.y) }
        }
        let node = graph.nodes[index]
        let others = graph.nodes(on: canvas).filter { $0.id != id }.map { CanvasMetrics.frame($0, info.ports($0)) }
        func frame(_ y: Double) -> CGRect {
            var moved = node
            moved.x = x
            moved.y = y
            return CanvasMetrics.frame(moved, info.ports(moved))
        }
        while let hit = others.first(where: { $0.intersects(frame(y)) }) { y = hit.maxY + CanvasMetrics.gap }
        graph.nodes[index].x = x
        graph.nodes[index].y = y
    }

    /// Puts an unwired Effects node onto the run of cables between two nodes (`run`, all from one node to another).
    /// On the sources' side its channels are the run's channels where it starts, in order: what they carried now goes
    /// through it, and the run's cables leave it with their levels. On the outputs' side its channels are those the
    /// run plays: the run's cables go into it, and it plays them out. Its channel count becomes the run's.
    static func spliceEffects(_ id: UUID, onto run: [Cable], graph: inout Graph, inventory: Inventory) -> Rules.Problem? {
        guard let first = run.first, let index = graph.nodes.firstIndex(where: { $0.id == id }),
              let canvas = graph.nodes[index].canvas, let device = graph.deviceNode(canvas)?.id else { return .noSuchPort }
        guard !graph.cables.contains(where: { $0.from.node == id || $0.to.node == id }) else { return .alreadyConnected }
        let a = first.from.node
        let outputSide = a == device || graph.side(of: a).contains(.output)
        let channels = Array(Set(run.map { outputSide ? $0.to.channel : $0.from.channel }).sorted())
        guard Node.effectsChannelRange.contains(channels.count) else { return .noSuchPort }
        var working = graph
        working.nodes[index].kind = .effects(channels: channels.count)
        let ids = Set(run.map(\.id))
        for c in working.cables.indices where ids.contains(working.cables[c].id) {
            let cable = working.cables[c]
            if outputSide {
                working.cables[c].to = PortRef(node: id, channel: channels.firstIndex(of: cable.to.channel)!)
            } else {
                working.cables[c].from = PortRef(node: id, channel: channels.firstIndex(of: cable.from.channel)!)
            }
        }
        for (k, channel) in channels.enumerated() {
            let end = PortRef(node: outputSide ? first.to.node : a, channel: channel), port = PortRef(node: id, channel: k)
            working.cables.append(Cable(from: outputSide ? port : end, to: outputSide ? end : port))
        }
        let byID = Dictionary(working.nodes(on: canvas).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let problem = Rules.shapeProblem(working.cables(on: canvas), nodes: byID, device: device) { return problem }
        graph = working
        return nil
    }

    /// The nodes on a canvas whose frames touch a rectangle (a drag box).
    public static func nodes(in rect: CGRect, canvas: UUID, graph: Graph, inventory: Inventory) -> Set<UUID> {
        let info = NodeInfo(graph: graph, inventory: inventory)
        return Set(graph.nodes(on: canvas).filter { CanvasMetrics.frame($0, info.ports($0)).intersects(rect) }.map(\.id))
    }

    /// The cables on a canvas that cross a drag box.
    public static func cables(in rect: CGRect, canvas: UUID, graph: Graph) -> Set<UUID> {
        Set(graph.cables(on: canvas).filter { cable in
            CanvasGeometry.ends(of: cable, in: graph).map { CanvasGeometry.cable(from: $0.0, to: $0.1, crosses: rect) } ?? false
        }.map(\.id))
    }

    /// Tidy Up, in columns as the sound flows: sources (what feeds the device, or unwired nodes that only provide
    /// audio) on the left, then the Effects nodes between them and the virtual device (the ones nearest the device
    /// last), the device, the Effects and calibration nodes after it (nearest first), and the outputs on the right.
    /// Unwired Effects nodes go just before the device, unwired calibrations just after it. Each column keeps its
    /// top-to-bottom order and its nodes sit one under the other, so nothing overlaps.
    public static func tidyUp(_ graph: inout Graph, canvas: UUID, inventory: Inventory) {
        guard let device = graph.deviceNode(canvas) else { return }
        let info = NodeInfo(graph: graph, inventory: inventory)
        let nodes = graph.nodes(on: canvas), cables = graph.cables(on: canvas)
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var into: [UUID: Set<UUID>] = [:], out: [UUID: Set<UUID>] = [:]
        for cable in cables {
            into[cable.to.node, default: []].insert(cable.from.node)
            out[cable.from.node, default: []].insert(cable.to.node)
        }
        /// How many processing nodes from here to the device (toward it) or from the device to here, the longest way.
        func depth(_ id: UUID, towardDevice: Bool, _ seen: Set<UUID>) -> Int {
            var best = 1
            for other in (towardDevice ? out[id] : into[id]) ?? [] where byID[other]?.isProcessing == true
                && !seen.contains(other) {
                best = max(best, 1 + depth(other, towardDevice: towardDevice, seen.union([other])))
            }
            return best
        }
        var sources: [Node] = [], outputs: [Node] = []
        var before: [Int: [Node]] = [:], after: [Int: [Node]] = [:]
        for node in nodes where node.id != device.id {
            if node.isProcessing {
                let sides = Rules.sides(of: node.id, cables: cables, nodes: byID, device: device.id).sides
                if sides.contains(.source) || (sides.isEmpty && node.isEffects) {
                    before[depth(node.id, towardDevice: true, [node.id]), default: []].append(node)
                } else {
                    after[depth(node.id, towardDevice: false, [node.id]), default: []].append(node)
                }
                continue
            }
            let feeds = cables.contains { $0.from.node == node.id && $0.to.node == device.id }
                || (out[node.id] ?? []).contains { byID[$0]?.isProcessing == true && into[node.id] == nil }
            let plays = into[node.id] != nil
            let ports = info.ports(node)
            if feeds || (!plays && ports.inputs == 0 && ports.outputs > 0) { sources.append(node) } else { outputs.append(node) }
        }
        var positions: [UUID: (Double, Double)] = [:]
        func stack(_ column: [Node], x: Double) -> Double {
            var y = CanvasMetrics.top
            for node in column.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
                positions[node.id] = (x, y)
                y += CanvasMetrics.height(node, info.ports(node)) + CanvasMetrics.gap
            }
            return y - CanvasMetrics.gap - CanvasMetrics.top
        }
        let step = CanvasColumn.device - CanvasColumn.sources
        func x(_ column: Int) -> Double { CanvasColumn.sources + Double(column) * step }
        let deepestBefore = before.keys.max() ?? 0, deepestAfter = after.keys.max() ?? 0
        var tallest = stack(sources, x: x(0))
        for (depth, column) in before { tallest = max(tallest, stack(column, x: x(1 + deepestBefore - depth))) }
        let deviceColumn = deepestBefore + 1
        for (depth, column) in after { tallest = max(tallest, stack(column, x: x(deviceColumn + depth))) }
        tallest = max(tallest, stack(outputs, x: x(deviceColumn + deepestAfter + 1)))
        let deviceHeight = CanvasMetrics.height(device, info.ports(device))
        positions[device.id] = (x(deviceColumn), CanvasMetrics.top + max(0, (tallest - deviceHeight) / 2).rounded())
        for index in graph.nodes.indices {
            guard let (x, y) = positions[graph.nodes[index].id] else { continue }
            graph.nodes[index].x = x
            graph.nodes[index].y = y
        }
    }
}

/// Undo and redo for the graph. Every edit runs through `perform`, which registers the graph as it was with an
/// `UndoManager`; undoing puts that graph back and registers the one it replaced for redo.
///
/// A stream of edits with the same coalescing key (a node being dragged, a fader moving) makes one undo step, until
/// `endCoalescing` is called or `coalescingWindow` passes without an edit.
public final class EditHistory {
    public let undoManager = UndoManager()
    public static let coalescingWindow: TimeInterval = 1.5
    private let read: () -> Graph
    private let write: (Graph) -> Void
    private var lastKey: String?
    private var lastTime = Date.distantPast

    /// `read` gives the current graph; `write` replaces it (on undo and redo).
    public init(read: @escaping () -> Graph, write: @escaping (Graph) -> Void) {
        self.read = read
        self.write = write
        undoManager.groupsByEvent = false
        undoManager.levelsOfUndo = 200
    }

    /// Applies an edit. Nothing is registered when it changes nothing. Returns whether the graph changed.
    @discardableResult
    public func perform(_ name: String, coalescing key: String? = nil, now: Date = Date(), _ change: (inout Graph) -> Void) -> Bool {
        let before = read()
        var after = before
        change(&after)
        guard after != before else { return false }
        if key == nil || key != lastKey || now.timeIntervalSince(lastTime) > Self.coalescingWindow || !undoManager.canUndo {
            register(name, restoring: before)
        }
        lastKey = key
        lastTime = now
        write(after)
        return true
    }

    /// The next edit starts a new undo step even if it has the same key (a drag or a fader let go).
    public func endCoalescing() { lastKey = nil }

    public var canUndo: Bool { undoManager.canUndo }
    public var canRedo: Bool { undoManager.canRedo }
    public var undoName: String { undoManager.undoActionName }
    public var redoName: String { undoManager.redoActionName }

    public func undo() {
        guard canUndo else { return }
        lastKey = nil
        undoManager.undo()
    }

    public func redo() {
        guard canRedo else { return }
        lastKey = nil
        undoManager.redo()
    }

    /// Forgets every step (a different graph was loaded).
    public func clear() {
        undoManager.removeAllActions()
        lastKey = nil
    }

    private func register(_ name: String, restoring graph: Graph) {
        // While undoing or redoing the manager has a group open already (for the opposite stack).
        let grouping = !undoManager.isUndoing && !undoManager.isRedoing
        if grouping { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { history in
            let current = history.read()
            history.register(name, restoring: current)
            history.write(graph)
        }
        undoManager.setActionName(name)
        if grouping { undoManager.endUndoGrouping() }
    }
}

/// Fader moves not written to the graph yet: while a fader moves, the app plays and shows its value at once and writes
/// the graph only when it is let go, because changing the graph redraws most of the window. Keeps the latest move of
/// each fader, in the order the faders started moving.
public struct FaderMoves {
    public struct Move {
        /// Which fader (a second move of the same fader replaces the first).
        public let key: String
        /// The undo step's name.
        public let name: String
        /// A move from a MIDI controller isn't an undo step: the controller still shows where it is.
        public let undoable: Bool
        public let change: (inout Graph) -> Void
    }

    public private(set) var moves: [Move] = []

    public init() {}

    public var isEmpty: Bool { moves.isEmpty }

    public mutating func record(_ key: String, _ name: String, undoable: Bool = true, _ change: @escaping (inout Graph) -> Void) {
        let move = Move(key: key, name: name, undoable: undoable, change: change)
        if let index = moves.firstIndex(where: { $0.key == key }) {
            moves[index] = move
        } else {
            moves.append(move)
        }
    }

    /// The graph as it is heard: `graph` with every move.
    public func applied(to graph: Graph) -> Graph {
        var heard = graph
        for move in moves { move.change(&heard) }
        return heard
    }

    /// Hands over the moves to write them to the graph, and forgets them.
    public mutating func take() -> [Move] {
        defer { moves = [] }
        return moves
    }
}

/// Nodes being dragged on the canvas: where they started and how far they have moved. Observed on its own, so a drag
/// redraws the nodes' places and the cables, not the rest of the window; the graph gets the new places when the drag
/// ends (the app's `dragNodes`).
@MainActor @Observable
public final class NodeDrag {
    public private(set) var origins: [UUID: CGPoint] = [:]
    public private(set) var offset = CGSize.zero

    public init() {}

    public func move(from origins: [UUID: CGPoint], by offset: CGSize) {
        if origins != self.origins { self.origins = origins }
        self.offset = offset
    }

    public func end() {
        origins = [:]
        offset = .zero
    }

    /// Where the drag puts each node: never left of or above the canvas's corner, as `AppModel.moveNodes` does.
    public var positions: [UUID: CGPoint] { origins.mapValues(place) }

    /// The graph as it shows: the dragged nodes at their dragged places.
    public func moved(_ graph: Graph) -> Graph {
        var shown = graph
        for index in shown.nodes.indices where origins[shown.nodes[index].id] != nil {
            shown.nodes[index] = placed(shown.nodes[index])
        }
        return shown
    }

    /// The node as it shows: at its dragged place while it moves.
    public func placed(_ node: Node) -> Node {
        guard let origin = origins[node.id] else { return node }
        let point = place(origin)
        var moved = node
        moved.x = point.x
        moved.y = point.y
        return moved
    }

    private func place(_ origin: CGPoint) -> CGPoint {
        CGPoint(x: max(0, origin.x + offset.width), y: max(0, origin.y + offset.height))
    }
}
