import Foundation

// Turns the graph into what the router builds. Every node that receives cables (a "sink") becomes one private
// aggregate device: the sink's device first (it is the clock), then every source device, then one process tap per
// app/system-audio source. Core Audio keeps the clocks in step (drift compensation), so the render callback only
// copies channels with gains; devices in the sink's clock domain (Junction's own devices share one) need none. A
// source device at another nominal sample rate stays out of the aggregate when the sink's conversion is Automatic:
// it runs on its own IOProc and the kernel converts it to the sink's rate. An "<app> through <device>" source reads
// the driver's per-app ring for that app (see Capture.swift) and is converted the same way, after the converted
// devices. Each source gets a slot of lanes (one per channel its cables use) after all of those channels: routes read
// the lanes. Each Effects or calibration node on the way into the sink becomes a bus (a sub-mix of what is wired into
// it, processed by its chain, see `BusPlan`): routes mix into buses and read them, the sink's own routes last. Only
// Effects nodes hold effects (schema 12), so the slots' and the sink's own chains stay empty. Effects aren't part of a
// sink's structure: changing them swaps a chain.

public struct RoutingPlan: Equatable, Sendable {
    public var sinks: [SinkPlan] = []
    /// Problems to show on nodes (not available, sample-rate mismatch, would feed back…).
    public var issues: [UUID: [String]] = [:]
    /// Cables that exist but carry nothing right now.
    public var idleCables: Set<UUID> = []
    /// Device nodes whose audio is converted to or from another sample rate.
    public var conversions: [UUID: ConversionNote] = [:]

    public init() {}

    mutating func note(_ node: UUID, _ message: String) {
        if !(issues[node] ?? []).contains(message) { issues[node, default: []].append(message) }
    }

    /// The sinks that use any of these devices: as their output, as a source in their aggregate or converted to their
    /// rate.
    public func sinks(using uids: Set<String>) -> Set<UUID> {
        Set(sinks.filter { sink in
            uids.contains(sink.sinkUID) || (sink.subDevices + sink.converted).contains { uids.contains($0.uid) }
        }.map(\.sinkNode))
    }
}

public struct SinkPlan: Equatable, Sendable, Identifiable {
    public var sinkNode: UUID
    public var name: String
    public var sinkUID: String
    public var sinkOutputChannels: Int
    public var subDevices: [SubDevice]
    public var taps: [TapPlan]
    public var routes: [Route]
    public var masterGain: Float
    /// IO buffer size to ask for, in frames (nil: macOS's default).
    public var bufferFrames: Int? = nil
    /// Input channels the aggregate should have: all sub-devices' inputs, then each tap's (see `TapPlan.channels`).
    public var inputChannels: Int
    /// Output channels the aggregate should have: the sink's first, then other sub-devices' outputs.
    public var outputChannels: Int
    /// Source devices running at another rate, converted to the sink's: they stay out of the aggregate and their
    /// channels follow its inputs (route inputs from `inputChannels` on), one device after another.
    public var converted: [SubDevice] = []
    /// Apps captured through a virtual device: their channels follow the converted devices', one after another.
    public var captures: [CapturePlan] = []
    /// One per source node, in the order of its first cable: the lanes routes read (from `laneBase` on), each carrying
    /// one input channel, and the effects that process them before the mix (none from the planner: effects live in
    /// Effects nodes, which are buses; the router runs any it is given).
    public var slots: [EffectSlot] = []
    /// After the mix: a chain for the whole sink (none from the planner, as for `slots`).
    public var effects: [Effect] = []
    /// The Effects and calibration nodes the sink plays through, each before the ones that read it. Their lanes follow
    /// the slots' (from `busBase` on).
    public var buses: [BusPlan] = []

    /// The first lane: after the aggregate's inputs, the converted devices' and the captures' channels.
    public var laneBase: Int {
        inputChannels + converted.reduce(0) { $0 + $1.inputChannels } + captures.reduce(0) { $0 + $1.channels }
    }

    /// The first bus lane: after the slots' lanes.
    public var busBase: Int { laneBase + slots.reduce(0) { $0 + $1.inputs.count } }

    /// Where each bus's lanes start, counted from `busBase`.
    public var busFirst: [Int] {
        var first: [Int] = [], total = 0
        for bus in buses {
            first.append(total)
            total += bus.channels
        }
        return first
    }

    /// Where a route plays in the renderer: a sink channel, or after them, a bus lane.
    public func destination(_ route: Route) -> Int {
        guard let bus = route.bus, bus < buses.count else { return route.output }
        return sinkOutputChannels + busFirst[bus] + route.output
    }

    /// Every effect in the sink's chains.
    public var allEffects: [Effect] { slots.flatMap(\.effects) + buses.flatMap(\.effects) + effects }

    public var id: UUID { sinkNode }

    /// The sink's nominal sample rate: the aggregate's, and what converted devices are converted to.
    public var sampleRate: Double { subDevices.first?.sampleRate ?? 0 }

    /// Everything that needs a rebuild when it changes (gains don't), including which devices are converted.
    public var structureKey: String {
        func key(_ devices: [SubDevice]) -> String {
            devices.map { "\($0.uid):\($0.inputChannels):\($0.outputChannels)@\($0.sampleRate)\($0.sameClock ? "=" : "~")" }
                .joined(separator: ",")
        }
        let tapKeys = taps.map {
            "\($0.node.uuidString):\($0.mode):\($0.mutesOriginal):\($0.leavesOutPlayersOf):\($0.leavesOutRecordersOf):\($0.devices)"
        }.joined(separator: ",")
        let routeKeys = routes.map {
            "\($0.fromBus.map { "b\($0)." } ?? "")\($0.input)>\($0.bus.map { "b\($0)." } ?? "")\($0.output)"
        }.joined(separator: ",")
        let captureKeys = captures.map(\.key).joined(separator: ",")
        let slotKeys = slots.map { $0.inputs.map(String.init).joined(separator: "+") }.joined(separator: ",")
        var key = "\(sinkUID)|\(key(subDevices))|\(tapKeys)|\(routeKeys)|\(bufferFrames ?? 0)|converted:\(key(converted))|captures:\(captureKeys)|slots:\(slotKeys)"
        if !buses.isEmpty { key += "|buses:" + buses.map { "\($0.node.uuidString):\($0.channels)" }.joined(separator: ",") }
        return key
    }
}

/// A source's lanes in a sink and the effects on them.
public struct EffectSlot: Equatable, Sendable {
    public var node: UUID
    /// The input channel each lane carries (the source's channels its cables use, in order).
    public var inputs: [Int]
    public var effects: [Effect]
}

/// An Effects or calibration node in a sink: a sub-mix of what is wired into it, processed by its chain (an Effects
/// node's effects, a calibration's correction), which routes read on.
public struct BusPlan: Equatable, Sendable {
    public var node: UUID
    public var name: String
    public var channels: Int
    public var effects: [Effect]
    /// Its channels that cables play into, for plugins that don't take them all.
    public var used: [Int]
}

/// One app's audio read from the driver's per-app rings of one virtual device.
public struct CapturePlan: Equatable, Sendable {
    public var node: UUID
    public var name: String
    /// The virtual device the app plays into (its UID, not its companion's).
    public var deviceUID: String
    public var sampleRate: Double
    public var channels: Int
    /// The app's processes playing into it right now: a change rebuilds the sink.
    public var clients: [CaptureClientRef]
    /// The sink runs on the driver's clock too (it is one of Junction's devices): converted at the exact ratio.
    public var sameClock: Bool

    var key: String {
        let pids = clients.map { "\($0.pid)/\($0.bundleID)" }.joined(separator: ";")
        return "\(node.uuidString):\(deviceUID)@\(sampleRate):\(channels)\(sameClock ? "=" : "~"):\(pids)"
    }
}

/// A device node whose audio Junction converts between sample rates, for the canvas and the inspector.
public struct ConversionNote: Equatable, Sendable {
    /// The rate of the device the node stands for.
    public var deviceRate: Double
    /// The rate it is converted to (a source) or from (an output fed by its virtual device).
    public var otherRate: Double
    /// A source converted to its sink's rate; otherwise an output that receives converted audio.
    public var isSource: Bool

    public init(deviceRate: Double, otherRate: Double, isSource: Bool) {
        self.deviceRate = deviceRate
        self.otherRate = otherRate
        self.isSource = isSource
    }

    /// "44.1 kHz, converted to 48 kHz".
    public var text: String {
        "\(formatSampleRate(deviceRate)), converted \(isSource ? "to" : "from") \(formatSampleRate(otherRate))"
    }

    /// "44.1 → 48 kHz", where the longer text doesn't fit.
    public var shortText: String {
        let (from, to) = isSource ? (deviceRate, otherRate) : (otherRate, deviceRate)
        return "\(formatSampleRate(from, unit: false)) → \(formatSampleRate(to))"
    }
}

/// "48 kHz", "44.1 kHz" (or without the unit).
public func formatSampleRate(_ rate: Double, unit: Bool = true) -> String {
    let value = rate / 1000
    let number = value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value)
    return unit ? number + " kHz" : number
}

public struct SubDevice: Equatable, Sendable {
    public var uid: String
    public var inputChannels: Int
    public var outputChannels: Int
    /// Part of the structure: an aggregate is rebuilt when one of its devices changes rate.
    public var sampleRate: Double
    /// In the sink's clock domain: joins the aggregate without drift compensation, or is converted at the exact
    /// nominal ratio.
    public var sameClock = false
}

public enum TapMode: Equatable, Sendable, CustomStringConvertible {
    /// Only these apps (bundle IDs).
    case only([String])
    /// Every app except these (Junction itself is always left out).
    case allExcept([String])

    public var description: String {
        switch self {
        case .only(let ids): "only[\(ids.joined(separator: ";"))]"
        case .allExcept(let ids): "except[\(ids.joined(separator: ";"))]"
        }
    }
}

public struct TapPlan: Equatable, Sendable {
    public var node: UUID
    public var name: String
    public var mode: TapMode
    public var mutesOriginal: Bool
    /// Devices (UIDs) whose apps an "all apps" tap feeding a Junction device leaves out, whatever their bundle IDs:
    /// apps playing straight into them are already there (they'd be heard twice), and apps recording from them would
    /// hear themselves (a feedback loop). Matched by process, so it follows apps as they switch devices.
    public var leavesOutPlayersOf: [String] = []
    public var leavesOutRecordersOf: [String] = []
    /// Devices with more than 2 output channels whose apps the tap hears from the device's own stream, at full level.
    /// macOS's stereo mixdown folds all of a device's channels into two, so an app on a 16-channel device would come
    /// out at 2/16 of its level. The stereo mixdown (the tap's first 2 channels) leaves out what plays into these.
    public var devices: [TapDevice] = []

    /// Whether the tap leaves out a process (or an app: any of its processes) using these devices.
    public func leavesOut(playingInto outputs: Set<String>, recordingFrom inputs: Set<String>) -> Bool {
        !outputs.isDisjoint(with: leavesOutPlayersOf) || !inputs.isDisjoint(with: leavesOutRecordersOf)
    }

    /// Channels in the aggregate: the stereo mixdown's 2, then each device stream's.
    public var channels: Int { 2 + devices.reduce(0) { $0 + $1.channels } }

    /// Where the tap's left (0) or right (1) channel is in each of its parts, counted from the tap's first channel.
    public func inputs(_ channel: Int) -> [Int] {
        var result = [channel], first = 2
        for device in devices {
            result.append(first + device.pair[channel])
            first += device.channels
        }
        return result
    }
}

/// A device stream a tap hears apps on (see `TapPlan.devices`).
public struct TapDevice: Equatable, Sendable, CustomStringConvertible {
    public var uid: String
    /// The output stream's index on the device, its channels, and the stereo pair in it (from 0).
    public var stream: Int
    public var channels: Int
    public var pair: [Int]

    public init(uid: String, stream: Int, channels: Int, pair: [Int]) {
        self.uid = uid
        self.stream = stream
        self.channels = channels
        self.pair = pair
    }

    public var description: String { "\(uid)#\(stream)/\(channels)[\(pair.map(String.init).joined(separator: ","))]" }
}

public struct Route: Equatable, Sendable {
    public var cable: UUID
    public var source: PortRef
    /// Channel index in the aggregate's input (for a route from a bus, the bus's channel).
    public var input: Int
    /// Channel index in the sink's output (for a route into a bus, the bus's channel).
    public var output: Int
    public var gain: Float
    /// The lane the renderer reads: `input` after its source's effects (see `SinkPlan.slots`), or a bus's lane.
    public var lane: Int = 0
    /// The bus it plays into (an index in `SinkPlan.buses`; nil: the sink).
    public var bus: Int? = nil
    /// The bus it reads (nil: a source).
    public var fromBus: Int? = nil
}

public enum Planner {
    public static func plan(_ graph: Graph, inventory: Inventory) -> RoutingPlan {
        var plan = RoutingPlan()
        let info = NodeInfo(graph: graph, inventory: inventory)
        guard graph.isRoutingOn else {
            plan.idleCables = Set(graph.cables.map(\.id))
            return plan
        }
        // A virtual device and its hidden companion are one loopback: the loop guard counts them as one.
        let loopbacks = Set(inventory.devices.filter(\.isJunction).map(\.uid))
        func loopback(_ uid: String) -> String {
            uid.hasSuffix(VirtualDevice.companionSuffix) && loopbacks.contains(uid)
                ? String(uid.dropLast(VirtualDevice.companionSuffix.count)) : uid
        }
        var feeds: [String: Set<String>] = [:]  // loopback device → loopback devices it is routed into
        var played = Set<UUID>()  // cables into or out of processing nodes that play somewhere
        var effectsRunIn: [UUID: UUID] = [:]  // Effects node → the sink its plugins run in

        func reaches(_ start: String, _ target: String) -> Bool {
            var seen: Set<String> = [], stack = [start]
            while let uid = stack.popLast() {
                if uid == target { return true }
                guard seen.insert(uid).inserted else { continue }
                stack.append(contentsOf: feeds[uid] ?? [])
            }
            return false
        }

        /// Plans one sink from the cables into it. A monitor's sink is `dry`: it hears its sources before their level,
        /// mute and effects (an effect runs in one place, the device's sink), at the levels of its own cables.
        func planSink(_ sink: Node, _ cables: [Cable], name: String? = nil, dry: Bool = false) {
            guard let sinkUID = info.feedUID(sink), let sinkDevice = inventory.device(sinkUID), sinkDevice.outputChannels > 0
            else {
                plan.note(sink.id, unavailableReason(sink, graph: graph, inventory: inventory))
                plan.idleCables.formUnion(cables.map(\.id))
                return
            }
            var subDevices = [SubDevice(uid: sinkUID, inputChannels: sinkDevice.inputChannels,
                                        outputChannels: sinkDevice.outputChannels, sampleRate: sinkDevice.sampleRate,
                                        sameClock: true)]
            var taps: [TapPlan] = []
            var converted: [SubDevice] = []
            var captures: [CapturePlan] = []
            enum Origin { case device(String), tap(Int), converted(String), capture(Int), bus(Int) }
            var pending: [(cable: Cable, origin: Origin, gain: Float, bus: Int?)] = []

            // The Effects and calibration nodes the sink plays through become buses, each after the ones it reads. A
            // cable that would close a loop among them is idle.
            var busNodes: [Node] = [], busIndex: [UUID: Int] = [:], visiting = Set<UUID>()
            var busCables: [[Cable]] = []
            func visit(_ id: UUID) -> Int? {
                if let index = busIndex[id] { return index }
                guard !dry, !visiting.contains(id), let node = graph.node(id), node.isProcessing,
                      node.calibrationID.map({ graph.calibration($0) != nil }) ?? true else { return nil }
                visiting.insert(id)
                var kept: [Cable] = []
                for cable in graph.cables where cable.to.node == id {
                    if graph.node(cable.from.node)?.isProcessing == true, visit(cable.from.node) == nil { continue }
                    kept.append(cable)
                }
                visiting.remove(id)
                busIndex[id] = busNodes.count
                busNodes.append(node)
                busCables.append(kept)
                return busNodes.count - 1
            }
            var items: [(cable: Cable, bus: Int?)] = []
            for cable in cables {
                if graph.node(cable.from.node)?.isProcessing == true, visit(cable.from.node) == nil {
                    plan.idleCables.insert(cable.id)
                    continue
                }
                items.append((cable, nil))
            }
            items = busCables.enumerated().flatMap { index, cables in cables.map { ($0, Optional(index)) } } + items
            let busWidth = busNodes.map { info.ports($0).inputs }

            for (cable, bus) in items {
                let width = bus.map { busWidth[$0] } ?? sinkDevice.outputChannels
                guard let source = graph.node(cable.from.node), cable.to.channel < width else {
                    plan.idleCables.insert(cable.id)
                    continue
                }
                if let from = busIndex[source.id] {
                    guard cable.from.channel < busWidth[from] else { plan.idleCables.insert(cable.id); continue }
                    let gain = source.isMuted ? 0 : Gain.linear(source.gainDB) * Gain.linear(cable.gainDB)
                    pending.append((cable, .bus(from), gain, bus))
                    continue
                }
                let gain = dry ? Gain.linear(cable.gainDB)
                    : source.isMuted ? 0 : Gain.linear(source.gainDB) * Gain.linear(cable.gainDB)
                switch source.kind {
                case .application(let app):
                    guard cable.from.channel < 2 else { plan.idleCables.insert(cable.id); continue }
                    let index = tapIndex(&taps, source, name: app.name, mode: .only([app.bundleID]))
                    pending.append((cable, .tap(index), gain, bus))
                case .systemAudio(let excluded):
                    guard cable.from.channel < 2 else { plan.idleCables.insert(cable.id); continue }
                    let index = tapIndex(&taps, source, name: "System Audio", mode: .allExcept(excluded.map(\.bundleID)))
                    if loopbacks.contains(sinkUID) {
                        // An app on the device itself is left out: one playing into it is already there (unless the
                        // tap mutes it: then the tap's copy is the one heard), one recording from it would hear itself.
                        let own = Array(Set([sinkUID, loopback(sinkUID)])).sorted()
                        taps[index].leavesOutPlayersOf = source.mutesOriginal ? [] : own
                        taps[index].leavesOutRecordersOf = own
                    }
                    pending.append((cable, .tap(index), gain, bus))
                    if let note = alreadyPlaying(systemAudio: source, into: loopback(sinkUID), name: info.title(sink),
                                                 inventory: inventory) {
                        plan.note(source.id, note)
                    }
                case .appThroughDevice(let app, let deviceID):
                    guard let virtual = graph.virtualDevice(deviceID), virtual.isEnabled,
                          let device = inventory.device(virtual.uid), cable.from.channel < info.ports(source).outputs
                    else {
                        plan.note(source.id, unavailableReason(source, graph: graph, inventory: inventory))
                        plan.idleCables.insert(cable.id)
                        continue
                    }
                    // The app's audio passes through its device: the same loop guard as the device's own audio.
                    if loopbacks.contains(sinkUID) {
                        let from = loopback(virtual.uid), into = loopback(sinkUID)
                        if from == into || reaches(into, from) {
                            plan.note(sink.id, "A cable into \(info.title(sink)) would feed its own audio back into it, so it is not used.")
                            plan.idleCables.insert(cable.id)
                            continue
                        }
                        feeds[from, default: []].insert(into)
                    }
                    let clients = inventory.clients(of: app.bundleID, through: virtual)
                    guard !clients.isEmpty else {
                        plan.idleCables.insert(cable.id)  // not playing into it right now
                        continue
                    }
                    let index: Int
                    if let existing = captures.firstIndex(where: { $0.node == source.id }) {
                        index = existing
                    } else {
                        captures.append(CapturePlan(
                            node: source.id, name: info.title(source), deviceUID: virtual.uid, sampleRate: device.sampleRate,
                            channels: info.ports(source).outputs,
                            clients: clients.map { CaptureClientRef(pid: $0.pid, bundleID: $0.bundleID) },
                            sameClock: device.sharesClock(with: sinkDevice)))
                        index = captures.count - 1
                    }
                    pending.append((cable, .capture(index), gain, bus))
                case .calibration, .effects:
                    plan.idleCables.insert(cable.id)  // a monitor's own cables never come from one
                default:
                    guard let uid = info.returnUID(source), let device = inventory.device(uid),
                          cable.from.channel < device.inputChannels
                    else {
                        plan.note(source.id, unavailableReason(source, graph: graph, inventory: inventory))
                        plan.idleCables.insert(cable.id)
                        continue
                    }
                    if loopbacks.contains(uid), loopbacks.contains(sinkUID) {
                        let from = loopback(uid), into = loopback(sinkUID)
                        if from == into || reaches(into, from) {
                            plan.note(sink.id, "A cable into \(info.title(sink)) would feed its own audio back into it, so it is not used.")
                            plan.idleCables.insert(cable.id)
                            continue
                        }
                        feeds[from, default: []].insert(into)
                    }
                    let sameClock = device.sharesClock(with: sinkDevice)
                    let mismatched = device.sampleRate != sinkDevice.sampleRate && device.sampleRate > 0 && sinkDevice.sampleRate > 0
                    if mismatched, sink.rateConversion == .automatic {
                        if !converted.contains(where: { $0.uid == uid }) {
                            converted.append(SubDevice(uid: uid, inputChannels: device.inputChannels,
                                                       outputChannels: device.outputChannels, sampleRate: device.sampleRate,
                                                       sameClock: sameClock))
                        }
                        // A source is converted to its sink's rate; an output fed by its virtual device shows the
                        // conversion on itself (the virtual device has more than one output).
                        if case .virtualDevice = source.kind, !isVirtualDevice(sink) {
                            plan.conversions[sink.id] = ConversionNote(deviceRate: sinkDevice.sampleRate,
                                                                       otherRate: device.sampleRate, isSource: false)
                        } else {
                            plan.conversions[source.id] = ConversionNote(deviceRate: device.sampleRate,
                                                                         otherRate: sinkDevice.sampleRate, isSource: true)
                        }
                        pending.append((cable, .converted(uid), gain, bus))
                        continue
                    }
                    if !subDevices.contains(where: { $0.uid == uid }) {
                        subDevices.append(SubDevice(uid: uid, inputChannels: device.inputChannels,
                                                    outputChannels: device.outputChannels, sampleRate: device.sampleRate,
                                                    sameClock: sameClock))
                    }
                    if mismatched {
                        plan.note(source.id, "Runs at \(formatSampleRate(device.sampleRate)) while \(info.title(sink)) runs at \(formatSampleRate(sinkDevice.sampleRate)), and sample-rate conversion is off. Set both to the same rate in Audio MIDI Setup, or turn conversion back to Automatic in \(info.title(sink))'s inspector.")
                    }
                    pending.append((cable, .device(uid), gain, bus))
                }
            }

            // A bus plays only with something going into it and something reading it: drop the others, and their
            // cables are idle. A calibration's channels are separate: one with nothing going into it plays nothing.
            var live = Array(repeating: false, count: busNodes.count)
            var liveIn = Array(repeating: Set<Int>(), count: busNodes.count)
            func carries(_ bus: Int, _ channel: Int) -> Bool {
                live[bus] && (!busNodes[bus].isCalibration || liveIn[bus].contains(channel))
            }
            func plays(_ item: (cable: Cable, origin: Origin, gain: Float, bus: Int?)) -> Bool {
                if case .bus(let from) = item.origin, !carries(from, item.cable.from.channel) { return false }
                return item.bus.map { live[$0] } ?? true
            }
            for b in busNodes.indices {
                for item in pending where item.bus == b {
                    if case .bus(let from) = item.origin, !carries(from, item.cable.from.channel) { continue }
                    liveIn[b].insert(item.cable.to.channel)
                }
                live[b] = !liveIn[b].isEmpty
            }
            for b in busNodes.indices.reversed() where live[b] {
                live[b] = pending.contains { item in
                    guard case .bus(let from) = item.origin, from == b else { return false }
                    return plays(item)
                }
            }
            pending.removeAll { item in
                if plays(item) { return false }
                plan.idleCables.insert(item.cable.id)
                return true
            }
            var renumbered: [Int?] = [], kept = 0
            for b in busNodes.indices {
                renumbered.append(live[b] ? kept : nil)
                if live[b] { kept += 1 }
            }

            var offsets: [String: Int] = [:]
            var total = 0
            for device in subDevices {
                offsets[device.uid] = total
                total += device.inputChannels
            }
            // Apps on a device with more than 2 output channels are heard from that device's stream (see
            // `TapPlan.devices`): the devices apps most likely play into, so the structure doesn't change whenever
            // an app starts or stops.
            for index in taps.indices {
                taps[index].devices = tapDevices(taps[index], graph: graph, inventory: inventory)
            }
            var tapOffsets: [Int] = []
            for tap in taps {
                tapOffsets.append(total)
                total += tap.channels
            }
            let inputChannels = total
            var convertedOffsets: [String: Int] = [:]
            total = inputChannels
            for device in converted {
                convertedOffsets[device.uid] = total
                total += device.inputChannels
            }
            var captureOffsets: [Int] = []
            for capture in captures {
                captureOffsets.append(total)
                total += capture.channels
            }
            var routes = pending.flatMap { item -> [Route] in
                var fromBus: Int?
                let inputs: [Int]
                switch item.origin {
                case .device(let uid): inputs = [offsets[uid]! + item.cable.from.channel]
                case .tap(let index): inputs = taps[index].inputs(item.cable.from.channel).map { tapOffsets[index] + $0 }
                case .converted(let uid): inputs = [convertedOffsets[uid]! + item.cable.from.channel]
                case .capture(let index): inputs = [captureOffsets[index] + item.cable.from.channel]
                case .bus(let index):
                    fromBus = renumbered[index]
                    inputs = [item.cable.from.channel]
                }
                return inputs.map {
                    Route(cable: item.cable.id, source: item.cable.from, input: $0, output: item.cable.to.channel,
                          gain: item.gain, bus: item.bus.flatMap { renumbered[$0] }, fromBus: fromBus)
                }
            }
            guard routes.contains(where: { $0.bus == nil }) else {
                plan.idleCables.formUnion(routes.map(\.cable))
                return
            }
            played.formUnion(routes.map(\.cable))
            // A slot per source node: a lane per input channel its cables read (one per channel its cables use; a
            // tap's channel can be read from more than one part, see `TapPlan.devices`).
            var slots: [EffectSlot] = []
            var laneOf: [Int: Int] = [:]
            var lane = total
            var sourceNodes: [UUID] = []
            for route in routes where route.fromBus == nil && !sourceNodes.contains(route.source.node) {
                sourceNodes.append(route.source.node)
            }
            for node in sourceNodes {
                let used = routes.filter { $0.fromBus == nil && $0.source.node == node }
                var inputs: [Int] = []
                for channel in Set(used.map(\.source.channel)).sorted() {
                    for route in used where route.source.channel == channel && laneOf[route.input] == nil {
                        laneOf[route.input] = lane
                        inputs.append(route.input)
                        lane += 1
                    }
                }
                // Only Effects nodes hold effects (schema 12): a source's own, if any, are left out.
                slots.append(EffectSlot(node: node, inputs: inputs, effects: []))
            }
            // The buses that play, each with its chain: an Effects node's effects (its plugins in one sink only), a
            // calibration's correction.
            var buses: [BusPlan] = []
            for (b, node) in busNodes.enumerated() where live[b] {
                var effects: [Effect]
                if let id = node.calibrationID, let calibration = graph.calibration(id) {
                    effects = [calibration.effect]
                } else {
                    effects = node.effects
                    if let other = effectsRunIn[node.id], other != sink.id {
                        effects = effects.filter { $0.kind?.isBuiltIn == true }
                        if effects.count < node.effects.count {
                            plan.note(node.id, "\(info.title(node)) plays into more than one output, so its plugins run in one of them only.")
                        }
                    } else {
                        effectsRunIn[node.id] = sink.id
                    }
                }
                let used = Set(routes.filter { $0.bus == renumbered[b] }.map(\.output)).sorted()
                buses.append(BusPlan(node: node.id, name: info.title(node), channels: busWidth[b], effects: effects,
                                     used: used))
            }
            var busStart: [Int] = [], next = lane
            for bus in buses {
                busStart.append(next)
                next += bus.channels
            }
            for index in routes.indices {
                if let from = routes[index].fromBus {
                    routes[index].lane = busStart[from] + routes[index].input
                } else {
                    routes[index].lane = laneOf[routes[index].input]!
                }
            }
            plan.sinks.append(SinkPlan(
                sinkNode: sink.id, name: name ?? info.title(sink), sinkUID: sinkUID, sinkOutputChannels: sinkDevice.outputChannels,
                subDevices: subDevices, taps: taps, routes: routes,
                masterGain: sink.isMuted ? 0 : Gain.linear(sink.gainDB), bufferFrames: sink.bufferFrames,
                inputChannels: inputChannels,
                outputChannels: subDevices.reduce(0) { $0 + $1.outputChannels }, converted: converted,
                captures: captures, slots: slots, effects: [], buses: buses))
        }

        for sink in graph.nodes where !sink.isProcessing {
            let cables = graph.cables.filter { $0.to.node == sink.id }
            guard !cables.isEmpty else { continue }
            planSink(sink, cables)
        }
        // A cable into or out of an Effects or calibration node plays only where that node plays.
        for cable in graph.cables where !played.contains(cable.id)
            && (graph.node(cable.from.node)?.isProcessing == true || graph.node(cable.to.node)?.isProcessing == true) {
            plan.idleCables.insert(cable.id)
        }
        // Monitors last, so the device's own sinks come first in the loop guard; a monitor never plays into one of
        // Junction's devices (`Rules.monitorProblem`), so it can't close a loop either.
        for monitor in graph.monitors {
            guard let output = monitor.output, let device = graph.virtualDevice(monitor.device) else { continue }
            if Rules.monitorProblem(output, inventory: inventory) != nil {
                plan.note(monitor.id, Rules.Problem.monitorFeedback.message)
                continue
            }
            guard let (sink, cables) = Mixer.monitorSink(monitor, graph: graph, inventory: inventory) else { continue }
            planSink(sink, cables, name: "\(device.name) monitor", dry: true)
            plan.idleCables.subtract(cables.map(\.id))  // not the graph's cables
        }
        return plan
    }

    /// The devices with more than 2 output channels a tap hears from their own stream: Junction's devices apps can
    /// play into, and the Mac's output and alert-sound output. Not one whose players the tap leaves out, nor one whose
    /// stereo pair spans two streams (its apps stay in the stereo mixdown, quieter).
    static func tapDevices(_ tap: TapPlan, graph: Graph, inventory: Inventory) -> [TapDevice] {
        let defaults = Set([inventory.defaultOutputUID, inventory.defaultSystemOutputUID].compactMap { $0 })
        let hidden = Set(graph.virtualDevices.filter(\.isHidden).map(\.uid))
        return inventory.devices.compactMap { device -> TapDevice? in
            guard device.outputChannels > 2, device.isJunction || defaults.contains(device.uid),
                  !device.uid.hasSuffix(VirtualDevice.companionSuffix), !hidden.contains(device.uid) || defaults.contains(device.uid),
                  !tap.leavesOutPlayersOf.contains(device.uid), let stream = device.stereoStream else { return nil }
            return TapDevice(uid: device.uid, stream: stream.stream, channels: stream.channels, pair: stream.pair)
        }.sorted { $0.uid < $1.uid }
    }

    private static func tapIndex(_ taps: inout [TapPlan], _ node: Node, name: String, mode: TapMode) -> Int {
        if let index = taps.firstIndex(where: { $0.node == node.id }) { return index }
        taps.append(TapPlan(node: node.id, name: name, mode: mode, mutesOriginal: node.mutesOriginal))
        return taps.count - 1
    }

    /// System Audio wired into the device that Sound settings play through: apps already play into it, so the tap
    /// leaves them out (see `TapPlan.leavesOutPlayersOf`) and adds only apps set to play elsewhere. Only through
    /// Junction mutes the direct copy instead, so the tap keeps them.
    static func alreadyPlaying(systemAudio node: Node, into uid: String, name: String, inventory: Inventory) -> String? {
        guard !node.mutesOriginal, inventory.device(uid)?.isJunction == true, uid == inventory.defaultOutputUID else { return nil }
        return "\(name) is the Mac's output in Sound settings, so apps already play into it. System Audio leaves them out here, and adds only apps set to play through another device."
    }

    static func unavailableReason(_ node: Node, graph: Graph, inventory: Inventory) -> String {
        switch node.kind {
        case .virtualDevice(let id):
            guard let device = graph.virtualDevice(id) else { return "This virtual device was deleted." }
            if !device.isEnabled { return "\(device.name) is turned off." }
            if !inventory.driver.isInstalled { return "The Junction driver isn't installed, so \(device.name) doesn't exist yet." }
            return "\(device.name) isn't available yet. If it doesn't appear, reinstall the driver."
        case .device(let ref): return "\(ref.name) isn't connected."
        case .defaultOutput: return "There is no output device."
        case .defaultInput: return "There is no input device."
        case .application, .systemAudio: return ""
        case .appThroughDevice(let app, let id):
            guard let device = graph.virtualDevice(id) else { return "This virtual device was deleted." }
            if !device.isEnabled { return "\(device.name) is turned off." }
            if !inventory.driver.isInstalled { return "The Junction driver isn't installed, so \(device.name) doesn't exist yet." }
            if inventory.device(device.uid) == nil { return "\(device.name) isn't available yet." }
            return "\(app.name) isn't playing into \(device.name) right now."
        case .calibration(let id):
            return graph.calibration(id) == nil ? "This calibration was deleted." : ""
        case .effects:
            return ""
        }
    }

    private static func isVirtualDevice(_ node: Node) -> Bool {
        if case .virtualDevice = node.kind { return true }
        return false
    }
}

/// Edit-time rules for new cables.
public enum Rules {
    public enum Problem: Equatable, Sendable {
        case noSuchPort
        case alreadyConnected
        /// Neither end is the canvas's virtual device (or the ends are on different canvases).
        case bypassesDevice
        case feedback
        /// A monitor would play into one of Junction's own devices.
        case monitorFeedback
        /// A calibration anywhere but between the virtual device and outputs (Effects nodes on the way included).
        case calibrationPlacement
        /// An output channel that plays a calibration would get another cable, or one with cables would get a
        /// calibration (only when placing a calibration on an output's channels, see `spliceCalibration`).
        case calibratedChannel
        /// A calibration with fewer channels than the output channels it would play.
        case calibrationTooNarrow
        /// An Effects node would be both between sources and the device and between the device and outputs.
        case effectsSides
        /// Effects and calibration nodes would play into each other in a loop.
        case effectsLoop
        /// An Effects node after the virtual device would play into a second output.
        case effectsOutputs

        public var message: String {
            switch self {
            case .noSuchPort: "There is no such channel."
            case .alreadyConnected: "These channels are already connected."
            case .bypassesDevice: "Connect sources into the virtual device, and the virtual device out to outputs."
            case .feedback: "That would feed a virtual device's audio back into itself."
            case .monitorFeedback: "A monitor can't play into one of Junction's own devices. Pick headphones or speakers."
            case .calibrationPlacement:
                "A calibration goes between the virtual device and outputs: connect the virtual device (or an Effects node after it) into it, and it out to outputs."
            case .calibratedChannel:
                "An output channel that plays through a calibration takes no other cable. Remove the cable already into it first."
            case .calibrationTooNarrow: "This calibration has fewer channels than the outputs it would play. Give it more in its inspector."
            case .effectsSides:
                "An Effects node goes either between sources and the virtual device or between the virtual device and outputs, not both."
            case .effectsLoop: "That would send the sound around in a loop through these nodes."
            case .effectsOutputs:
                "An Effects node after the virtual device plays into one output. Use another Effects node for this one."
            }
        }
    }

    /// Whether a cable from `from` (an output channel) to `to` (an input channel) is allowed.
    public static func check(from: PortRef, to: PortRef, graph: Graph, inventory: Inventory) -> Problem? {
        let info = NodeInfo(graph: graph, inventory: inventory)
        guard let source = graph.node(from.node), let target = graph.node(to.node),
              from.channel >= 0, to.channel >= 0,
              from.channel < info.ports(source).outputs, to.channel < info.ports(target).inputs
        else { return .noSuchPort }
        if graph.cables.contains(where: { $0.from == from && $0.to == to }) { return .alreadyConnected }
        // Each virtual device has its own canvas, and every cable runs into its device or out of it, or through Effects
        // and calibration nodes on one side of it.
        guard let canvas = source.canvas, target.canvas == canvas, let device = graph.deviceNode(canvas) else {
            return .bypassesDevice
        }
        if let problem = cableProblem(source, target, device: device.id) { return problem }
        let cable = Cable(from: from, to: to)
        let byID = Dictionary(graph.nodes(on: canvas).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let problem = shapeProblem(graph.cables(on: canvas) + [cable], nodes: byID, device: device.id) { return problem }
        // Audio only passes through loopback nodes: Junction's virtual devices, a hardware node standing for one, or
        // Default Output/Input while Sound settings point at one. A path back to the source through them would ring
        // forever. (Sound settings can change later; the planner checks again with the devices of the moment.)
        // Effects and calibration nodes pass on what goes into them: the guard looks through them.
        func loopback(uid: String?) -> String? {
            guard let uid, let device = inventory.device(uid), device.isJunction else { return nil }
            return graph.virtualDevices.first { $0.uid == uid }.map { "vd:\($0.id)" } ?? "uid:\(uid)"
        }
        func loopback(_ node: Node) -> String? {
            switch node.kind {
            case .virtualDevice(let id): "vd:\(id)"
            case .device(let ref): loopback(uid: ref.uid)
            case .defaultOutput: loopback(uid: inventory.defaultOutputUID)
            case .defaultInput: loopback(uid: inventory.defaultInputUID)
            case .appThroughDevice(_, let device): "vd:\(device)"  // the device's own audio, one app of it
            case .application, .systemAudio, .calibration, .effects: nil
            }
        }
        let working = graph.cables + [cable]
        let starts = graph.reals(upstreamOf: from.node, in: working).compactMap { graph.node($0).flatMap(loopback) }
        let ends = graph.reals(downstreamOf: to.node, out: working.reduce(into: [UUID: Set<UUID>]()) {
            $0[$1.from.node, default: []].insert($1.to.node)
        }).compactMap { graph.node($0).flatMap(loopback) }
        guard !starts.isEmpty, !ends.isEmpty else { return nil }
        var edges: [String: Set<String>] = [:]
        for (a, targets) in graph.flattenedEdges(graph.cables) {
            guard let keyA = graph.node(a).flatMap(loopback) else { continue }
            for b in targets {
                if let keyB = graph.node(b).flatMap(loopback) { edges[keyA, default: []].insert(keyB) }
            }
        }
        for start in starts {
            for end in ends {
                if start == end { return .feedback }
                var seen: Set<String> = [], stack = [end]
                while let key = stack.popLast() {
                    if key == start { return .feedback }
                    guard seen.insert(key).inserted else { continue }
                    stack.append(contentsOf: edges[key] ?? [])
                }
            }
        }
        return nil
    }

    /// Moves a cable's input end to `port`, keeping its level and place, if a cable from its source to `port` would be
    /// allowed. Leaves the graph unchanged and returns the problem otherwise.
    public static func move(_ cable: UUID, to port: PortRef, in graph: inout Graph, inventory: Inventory) -> Problem? {
        guard let index = graph.cables.firstIndex(where: { $0.id == cable }) else { return .noSuchPort }
        var without = graph
        var moved = without.cables.remove(at: index)
        if let problem = check(from: moved.from, to: port, graph: without, inventory: inventory) { return problem }
        moved.to = port
        graph.cables[index] = moved
        return nil
    }

    /// Cables for a whole-node connection: output 1 → input 1, 2 → 2… (a mono source goes to both sides of a stereo
    /// input). Skips pairs that are already connected or not allowed.
    public static func busCables(from source: UUID, to target: UUID, graph: Graph, inventory: Inventory) -> [Cable] {
        let info = NodeInfo(graph: graph, inventory: inventory)
        guard let a = graph.node(source), let b = graph.node(target) else { return [] }
        let outs = info.ports(a).outputs, ins = info.ports(b).inputs
        guard outs > 0, ins > 0 else { return [] }
        let pairs: [(Int, Int)] = outs == 1 ? (0..<min(ins, 2)).map { (0, $0) } : (0..<min(outs, ins)).map { ($0, $0) }
        var result: [Cable] = []
        var working = graph
        for (o, i) in pairs {
            let from = PortRef(node: source, channel: o), to = PortRef(node: target, channel: i)
            guard check(from: from, to: to, graph: working, inventory: inventory) == nil else { continue }
            let cable = Cable(from: from, to: to)
            working.cables.append(cable)
            result.append(cable)
        }
        return result
    }
}

extension SinkPlan {
    /// The sink's output channels that cables play into, in order.
    public var playedOutputs: [Int] {
        Array(Set(routes.map(\.output).filter { (0..<sinkOutputChannels).contains($0) })).sorted()
    }
}
