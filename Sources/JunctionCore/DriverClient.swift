import CoreAudio
import Foundation

/// Talks to the Junction driver inside coreaudiod through the custom properties on its plug-in object.
public enum DriverClient {
    public static let bundleID = "com.kitedrake.junction.driver"
    public static let installPath = "/Library/Audio/Plug-Ins/HAL/JunctionDriver.driver"
    static let configSelector: AudioObjectPropertySelector = 0x6A63_6667  // 'jcfg'
    static let versionSelector: AudioObjectPropertySelector = 0x6A76_6572 // 'jver'
    static let clientsSelector: AudioObjectPropertySelector = 0x6A63_6C69 // 'jcli'
    static let reportSelector: AudioObjectPropertySelector = 0x6A64_6961  // 'jdia'
    static let readDelaySelector: AudioObjectPropertySelector = 0x6A64_6C79 // 'jdly'
    /// The largest read delay the driver accepts, in frames.
    public static let maxReadDelay = 8192

    /// The plug-in object, when coreaudiod has loaded the driver.
    static func plugIn() -> AudioObjectID? {
        var address = HAL.address(kAudioHardwarePropertyTranslateBundleIDToPlugIn)
        var key = bundleID as CFString
        var plugIn = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withUnsafeMutablePointer(to: &key) { keyPointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), keyPointer, &size, &plugIn)
        }
        return status == noErr && plugIn != kAudioObjectUnknown ? plugIn : nil
    }

    public static func status() -> DriverStatus {
        guard let plugIn = plugIn() else { return .notInstalled }
        return .installed(version: HAL.string(plugIn, versionSelector) ?? "?")
    }

    /// The devices the driver publishes, as it reports them.
    public static func publishedConfiguration() -> [[String: Any]]? {
        guard let plugIn = plugIn() else { return nil }
        var address = HAL.address(configSelector)
        var result: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        guard AudioObjectGetPropertyData(plugIn, &address, 0, nil, &size, &result) == noErr, let result else { return nil }
        return result.takeRetainedValue() as? [[String: Any]]
    }

    /// The apps' processes the driver captures, as it lists them (pid, bundle ID, device UID, channels). Empty when
    /// the driver isn't loaded.
    public static func capturedClients() -> [[String: Any]] {
        guard let plugIn = plugIn() else { return [] }
        var address = HAL.address(clientsSelector)
        var result: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        guard AudioObjectGetPropertyData(plugIn, &address, 0, nil, &size, &result) == noErr, let result else { return [] }
        return result.takeRetainedValue() as? [[String: Any]] ?? []
    }

    /// What the driver saw each device's clients do, as it reports it (driver 0.3.5 and later; empty otherwise): to
    /// check how macOS runs apps on Junction's devices.
    public static func clientReport() -> [[String: Any]] {
        guard let plugIn = plugIn() else { return [] }
        var address = HAL.address(reportSelector)
        var result: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        guard AudioObjectGetPropertyData(plugIn, &address, 0, nil, &size, &result) == noErr, let result else { return [] }
        return result.takeRetainedValue() as? [[String: Any]] ?? []
    }

    /// How many frames every read from Junction's devices lags behind the time it is for (driver 0.3.6 and later), so
    /// an app writing just in time is read after it wrote. nil when the driver isn't loaded or is older.
    public static func readDelay() -> Int? {
        guard let plugIn = plugIn() else { return nil }
        var address = HAL.address(readDelaySelector)
        var result: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        guard AudioObjectGetPropertyData(plugIn, &address, 0, nil, &size, &result) == noErr, let result else { return nil }
        return (result.takeRetainedValue() as? NSNumber)?.intValue
    }

    /// Sets the read delay (0…`maxReadDelay` frames); the driver keeps it across restarts. Returns whether it took it.
    public static func setReadDelay(_ frames: Int) -> Bool {
        guard let plugIn = plugIn(), (0...maxReadDelay).contains(frames) else { return false }
        var address = HAL.address(readDelaySelector)
        let number = frames as NSNumber as CFNumber
        var reference = Unmanaged.passUnretained(number).toOpaque()
        let status = withExtendedLifetime(number) {
            AudioObjectSetPropertyData(plugIn, &address, 0, nil, UInt32(MemoryLayout<UnsafeMutableRawPointer>.size), &reference)
        }
        return status == noErr
    }

    /// The driver's client report as lines of text: per device, how often macOS started and stopped its IO, then per
    /// client which IO it ran and how much of its own sound was kept and left out of what it recorded.
    public static func describe(report: [[String: Any]]) -> [String] {
        func number(_ entry: [String: Any], _ key: String) -> Int { (entry[key] as? NSNumber)?.intValue ?? 0 }
        func flag(_ entry: [String: Any], _ key: String) -> Bool { (entry[key] as? NSNumber)?.boolValue ?? false }
        var lines: [String] = []
        for device in report {
            let clients = device["clients"] as? [[String: Any]] ?? []
            var header = "\(device["deviceUID"] as? String ?? "?"): StartIO \(number(device, "startIO")), StopIO "
                + "\(number(device, "stopIO")), IO from unknown clients \(number(device, "unknownOperations"))"
            if device["readDelay"] != nil { header += ", reads lag \(number(device, "readDelay")) frames" }
            lines.append(header)
            for client in clients {
                let bundleID = (client["bundleID"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "(no bundle ID)"
                var line = "  \(bundleID) pid \(number(client, "pid")) client \(number(client, "clientID")): "
                    + "reads \(number(client, "reads")), plays \(number(client, "outputs")), "
                    + "writes \(number(client, "writes"))"
                if !flag(client, "app") {
                    line += "; Junction's own or unnamed: hears everything"
                } else {
                    line += "; own sound " + (flag(client, "ownRing") ? "kept" : "not kept")
                        + ", \(number(client, "keptFrames")) frames in the mix, \(number(client, "takenOutFrames")) "
                        + "recorded frames had it left out"
                }
                lines.append(line)
                // Timing over the last whole second, against the device's present position.
                var timing: [String] = []
                if client["writeLeadMin"] != nil {
                    timing.append("writes begin \(span(number(client, "writeLeadMin"), number(client, "writeLeadMax")))")
                }
                if client["readLeadMin"] != nil {
                    timing.append("reads end \(span(number(client, "readLeadMin"), number(client, "readLeadMax")))")
                }
                if client["framesRead"] != nil, number(client, "framesRead") > 0 {
                    timing.append("\(number(client, "missedFrames")) of \(number(client, "framesRead")) frames read had "
                                  + "nothing written for them")
                }
                if !timing.isEmpty { lines.append("    " + timing.joined(separator: "; ")) }
            }
        }
        return lines
    }

    /// "120 to 250 frames ahead", "40 to 10 frames behind", "10 behind to 30 frames ahead" (relative to now).
    static func span(_ low: Int, _ high: Int) -> String {
        func side(_ value: Int) -> String { value < 0 ? "\(-value) behind" : "\(value) ahead" }
        if low >= 0 { return "\(low) to \(high) frames ahead" }
        if high < 0 { return "\(-low) to \(-high) frames behind" }
        return "\(side(low)) to \(side(high)) of now"
    }

    /// Reads the driver's client list, naming each client's app with `appOf` (pid and bundle ID to the app; nil leaves
    /// the client out, for processes that aren't apps Junction offers, such as system services).
    static func deviceClients(from list: [[String: Any]], appOf: (Int32, String) -> AppRef?) -> [DeviceClient] {
        list.compactMap { entry in
            guard let pid = (entry["pid"] as? NSNumber)?.int32Value, let bundleID = entry["bundleID"] as? String,
                  let uid = entry["deviceUID"] as? String, let app = appOf(pid, bundleID)
            else { return nil }
            let channels = (entry["channels"] as? NSNumber)?.intValue ?? 2
            return DeviceClient(pid: pid, bundleID: bundleID, deviceUID: uid, channels: channels, app: app)
        }
    }

    /// The published devices as VirtualDevice values (all enabled), or nil when the driver isn't loaded.
    public static func publishedDevices() -> [VirtualDevice]? {
        publishedConfiguration().map(devices(from:))
    }

    /// Reads the driver's list. Driver 0.1 reports only uid, name, channels and sample rate; the other settings then
    /// keep their defaults.
    static func devices(from configuration: [[String: Any]]) -> [VirtualDevice] {
        configuration.compactMap { entry in
            guard let uid = entry["uid"] as? String, uid.hasPrefix("junction."),
                  let id = UUID(uuidString: String(uid.dropFirst("junction.".count)))
            else { return nil }
            func number(_ key: String, _ fallback: Double) -> Double { (entry[key] as? NSNumber)?.doubleValue ?? fallback }
            func flag(_ key: String) -> Bool { (entry[key] as? NSNumber)?.boolValue ?? false }
            return VirtualDevice(id: id, name: entry["name"] as? String ?? "Virtual Device",
                                 channels: Int(number("channels", 2)), sampleRate: number("sampleRate", 48000),
                                 direction: (entry["direction"] as? String).flatMap(DeviceDirection.init(rawValue:)) ?? .both,
                                 channelNames: entry["channelNames"] as? [String] ?? [],
                                 icon: (entry["icon"] as? String).flatMap(DeviceIcon.init(rawValue:)) ?? .junction,
                                 isHidden: flag("hidden"), outputVolume: number("outputVolume", 1), outputMuted: flag("outputMute"),
                                 inputVolume: number("inputVolume", 1), inputMuted: flag("inputMute"))
        }
    }

    /// The configuration the driver should publish: the enabled virtual devices, in order, in the form the driver
    /// reports back (so an unchanged list isn't sent again).
    public static func configuration(for devices: [VirtualDevice]) -> [[String: Any]] {
        devices.filter(\.isEnabled).prefix(VirtualDevice.maximumCount).map { device in
            var names = Array(device.channelNames.prefix(device.channels))
            while names.last?.isEmpty == true { names.removeLast() }
            return [
                "uid": device.uid, "name": device.name, "channels": device.channels, "sampleRate": device.sampleRate,
                "direction": device.direction.rawValue, "channelNames": names, "icon": device.icon.rawValue,
                "hidden": device.isHidden, "outputVolume": min(max(device.outputVolume, 0), 1),
                "outputMute": device.outputMuted, "inputVolume": min(max(device.inputVolume, 0), 1),
                "inputMute": device.inputMuted,
            ]
        }
    }

    /// Calls `handler` on `queue` when the driver reports that its list changed by itself (a volume or mute set in
    /// Sound settings, a sample rate set elsewhere), or that an app started or stopped playing into one of its
    /// devices. Keep the returned object alive; make a new one after Core Audio restarts.
    public final class ConfigWatcher: @unchecked Sendable {
        private let queue: DispatchQueue
        private let block: AudioObjectPropertyListenerBlock
        private let plugIn: AudioObjectID
        private static let selectors = [configSelector, clientsSelector]

        public init?(queue: DispatchQueue, handler: @escaping @Sendable () -> Void) {
            guard let plugIn = DriverClient.plugIn() else { return nil }
            self.plugIn = plugIn
            self.queue = queue
            block = { _, _ in handler() }
            var address = HAL.address(configSelector)
            guard AudioObjectAddPropertyListenerBlock(plugIn, &address, queue, block) == noErr else { return nil }
            address = HAL.address(clientsSelector)
            AudioObjectAddPropertyListenerBlock(plugIn, &address, queue, block)  // drivers before 0.2.0 have no list
        }

        deinit {
            for selector in Self.selectors {
                var address = HAL.address(selector)
                AudioObjectRemovePropertyListenerBlock(plugIn, &address, queue, block)
            }
        }
    }

    public enum PublishError: Error, LocalizedError {
        case notInstalled
        case refused(OSStatus)

        public var errorDescription: String? {
            switch self {
            case .notInstalled: "The Junction driver isn't installed."
            case .refused(let status): "The driver refused the device list (\(HAL.describe(status)))."
            }
        }
    }

    /// Makes the driver publish exactly the enabled devices. It saves the list itself, so they stay after a restart.
    public static func publish(_ devices: [VirtualDevice]) throws {
        guard let plugIn = plugIn() else { throw PublishError.notInstalled }
        let wanted = configuration(for: devices)
        if let current = publishedConfiguration(), NSArray(array: current).isEqual(to: wanted) { return }
        var address = HAL.address(configSelector)
        let plist = wanted as CFArray
        // The property's data is a CFPropertyListRef: pass a pointer to the reference.
        var reference = Unmanaged.passUnretained(plist).toOpaque()
        let status = withExtendedLifetime(plist) {
            AudioObjectSetPropertyData(plugIn, &address, 0, nil, UInt32(MemoryLayout<UnsafeMutableRawPointer>.size), &reference)
        }
        if status != noErr { throw PublishError.refused(status) }
    }

    /// The driver bundle shipped inside the app.
    public static var bundledDriverURL: URL? {
        let url = Bundle.main.resourceURL?.appendingPathComponent("JunctionDriver.driver")
        return url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// Version of the bundled driver, to offer an update when the installed one differs.
    public static var bundledVersion: String? {
        // Read the Info.plist directly: once Core Audio has looked at the installed driver (same bundle identifier),
        // `Bundle(url:)` for the bundled copy can come back without its version.
        bundledDriverURL.flatMap {
            NSDictionary(contentsOf: $0.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        }
    }
}
