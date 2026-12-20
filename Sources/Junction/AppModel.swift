import AppKit
import AVFoundation
import CoreAudio
import JunctionCore
import Observation
import os
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

typealias Selection = CanvasSelection

/// Which side of the canvas a new node goes on: sources feed the virtual device, outputs play it.
/// A fader's value while it moves (see `AppModel.moveFader`); nil when it isn't moving.
@MainActor @Observable
final class FaderValue {
    var value: Double?
}

/// The app's state: the graph (saved), what is on the system, the routing plan and how it runs.
/// A node's name being edited in place.
struct NodeRenaming: Equatable {
    var node: UUID
    var inInspector = false
}

/// What the window shows of a canvas.
enum Workspace: String, CaseIterable {
    case canvas, mixer, calibration

    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .canvas: "point.3.connected.trianglepath.dotted"
        case .mixer: "slider.vertical.3"
        case .calibration: "tuningfork"
        }
    }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel(demo: ProcessInfo.processInfo.environment["JUNCTION_SNAPSHOT"] != nil)

    var graph: Graph {
        didSet { graphChanged(from: oldValue) }
    }
    private(set) var inventory = Inventory()
    private(set) var plan = RoutingPlan()
    private(set) var statuses: [UUID: SinkStatus] = [:]
    var meters: [PortKey: Float] = [:]
    var selection: Selection?
    /// Nodes copied or cut, ready to paste onto any canvas (also on the pasteboard).
    private(set) var clipboard: Clipboard?
    /// Bumped on every edit, undo and redo, so the Edit menu's Undo and Redo titles follow.
    private(set) var historyVersion = 0
    /// A text field is being edited: the Edit menu passes Undo, Cut, Copy, Paste… on to it.
    private(set) var isEditingText = false
    /// The virtual device whose canvas is shown, as picked in the sidebar.
    private var pickedCanvas: UUID?
    /// How far each canvas is zoomed and panned (not saved: a canvas opens at actual size, top left).
    private var viewports: [UUID: CanvasViewport] = [:]
    /// The size of the canvas area in the window, for zooming about its centre and for the minimap.
    var canvasViewSize = CGSize.zero
    var showMinimap = UserDefaults.standard.object(forKey: "showMinimap") as? Bool ?? true {
        didSet { if !isDemo { UserDefaults.standard.set(showMinimap, forKey: "showMinimap") } }
    }
    /// The sidebar sections the user closed (`SidebarSection` raw values), kept on this Mac.
    var closedSidebarSections = Set(UserDefaults.standard.stringArray(forKey: "closedSidebarSections") ?? []) {
        didSet { if !isDemo { UserDefaults.standard.set(closedSidebarSections.sorted(), forKey: "closedSidebarSections") } }
    }
    /// A virtual device waiting for the user to confirm its deletion.
    var deviceToDelete: UUID?
    var showInspector = true
    /// What the window shows of the canvas: its nodes and cables, the same graph as a mixer, or its outputs'
    /// Calibration.
    var workspace = AppModel.savedWorkspace() {
        didSet { if !isDemo { UserDefaults.standard.set(workspace.rawValue, forKey: "workspace") } }
    }
    /// The workspace saved on this Mac; before the Calibration view there was only whether the mixer showed.
    static func savedWorkspace() -> Workspace {
        if let saved = UserDefaults.standard.string(forKey: "workspace").flatMap(Workspace.init(rawValue:)) { return saved }
        return UserDefaults.standard.bool(forKey: "showsMixer") ? .mixer : .canvas
    }
    /// The node whose name is being edited in place, and where: on its card on the canvas or in the inspector.
    var renaming: NodeRenaming?
    /// The custom filter selected on the Calibration view's graph, and in which calibration.
    var calibrationFilter: (calibration: UUID, index: Int)?
    /// The calibration the Calibration view last showed (it follows the canvas selection when that is a calibration
    /// node or an output playing one).
    var calibrationShown: UUID?
    /// The targets the user saved, for any output (`targets.json` beside the graph).
    private(set) var targetLibrary = TargetLibrary()
    /// The template sheet that is open.
    var template: TemplateKind?
    /// The scene being named (a new one, or one being renamed).
    var sceneNaming: SceneNaming?
    /// The node the plugin picker adds an Audio Unit to (the sheet is open while set).
    var pluginPicker: PluginPickerRequest?
    /// The Calibrate Speakers sheet (open while set).
    var speakerCalibration: SpeakerCalibration?
    /// The Choose Headphones sheet (open while set).
    var headphonePicker: HeadphonePicker?
    /// The headphone library, read when first needed and updated only on request (a made-up one in snapshot mode).
    let headphoneLibrary: HeadphoneLibraryStore
    /// Settings › Acknowledgements: the headphone library's licences (open while set).
    var showsAcknowledgements = false
    /// The installed effect Audio Units, read when the picker opens (made-up ones in snapshot mode).
    private(set) var plugins: [PluginInfo] = []
    /// Effects offered for bypass that the user chose to keep running.
    private(set) var keptStallingEffects: Set<UUID> = []
    /// The control MIDI learn is waiting for a MIDI message for (nil: not learning).
    private(set) var midiLearning: MIDITarget?
    /// The MIDI controllers the process that routes listens to.
    private(set) var midiSources: [String] = []
    /// A problem to show in an alert (driver install, publishing).
    var alert: String?
    /// The inspector's connection rows showing their patch grid and each cable (`ConnectionGroup.id`, the same from
    /// either end). Not saved.
    var expandedConnections: Set<String> = []
    /// macOS's Microphone permission, which covers every audio input: microphones, interfaces, Junction's devices.
    private(set) var microphoneAccess: AVAuthorizationStatus = .authorized
    /// App and System Audio nodes that have heard nothing for a while although apps they capture are playing: most
    /// likely Junction may not record system audio.
    private(set) var silentTaps: Set<UUID> = []
    /// The routing log (newest last), for the Routing Log window.
    private(set) var events: [RoutingEvent] = []
    private(set) var isInstallingDriver = false
    /// What macOS says about Junction Driver Installer, which installs the driver without a password (nil: this build
    /// doesn't use it).
    private(set) var driverInstaller: DaemonApproval?
    /// Settings › Uninstall Junction… is under way.
    private(set) var isUninstalling = false
    /// A crash report waiting for the user to read, then send, copy or leave.
    var crashOffer: CrashOffer?
    /// Opt-in: after a crash, the next launch offers a report.
    var offersCrashReports = UserDefaults.standard.bool(forKey: CrashReports.optInKey) {
        didSet {
            guard !isDemo, offersCrashReports != oldValue else { return }
            UserDefaults.standard.set(offersCrashReports, forKey: CrashReports.optInKey)
            // Only crashes from now on are offered.
            if offersCrashReports { UserDefaults.standard.set(Date(), forKey: CrashReports.checkedKey) }
        }
    }
    /// The known chat apps (`Templates.chatApps`) installed on this Mac.
    private(set) var installedChatApps: [AppRef] = []
    /// The known music apps (`Templates.dawApps`) installed on this Mac.
    private(set) var installedDAWApps: [AppRef] = []
    /// Where routing runs: in Junction Helper (in the background) or in the app, and why.
    private(set) var placement: RoutingPlacement = .inProcess("Junction hasn't started routing yet.")
    /// What macOS said when Junction registered its helper (nil: this build doesn't use it).
    private(set) var helperRegistration: HelperRegistration?
    /// Routing goes on after Junction quits (and resumes at login). Only Junction Helper can do that.
    var keepRoutingAfterQuit = UserDefaults.standard.bool(forKey: RoutingHelper.keepRoutingKey) {
        didSet {
            guard !isDemo, keepRoutingAfterQuit != oldValue else { return }
            UserDefaults.standard.set(keepRoutingAfterQuit, forKey: RoutingHelper.keepRoutingKey)
            helper?.setKeepRouting(keepRoutingAfterQuit)
        }
    }

    /// Screenshots and demos: made-up devices, nothing saved, nothing routed.
    let isDemo: Bool
    private let store = Store()
    /// Routing inside the app (plain builds, or when the helper isn't available)…
    @ObservationIgnored private var router: Router?
    /// …or in Junction Helper, over XPC.
    @ObservationIgnored private var helper: RoutingClient?
    /// Peak levels the helper sent since the meters were last read.
    @ObservationIgnored private var helperMeters: [PortKey: Float] = [:]
    /// MIDI input and control, while routing runs inside the app (Junction Helper has its own otherwise).
    @ObservationIgnored private var midiInput: MIDIInput?
    @ObservationIgnored private var midiControl = MIDIControl()
    @ObservationIgnored private var watcher: HAL.SystemWatcher?
    @ObservationIgnored private var restartWatcher: HAL.SystemWatcher?
    /// Watches the rate and channel layout of every device a sink uses, so a change rebuilds that sink at once.
    @ObservationIgnored private var deviceWatcher: HAL.DeviceWatcher?
    /// Devices that came back under a new ID while Junction ran (old ID → the device), so undoing past that
    /// doesn't bring back the old ID.
    @ObservationIgnored private var returnedDevices: [String: DeviceInfo] = [:]
    @ObservationIgnored private var watchedUIDs: Set<String> = []
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    /// When each running app or System Audio node last carried sound (or started running).
    @ObservationIgnored private var heard: [UUID: Date] = [:]
    @ObservationIgnored private var askedForMicrophone = false
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    @ObservationIgnored private var lastCoreAudioRestart: Date?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// What a calibration plays without it being saved: the Calibrate Speakers sheet's result, a filter being dragged
    /// (see `heardGraph`).
    @ObservationIgnored private var calibrationAudition: (calibration: UUID, profile: CalibrationProfile)?
    /// Calibrations whose correction is being fitted again, with the range and target asked for (shown at once).
    private(set) var pendingFits: [UUID: PendingFit] = [:]
    @ObservationIgnored private var rangeTasks: [UUID: Task<Void, Never>] = [:]
    /// Nodes being dragged on the canvas (see `dragNodes`).
    @ObservationIgnored let nodeDrag = NodeDrag()
    /// Fader moves not in `graph` yet (see `moveFader`).
    @ObservationIgnored private var faderMoves = FaderMoves()
    @ObservationIgnored private var faderValues: [String: FaderValue] = [:]
    @ObservationIgnored private var faderCommit: Task<Void, Never>?
    /// The parameters each Audio Unit effect had when its state was last read (see `refreshEffectStates`).
    @ObservationIgnored private var capturedParameters: [UUID: [String: Double]] = [:]
    /// Whether each plugin is installed, by component, and when that was last looked up.
    @ObservationIgnored private var installedPlugins: [String: (installed: Bool, checked: Date)] = [:]
    /// What the plugin picker last listed, so the routing log can say what changed.
    @ObservationIgnored private var listedPlugins: [PluginInfo]?
    @ObservationIgnored private var refreshPending = false
    @ObservationIgnored private var timers: [Timer] = []
    /// Notes window freezes and memory growth in the routing log (not in demo mode).
    @ObservationIgnored private var freezeWatch: FreezeWatch?
    @ObservationIgnored private var started = false
    /// Virtual devices Junction just created, turned on or reformatted, and until when its own sample rate wins.
    @ObservationIgnored private var assertRateUntil: [UUID: Date] = [:]
    /// Virtual devices whose volume or mute Junction just changed, and until when its own values win.
    @ObservationIgnored private var assertControlsUntil: [UUID: Date] = [:]
    /// Tells when the driver changes its list by itself (a volume set in Sound settings).
    @ObservationIgnored private var configWatcher: DriverClient.ConfigWatcher?
    /// Undo and redo of every canvas and sidebar edit.
    @ObservationIgnored private var history: EditHistory!
    @ObservationIgnored private var textObservers: [NSObjectProtocol] = []
    /// The pasteboard's change count when Junction last put nodes on it.
    @ObservationIgnored private var clipboardChangeCount = 0
    /// What to do when Junction Driver Installer can't be reached: the same change with the administrator prompt.
    @ObservationIgnored private var driverChangeWithPassword: (() -> Void)?
    /// Called once a driver install or removal is over, with whether it worked.
    @ObservationIgnored private var driverChangeDone: ((Bool) -> Void)?
    /// Junction uninstalled itself: nothing is saved any more.
    @ObservationIgnored private var isUninstalled = false
    private static let log = Logger(subsystem: "com.kitedrake.junction", category: "routing")

    init(demo: Bool) {
        isDemo = demo
        if demo {  // snapshot mode starts on the canvas with every sidebar section open, whatever this Mac's Junction shows
            workspace = .canvas
            closedSidebarSections = []
        }
        headphoneLibrary = demo ? Demo.headphoneLibrary : HeadphoneLibraryStore()
        graph = Graph()
        history = EditHistory(read: { [unowned self] in graph }, write: { [unowned self] restored in
            // Undo puts back the canvases; whether routing is on stays as it is.
            var restored = restored
            restored.isRoutingOn = graph.isRoutingOn
            // A device that came back under a new ID keeps it: its old ID would be "Not connected" again.
            restored.adopt(returnedDevices.filter { inventory.device($0.key) == nil && inventory.device($0.value.uid) != nil })
            graph = restored
            historyVersion += 1
        })
    }

    // MARK: Life cycle

    func start() {
        guard !started else { return }
        started = true
        if isDemo { EventLog.shared.keepInMemoryOnly() }
        EventLog.shared.observe {
            Task { @MainActor in AppModel.shared.events = EventLog.shared.recent }
        }
        if !isDemo {
            let watch = FreezeWatch()
            watch.start()
            freezeWatch = watch
        }
        refreshInstalledChatApps()
        for (name, editing) in [(NSText.didBeginEditingNotification, true), (NSText.didEndEditingNotification, false)] {
            textObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppModel.shared.isEditingText = editing }
            })
        }
        if isDemo {
            Demo.load(into: self)
            return
        }
        if let saved = store.load() {
            graph = saved
        } else {
            graph = Graph()
        }
        targetLibrary = TargetLibrary.load(from: store.folder)
        history.clear()
        // Only a build made for the helper asks macOS to register it; the others route here as before.
        let asksForHelper = RoutingHelper.buildUsesHelper && RoutingHelper.isBundled && !RoutingHelper.isTesting
        helperRegistration = asksForHelper ? RoutingHelper.register() : nil
        placement = RoutingPlacement.choose(isDemo: isDemo, isTesting: RoutingHelper.isTesting,
                                            buildUsesHelper: RoutingHelper.buildUsesHelper, helperBundled: RoutingHelper.isBundled,
                                            registration: helperRegistration ?? .notRegistered)
        if placement.usesHelper {
            startHelper()
        } else {
            if case .inProcess(let reason) = placement, RoutingHelper.buildUsesHelper {
                note("Routing runs inside Junction: \(reason)", .warning)
            }
            startRoutingInProcess()
        }
        // Builds made for the driver installer register it now, so Settings can show whether it's approved.
        if DriverInstaller.buildUsesDaemon, DriverInstaller.isBundled, !RoutingHelper.isTesting {
            driverInstaller = DriverInstaller.register()
        }
        // Rates, volumes and mutes changed from outside while Junction wasn't running (Audio MIDI Setup, a DAW, Sound
        // settings) are kept.
        if let published = DriverClient.publishedDevices() {
            var adopted = graph
            for index in adopted.virtualDevices.indices {
                guard let live = published.first(where: { $0.id == adopted.virtualDevices[index].id }) else { continue }
                if VirtualDevice.sampleRateChoices.contains(live.sampleRate) { adopted.virtualDevices[index].sampleRate = live.sampleRate }
                if driverReportsControls { Self.adoptControls(of: live, into: &adopted.virtualDevices[index]) }
            }
            if adopted != graph { graph = adopted }
        }
        refreshInventory()  // publishes the devices once it sees the driver
        watcher = HAL.SystemWatcher(queue: .main) {
            Task { @MainActor in AppModel.shared.scheduleRefresh() }
        }
        restartWatcher = HAL.SystemWatcher(selectors: [kAudioHardwarePropertyServiceRestarted], queue: .main) {
            Task { @MainActor in AppModel.shared.coreAudioRestarted() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                AppModel.shared.note("Woke from sleep; checking routing")
                AppModel.shared.router?.resetHealth()  // the router rebuilds any sink whose audio doesn't resume
                AppModel.shared.scheduleRefresh()
            }
        }
        timers.append(Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.pollMeters() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated {
                AppModel.shared.refreshInventory()
                AppModel.shared.refreshInstalledChatApps()
                AppModel.shared.refreshPermissions()
                AppModel.shared.checkSilentTaps()
            }
        })
        if helper == nil { microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio) }
        replan(force: true)
        refreshPermissions()
        // Once devices and the plan are known, so the report shows them.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            AppModel.shared.checkForCrashes()
        }
    }

    func stop() {
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        restartTask?.cancel()
        commitFaders()  // before routing stops: writing them replans
        router?.stopAll()
        saveNow()
        helper?.goodbye()  // the helper stops routing unless it should keep going
    }

    // MARK: Where routing runs

    private func startRoutingInProcess() {
        router = Router { statuses in
            Task { @MainActor in AppModel.shared.adoptStatuses(statuses) }
        }
        router?.observeEffectStates { effect, state in
            Task { @MainActor in AppModel.shared.adoptEffectState(effect, state) }
        }
        guard !isDemo, !RoutingHelper.isTesting else { return }
        midiControl.learn(midiLearning)  // learning that had started in the helper goes on here
        midiInput = MIDIInput(name: "Junction", queue: .main, onMessages: { messages, source in
            MainActor.assumeIsolated { AppModel.shared.receiveMIDI(messages, from: source) }
        }, onSources: { sources in
            MainActor.assumeIsolated { AppModel.shared.midiSources = sources }
        })
    }

    /// Connects to Junction Helper (launchd starts it); it routes what the app sends it.
    private func startHelper() {
        let client = RoutingHelper.client(keepRouting: keepRoutingAfterQuit) { event in
            MainActor.assumeIsolated { AppModel.shared.helperSaid(event) }
        }
        helper = client
        client.connect()
        client.send(graph: graph)  // sent once the helper answers
    }

    private func helperSaid(_ event: RoutingClient.Event) {
        switch event {
        case .connected(let state):
            statuses = state.statuses
            microphoneAccess = Self.authorization(state.permission)
            midiSources = state.midiSources
            if midiLearning != nil { helper?.learnMIDI(midiLearning) }  // after the helper restarted
            Self.log.notice("Connected to \(state.processName, privacy: .public) (process \(state.processID))")
            refreshPermissions()
        case .notice(.statuses(let fresh)):
            adoptStatuses(fresh)
        case .notice(.meters(let fresh)):
            for (key, value) in fresh { helperMeters[key] = max(helperMeters[key] ?? 0, value) }
        case .notice(.events(let logged)):
            for event in logged { EventLog.shared.add(event.kind, event.message, date: event.date, persist: false) }
        case .notice(.permission(let permission)):
            microphoneAccess = Self.authorization(permission)
            refreshPermissions()
        case .notice(.effectState(let effect, let state)):
            adoptEffectState(effect, state)
        case .notice(.midi(let actions)):
            adoptMIDI(actions)
        case .notice(.midiSources(let sources)):
            midiSources = sources
        case .unavailable(let reason):
            // Route here instead, so audio keeps going.
            guard helper != nil else { return }
            helper = nil
            helperMeters = [:]
            placement = .inProcess(reason)
            note("\(reason) Routing runs inside Junction instead.", .warning)
            microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
            startRoutingInProcess()
            replan(force: true)
            refreshPermissions()
        }
    }

    /// The name macOS shows in permission prompts and System Settings for the process that routes.
    var routingProcessName: String { placement.usesHelper ? RoutingXPC.helperDisplayName : "Junction" }

    private static func authorization(_ permission: PermissionState) -> AVAuthorizationStatus {
        switch permission {
        case .allowed: .authorized
        case .denied: .denied
        case .restricted: .restricted
        case .notAsked: .notDetermined
        }
    }

    /// Demo mode: pretend macOS gave this answer about the Microphone permission (for screenshots).
    func setDemoMicrophoneAccess(_ status: AVAuthorizationStatus) {
        guard isDemo else { return }
        microphoneAccess = status
    }

    /// Demo mode sets the system picture directly.
    /// Snapshot mode's saved targets (never written to disk).
    func setDemoTargets(_ library: TargetLibrary) {
        targetLibrary = library
    }

    func setDemoState(inventory: Inventory, statuses: [UUID: SinkStatus], meters: [PortKey: Float]) {
        self.inventory = inventory
        self.statuses = statuses
        self.meters = meters
        replan(force: true)
    }

    // MARK: Changes

    private func graphChanged(from old: Graph) {
        if let selection, selection.pruned(to: graph) != selection { self.selection = selection.pruned(to: graph) }
        if !isDemo {
            saveTask?.cancel()
            saveTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                self?.saveNow()
            }
            if old.isRoutingOn != graph.isRoutingOn { note(graph.isRoutingOn ? "Routing turned on" : "Routing turned off") }
            if old.virtualDevices != graph.virtualDevices {
                let until = Date().addingTimeInterval(3)
                for device in graph.virtualDevices {
                    guard let before = old.virtualDevice(device.id), !Self.sameControls(device, before) else { continue }
                    assertControlsUntil[device.id] = until
                }
                let changed = graph.virtualDevices.filter { device in
                    guard let before = old.virtualDevice(device.id) else { return true }
                    return (device.isEnabled && !before.isEnabled) || device.sampleRate != before.sampleRate
                        || device.channels != before.channels
                }
                publishVirtualDevices(changed: Set(changed.map(\.id)))
            }
        }
        replan()
    }

    private func saveNow() {
        guard !isDemo, !isUninstalled else { return }
        refreshEffectStates()
        do {
            try store.save(graph)
        } catch {
            alert = "Couldn't save the routing setup: \(error.localizedDescription)"
        }
    }

    /// Reads the whole state of Audio Unit effects whose parameters changed since it was last read (a unit is made
    /// here, not rendered), so the file keeps it. Not an undo step: the state follows the parameters.
    private func refreshEffectStates() {
        var updated = graph
        var changed = false
        for node in updated.nodes.indices {
            for index in updated.nodes[node].effects.indices {
                let effect = updated.nodes[node].effects[index]
                guard effect.kind?.isBuiltIn == false,
                      effect.state == nil || capturedParameters[effect.id] != effect.parameters else { continue }
                capturedParameters[effect.id] = effect.parameters
                guard let state = EffectUnit.capturedState(effect), state != effect.state else { continue }
                updated.nodes[node].effects[index].state = state
                changed = true
            }
        }
        if changed { graph = updated }
    }

    /// The router reports after every change, mostly with nothing new: assigning the same statuses would still redraw
    /// every view that shows them.
    private func adoptStatuses(_ fresh: [UUID: SinkStatus]) {
        if fresh != statuses { statuses = fresh }
    }

    private func replan(force: Bool = false) {
        let heard = heardGraph
        helper?.send(graph: heard)  // the helper plans for itself; it gets every change (sent only when it differs)
        let new = Planner.plan(heard, inventory: inventory)
        guard force || new != plan else { return }
        plan = new
        router?.apply(new)
        watchDevices(in: new)
    }

    /// A device on a running sink changing rate or channels changes the plan; notice it at once instead of at the
    /// next periodic refresh. Changed sinks are rebuilt (cross-faded); the others keep running.
    private func watchDevices(in plan: RoutingPlan) {
        guard !isDemo else { return }
        let uids = Set(plan.sinks.flatMap { ($0.subDevices + $0.converted).map(\.uid) })
        guard uids != watchedUIDs else { return }
        watchedUIDs = uids
        deviceWatcher = uids.isEmpty ? nil : HAL.DeviceWatcher(uids: uids, queue: .main) {
            Task { @MainActor in AppModel.shared.scheduleRefresh() }
        }
    }

    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            refreshPending = false
            refreshInventory()
            router?.processesChanged()
        }
    }

    func refreshInventory() {
        guard !isDemo else { return }
        let fresh = HAL.readInventory()
        guard fresh != inventory else {
            reconcileControls()
            return
        }
        let driverAppeared = !inventory.driver.isInstalled && fresh.driver.isInstalled
        let previous = inventory
        inventory = fresh
        var updated = graph
        // A device back under a new ID (plugged into another port, hub or dock) takes its old place.
        let returned = updated.returnedDevices(in: fresh, previous: previous)
        if !returned.isEmpty {
            updated.adopt(returned)
            for (old, device) in returnedDevices { if let newer = returned[device.uid] { returnedDevices[old] = newer } }
            returnedDevices.merge(returned) { $1 }
            for device in returned.values.sorted(by: { $0.name < $1.name }) {
                note("\(device.name) is back under a new ID from macOS; Junction uses it again")
            }
        }
        // Remember the current shape of devices on the canvas, for when they are unplugged.
        for index in updated.nodes.indices {
            guard case .device(let ref) = updated.nodes[index].kind, let live = fresh.device(ref.uid), live.ref != ref else { continue }
            updated.nodes[index].kind = .device(live.ref)
        }
        if updated != graph { graph = updated }
        if fresh.driver.isInstalled, configWatcher == nil {
            configWatcher = DriverClient.ConfigWatcher(queue: .main) {
                Task { @MainActor in AppModel.shared.scheduleRefresh() }
            }
        }
        if driverAppeared {
            // Devices the driver doesn't have yet will appear now; Core Audio may give them a remembered rate.
            let published = Set((DriverClient.publishedDevices() ?? []).map(\.id))
            publishVirtualDevices(changed: Set(graph.virtualDevices.filter { !published.contains($0.id) }.map(\.id)))
        }
        replan()
        reconcileSampleRates()
        reconcileControls()
    }

    /// Driver 0.2 and newer report volume and mute; older ones don't have them.
    private var driverReportsControls: Bool {
        let driver = inventory.driver.isInstalled ? inventory.driver : DriverClient.status()
        guard case .installed(let version) = driver else { return false }
        return DriverUpdate.compare(version, "0.2.0").map { $0 != .orderedAscending } ?? false
    }

    private static func sameControls(_ a: VirtualDevice, _ b: VirtualDevice) -> Bool {
        a.outputVolume == b.outputVolume && a.outputMuted == b.outputMuted && a.inputVolume == b.inputVolume
            && a.inputMuted == b.inputMuted
    }

    private static func adoptControls(of live: VirtualDevice, into device: inout VirtualDevice) {
        device.outputVolume = live.outputVolume
        device.outputMuted = live.outputMuted
        device.inputVolume = live.inputVolume
        device.inputMuted = live.inputMuted
    }

    /// Volume and mute can change outside Junction (Sound settings, the volume keys, Audio MIDI Setup): the driver
    /// keeps them in its list, and Junction takes them over, except shortly after changing them itself.
    private func reconcileControls() {
        guard !isDemo, inventory.driver.isInstalled, driverReportsControls,
              let published = DriverClient.publishedDevices() else { return }
        let now = Date()
        assertControlsUntil = assertControlsUntil.filter { $0.value > now }
        var adopted = graph
        for index in adopted.virtualDevices.indices {
            let device = adopted.virtualDevices[index]
            guard device.isEnabled, assertControlsUntil[device.id] == nil,
                  let live = published.first(where: { $0.id == device.id }), !Self.sameControls(device, live) else { continue }
            Self.adoptControls(of: live, into: &adopted.virtualDevices[index])
        }
        if adopted != graph { graph = adopted }
    }

    /// Core Audio can change a virtual device's sample rate behind Junction's back: when a device appears it puts back
    /// the rate it remembers for that device, and Audio MIDI Setup or a DAW can set it. Shortly after Junction creates,
    /// turns on or reformats a device its own rate wins; later outside changes are adopted, so Junction doesn't fight
    /// another app over the rate.
    private func reconcileSampleRates() {
        guard !isDemo, inventory.driver.isInstalled else { return }
        let now = Date()
        assertRateUntil = assertRateUntil.filter { $0.value > now }
        var adopted = graph
        for (index, device) in graph.virtualDevices.enumerated() where device.isEnabled {
            guard let rate = inventory.device(device.uid)?.sampleRate, rate > 0, rate != device.sampleRate else { continue }
            if assertRateUntil[device.id] != nil {
                let uid = device.uid, wanted = device.sampleRate
                Task.detached { HAL.setNominalSampleRate(uid: uid, wanted) }
            } else if VirtualDevice.sampleRateChoices.contains(rate) {
                adopted.virtualDevices[index].sampleRate = rate
            }
        }
        if adopted != graph { graph = adopted }
    }

    /// Sets the rate a hardware device runs at, as Audio MIDI Setup does: for every app that uses it, and macOS keeps
    /// it. A device takes a moment to switch; one that doesn't (an app may hold it at its own rate) is reported.
    func setDeviceSampleRate(_ device: DeviceInfo, _ rate: Double) {
        guard rate != device.sampleRate, !device.isJunction else { return }
        if isDemo {
            var changed = inventory
            if let index = changed.devices.firstIndex(where: { $0.uid == device.uid }) { changed.devices[index].sampleRate = rate }
            setDemoState(inventory: changed, statuses: statuses, meters: meters)
            return
        }
        let uid = device.uid, name = device.name
        Task.detached {
            let accepted = HAL.setNominalSampleRate(uid: uid, rate)
            var current = HAL.nominalSampleRate(uid: uid)
            for _ in 0..<30 where accepted && current != rate {
                try? await Task.sleep(for: .milliseconds(100))
                current = HAL.nominalSampleRate(uid: uid)
            }
            let reached = current == rate, now = current
            await MainActor.run {
                let model = AppModel.shared
                if reached {
                    model.note("Set \(name) to \(formatSampleRate(rate))")
                } else if let now, accepted {
                    model.alert = "\(name) stayed at \(formatSampleRate(now)) instead of switching to \(formatSampleRate(rate)). "
                        + "An app using it, such as a DAW, may hold it at its own rate: change the rate there, or quit that app and try again."
                } else {
                    model.alert = "Couldn't set \(name) to \(formatSampleRate(rate))."
                }
                model.scheduleRefresh()
            }
        }
    }

    /// Apps installed or removed while Junction runs show up within a few seconds. Demo mode uses made-up apps.
    private func refreshInstalledChatApps() {
        func installed(_ apps: [AppRef], demo: Set<String>) -> [AppRef] {
            apps.filter { app in
                isDemo ? demo.contains(app.bundleID) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil
            }
        }
        let chat = installed(Templates.chatApps, demo: Demo.installedChatApps)
        if chat != installedChatApps { installedChatApps = chat }
        let daws = installed(Templates.dawApps, demo: Demo.installedDAWApps)
        if daws != installedDAWApps { installedDAWApps = daws }
    }

    /// The apps to offer for leaving out of a stream: using audio now, installed chat apps, and `picked`.
    func chatCandidates(picked: [AppRef] = []) -> [AppRef] {
        Templates.chatCandidates(usingAudio: inventory.apps.map(\.ref), installedChatApps: installedChatApps, picked: picked)
    }

    /// Asks for any app (one the chat list doesn't know) to leave out.
    func chooseApp() -> AppRef? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.message = "Choose an app to leave out of the stream."
        panel.prompt = "Leave Out"
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return AppRef(bundleID: bundleID, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }

    /// Core Audio restarted (a driver install, update or removal, or a crash): every tap, aggregate device and IOProc
    /// Junction had is gone. Routing is rebuilt once devices are back, and what failed is tried again a little later.
    private func coreAudioRestarted() {
        guard !isDemo else { return }
        lastCoreAudioRestart = Date()
        note("Core Audio restarted; rebuilding routing", .warning)
        router?.forgetAfterRestart()  // at once, so no refresh in between tries to stop the dead sinks
        watchedUIDs = []  // device IDs change: listen again on the next plan
        configWatcher = nil
        restartTask?.cancel()
        restartTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            refreshInventory()
            publishVirtualDevices()
            replan(force: true)  // builds every sink that isn't running
            Self.log.notice("Rebuilding \(self.plan.sinks.count, privacy: .public) destination(s) after the restart")
            for delay in [2.0, 4.0] {  // devices that come back late
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                replan(force: true)  // builds sinks that failed; running ones only get their gains again
            }
        }
    }

    private func pollMeters() {
        guard graph.isRoutingOn, router != nil || helper != nil else {
            if !meters.isEmpty { meters = [:] }
            return
        }
        let fresh: [PortKey: Float]
        if let router {
            fresh = router.takeMeters()
        } else {
            fresh = helperMeters
            helperMeters = [:]
        }
        let now = Date()
        for (key, value) in fresh where key.isOutput && value > 0.0005 { heard[key.node] = now }
        var next: [PortKey: Float] = [:]
        for key in Set(fresh.keys).union(meters.keys) {
            let value = max(fresh[key] ?? 0, (meters[key] ?? 0) * 0.72)
            if value > 0.0005 { next[key] = value }
        }
        if next != meters { meters = next }
    }

    // MARK: Permissions

    enum PrivacyPane: String {
        case microphone = "Privacy_Microphone"
        case systemAudio = "Privacy_ScreenCapture"  // Screen & System Audio Recording
    }

    func openPrivacySettings(_ pane: PrivacyPane) {
        guard !isDemo, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")
        else { return }
        NSWorkspace.shared.open(url)
    }

    /// Whether routing reads any audio input: a sink's aggregate reads its device's own inputs and every source device,
    /// and a converted device is read on its own.
    var needsMicrophone: Bool {
        plan.sinks.contains { !$0.converted.isEmpty || $0.subDevices.contains { $0.inputChannels > 0 } }
    }

    /// Follows the Microphone permission. When it is granted, every sink is built again (one that started without it
    /// may be running on silence). When routing needs it and macOS hasn't asked yet, asks now; the banner says why.
    /// With Junction Helper it is the helper's permission that counts: the helper reports it and rebuilds by itself.
    func refreshPermissions() {
        guard !isDemo else { return }
        if helper == nil {
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            if status != microphoneAccess {
                let granted = status == .authorized
                microphoneAccess = status
                note("Microphone permission: \(Self.describe(status))", status == .authorized ? .info : .warning)
                if granted { router?.rebuildAll() }
            }
        }
        if microphoneAccess == .notDetermined, needsMicrophone, graph.isRoutingOn, !askedForMicrophone { requestMicrophone() }
    }

    static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked yet"
        @unknown default: "unknown"
        }
    }

    /// Writes to the system log and the routing log.
    func note(_ message: String, _ kind: RoutingEvent.Kind = .info) {
        Self.log.notice("\(message, privacy: .public)")
        EventLog.shared.add(kind, message)
    }

    /// The text of `Junction --diagnose`, with what only the running app knows (statuses, the log in memory).
    func diagnosticReport() -> String {
        Diagnostics.report(graph: graph, inventory: inventory, plan: plan, statuses: statuses,
                           events: EventLog.shared.recent.map(\.line), appVersion: Self.appVersion,
                           bundledDriver: DriverClient.bundledVersion)
    }

    nonisolated static var appVersion: String? {
        guard let info = Bundle.main.infoDictionary, let version = info["CFBundleShortVersionString"] as? String else { return nil }
        guard let build = info["CFBundleVersion"] as? String, build != version else { return version }
        return "\(version) (build \(build))"
    }

    /// Asks macOS for the Microphone permission for the process that routes: the prompt names it.
    func requestMicrophone() {
        guard !isDemo else { return }
        askedForMicrophone = true
        if let helper {
            helper.requestMicrophone()
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in AppModel.shared.refreshPermissions() }
        }
    }

    /// There is no way to ask macOS whether Junction may record system audio: without the permission, taps simply
    /// deliver silence. So an app or System Audio node that has heard nothing for 8 s while apps it captures are
    /// playing gets a hint (an app can also play silence, so the hint stays a question).
    func checkSilentTaps() {
        guard !isDemo else { return }
        let now = Date()
        var running: Set<UUID> = []
        var taps: [TapPlan] = []
        if graph.isRoutingOn {
            for sink in plan.sinks where statuses[sink.sinkNode]?.state == .running {
                running.formUnion(sink.taps.map(\.node))
                taps += sink.taps
            }
        }
        heard = heard.filter { running.contains($0.key) }
        for node in running where heard[node] == nil { heard[node] = now }
        let playing = inventory.apps.filter { $0.isPlaying && $0.bundleID != Bundle.main.bundleIdentifier }
        var silent: Set<UUID> = []
        for id in running {
            guard let node = graph.node(id), let last = heard[id], now.timeIntervalSince(last) > 8 else { continue }
            switch node.kind {
            case .application(let app):
                if playing.contains(where: { $0.bundleID == app.bundleID }) { silent.insert(id) }
            case .systemAudio(let excluded):
                // An app on the tap's own device may be left out (see `TapPlan.leavesOutPlayersOf`): it doesn't count.
                let mine = taps.filter { $0.node == id }
                if playing.contains(where: { app in
                    !excluded.contains { $0.bundleID == app.bundleID } && mine.contains {
                        !$0.leavesOut(playingInto: app.outputDeviceUIDs, recordingFrom: app.inputDeviceUIDs)
                    }
                }) { silent.insert(id) }
            default:
                break
            }
        }
        if silent != silentTaps { silentTaps = silent }
    }

    // MARK: Driver

    /// Sends the device list to the driver. `changed` names the devices whose sample rate Junction should insist on
    /// for the next few seconds (all of them when nil).
    private func publishVirtualDevices(changed: Set<UUID>? = nil) {
        guard !isDemo, inventory.driver.isInstalled else { return }
        let until = Date().addingTimeInterval(5)
        for id in changed ?? Set(graph.virtualDevices.map(\.id)) { assertRateUntil[id] = until }
        let devices = graph.virtualDevices
        Task.detached {
            do {
                try DriverClient.publish(devices)
            } catch {
                let message = error.localizedDescription
                await MainActor.run { AppModel.shared.alert = message }
                return
            }
            // A device that just appeared may be switched to a remembered rate a moment later.
            for delay in [1.0, 2.5] {
                try? await Task.sleep(for: .seconds(delay))
                await MainActor.run { AppModel.shared.refreshInventory() }
            }
        }
    }

    var bundledDriverVersion: String? { DriverClient.bundledVersion }

    var driverUpdate: DriverUpdate { DriverUpdate(installed: inventory.driver, bundled: bundledDriverVersion) }

    func installDriver() {
        guard let driver = DriverClient.bundledDriverURL,
              let script = Bundle.main.url(forResource: "install-driver", withExtension: "sh")
        else {
            alert = "This copy of Junction doesn't contain the driver. Build it with build.sh."
            return
        }
        var allowOlder = false
        if case .appIsOlder = driverUpdate { allowOlder = true }  // the user picked Install Older Driver…
        changeDriver(.installDriver(allowOlder: allowOlder)) {
            AppModel.shared.runPrivileged(script: script, arguments: [driver.path], prompt: "Junction wants to install its audio driver.")
        }
    }

    func uninstallDriver() { removeDriver(done: nil) }

    private func removeDriver(done: ((Bool) -> Void)?) {
        guard let script = Bundle.main.url(forResource: "uninstall-driver", withExtension: "sh") else {
            done?(false)
            return
        }
        changeDriver(.removeDriver, done: done) {
            AppModel.shared.runPrivileged(script: script, arguments: [], prompt: "Junction wants to remove its audio driver.")
        }
    }

    /// Installs or removes the driver through Junction Driver Installer when this build has it and the user approved
    /// it; otherwise, or when it can't be reached, through macOS's administrator prompt (`withPassword`).
    private func changeDriver(_ request: DaemonRequest, done: ((Bool) -> Void)? = nil, withPassword: @escaping () -> Void) {
        guard !isDemo, !isInstallingDriver else {
            done?(false)
            return
        }
        driverChangeDone = done
        if DriverInstaller.buildUsesDaemon, DriverInstaller.isBundled, !RoutingHelper.isTesting {
            driverInstaller = DriverInstaller.register()
        }
        let route = DriverInstallRoute.choose(buildUsesDaemon: DriverInstaller.buildUsesDaemon,
                                              daemonBundled: DriverInstaller.isBundled,
                                              approval: driverInstaller ?? .notRegistered)
        guard route == .daemon else {
            if case .administratorPrompt(let reason) = route, DriverInstaller.buildUsesDaemon {
                note("\(reason) Asking for an administrator password instead.", .warning)
            }
            withPassword()
            return
        }
        isInstallingDriver = true
        driverChangeWithPassword = withPassword
        DriverInstaller.client().send(request) { outcome in
            Task { @MainActor in AppModel.shared.driverInstallerAnswered(outcome) }
        }
    }

    private func driverInstallerAnswered(_ outcome: DriverDaemonClient.Outcome) {
        let withPassword = driverChangeWithPassword
        driverChangeWithPassword = nil
        switch DriverInstallRoute.next(after: outcome) {
        case .done(let message):
            note(message)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))  // coreaudiod restarts
                AppModel.shared.driverChanged(succeeded: true, problem: nil)
            }
        case .problem(let reason):
            note("\(DriverDaemon.displayName): \(reason)", .error)
            driverChanged(succeeded: false, problem: reason)
        case .fallBack(let reason):
            isInstallingDriver = false
            note("\(reason) Asking for an administrator password instead.", .warning)
            withPassword?()
        }
    }

    /// Runs a bundled script as root after macOS asks for an administrator password. Core Audio restarts, so all
    /// sound stops for a moment.
    private func runPrivileged(script: URL, arguments: [String], prompt: String) {
        func literal(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let words = ([script.path] + arguments).map { "quoted form of \(literal($0))" }.joined(separator: " & \" \" & ")
        let source = "do shell script \"/bin/sh \" & \(words) with prompt \(literal(prompt)) with administrator privileges"
        isInstallingDriver = true
        Task.detached {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            let message = error?[NSAppleScript.errorMessage] as? String
            let cancelled = (error?[NSAppleScript.errorNumber] as? Int) == -128
            let succeeded = error == nil
            try? await Task.sleep(for: .seconds(2))  // coreaudiod restarts
            await MainActor.run {
                AppModel.shared.driverChanged(succeeded: succeeded, problem: cancelled ? nil : message)
            }
        }
    }

    /// After a driver install or removal: follow the new state and rebuild routing (the change restarts Core Audio).
    private func driverChanged(succeeded: Bool, problem: String?) {
        isInstallingDriver = false
        if let problem { alert = problem }
        let done = driverChangeDone
        driverChangeDone = nil
        refreshInventory()
        publishVirtualDevices()
        // Rebuild routing even if the restart notice didn't arrive.
        let noticed = lastCoreAudioRestart.map { Date().timeIntervalSince($0) < 15 } ?? false
        if succeeded, !noticed, !isUninstalling {
            note("No restart notice after the driver change; rebuilding routing anyway", .warning)
            coreAudioRestarted()
            helper?.rebuildAll()
        }
        done?(succeeded)
    }

    // MARK: Uninstalling

    /// Settings › Uninstall Junction…: removes the driver, Junction Helper, the driver installer and the login item,
    /// and with `removeSettings` the saved setup and preferences too, then quits. The user moves the app to the Bin.
    func uninstallJunction(removeSettings: Bool) {
        guard !isDemo, !isUninstalling else { return }
        let driverInstalled = inventory.driver.isInstalled || FileManager.default.fileExists(atPath: DriverClient.installPath)
        isUninstalling = true
        note("Uninstalling Junction\(removeSettings ? " and its settings" : "")")
        uninstall(CleanUninstall.steps(driverInstalled: driverInstalled, removeSettings: removeSettings)[...])
    }

    private func uninstall(_ steps: ArraySlice<CleanUninstall.Step>) {
        guard let step = steps.first else { return }
        let rest = steps.dropFirst()
        switch step {
        case .removeDriver:
            removeDriver { removed in
                let model = AppModel.shared
                guard removed else {
                    // Cancelled or failed: nothing else has been removed yet.
                    model.isUninstalling = false
                    model.note("Uninstalling stopped: the driver wasn't removed.", .warning)
                    return
                }
                model.uninstall(rest)
            }
            return
        case .stopRouting:
            timers.forEach { $0.invalidate() }
            timers.removeAll()
            restartTask?.cancel()
            router?.stopAll()
            router = nil
            helper?.goodbye()
            helper = nil
        case .unregisterRoutingHelper:
            RoutingHelper.unregister()
        case .unregisterDriverInstaller:
            DriverInstaller.unregister()
        case .unregisterLoginItem:
            if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
                try? SMAppService.mainApp.unregister()
            }
        case .removeSavedSetup:
            isUninstalled = true
            saveTask?.cancel()
            EventLog.shared.keepInMemoryOnly()  // so the routing log doesn't write its file again
            try? FileManager.default.removeItem(at: store.folder)
        case .removePreferences:
            isUninstalled = true
            for domain in CleanUninstall.preferenceDomains { UserDefaults.standard.removePersistentDomain(forName: domain) }
        case .quit:
            let done = NSAlert()
            done.messageText = "Junction is uninstalled"
            done.informativeText = isUninstalled
                ? "Its driver, helpers, saved setup and settings are gone. Move Junction to the Bin to finish."
                : "Its driver and helpers are gone; your setup stays in case you install Junction again. Move Junction to the Bin to finish."
            done.runModal()
            QuitWarning.quitWithoutAsking()
            return
        }
        uninstall(rest)
    }

    // MARK: Crash reports

    /// With crash reports on: crash logs macOS wrote for Junction or Junction Helper since the last look become an offer.
    func checkForCrashes() {
        guard !isDemo, offersCrashReports, !RoutingHelper.isTesting, crashOffer == nil else { return }
        guard let since = UserDefaults.standard.object(forKey: CrashReports.checkedKey) as? Date else {
            UserDefaults.standard.set(Date(), forKey: CrashReports.checkedKey)
            return
        }
        let crashes = CrashReports.find(since: since)
        guard !crashes.isEmpty else { return }
        note("Found \(crashes.count) crash log\(crashes.count == 1 ? "" : "s") from \(Set(crashes.map(\.process)).sorted().joined(separator: " and "))")
        crashOffer = CrashOffer(report: CrashReports.compose(diagnostic: diagnosticReport(), crashes: crashes),
                                crashes: crashes, destination: CrashReporting.destination)
    }

    /// The offer was answered (sent, copied or left): its crashes aren't offered again.
    func finishCrashOffer() {
        guard let crashOffer else { return }
        if !isDemo { UserDefaults.standard.set(crashOffer.offeredUntil, forKey: CrashReports.checkedKey) }
        self.crashOffer = nil
    }

    /// Sends the report exactly as shown. Returns why it couldn't, or nil once it's sent.
    func sendCrashReport(_ offer: CrashOffer) async -> String? {
        guard !isDemo, let destination = offer.destination else { return "This copy of Junction has no address to send reports to." }
        do {
            let (_, response) = try await URLSession.shared.data(for: CrashReports.request(sending: offer.report, to: destination))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { return "The report wasn't accepted (HTTP \(status)). Copy it instead?" }
            note("Sent a crash report")
            return nil
        } catch {
            return "Couldn't send the report: \(error.localizedDescription)"
        }
    }

    /// Snapshot mode: the Settings and crash-offer states to show.
    func setDemoCrashOffer(_ offer: CrashOffer?) {
        guard isDemo else { return }
        crashOffer = offer
    }

    func setDemoDriverInstaller(_ approval: DaemonApproval?, offersCrashReports offers: Bool) {
        guard isDemo else { return }
        driverInstaller = approval
        offersCrashReports = offers
    }

    // MARK: Editing

    var info: NodeInfo { NodeInfo(graph: graph, inventory: inventory) }

    func node(_ id: UUID) -> Node? { graph.node(id) }

    // MARK: Canvases

    /// The virtual device whose canvas is shown: the one picked in the sidebar, else the first.
    var canvas: UUID? {
        if let pickedCanvas, graph.virtualDevice(pickedCanvas) != nil { return pickedCanvas }
        return graph.virtualDevices.first?.id
    }

    var canvasDevice: VirtualDevice? { canvas.flatMap(graph.virtualDevice) }

    /// "<app> through <device>" sources the shown canvas can use: apps playing into Junction's other devices. None in
    /// a build that can't get per-app audio (see `buildCapturesApps`); the made-up setup always has them.
    var appsThroughOtherDevices: [AppThroughDevice] {
        guard isDemo || Self.buildCapturesApps else { return [] }
        return inventory.appsThroughDevices(graph.virtualDevices.filter { $0.id != canvas && $0.isEnabled })
    }

    /// Whether this build can hear "<app> through <device>" items. Builds without Junction Driver Installer, or signed
    /// ad hoc (omso Builder's and plain build.sh builds), can't, so they don't offer them.
    static let buildCapturesApps = CaptureBrokerClient.isAvailable(buildUsesDaemon: DriverInstaller.buildUsesDaemon,
                                                                   teamID: RoutingXPC.ownTeamID())
    var canvasNodes: [Node] { canvas.map(graph.nodes(on:)) ?? [] }
    var canvasCables: [Cable] { canvas.map(graph.cables(on:)) ?? [] }

    // MARK: Zoom and pan

    /// The shown canvas's zoom and scroll position. Setting it keeps the nodes within reach.
    var viewport: CanvasViewport {
        get { canvas.flatMap { viewports[$0] } ?? CanvasViewport() }
        set {
            guard let canvas else { return }
            let clamped = newValue.clamped(keeping: CanvasGeometry.bounds(of: canvasNodes, info: info), viewSize: canvasViewSize)
            if viewports[canvas] != clamped { viewports[canvas] = clamped }
        }
    }

    /// The shown canvas's drawing area.
    var canvasContentRect: CGRect { CanvasGeometry.contentRect(of: canvasNodes, info: info) }

    private var viewCenter: CGPoint { CGPoint(x: canvasViewSize.width / 2, y: canvasViewSize.height / 2) }

    /// ⌘+ and ⌘−: one step about the middle of the canvas area.
    func zoom(in zoomIn: Bool) { viewport = viewport.stepped(in: zoomIn, about: viewCenter) }

    /// ⌘0.
    func zoomToActualSize() { viewport = viewport.zoomed(to: 1, about: viewCenter) }

    /// Every node in view, no larger than actual size.
    func zoomToFit() {
        guard let bounds = CanvasGeometry.bounds(of: canvasNodes, info: info) else { return }
        viewport = CanvasViewport.fitting(bounds, in: canvasViewSize)
    }

    func showCanvas(_ device: UUID) {
        guard device != canvas else { return }
        pickedCanvas = device
        selection = nil
    }

    /// Adds a node to the shown canvas and wires it to the virtual device: a source into it, an output out of it
    /// (`role` decides for hardware that has both sides). `point` is where it goes; nil finds a free spot.
    @discardableResult
    func addNode(_ kind: NodeKind, as role: NodeRole? = nil, at point: CGPoint? = nil) -> UUID? {
        guard let canvas, let device = graph.deviceNode(canvas) else {
            alert = "Create a virtual device first: each one has its own canvas."
            return nil
        }
        if case .virtualDevice = kind {  // only the canvas's own device belongs here, and it is already there
            selection = .node(device.id)
            return device.id
        }
        // An Effects node added while a source, the device or an output is selected goes onto it.
        if case .effects = kind, point == nil, case .node(let id) = selection, let selected = graph.node(id),
           !selected.isProcessing, selected.canvas == canvas {
            let inventory = inventory
            var made: UUID?
            edit("Add Effects") { graph in made = Editing.attachEffects(to: id, graph: &graph, inventory: inventory) }
            if let made {
                selection = .node(made)
                return made
            }
        }
        let ports = info.ports(Node(kind: kind))
        let role = role ?? (ports.outputs > 0 && ports.inputs == 0 ? .source : .output)
        let spot = point ?? freeSpot(role: role, canvas: canvas)
        let node = Node(kind: kind, role: role, x: spot.x, y: spot.y, canvas: canvas)
        let inventory = inventory
        edit("Add \(info.title(node))") { graph in
            graph.nodes.append(node)
            guard !node.isProcessing else { return }
            graph.cables += role == .source
                ? Rules.busCables(from: node.id, to: device.id, graph: graph, inventory: inventory)
                : Rules.busCables(from: device.id, to: node.id, graph: graph, inventory: inventory)
        }
        selection = .node(node.id)
        return node.id
    }

    /// Something dragged from the sidebar and dropped on the shown canvas at `point` (canvas coordinates): it lands
    /// with its title under the pointer. Dropped on a cable it goes onto that cable (see `Editing.insert`); otherwise,
    /// or when the cable refuses it, it is wired to the device as `addNode` would. The canvas's own device moves to the
    /// drop point. Returns why it couldn't go where it was dropped, if it couldn't.
    @discardableResult
    func drop(_ kind: NodeKind, as role: NodeRole?, at point: CGPoint) -> String? {
        guard let canvas, let device = graph.deviceNode(canvas) else {
            alert = "Create a virtual device first: each one has its own canvas."
            return nil
        }
        let origin = CanvasGeometry.dropOrigin(point)
        if case .virtualDevice(let id) = kind {
            guard id == canvas else { return "Virtual devices don't feed each other: each one has its own canvas." }
            moveNodes([device.id: origin])
            endEditing()
            selection = .node(device.id)
            return nil
        }
        let ports = info.ports(Node(kind: kind))
        let role = role ?? (ports.outputs > 0 && ports.inputs == 0 ? .source : .output)
        let node = Node(kind: kind, role: role, x: origin.x, y: origin.y, canvas: canvas)
        let hit = CanvasGeometry.cable(at: point, among: canvasCables, graph: graph,
                                       tolerance: CanvasGeometry.dropTolerance / viewport.scale)
        let inventory = inventory
        var problem: Rules.Problem?
        edit("Add \(info.title(node))") { graph in
            graph.nodes.append(node)
            if let hit {
                problem = Editing.insert(node.id, onto: hit, graph: &graph, inventory: inventory)
                if problem == nil { return }
            }
            guard !node.isProcessing else { return }  // off a cable, it waits to be wired
            graph.cables += role == .source
                ? Rules.busCables(from: node.id, to: device.id, graph: graph, inventory: inventory)
                : Rules.busCables(from: device.id, to: node.id, graph: graph, inventory: inventory)
        }
        selection = .node(node.id)
        return problem.map { "It couldn't go onto that cable: \($0.message)" }
    }

    /// A node with no cables yet, let go over a cable: it goes onto that cable. Returns why not, if it can't.
    @discardableResult
    func insertOnCable(_ id: UUID) -> String? {
        guard let node = graph.node(id), !isDeviceNode(node),
              !graph.cables.contains(where: { $0.from.node == id || $0.to.node == id }) else { return nil }
        let titlePoint = CGPoint(x: node.x + 30, y: node.y + CanvasMetrics.header / 2)
        let others = canvasCables
        guard let hit = CanvasGeometry.cable(at: titlePoint, among: others, graph: graph,
                                             tolerance: CanvasGeometry.dropTolerance / viewport.scale)
        else { return nil }
        var updated = graph
        if let problem = Editing.insert(id, onto: hit, graph: &updated, inventory: inventory) {
            return "It couldn't go onto that cable: \(problem.message)"
        }
        edit("Insert on Cable") { $0 = updated }
        return nil
    }

    /// Sources go on the left, outputs on the right, below what is already there.
    private func freeSpot(role: NodeRole, canvas: UUID) -> CGPoint {
        let column = role == .source ? CanvasColumn.sources : CanvasColumn.outputs
        let bottom = graph.nodes(on: canvas).filter { abs($0.x - column) < 150 }
            .map { $0.y + Double(NodeLayout.height($0, info.ports($0))) }.max() ?? 20
        return CGPoint(x: column, y: bottom + 30)
    }

    // MARK: Undo

    /// Applies a user's edit to the graph as one undo step (several, with the same `key` in a row, make one step: a
    /// drag, a fader). Routing, inventory and driver updates change `graph` directly and aren't undone.
    @discardableResult
    private func edit(_ name: String, coalescing key: String? = nil, _ change: (inout Graph) -> Void) -> Bool {
        // A mapping whose node, cable, effect, device or scene went goes with it (in the same undo step), and so do
        // the monitor's level and solo/listen for a node that went.
        let changed = history.perform(name, coalescing: key) { graph in
            change(&graph)
            graph.pruneMIDI()
            graph.pruneMonitors()
        }
        if changed { historyVersion += 1 }
        return changed
    }

    /// A drag or a fader was let go: a fader's move lands in the graph, and the next change is a new undo step.
    func endEditing() {
        commitFaders()
        history.endCoalescing()
    }

    // MARK: Faders

    /// Moves a fader (a level, pan, monitor send or effect setting) without changing `graph` yet: `value` shows at once
    /// in the controls that read `fader(key)`, and the change is heard at once (the router and the helper get the graph
    /// with it). `graph` changes once, as one undo step, when the fader is let go (`endEditing`). Changing `graph`
    /// redraws most of the window, which is too slow to do for every step of a drag.
    func moveFader(_ key: String, _ name: String, value: Double, undoable: Bool = true,
                   _ change: @escaping (inout Graph) -> Void) {
        faderMoves.record(key, name, undoable: undoable, change)
        fader(key).value = value
        let heard = heardGraph
        helper?.send(graph: heard)
        router?.apply(Planner.plan(heard, inventory: inventory))
        if heard.virtualDevices != graph.virtualDevices { publishControls(heard.virtualDevices) }
        // A fader whose view went away mid-drag is never let go, and a MIDI controller never is: their moves land in
        // the graph once they rest.
        faderCommit?.cancel()
        faderCommit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.commitFaders()
        }
    }

    /// The value a fader shows while it moves (nil otherwise), observed on its own so only that fader redraws.
    func fader(_ key: String) -> FaderValue {
        if let value = faderValues[key] { return value }
        let value = FaderValue()
        faderValues[key] = value
        return value
    }

    /// The graph as it is heard: `graph` with the faders that are moving, and what a calibration is auditioning.
    private var heardGraph: Graph {
        var heard = faderMoves.isEmpty ? graph : faderMoves.applied(to: graph)
        if let audition = calibrationAudition {
            heard.updateCalibration(audition.calibration) { $0.profile = audition.profile }
        }
        return heard
    }

    /// Writes the faders' moves to the graph: MIDI's directly, the others as one undo step.
    private func commitFaders() {
        faderCommit?.cancel()
        faderCommit = nil
        let moves = faderMoves.take()
        guard !moves.isEmpty else { return }
        let silent = moves.filter { !$0.undoable }
        if !silent.isEmpty {
            var updated = graph
            for move in silent { move.change(&updated) }
            if updated != graph { graph = updated }
        }
        let undoable = moves.filter(\.undoable)
        if let last = undoable.last {
            edit(last.name) { graph in
                for move in undoable { move.change(&graph) }
            }
        }
        replan()  // in case nothing changed in `graph` (the fader went back where it started)
        for move in moves { faderValues[move.key]?.value = nil }
    }

    // The faders: keys name what they move, so a second view of the same control (canvas and mixer) shows it moving.

    static func levelKey(node: UUID) -> String { "level \(node)" }
    static func levelKey(cable: UUID) -> String { "cable \(cable)" }
    static func panKey(node: UUID) -> String { "pan \(node)" }
    static func monitorKey(canvas: UUID) -> String { "monitor \(canvas)" }
    static func sendKey(canvas: UUID, node: UUID) -> String { "send \(canvas) \(node)" }
    static func effectKey(_ effect: UUID, _ parameter: EffectParameter) -> String { "effect \(effect) \(parameter.id)" }
    static func volumeKey(device: UUID, input: Bool) -> String { "volume \(device) \(input ? "in" : "out")" }

    func moveLevel(node id: UUID, to dB: Double) {
        moveFader(Self.levelKey(node: id), "Change Level", value: dB) { graph in
            guard let index = graph.nodes.firstIndex(where: { $0.id == id }) else { return }
            graph.nodes[index].gainDB = dB
        }
    }

    /// Moves a virtual device's volume as apps see it (see `moveFader`).
    func moveVolume(device id: UUID, input: Bool, to volume: Double) {
        moveFader(Self.volumeKey(device: id, input: input), "Change Volume", value: volume) { graph in
            guard let index = graph.virtualDevices.firstIndex(where: { $0.id == id }) else { return }
            if input { graph.virtualDevices[index].inputVolume = volume } else { graph.virtualDevices[index].outputVolume = volume }
        }
    }

    /// A volume fader moving: the driver gets the volumes at once, in order, and they win over what the driver reports
    /// for a moment (see `reconcileControls`).
    private func publishControls(_ devices: [VirtualDevice]) {
        guard !isDemo, inventory.driver.isInstalled else { return }
        let until = Date().addingTimeInterval(3)
        for device in devices {
            guard let saved = graph.virtualDevice(device.id), !Self.sameControls(device, saved) else { continue }
            assertControlsUntil[device.id] = until
        }
        Self.controlsQueue.async { try? DriverClient.publish(devices) }
    }

    private nonisolated static let controlsQueue = DispatchQueue(label: "com.kitedrake.junction.controls")

    func moveLevel(cable id: UUID, to dB: Double, undoable: Bool = true) {
        moveFader(Self.levelKey(cable: id), "Change Level", value: dB, undoable: undoable) { graph in
            guard let index = graph.cables.firstIndex(where: { $0.id == id }) else { return }
            graph.cables[index].gainDB = dB
        }
    }

    /// A connection row's fader: every cable between two nodes moves with it, the loudest to `dB` and the others keeping
    /// their distance (`ConnectionGroup.levels`). Each cable's own fader moves with it, and it is one undo step.
    func moveLevels(_ group: ConnectionGroup, to dB: Double) {
        for (cable, level) in group.levels(movingTo: dB) { moveLevel(cable: cable, to: level) }
    }

    var canUndo: Bool { _ = historyVersion; return history.canUndo }
    var canRedo: Bool { _ = historyVersion; return history.canRedo }
    var undoTitle: String { _ = historyVersion; return history.canUndo ? history.undoManager.undoMenuItemTitle : "Undo" }
    var redoTitle: String { _ = historyVersion; return history.canRedo ? history.undoManager.redoMenuItemTitle : "Redo" }

    func undo() {
        history.undo()
        historyVersion += 1
    }

    func redo() {
        history.redo()
        historyVersion += 1
    }

    // MARK: Editing

    /// Moves nodes to new top-left corners (one undo step per drag, see `endEditing`).
    func moveNodes(_ positions: [UUID: CGPoint]) {
        edit(positions.count == 1 ? "Move" : "Move Nodes", coalescing: "move") { graph in
            for index in graph.nodes.indices {
                guard let point = positions[graph.nodes[index].id] else { continue }
                graph.nodes[index].x = point.x
                graph.nodes[index].y = point.y
            }
        }
    }

    /// Drags nodes without changing `graph` yet: they show at their new places at once (see `NodeDrag`), and `graph`
    /// gets them as one undo step when the drag ends (`endNodeDrag`). Changing `graph` redraws most of the window, too
    /// slow to do for every step of a drag.
    func dragNodes(from origins: [UUID: CGPoint], by offset: CGSize) {
        nodeDrag.move(from: origins, by: offset)
    }

    /// Puts the dragged nodes where they were let go; returns the nodes that moved.
    @discardableResult
    func endNodeDrag() -> [UUID] {
        let positions = nodeDrag.positions
        if !positions.isEmpty { moveNodes(positions) }
        nodeDrag.end()
        endEditing()
        return Array(positions.keys)
    }

    func updateNode(_ id: UUID, _ name: String = "Change Node", _ change: (inout Node) -> Void) {
        edit(name, coalescing: "node \(id) \(name)") { graph in
            guard let index = graph.nodes.firstIndex(where: { $0.id == id }) else { return }
            change(&graph.nodes[index])
        }
    }

    // MARK: Effects

    func addEffect(_ kind: EffectKind, to node: UUID) {
        add(Effect(kind), titled: kind.title, to: node)
    }

    /// Adds an effect to an Effects node's chain, as one undo step (see `Editing.addEffect`).
    private func add(_ effect: Effect, titled title: String, to node: UUID) {
        let inventory = inventory
        edit("Add \(title)") { graph in Editing.addEffect(effect, to: node, graph: &graph, inventory: inventory) }
        endEditing()
    }

    /// Changes how many channels go through an Effects node.
    func setEffectsChannels(_ id: UUID, _ channels: Int) {
        updateNode(id, "Change Channels") { $0.kind = .effects(channels: channels) }
        endEditing()
    }

    /// The fewest channels an Effects node can have: as many as its cables use.
    func minimumEffectsChannels(_ id: UUID) -> Int {
        let used = graph.cables.filter { $0.from.node == id }.map(\.from.channel) + graph.cables.filter { $0.to.node == id }.map(\.to.channel)
        return max(used.max().map { $0 + 1 } ?? 1, Node.effectsChannelRange.lowerBound)
    }

    func removeEffect(_ effect: UUID, from node: UUID) {
        let title = self.node(node)?.effects.first { $0.id == effect }?.kind?.title ?? "Effect"
        updateNode(node, "Remove \(title)") { $0.effects.removeAll { $0.id == effect } }
        endEditing()
    }

    /// Moves an effect earlier (-1) or later (+1) in its chain.
    func moveEffect(_ effect: UUID, in node: UUID, by offset: Int) {
        updateNode(node, "Move Effect") { node in
            guard let index = node.effects.firstIndex(where: { $0.id == effect }) else { return }
            let target = index + offset
            guard node.effects.indices.contains(target) else { return }
            node.effects.swapAt(index, target)
        }
        endEditing()
    }

    func setEffectBypass(_ effect: UUID, in node: UUID, _ bypass: Bool) {
        updateNode(node, bypass ? "Bypass Effect" : "Turn On Effect") { node in
            guard let index = node.effects.firstIndex(where: { $0.id == effect }) else { return }
            node.effects[index].bypass = bypass
        }
        endEditing()
    }

    /// A parameter while its slider moves (one undo step per drag, see `endEditing`).
    func setEffectParameter(_ effect: UUID, in node: UUID, _ parameter: EffectParameter, _ value: Double) {
        moveFader(Self.effectKey(effect, parameter), "Change \(parameter.name)", value: value) { graph in
            guard let nodeIndex = graph.nodes.firstIndex(where: { $0.id == node }),
                  let index = graph.nodes[nodeIndex].effects.firstIndex(where: { $0.id == effect }) else { return }
            graph.nodes[nodeIndex].effects[index].set(parameter, value)
        }
    }

    // MARK: Calibration

    /// Whether a node is an output (headphones, speakers, an interface's playback, Default Output): where calibrations
    /// play into.
    func isOutputNode(_ node: Node) -> Bool { !isDeviceNode(node) && !node.isProcessing && info.ports(node).inputs > 0 }

    /// The device an output plays on right now: its own, or the one Sound settings picked for Default Output.
    func currentDevice(_ node: Node) -> (uid: String, name: String)? {
        switch node.kind {
        case .device(let ref): return (ref.uid, inventory.device(ref.uid)?.name ?? ref.name)
        case .defaultOutput:
            guard let uid = inventory.defaultOutputUID else { return nil }
            return (uid, inventory.device(uid)?.name ?? uid)
        default: return nil
        }
    }

    /// The device a calibration plays on now, through the output it plays into (a placement on the shown canvas first).
    func calibrationDevice(_ id: UUID) -> (uid: String, name: String)? {
        graph.calibrationWiring(id, preferring: canvas).flatMap { currentDevice($0.output) }
    }

    /// Reads a parametric EQ preset (a text file) into a calibration as its correction (its own filters and target
    /// stay), as a headphone profile for the device it plays on now.
    func loadEQPreset(into calibration: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text]
        panel.allowsOtherFileTypes = true
        panel.message = "Choose a parametric EQ preset: a text file with a Preamp line and Filter lines."
        panel.prompt = "Load"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let preset = try ParametricPreset(contentsOf: url)
            var profile = CalibrationProfile(name: url.deletingPathExtension().lastPathComponent, preset: preset)
            if let device = calibrationDevice(calibration) {
                profile.deviceUID = device.uid
                profile.deviceName = device.name
            }
            useCorrection(profile, in: calibration, "Import EQ File")
        } catch {
            alert = error.localizedDescription
        }
    }

    /// Puts a correction into a calibration, under its own filters and target, as one undo step.
    private func useCorrection(_ profile: CalibrationProfile, in calibration: UUID, _ name: String) {
        updateCalibration(calibration, name) { $0.profile = $0.profile.replacingCorrection(with: profile) }
        endEditing()
    }

    /// Choose Headphones…: opens the headphone library on a calibration, at the preset it has.
    func chooseHeadphones(_ calibration: UUID) {
        guard let current = graph.calibration(calibration) else { return }
        let device = calibrationDevice(calibration)
        let picker = HeadphonePicker(calibration: calibration, deviceUID: device?.uid, deviceName: device?.name,
                                     presetInUse: current.profile.library?.presetID, store: headphoneLibrary, host: self)
        headphonePicker = picker
        Task { await picker.load() }
    }

    /// Remove Correction: the calibration goes back to the user's own EQ (its filters, tilt, bass and treble stay).
    func removeCorrection(_ calibration: UUID) {
        updateCalibration(calibration, "Remove Correction") { $0.profile = $0.profile.withoutCorrection() }
        endEditing()
    }

    // MARK: Calibrations

    /// Changes a calibration as one undo step (several in a row with the same name make one).
    func updateCalibration(_ id: UUID, _ name: String, _ change: (inout Calibration) -> Void) {
        edit(name, coalescing: "calibration \(id) \(name)") { $0.updateCalibration(id, change) }
    }

    func setCalibrationOn(_ id: UUID, _ on: Bool) {
        updateCalibration(id, on ? "Turn On Calibration" : "Turn Off Calibration") { $0.isOn = on }
        endEditing()
    }

    /// Amount, 0…100 %, while its slider moves (one undo step per drag, see `endEditing`).
    func setCalibrationAmount(_ id: UUID, _ value: Double) {
        let parameter = EffectKind.calibration.parameters[0]
        moveFader(Self.effectKey(id, parameter), "Change Amount", value: value) { graph in
            graph.updateCalibration(id) { $0.effect.set(parameter, value) }
        }
    }

    /// The Amount a calibration plays at now (0…100), as its slider moves.
    func calibrationAmount(_ calibration: Calibration) -> Double {
        let parameter = EffectKind.calibration.parameters[0]
        return fader(Self.effectKey(calibration.id, parameter)).value ?? calibration.amount
    }

    /// Renames a calibration (made unique among them; empty keeps the name it has).
    func renameCalibration(_ id: UUID, to name: String) {
        renaming = nil
        guard let current = graph.calibration(id), let custom = Node.customName(name) else { return }
        let unique = graph.uniqueCalibrationName(custom, except: id)
        guard unique != current.name else { return }
        updateCalibration(id, "Rename Calibration") { $0.name = unique }
        endEditing()
    }

    /// The fewest channels a calibration may have: as many as the cables of its nodes use, here and in scenes.
    func minimumCalibrationChannels(_ id: UUID) -> Int {
        let nodes = Set((graph.nodes + graph.scenes.flatMap(\.nodes)).filter { $0.calibrationID == id }.map(\.id))
        let used = (graph.cables + graph.scenes.flatMap(\.cables)).flatMap { cable in
            [nodes.contains(cable.from.node) ? cable.from.channel : -1, nodes.contains(cable.to.node) ? cable.to.channel : -1]
        }.max() ?? -1
        return max(Calibration.channelRange.lowerBound, used + 1)
    }

    func setCalibrationChannels(_ id: UUID, _ count: Int) {
        let channels = min(max(count, minimumCalibrationChannels(id)), Calibration.channelRange.upperBound)
        guard graph.calibration(id)?.channels != channels else { return }
        updateCalibration(id, "Change Channels") { $0.channels = channels }
        endEditing()
    }

    /// New Calibration: an empty EQ placed nowhere yet, shown in the Calibration view.
    @discardableResult
    func newCalibration(named name: String = "Calibration") -> UUID? {
        var made: UUID?
        edit("New Calibration") { made = $0.addCalibration(named: name) }
        endEditing()
        if let made { showCalibration(made) }
        return made
    }

    /// Delete Calibration…: it goes from every canvas and scene, and its outputs play straight from the virtual device
    /// again (one undo step).
    func deleteCalibration(_ id: UUID) {
        edit("Delete Calibration") { $0.removeCalibration(id) }
        endEditing()
        if calibrationShown == id { calibrationShown = nil }
        if calibrationFilter?.calibration == id { calibrationFilter = nil }
        if case .node(let node) = selection, graph.node(node) == nil { selection = nil }
    }

    /// An output's channels a calibration could take: those the virtual device plays straight into, in pairs.
    func calibrationGroups(_ output: UUID) -> [[Int]] { Editing.calibrationGroups(output, graph: graph) }

    /// Calibrate…: a new calibration (an empty EQ with flat bands switched off) between the virtual device and these
    /// channels of an output, named after it, as one undo step. The sound doesn't change; the Calibration view opens
    /// on it.
    @discardableResult
    func calibrate(_ output: UUID, channels: [Int]) -> UUID? {
        guard let node = node(output), let canvas = node.canvas, !channels.isEmpty else { return nil }
        let title = info.title(node)
        let name = calibrationGroups(output).count > 1 || graph.calibrationNodes(feeding: output).count > 0
            ? "\(title) \(Editing.outputsTitle(channels))" : title
        let inventory = inventory
        var made: UUID?, problem: Rules.Problem?
        edit("Calibrate") { graph in
            var working = graph
            let id = working.addCalibration(named: name, channels: channels.count)
            let placed = Node(kind: .calibration(id), canvas: canvas)
            working.nodes.append(placed)
            if let refused = Editing.spliceCalibration(placed.id, into: output, channels: channels, graph: &working,
                                                       inventory: inventory) {
                problem = refused
                return
            }
            graph = working
            made = id
        }
        endEditing()
        if let problem { alert = problem.message }
        if let made { showCalibration(made) }
        return made
    }

    /// Places a calibration on the shown canvas (+ or a double-click in the sidebar): into the selected output's first
    /// channels the virtual device plays straight into, or, with none, unwired beside the outputs.
    func placeCalibration(_ id: UUID) {
        guard let canvas, let calibration = graph.calibration(id) else { return }
        let output: Node? = if case .node(let selected) = selection, let node = node(selected), isOutputNode(node) { node } else { nil }
        let spot = freeSpot(role: .output, canvas: canvas)
        let node = Node(kind: .calibration(id), x: CanvasColumn.calibrations, y: spot.y, canvas: canvas)
        let inventory = inventory
        edit("Place Calibration") { graph in
            graph.nodes.append(node)
            if let output, let group = Editing.calibrationGroups(output.id, graph: graph).first {
                Editing.spliceCalibration(node.id, into: output.id, channels: Array(group.prefix(calibration.channels)),
                                          graph: &graph, inventory: inventory)
            }
        }
        endEditing()
        selection = .node(node.id)
    }

    /// The calibrations the Calibration view offers: those placed on the shown canvas first, then the others.
    var calibrationChoices: [Calibration] {
        let here = Set(canvasNodes.compactMap(\.calibrationID))
        return graph.calibrations.filter { here.contains($0.id) } + graph.calibrations.filter { !here.contains($0.id) }
    }

    /// The calibration the Calibration view shows: the selected node's (a calibration node, or the first an output
    /// plays through), the one it showed last, or the first on this canvas.
    var shownCalibration: Calibration? {
        if case .node(let id) = selection, let node = node(id) {
            if let calibration = node.calibrationID.flatMap(graph.calibration) { return calibration }
            if let first = graph.calibrationNodes(feeding: id).first?.node.calibrationID.flatMap(graph.calibration) {
                return first
            }
        }
        if let id = calibrationShown, let calibration = graph.calibration(id) { return calibration }
        return calibrationChoices.first
    }

    /// Opens the Calibration view on a calibration (selecting a node of it on this canvas, if there is one, so the
    /// inspector shows it too).
    func showCalibration(_ id: UUID) {
        if calibrationFilter?.calibration != id { calibrationFilter = nil }
        calibrationShown = id
        selection = canvasNodes.first { $0.calibrationID == id }.map { .node($0.id) }
        workspace = .calibration
    }

    /// "Outputs 3–4 of Desk Interface", or where else it is placed, or "Not placed".
    func calibrationPlace(_ id: UUID) -> String {
        if let wiring = graph.calibrationWiring(id, preferring: canvas) {
            let outputs = wiring.channels.compactMap { $0 }
            let device = graph.virtualDevice(wiring.node.canvas ?? UUID())
            let here = wiring.node.canvas == canvas || device == nil ? "" : " (\(device!.name))"
            return "\(Editing.outputsTitle(outputs)) of \(info.title(wiring.output))\(here)"
        }
        let placed = graph.placements(of: id)
        if placed.isEmpty { return "Not placed" }
        let canvases = Set(placed.compactMap(\.canvas)).compactMap(graph.virtualDevice).map(\.name).sorted()
        return "On \(canvases.joined(separator: ", ")), not wired to an output"
    }

    /// Renames a node. A virtual device's node renames the device; any other node gets the user's own name, and an
    /// empty name (or the device's or app's own) gives it that name back.
    func renameNode(_ id: UUID, to name: String) {
        renaming = nil
        guard let node = node(id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let calibration = node.calibrationID { return renameCalibration(calibration, to: trimmed) }
        if case .virtualDevice(let device) = node.kind {
            renameVirtualDevice(device, to: trimmed)
            return
        }
        let custom = trimmed == info.originalTitle(node) ? nil : Node.customName(trimmed)
        guard custom != node.name else { return }
        updateNode(id, "Rename") { $0.name = custom }
        endEditing()
    }

    /// Changes the tilt, bass and treble on top of a headphone preset or the user's own EQ (nil, or none: as it came).
    func setHeadphoneAdjustment(_ adjustment: CalibrationTarget?, calibration: UUID) {
        updateCalibration(calibration, adjustment == nil ? "Reset Target" : "Change Target") {
            $0.profile = $0.profile.adjusted(adjustment)
        }
        endEditing()
    }

    /// The correction works only from `low` (nil: the bottom of the whole range) up to `high`, leaving the rest as it
    /// is: a measured profile is fitted again from its measurements, a preset to its own curve.
    func setCalibrationRange(_ low: Double?, _ high: Double, calibration: UUID) {
        fit(calibration, "Change Correction Range") { ($0.low, $0.high) = (low, high) }
    }

    /// The target's tilt, bass and treble: played on top of a preset or the own EQ at once, or fitted again for a
    /// measured profile.
    func setCalibrationTarget(_ shape: CalibrationTarget, calibration: UUID) {
        guard let profile = calibrationProfile(calibration), profile.hasTargetShape else { return }
        if profile.isAdjustable { return setHeadphoneAdjustment(shape, calibration: calibration) }
        fit(calibration, "Change Target") { $0.target = shape.normalized }
    }

    /// Puts a saved target (nil: Flat) on a correction: its filters at once, its tilt, bass and treble as
    /// `setCalibrationTarget` does.
    func applyTarget(_ target: SavedTarget?, calibration: UUID) {
        guard let profile = calibrationProfile(calibration) else { return }
        let target = target ?? SavedTarget(name: "Flat", shape: .flat, filters: [])
        if profile.isAdjustable || !profile.canRefit {
            updateCalibration(calibration, "Use Target \u{201C}\(target.name)\u{201D}") { $0.profile = target.applied(to: $0.profile) }
            endEditing()
        } else {
            if (profile.customFilters ?? []) != target.filters {
                setCustomFilters(target.filters, calibration: calibration, "Use Target \u{201C}\(target.name)\u{201D}")
            }
            setCalibrationTarget(target.shape, calibration: calibration)
        }
    }

    /// Saves a correction's target under a name (replacing a saved target of that name) for any output to use.
    func saveTarget(named name: String, from profile: CalibrationProfile) {
        targetLibrary.save(name, profile: profile)
        saveTargets()
    }

    @discardableResult
    func renameTarget(_ id: UUID, to name: String) -> Bool {
        guard targetLibrary.rename(id, to: name) else { return false }
        saveTargets()
        return true
    }

    func deleteTarget(_ id: UUID) {
        targetLibrary.delete(id)
        saveTargets()
    }

    private func saveTargets() {
        guard !isDemo, !isUninstalled else { return }
        do {
            try targetLibrary.save(to: store.folder)
        } catch {
            alert = "Your targets couldn't be saved: \(error.localizedDescription)"
        }
    }

    /// A range and target a correction is being fitted to.
    struct PendingFit: Equatable {
        var low: Double?
        var high: Double
        var target: CalibrationTarget
    }

    /// The range a correction shows: the one being fitted, while it is, or its own.
    func calibrationRange(_ calibration: UUID, of profile: CalibrationProfile) -> (low: Double?, high: Double) {
        pendingFits[calibration].map { ($0.low, $0.high) } ?? (profile.limits.lowFrequency, profile.limits.highFrequency)
    }

    /// Fits a correction again for another range or target (a measured profile from its measurements, a preset to its
    /// own curve). It takes a moment (longer with many channels), so it runs in the background and lands as one undo
    /// step; what was asked for shows at once, and what was edited meanwhile (custom filters, a preset's adjustment)
    /// is kept. A range and a target asked for one after the other are fitted together.
    private func fit(_ effect: UUID, _ name: String, _ change: (inout PendingFit) -> Void) {
        guard let profile = calibrationProfile(effect) else { return }
        var wanted = pendingFits[effect]
            ?? PendingFit(low: profile.limits.lowFrequency, high: profile.limits.highFrequency, target: profile.target)
        change(&wanted)
        rangeTasks[effect]?.cancel()  // a fit asked for a moment ago and still running doesn't land
        rangeTasks[effect] = nil
        pendingFits[effect] = nil
        let refits = profile.canRefit && !profile.isAdjustable
        guard profile.limits.lowFrequency != wanted.low || profile.limits.highFrequency != wanted.high
                || (refits && profile.target != wanted.target) else { return }
        pendingFits[effect] = wanted
        rangeTasks[effect] = Task { [weak self] in
            let fitted = await Task.detached(priority: .userInitiated) { () -> CalibrationProfile in
                guard refits else { return profile.limited(from: wanted.low, to: wanted.high) }
                var limits = profile.limits
                limits.lowFrequency = wanted.low
                limits.highFrequency = max(wanted.high, (wanted.low ?? 0) * 1.5)
                return profile.refitted(target: wanted.target, limits: limits, alignsSpeakers: profile.alignment?.isOn ?? true)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.pendingFits[effect] = nil
            self.rangeTasks[effect] = nil
            guard let current = self.calibrationProfile(effect), current.id == profile.id,
                  current.channels == profile.channels, current.fullRange == profile.fullRange,
                  current.measurements == profile.measurements else { return }  // replaced meanwhile
            var updated = current
            (updated.channels, updated.preamp, updated.limits) = (fitted.channels, fitted.preamp, fitted.limits)
            (updated.fullRange, updated.alignment, updated.target) = (fitted.fullRange, fitted.alignment, fitted.target)
            self.updateCalibration(effect, name) { $0.profile = updated }
            self.endEditing()
        }
    }

    /// The custom bells and shelves played after a correction (one undo step named `name`).
    func setCustomFilters(_ filters: [CalibrationFilter], calibration: UUID, _ name: String = "Change Filter") {
        updateCalibration(calibration, name) { $0.profile = $0.profile.withCustomFilters(filters.map { $0.clampedForCustom() }) }
        endEditing()
        if calibrationAudition?.calibration == calibration { play(nil, in: calibration) }
    }

    /// While a filter's point is dragged on the graph: heard at once, not yet an edit (nil: what is saved again).
    func auditionCustomFilters(_ filters: [CalibrationFilter]?, calibration: UUID) {
        guard let filters, let profile = calibrationProfile(calibration) else { return play(nil, in: calibration) }
        play(profile.withCustomFilters(filters.map { $0.clampedForCustom() }), in: calibration)
    }

    /// Plays `profile` in a calibration, where routing runs, without it being an edit (nil: what is saved again).
    private func play(_ profile: CalibrationProfile?, in calibration: UUID) {
        calibrationAudition = profile.map { (calibration, $0) }
        replan()
    }

    func calibrationProfile(_ calibration: UUID) -> CalibrationProfile? { graph.calibration(calibration)?.profile }

    /// Saves one channel's filters and the preamp as a parametric EQ preset, the adjustment's filters after the
    /// preset's (delays and levels aren't part of it).
    func exportEQPreset(_ profile: CalibrationProfile, channel: Int = 0) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let suffix = profile.channels.count > 1 ? " (channel \(channel + 1))" : ""
        panel.nameFieldStringValue = "\(profile.name)\(suffix).txt"
        panel.message = "Saves the filters and preamp as a parametric EQ preset."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try profile.preset(channel: channel).text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            alert = "The preset couldn't be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Measuring

    /// A speaker measurement on real devices. It runs in this process (also when Junction Helper routes), so the
    /// Microphone permission it needs is Junction's own: ask with `requestMicrophoneForMeasuring` first. The sinks
    /// using the output or the microphone are held where routing runs, here or in the helper, until it finishes.
    func makeMeasurement(_ configuration: MeasurementEngine.Configuration) -> MeasurementEngine {
        let device = CoreAudioMeasurementDevice(outputUID: configuration.outputUID, outputName: configuration.outputName,
                                                micUID: configuration.micUID, micName: configuration.micName,
                                                micChannel: configuration.micChannel)
        let routing: MeasurementRouting? = router ?? helper
        return MeasurementEngine(configuration: configuration, plan: plan, device: device, routing: routing)
    }

    /// Asks macOS (the usual prompt, naming Junction) for this process's Microphone permission; `done` gets whether
    /// it is allowed.
    func requestMicrophoneForMeasuring(_ done: @escaping @Sendable (Bool) -> Void) {
        guard !isDemo else { return done(false) }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio, completionHandler: done)
        default: done(false)
        }
    }

    /// The output channels a calibration's measurement plays on, in its channel order: those its first channels play
    /// (up to the first one wired nowhere), where it is placed on the shown canvas first. With the output, and a note
    /// when it is placed in more than one way.
    func measuredOutputs(_ calibration: UUID) -> (output: Node, channels: [Int], note: String?)? {
        guard let wiring = graph.calibrationWiring(calibration, preferring: canvas) else { return nil }
        let channels = wiring.channels.prefix { $0 != nil }.compactMap { $0 }
        guard !channels.isEmpty else { return nil }
        let wirings = Set(graph.placements(of: calibration).compactMap { placement -> [Int?]? in
            let outs = graph.cables.filter { $0.from.node == placement.id }
            guard !outs.isEmpty else { return nil }
            return (0..<(graph.calibration(calibration)?.channels ?? 0)).map { k in outs.first { $0.from.channel == k }?.to.channel }
        })
        let note = wirings.count > 1
            ? "This calibration plays on more than one output. Junction measures \(Editing.outputsTitle(channels)) of \(info.title(wiring.output))."
            : nil
        return (wiring.output, channels, note)
    }

    /// Calibrate Speakers…: opens the sheet for a calibration, measuring the device outputs it plays.
    func calibrateSpeakers(_ calibration: UUID) {
        guard graph.calibration(calibration) != nil else { return }
        guard let (output, channels, _) = measuredOutputs(calibration), let device = currentDevice(output) else {
            alert = "This calibration isn't playing on a device right now, so there is nothing to measure. Wire it from the virtual device to the speakers' outputs first."
            return
        }
        let microphones = inventory.inputDevices.map {
            SpeakerCalibration.Microphone(uid: $0.uid, name: $0.name, channels: $0.inputChannels)
        }
        let labels = info.channelLabels(output, outputs: false)
        let names = channels.map { $0 < labels.count ? labels[$0] : "\($0 + 1)" }
        speakerCalibration = SpeakerCalibration(
            calibration: calibration, outputUID: device.uid, outputName: device.name, outputChannels: channels,
            channelNames: names, microphones: microphones, defaultMicUID: inventory.defaultInputUID, host: self)
    }

    /// Adjust…: the results of a measured profile, refitted from its saved measurements without measuring.
    func adjustCalibration(_ calibration: UUID) {
        guard let profile = calibrationProfile(calibration), profile.canRefit else { return }
        let names = measuredOutputs(calibration).map { wiring in
            let labels = info.channelLabels(wiring.output, outputs: false)
            return wiring.channels.map { $0 < labels.count ? labels[$0] : "\($0 + 1)" }
        } ?? profile.measuredChannels.map { "\($0 + 1)" }
        speakerCalibration = SpeakerCalibration(adjusting: profile, calibration: calibration, channelNames: names, host: self)
    }

    /// Cancel: stops a measurement, and the output plays what is saved again.
    func closeSpeakerCalibration() {
        speakerCalibration?.cancel()
        speakerCalibration = nil
    }

    /// Opens a microphone calibration file for the Calibrate Speakers sheet.
    func chooseMicCalibration(for calibration: SpeakerCalibration) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text]
        panel.allowsOtherFileTypes = true
        panel.message = "Choose your measurement microphone's calibration file: a text file of frequency and dB lines."
        panel.prompt = "Load"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        calibration.loadMicCalibration(url)
    }

    /// The delay a node's effects add where it runs (from the routing's status), or nil when it isn't running.
    func effectLatency(_ node: UUID) -> TimeInterval? {
        let values = statuses.values.compactMap { $0.effectLatencies?[node] }
        return values.isEmpty ? nil : values.max()
    }

    /// Why an effect is left out of its chain, if it is.
    func effectProblem(_ effect: UUID) -> String? {
        statuses.values.lazy.compactMap { $0.effectProblems?[effect] }.first
    }

    /// For a plugin running on some of its channels only: which, and which it can be set to.
    func effectFit(_ effect: UUID) -> EffectFit? {
        statuses.values.lazy.compactMap { $0.effectFits?[effect] }.first
    }

    /// Chooses the channels a plugin that doesn't take them all runs on (nil: automatically).
    func setEffectChannels(_ effect: UUID, in node: UUID, _ channels: [Int]?) {
        updateNode(node, "Change Effect Channels") { node in
            guard let index = node.effects.firstIndex(where: { $0.id == effect }) else { return }
            node.effects[index].channels = channels
        }
        endEditing()
    }

    // MARK: Plugins

    /// Opens the plugin picker for a node's chain, with the effect Audio Units installed right now (the routing log
    /// says how many, and what changed since the picker last opened).
    func showPluginPicker(for node: UUID) {
        if isDemo {
            plugins = Demo.plugins
        } else {
            let started = Date()
            let listed = PluginCatalog.installed()
            note(PluginCatalog.listedMessage(listed, previous: listedPlugins, seconds: Date().timeIntervalSince(started)))
            listedPlugins = listed
            plugins = listed
        }
        pluginPicker = PluginPickerRequest(node: node)
    }

    func addPlugin(_ plugin: PluginInfo, to node: UUID) {
        add(Effect(plugin: plugin), titled: plugin.name, to: node)
    }

    /// Whether an effect's Audio Unit is on this Mac (looked up again after a few seconds, so installing or removing
    /// a plugin shows soon).
    func isInstalled(_ effect: Effect) -> Bool {
        guard effect.isPlugin else { return true }
        if isDemo { return Demo.plugins.contains { $0.matches(effect) } }
        let key = "\(effect.type) \(effect.subtype) \(effect.manufacturer)"
        if let known = installedPlugins[key], Date().timeIntervalSince(known.checked) < 5 { return known.installed }
        let installed = PluginCatalog.isInstalled(effect)
        installedPlugins[key] = (installed, Date())
        return installed
    }

    /// Opens a plugin's own window in the process that runs it (Junction Helper, or Junction itself).
    func openPluginWindow(_ effect: Effect, in node: UUID) {
        let title = "\(effect.title) · \(self.node(node).map(info.name) ?? "Junction")"
        if let helper {
            helper.openPluginWindow(effect.id, title: title) { problem in
                MainActor.assumeIsolated { if let problem { AppModel.shared.alert = problem } }
            }
        } else if let router {
            if let problem = router.openPluginWindow(effect.id, title: title) { alert = problem }
        } else {
            alert = "\(effect.title)'s window opens while routing is on and its node is connected."
        }
    }

    /// A plugin's window changed its state: keep it with the graph (not an undo step: the plugin changed itself).
    func adoptEffectState(_ effect: UUID, _ state: Data) {
        var updated = graph
        for node in updated.nodes.indices {
            guard let index = updated.nodes[node].effects.firstIndex(where: { $0.id == effect }),
                  updated.nodes[node].effects[index].state != state else { continue }
            updated.nodes[node].effects[index].state = state
            graph = updated
            return
        }
    }

    /// What an effect costs where it runs (CPU, delay), as the router last measured it.
    func effectCost(_ effect: UUID) -> EffectCost? {
        statuses.values.lazy.compactMap { $0.effectCosts?[effect] }.first
    }

    /// Whether an effect holds up the audio thread and is offered for bypass.
    func isStalling(_ effect: Effect) -> Bool {
        !effect.bypass && !keptStallingEffects.contains(effect.id)
            && statuses.values.contains { $0.stallingEffects?.contains(effect.id) == true }
    }

    /// The user keeps a stalling effect running: stop offering to bypass it.
    func keepStallingEffect(_ effect: UUID) { keptStallingEffects.insert(effect) }

    func updateCable(_ id: UUID, _ name: String = "Change Level", _ change: (inout Cable) -> Void) {
        edit(name, coalescing: "cable \(id) \(name)") { graph in
            guard let index = graph.cables.firstIndex(where: { $0.id == id }) else { return }
            change(&graph.cables[index])
        }
    }

    /// Removes a node from its canvas; a virtual device's own node stays (it is the canvas).
    func removeNode(_ id: UUID) {
        guard let node = graph.node(id), !isDeviceNode(node) else { return }
        edit("Remove \(info.title(node))") { Editing.remove([id], from: &$0) }
    }

    func isDeviceNode(_ node: Node) -> Bool { Editing.isDeviceNode(node) }

    func removeCable(_ id: UUID) {
        edit("Disconnect") { $0.cables.removeAll { $0.id == id } }
    }

    /// The nodes selected on the canvas (one or several).
    var selectedNodes: Set<UUID> { selection?.nodeIDs ?? [] }

    func isSelected(_ node: UUID) -> Bool { selection?.contains(node: node) ?? false }

    /// A click on a node: selects it alone, or with ⇧ or ⌘ adds it to (or takes it out of) the selection.
    func click(_ node: UUID, extending: Bool) {
        selection = extending ? Selection.toggling(node, in: selection) : .node(node)
    }

    /// A click on a cable: selects it alone, or with ⇧ or ⌘ adds it to (or takes it out of) the selected cables.
    func click(cable: UUID, extending: Bool) {
        selection = extending ? Selection.toggling(cable: cable, in: selection) : .cable(cable)
    }

    /// A drag box: selects the nodes it touches or, if none, the cables it crosses (added to the selection with ⇧).
    func select(in rect: CGRect, extending: Bool) {
        guard let canvas else { return }
        let nodes = Editing.nodes(in: rect, canvas: canvas, graph: graph, inventory: inventory)
        let cables = nodes.isEmpty ? Editing.cables(in: rect, canvas: canvas, graph: graph) : []
        selection = Selection.boxed(nodes, cables: cables, extending: extending ? selection : nil)
    }

    func selectAll() {
        selection = Selection.of(Set(canvasNodes.map(\.id)))
    }

    /// Delete: the selected cables, or the selected nodes. The virtual device alone asks first (it takes its canvas with
    /// it); in a selection of several it stays.
    func deleteSelection() {
        switch selection {
        case .node(let id):
            if let node = graph.node(id), case .virtualDevice(let device) = node.kind {
                deviceToDelete = device
            } else {
                removeNode(id)
            }
        case .nodes(let ids):
            edit("Remove Nodes") { Editing.remove(ids, from: &$0) }
        case .cable(let id): removeCable(id)
        case .cables(let ids): edit("Disconnect \(ids.count) Cables") { $0.cables.removeAll { ids.contains($0.id) } }
        case nil: break
        }
    }

    /// Whether the selection has nodes that can be copied (anything but the canvas's device).
    var canCopy: Bool { Editing.copy(selectedNodes, from: graph) != nil }

    func copySelection() {
        guard let copied = Editing.copy(selectedNodes, from: graph) else { return }
        clipboard = copied
        guard let data = try? JSONEncoder().encode(copied) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: NSPasteboard.PasteboardType(Clipboard.pasteboardType))
        clipboardChangeCount = pasteboard.changeCount
    }

    func cutSelection() {
        copySelection()
        guard clipboard != nil else { return }
        let ids = selectedNodes
        edit("Cut") { Editing.remove(ids, from: &$0) }
    }

    var canPaste: Bool { clipboard != nil && canvas != nil }

    /// Pastes the copied nodes onto the shown canvas (which can be another device's) and selects them. Cables that
    /// wouldn't be allowed here are left out.
    func paste() {
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount != clipboardChangeCount {  // copied elsewhere since, or by another Junction
            clipboard = pasteboard.data(forType: NSPasteboard.PasteboardType(Clipboard.pasteboardType))
                .flatMap { try? JSONDecoder().decode(Clipboard.self, from: $0) }
            clipboardChangeCount = pasteboard.changeCount
        }
        guard let clipboard, let canvas else { return }
        paste(clipboard, name: "Paste", onto: canvas)
    }

    func duplicateSelection() {
        guard let canvas, let copied = Editing.copy(selectedNodes, from: graph) else { return }
        paste(copied, name: "Duplicate", onto: canvas)
    }

    private func paste(_ clipboard: Clipboard, name: String, onto canvas: UUID) {
        var pasted: Set<UUID> = []
        let inventory = inventory
        edit(name) { pasted = Editing.paste(clipboard, into: &$0, canvas: canvas, inventory: inventory) }
        selection = Selection.of(pasted)
    }

    /// Tidy Up: sources on the left, the device in the middle, outputs on the right, none overlapping.
    func tidyUp() {
        guard let canvas else { return }
        let inventory = inventory
        edit("Tidy Up") { Editing.tidyUp(&$0, canvas: canvas, inventory: inventory) }
    }

    /// Connects two channels; returns why not when it can't.
    @discardableResult
    func connect(from: PortRef, to: PortRef) -> Rules.Problem? {
        if let problem = Rules.check(from: from, to: to, graph: graph, inventory: inventory) { return problem }
        let cable = Cable(from: from, to: to)
        edit("Connect") { $0.cables.append(cable) }
        selection = .cable(cable.id)
        return nil
    }

    /// Connects every channel of one node to the next node's channels in order.
    @discardableResult
    func connectAll(from source: UUID, to target: UUID) -> Rules.Problem? {
        let cables = Rules.busCables(from: source, to: target, graph: graph, inventory: inventory)
        guard !cables.isEmpty else {
            let outputs = graph.node(source).map { info.ports($0).outputs } ?? 0
            let inputs = graph.node(target).map { info.ports($0).inputs } ?? 0
            if outputs == 0 || inputs == 0 { return .noSuchPort }
            return Rules.check(from: PortRef(node: source, channel: 0), to: PortRef(node: target, channel: 0),
                               graph: graph, inventory: inventory) ?? .alreadyConnected
        }
        edit("Connect All Channels") { $0.cables.append(contentsOf: cables) }
        return nil
    }

    /// A click in the inspector's patch grid: connects the two channels, or disconnects them, leaving the selection as it
    /// is. Returns why not when it can't connect them.
    @discardableResult
    func toggleCable(from: PortRef, to: PortRef) -> Rules.Problem? {
        var updated = graph
        let connected = graph.cables.contains { $0.from == from && $0.to == to }
        if let problem = Editing.toggleCable(from: from, to: to, in: &updated, inventory: inventory) { return problem }
        edit(connected ? "Disconnect" : "Connect") { $0 = updated }
        return nil
    }

    func disconnectAll(_ node: UUID) {
        edit("Disconnect") { $0.cables.removeAll { $0.from.node == node || $0.to.node == node } }
    }

    /// Removes the cables between two nodes, in either direction.
    func disconnect(_ a: UUID, _ b: UUID) {
        edit("Disconnect") {
            $0.cables.removeAll { ($0.from.node == a && $0.to.node == b) || ($0.from.node == b && $0.to.node == a) }
        }
    }

    /// The nodes a node has cables to or from, in canvas order.
    func linkedNodes(_ node: UUID) -> [Node] {
        let ids = Set(graph.cables.compactMap { $0.from.node == node ? $0.to.node : ($0.to.node == node ? $0.from.node : nil) })
        return graph.nodes.filter { ids.contains($0.id) }
    }

    /// Moves a cable's input end to another channel, keeping its level. Returns why not when it can't.
    @discardableResult
    func moveCable(_ id: UUID, to port: PortRef) -> Rules.Problem? {
        var updated = graph
        if let problem = Rules.move(id, to: port, in: &updated, inventory: inventory) { return problem }
        edit("Move Cable") { $0 = updated }
        selection = .cable(id)
        return nil
    }

    // MARK: Virtual devices

    /// Creates a virtual device and shows its (empty) canvas.
    @discardableResult
    func addVirtualDevice(name: String? = nil, channels: Int = 2) -> VirtualDevice? {
        guard graph.virtualDevices.count < VirtualDevice.maximumCount else {
            alert = "Junction can publish up to \(VirtualDevice.maximumCount) virtual devices."
            return nil
        }
        let base = name ?? "Virtual Device"
        var candidate = base, number = 2
        while graph.virtualDevices.contains(where: { $0.name == candidate }) {
            candidate = "\(base) \(number)"
            number += 1
        }
        let device = VirtualDevice(name: candidate, channels: channels)
        edit("New Virtual Device") { graph in
            graph.virtualDevices.append(device)
            graph.nodes.append(Node(kind: .virtualDevice(device.id), x: CanvasColumn.device, y: 60, canvas: device.id))
        }
        pickedCanvas = device.id
        selection = nil
        return device
    }

    /// Which sides of a virtual device apps see, or hides it from them.
    func setAppsSee(_ id: UUID, _ value: AppsSee) {
        switch value {
        case .hidden:
            updateVirtualDevice(id, "Hide from Apps") { $0.isHidden = true }
        case .sides(let direction):
            updateVirtualDevice(id, "Change What Apps See") { device in
                device.isHidden = false
                device.direction = direction
            }
        }
        endEditing()
    }

    /// Renames a virtual device (an empty name keeps the old one).
    func renameVirtualDevice(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != graph.virtualDevice(id)?.name else { return }
        updateVirtualDevice(id, "Rename") { $0.name = trimmed }
        endEditing()
    }

    func updateVirtualDevice(_ id: UUID, _ name: String = "Change Virtual Device", _ change: (inout VirtualDevice) -> Void) {
        let inventory = inventory
        edit(name, coalescing: "device \(id) \(name)") { updated in
            guard let index = updated.virtualDevices.firstIndex(where: { $0.id == id }) else { return }
            change(&updated.virtualDevices[index])
            let name = updated.virtualDevices[index].name.trimmingCharacters(in: .whitespaces)
            updated.virtualDevices[index].name = name.isEmpty ? "Virtual Device" : name
            let info = NodeInfo(graph: updated, inventory: inventory)
            updated.pruneCables { info.ports($0) }
        }
    }

    /// Deletes a virtual device with its canvas.
    func removeVirtualDevice(_ id: UUID) {
        let name = graph.virtualDevice(id)?.name ?? "Virtual Device"
        edit("Delete \(name)") { $0.removeVirtualDevice(id) }
    }

    /// Makes the "stream without chat" setup and shows its canvas.
    func addStreamWithoutChat(excluding apps: [AppRef], deviceName: String) {
        addTemplate("Stream Without Chat", deviceName: deviceName) {
            Templates.streamWithoutChat(&$0, excluding: apps, deviceName: deviceName)
        }
    }

    /// Makes a template's setup (one undo step) and shows its device's canvas.
    func addTemplate(_ name: String, deviceName: String, _ make: (inout Graph) -> VirtualDevice) {
        guard graph.virtualDevices.count < VirtualDevice.maximumCount
                || graph.virtualDevices.contains(where: { $0.name == deviceName }) else {
            alert = "Junction can publish up to \(VirtualDevice.maximumCount) virtual devices."
            return
        }
        var device: VirtualDevice?
        edit(name) { device = make(&$0) }
        if let device { pickedCanvas = device.id }
        selection = nil
    }

    /// Apps to offer a template: using audio now, the installed ones of `known`, and `picked`.
    func appCandidates(installed: [AppRef], picked: [AppRef] = []) -> [AppRef] {
        Templates.appCandidates(usingAudio: inventory.apps.map(\.ref), installed: installed, picked: picked)
    }

    // MARK: Scenes

    /// Saves the current setup as a new scene, which becomes the active one.
    func addScene(named name: String) {
        let scene = RoutingScene(name: sceneName(name), capturing: graph)
        edit("New Scene") { graph in
            graph.scenes.append(scene)
            graph.activeScene = scene.id
        }
    }

    /// Replaces a scene with the current setup; it becomes the active one.
    func updateScene(_ id: UUID) {
        let name = graph.scenes.first { $0.id == id }?.name ?? "Scene"
        if edit("Update \(name)", { graph in
            guard let index = graph.scenes.firstIndex(where: { $0.id == id }) else { return }
            graph.scenes[index] = RoutingScene(id: id, name: graph.scenes[index].name, capturing: graph)
            graph.activeScene = id
        }) {
            note("Updated scene \(name) from the current setup")
        }
    }

    func renameScene(_ id: UUID, to name: String) {
        let name = sceneName(name)
        edit("Rename Scene") { graph in
            guard let index = graph.scenes.firstIndex(where: { $0.id == id }) else { return }
            graph.scenes[index].name = name
        }
    }

    func deleteScene(_ id: UUID) {
        let name = graph.scenes.first { $0.id == id }?.name ?? "Scene"
        edit("Delete \(name)") { graph in
            graph.scenes.removeAll { $0.id == id }
            if graph.activeScene == id { graph.activeScene = nil }
        }
    }

    /// Switches to a scene (one undo step). Only canvases that differ change, so the router rebuilds, cross-faded,
    /// just the sinks whose structure changed; the others keep playing with their new levels.
    func switchToScene(_ id: UUID) {
        guard let scene = graph.scenes.first(where: { $0.id == id }) else { return }
        let inventory = inventory
        if edit("Switch to \(scene.name)", { Scenes.apply(scene, to: &$0, inventory: inventory) }) {
            note("Switched to scene \(scene.name)")
        }
    }

    /// The scene the setup is in right now, if any.
    var currentScene: UUID? { Scenes.current(in: graph) }

    /// The scene last switched to, saved or updated, when the setup has changed since (see `Scenes.changed`).
    var changedScene: UUID? { Scenes.changed(in: graph) }

    private func sceneName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? Scenes.newName(in: graph) : trimmed
    }

    // MARK: MIDI

    /// MIDI learn: the next control moved on any MIDI controller drives `target`. Again, or nil, stops it.
    func learnMIDI(_ target: MIDITarget?) {
        let target = target == midiLearning ? nil : target
        midiLearning = target
        if let helper { helper.learnMIDI(target) } else { midiControl.learn(target) }
    }

    func cancelMIDILearn() { if midiLearning != nil { learnMIDI(nil) } }

    func midiMapping(for target: MIDITarget) -> MIDIMapping? { graph.midiMapping(for: target) }

    /// What a mapping drives, in words.
    func describe(_ target: MIDITarget) -> String { graph.describe(target, inventory: inventory) }

    func removeMIDIMapping(_ id: UUID) {
        edit("Remove MIDI Control") { $0.midi.removeAll { $0.id == id } }
    }

    func setMIDIMode(_ id: UUID, _ mode: MIDIControlMode) {
        edit("Change MIDI Control") { graph in
            guard let index = graph.midi.firstIndex(where: { $0.id == id }) else { return }
            graph.midi[index].mode = mode
        }
    }

    /// Messages from a controller while routing runs here.
    private func receiveMIDI(_ messages: [MIDIMessage], from source: String?) {
        var working = heardGraph
        var actions: [MIDIAction] = []
        for message in messages {
            for action in midiControl.handle(message, from: source, graph: working)
            where action.apply(to: &working, inventory: inventory) {
                actions.append(action)
            }
        }
        adoptMIDI(actions, log: true)
    }

    /// Makes the changes MIDI made where routing runs. Moving a control isn't an undo step (the controller still shows
    /// where it is); a learned mapping is.
    private func adoptMIDI(_ actions: [MIDIAction], log: Bool = false) {
        var updated = graph
        var learned: [MIDIMapping] = []
        for action in actions {
            if case .learned(let mapping) = action {
                learned.append(mapping)
            } else if case .cableLevel(let id, let dB) = action {
                moveLevel(cable: id, to: dB, undoable: false)  // a controller's fader moves like one on screen
            } else {
                action.apply(to: &updated, inventory: inventory)
                if log, case .scene(let id) = action, let scene = graph.scenes.first(where: { $0.id == id }) {
                    note("Switched to scene \(scene.name) from MIDI")
                }
            }
        }
        if updated != graph { graph = updated }
        guard !learned.isEmpty else { return }
        midiLearning = nil
        let inventory = inventory
        edit("Learn MIDI Control") { graph in
            for mapping in learned { MIDIAction.learned(mapping).apply(to: &graph, inventory: inventory) }
        }
        endEditing()
        if log, let mapping = learned.last {
            note("MIDI learn: \(mapping.trigger.title) now drives \(describe(mapping.target))")
        }
    }

    /// Snapshot mode: show MIDI learn waiting for a control, and made-up controllers.
    func setDemoMIDI(learning: MIDITarget?, sources: [String]) {
        guard isDemo else { return }
        midiLearning = learning
        midiSources = sources
    }

    // MARK: Mixer and monitor

    /// The shown canvas's strips (see `Mixer.strips`).
    var mixerStrips: [MixerStrip] { canvas.map { Mixer.strips(on: $0, graph: graph, inventory: inventory) } ?? [] }


    /// The shown canvas's monitor, if it has one.
    var monitor: MonitorMix? { canvas.flatMap(graph.monitor(for:)) }

    /// Pans a strip by changing its cables' levels (one undo step per drag).
    func setPan(_ pan: Double, of node: UUID) {
        moveFader(Self.panKey(node: node), "Change Pan", value: pan) { Mixer.setPan(pan, of: node, in: &$0) }
    }

    /// Moves the shown canvas's monitor level (see `moveFader`).
    func moveMonitorLevel(to dB: Double) {
        guard let canvas else { return }
        moveFader(Self.monitorKey(canvas: canvas), "Change Monitor Level", value: dB) { graph in
            graph.updateMonitor(for: canvas) { $0.gainDB = dB }
        }
    }

    /// Moves a strip's level in the shown canvas's monitor (see `moveFader`).
    func moveMonitorSend(_ send: MonitorSend) {
        guard let canvas else { return }
        moveFader(Self.sendKey(canvas: canvas, node: send.node), "Change Monitor Level", value: send.gainDB) { graph in
            graph.updateMonitor(for: canvas) { $0.setSend(send) }
        }
    }

    /// Changes the shown canvas's monitor as one undo step (several in a row with the same name, as a fader drag).
    func updateMonitor(_ name: String, _ change: (inout MonitorMix) -> Void) {
        guard let canvas else { return }
        edit(name, coalescing: "monitor \(canvas) \(name)") { $0.updateMonitor(for: canvas, change) }
    }

    /// Where a monitor can play: Default Output and every output device that isn't one of Junction's.
    var monitorOutputs: [MonitorOutput] {
        [.defaultOutput] + inventory.devices.filter { $0.outputChannels > 0 && !$0.isJunction }.map { .device($0.ref) }
    }

    func monitorOutputTitle(_ output: MonitorOutput?) -> String {
        switch output {
        case nil: "None"
        case .defaultOutput: "Default Output"
        case .device(let ref): inventory.device(ref.uid)?.name ?? ref.name
        }
    }

    func setMonitorOutput(_ output: MonitorOutput?) {
        if let output, let problem = Rules.monitorProblem(output, inventory: inventory) {
            alert = problem.message
            return
        }
        updateMonitor(output == nil ? "Turn Off Monitor" : "Choose Monitor Output") { $0.output = output }
        endEditing()
    }

    /// Solo/listen isn't an edit: it changes the graph without an undo step and starts off after a relaunch.
    private func changeListening(_ change: (inout MonitorMix) -> Void) {
        guard let canvas else { return }
        graph.updateMonitor(for: canvas, change)
    }

    func toggleSolo(_ strip: MixerStrip) { changeListening { Mixer.toggleSolo(strip, in: &$0) } }

    /// Listens to one port on the monitor (the canvas's port menu), or stops.
    func toggleListening(_ port: PortRef) {
        guard hasMonitorOutput || isListening(to: port) else {
            alert = "Choose where the monitor plays in the mixer first (View › Show Mixer)."
            return
        }
        changeListening { $0.toggleListening(port) }
    }

    func clearListening() { changeListening { $0.listening = [] } }

    func isListening(to port: PortRef) -> Bool { monitor?.isListening(to: port) ?? false }

    /// Whether the shown canvas's monitor plays somewhere (solo/listen needs it).
    var hasMonitorOutput: Bool { monitor?.output != nil }

    // MARK: Status for the canvas

    func issues(for node: UUID) -> [String] {
        var result = plan.issues[node] ?? []
        if let status = statuses[node], let message = status.message { result.insert(message, at: 0) }
        for effect in graph.node(node)?.effects ?? [] {
            if !isInstalled(effect) {
                result.append("\(effect.title) isn't installed on this Mac, so it passes the audio through. Its settings are kept.")
            } else if isStalling(effect) {
                result.append("\(effect.title) is holding up the audio. Bypass it in the inspector if you hear dropouts.")
            }
        }
        if silentTaps.contains(node) {
            result.append("No sound yet, although apps it captures are playing. If you expect some, check that \(routingProcessName) may record system audio: System Settings › Privacy & Security › Screen & System Audio Recording.")
        }
        return result
    }

    func isFailing(_ node: UUID) -> Bool { statuses[node]?.state == .failed }
    func isRunning(_ node: UUID) -> Bool { statuses[node]?.state == .running }

    func level(_ node: UUID, output: Bool, channel: Int) -> Float {
        meters[PortKey(node: node, isOutput: output, channel: channel)] ?? 0
    }

    var runningSinkCount: Int { statuses.values.filter { $0.state == .running }.count }
    var failingSinkCount: Int { statuses.values.filter { $0.state == .failed }.count }
}

extension AppModel: SpeakerCalibrationHost {
    func requestMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            requestMicrophoneForMeasuring { continuation.resume(returning: $0) }
        }
    }

    /// Heard at once, where routing runs, under the calibration's own filters; not an edit, and gone when the sheet
    /// closes.
    func audition(_ profile: CalibrationProfile?, calibration: UUID) {
        play(profile.flatMap { profile in calibrationProfile(calibration)?.replacingCorrection(with: profile) }, in: calibration)
    }

    func save(_ profile: CalibrationProfile, calibration: UUID) {
        useCorrection(profile, in: calibration, "Calibrate Speakers")
        speakerCalibration = nil
    }
}

extension AppModel: HeadphonePickerHost {
    func use(_ profile: CalibrationProfile, calibration: UUID) {
        useCorrection(profile, in: calibration, "Use Headphone Preset")
        headphonePicker = nil
    }
}
