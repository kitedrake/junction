import Foundation

/// A node's cables to or from one other node, as the inspector lists them: one row per node at the other end, with the
/// wiring in a few words ("1–8 → 1–8") and one fader for all of them.
public struct ConnectionGroup: Identifiable, Equatable, Sendable {
    /// The node whose cables these are (the one selected), and the node at their other end.
    public let node: UUID
    public let other: UUID
    /// Whether the cables run out of `node` into `other` (else from `other` into `node`).
    public let outgoing: Bool
    /// By source channel, then destination channel.
    public let cables: [Cable]

    public init(node: UUID, other: UUID, outgoing: Bool, cables: [Cable]) {
        self.node = node
        self.other = other
        self.outgoing = outgoing
        self.cables = cables.sorted { ($0.from.channel, $0.to.channel) < ($1.from.channel, $1.to.channel) }
    }

    public var source: UUID { outgoing ? node : other }
    public var target: UUID { outgoing ? other : node }

    /// The same from either end, so a group opened in one node's inspector is open in the other's.
    public var id: String { "\(source)>\(target)" }

    /// `node`'s cables grouped by the node at their other end: the nodes playing into it first, then those it plays
    /// into, each from the top of the canvas down.
    public static func groups(of node: UUID, in graph: Graph) -> [ConnectionGroup] {
        var incoming: [UUID: [Cable]] = [:], outgoing: [UUID: [Cable]] = [:]
        for cable in graph.cables {
            if cable.to.node == node, cable.from.node != node { incoming[cable.from.node, default: []].append(cable) }
            if cable.from.node == node, cable.to.node != node { outgoing[cable.to.node, default: []].append(cable) }
        }
        func ordered(_ cables: [UUID: [Cable]], outgoing: Bool) -> [ConnectionGroup] {
            cables.map { ConnectionGroup(node: node, other: $0.key, outgoing: outgoing, cables: $0.value) }
                .sorted { a, b in
                    let ya = graph.node(a.other)?.y ?? 0, yb = graph.node(b.other)?.y ?? 0
                    return ya != yb ? ya < yb : a.other.uuidString < b.other.uuidString
                }
        }
        return ordered(incoming, outgoing: false) + ordered(outgoing, outgoing: true)
    }

    // MARK: Levels

    public var loudestDB: Double { cables.map(\.gainDB).max() ?? 0 }

    /// Each cable's level when the group's fader moves to `dB`: the loudest cable goes there and the others keep their
    /// distance from it, within the faders' range. A cable already silenced (at the bottom of its fader) stays silent,
    /// unless they all are: then they all move.
    public func levels(movingTo dB: Double) -> [UUID: Double] {
        let loudest = loudestDB, allSilent = loudest <= Gain.floorDB
        var levels: [UUID: Double] = [:]
        for cable in cables {
            if allSilent {
                levels[cable.id] = min(max(dB, Gain.floorDB), Gain.ceilingDB)
            } else if cable.gainDB <= Gain.floorDB {
                levels[cable.id] = Gain.floorDB
            } else {
                levels[cable.id] = min(max(cable.gainDB + dB - loudest, Gain.floorDB), Gain.ceilingDB)
            }
        }
        return levels
    }

    // MARK: Summary

    /// The wiring in a few words, with the channels' names (`sourceLabels`: the source's output channels,
    /// `targetLabels`: the destination's input channels): "1–8 → 1–8" side by side, "1 → L R" one channel to several,
    /// "L R → 1" several into one, "L → R, R → L" for up to three crossed cables, and else just how many there are.
    public func summary(sourceLabels: [String], targetLabels: [String]) -> String {
        let pairs = cables.map { ($0.from.channel, $0.to.channel) }
        let sources = Array(Set(pairs.map(\.0))).sorted(), targets = Array(Set(pairs.map(\.1))).sorted()
        let names = ChannelNames(source: sourceLabels, target: targetLabels, sources: sources, targets: targets)
        let oneToOne = sources.count == pairs.count && targets.count == pairs.count
        let both = "\(names.list(sources, source: true)) → \(names.list(targets, source: false))"
        // Side by side: each channel into its own, in the same order (1–8 → 1–8, 7–8 → L R, 1 3 → 1 3).
        if oneToOne, zip(pairs, pairs.dropFirst()).allSatisfy({ $1.1 > $0.1 }) { return both }
        // One channel into several, or several into one.
        if sources.count == 1 || targets.count == 1 { return both }
        if oneToOne, pairs.count <= 3 {
            return pairs.map { "\(names.name($0.0, source: true)) → \(names.name($0.1, source: false))" }.joined(separator: ", ")
        }
        return "\(cables.count) cables"
    }

    static func consecutive(_ channels: [Int]) -> Bool {
        zip(channels, channels.dropFirst()).allSatisfy { $1 == $0 + 1 }
    }

    /// Channel names for a summary: the given names when the channels involved on that side have different ones, their
    /// numbers otherwise (a device whose first two channels are both called "Voice").
    struct ChannelNames {
        let source: [String], target: [String]
        let numberSources: Bool, numberTargets: Bool

        init(source: [String], target: [String], sources: [Int], targets: [Int]) {
            self.source = source
            self.target = target
            func ambiguous(_ labels: [String], _ channels: [Int]) -> Bool {
                let used = channels.map { $0 < labels.count ? labels[$0] : "\($0 + 1)" }
                return Set(used).count != used.count
            }
            numberSources = ambiguous(source, sources)
            numberTargets = ambiguous(target, targets)
        }

        func name(_ channel: Int, source isSource: Bool) -> String {
            let labels = isSource ? source : target
            if isSource ? numberSources : numberTargets { return "\(channel + 1)" }
            return channel < labels.count ? labels[channel] : "\(channel + 1)"
        }

        /// "1–8" for a run of numbered channels (or of three or more named ones), else their names: "L R", "Chat L, Chat R".
        func list(_ channels: [Int], source isSource: Bool) -> String {
            let names = channels.map { name($0, source: isSource) }
            guard let first = names.first, let last = names.last else { return "" }
            let numbered = zip(channels, names).allSatisfy { "\($0 + 1)" == $1 }
            if channels.count >= (numbered ? 2 : 3), ConnectionGroup.consecutive(channels) { return "\(first)–\(last)" }
            return names.joined(separator: names.allSatisfy { $0.count <= 2 } ? " " : ", ")
        }
    }
}

extension Gain {
    /// Levels from `low` to `high`: "−6.0 to 0 dB", or one level when they are the same.
    public static func rangeText(_ low: Double, _ high: Double) -> String {
        let a = text(low), b = text(high)
        if a == b { return b }
        return (a.hasSuffix(" dB") ? String(a.dropLast(3)) : a) + " to " + b
    }
}

extension Editing {
    /// The inspector's patch grid: connects two channels, or disconnects them when a cable already joins them. A new
    /// cable plays at the level of the loudest cable already between the two nodes (0 dB with none), so adding a channel
    /// to a quieted connection doesn't jump out. Leaves the graph unchanged and returns the problem when it can't connect.
    public static func toggleCable(from: PortRef, to: PortRef, in graph: inout Graph, inventory: Inventory) -> Rules.Problem? {
        if let index = graph.cables.firstIndex(where: { $0.from == from && $0.to == to }) {
            graph.cables.remove(at: index)
            return nil
        }
        if let problem = Rules.check(from: from, to: to, graph: graph, inventory: inventory) { return problem }
        let level = graph.cables.filter { $0.from.node == from.node && $0.to.node == to.node }.map(\.gainDB).max() ?? 0
        graph.cables.append(Cable(from: from, to: to, gainDB: level))
        return nil
    }
}
