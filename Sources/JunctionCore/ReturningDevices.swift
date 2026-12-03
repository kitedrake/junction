import Foundation

// The setup names hardware devices by Core Audio's ID (`DeviceRef.uid`). A device can come back under a new one:
// macOS builds a USB device's ID from its serial number or, when it has none, from the port it is plugged into, so
// plugging it into another port, hub or dock (or a hub that reconnects differently) gives it a new ID. Without
// this, its nodes would stay "Not connected" for good while macOS uses the device.

extension Graph {
    /// Devices the setup names that aren't connected, each matched to a device that has just appeared under the
    /// same name and that the setup doesn't use (old ID → that device). A name is matched only when one missing
    /// device and one newly appeared device have it: two identical interfaces coming back at once are left alone.
    ///
    /// Only devices that weren't in `previous` (or had another name there) count, so a second identical device that
    /// was already plugged in isn't taken over when the one in use is unplugged. At launch `previous` is empty and
    /// every device counts.
    public func returnedDevices(in inventory: Inventory, previous: Inventory) -> [String: DeviceInfo] {
        let refs = deviceRefs
        let used = Set(refs.map(\.uid))
        var missing: [String: String] = [:]  // ID → name (the canvases' first, then scenes', then monitors')
        for ref in refs where inventory.device(ref.uid) == nil && missing[ref.uid] == nil { missing[ref.uid] = ref.name }
        let appeared = Dictionary(grouping: inventory.externalDevices.filter { device in
            !used.contains(device.uid) && previous.device(device.uid)?.name != device.name
        }, by: \.name)
        var returned: [String: DeviceInfo] = [:]
        for (name, devices) in Dictionary(grouping: missing, by: \.value) {
            guard devices.count == 1, let candidates = appeared[name], candidates.count == 1 else { continue }
            returned[devices[0].key] = candidates[0]
        }
        return returned
    }

    /// Points everything that names each old ID at its device, with the device's current name and channels: nodes
    /// on the canvases and in scenes, monitors, and calibrations made for it. Node IDs stay, so cables, levels,
    /// effects, MIDI mappings and monitor sends carry on as they were.
    public mutating func adopt(_ returned: [String: DeviceInfo]) {
        guard !returned.isEmpty else { return }
        func adopt(_ node: inout Node) {
            if case .device(let ref) = node.kind, let device = returned[ref.uid] { node.kind = .device(device.ref) }
            for index in node.effects.indices {
                guard let uid = node.effects[index].calibration?.deviceUID, let device = returned[uid] else { continue }
                node.effects[index].calibration?.deviceUID = device.uid
            }
        }
        for index in nodes.indices { adopt(&nodes[index]) }
        for scene in scenes.indices {
            for index in scenes[scene].nodes.indices { adopt(&scenes[scene].nodes[index]) }
        }
        for index in monitors.indices {
            guard case .device(let ref) = monitors[index].output, let device = returned[ref.uid] else { continue }
            monitors[index].output = .device(device.ref)
        }
        for index in calibrations.indices {
            guard let uid = calibrations[index].effect.calibration?.deviceUID, let device = returned[uid] else { continue }
            calibrations[index].effect.calibration?.deviceUID = device.uid
        }
    }

    /// Every hardware device the setup names: on the canvases, in scenes, and as monitor outputs.
    var deviceRefs: [DeviceRef] {
        var refs: [DeviceRef] = []
        for node in nodes + scenes.flatMap(\.nodes) {
            if case .device(let ref) = node.kind { refs.append(ref) }
        }
        for monitor in monitors {
            if case .device(let ref) = monitor.output { refs.append(ref) }
        }
        return refs
    }
}
