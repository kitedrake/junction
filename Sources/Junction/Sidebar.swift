import JunctionCore
import SwiftUI

/// Virtual devices (with their on/off switches) and everything that can be added to the canvas.
struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: Binding(get: { model.canvas }, set: { if let id = $0 { model.showCanvas(id) } })) {
            // Pinning this under the list (safeAreaInset) stops the whole window from drawing on macOS 26, so it is a
            // section of the list.
            if model.driverUpdate != .upToDate {
                Section { DriverNotice() }
            }
            Section(isExpanded: isExpanded(.virtualDevices)) {
                ForEach(model.graph.virtualDevices) { device in
                    VirtualDeviceRow(device: device)
                        .tag(device.id)
                }
                if model.graph.virtualDevices.isEmpty {
                    Text("None yet. Apps see virtual devices as microphones and speakers.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Button {
                    model.addVirtualDevice()
                } label: {
                    Label("New Virtual Device", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Virtual Devices")
            }

            ScenesSection(isExpanded: isExpanded(.scenes))

            Section("Sources", isExpanded: isExpanded(.sources)) {
                PaletteRow(kind: .systemAudio(excluding: []), role: .source, title: "System Audio", detail: "Everything apps play")
                PaletteRow(kind: .defaultInput, role: .source, title: "Default Input",
                           detail: model.inventory.device(model.inventory.defaultInputUID)?.name ?? "None")
                ForEach(model.inventory.inputDevices) { device in
                    PaletteRow(kind: .device(device.ref), role: .source, title: device.name, detail: channels(device.inputChannels))
                }
            }

            Section("Apps", isExpanded: isExpanded(.apps)) {
                if model.inventory.apps.isEmpty {
                    Text("Apps appear here once they have used audio.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                ForEach(model.inventory.apps) { app in
                    PaletteRow(kind: .application(app.ref), role: .source, title: app.name, detail: app.isPlaying ? "Playing" : nil)
                }
                // Apps playing into one of Junction's devices: just that app's sound from it (not on its own canvas).
                ForEach(model.appsThroughOtherDevices) { source in
                    let device = model.graph.virtualDevice(source.device)?.name ?? "Deleted Device"
                    PaletteRow(kind: .appThroughDevice(source.app, device: source.device), role: .source,
                               title: "\(source.app.name) through \(device)", detail: "Only its sound from \(device)")
                }
            }

            Section("Outputs", isExpanded: isExpanded(.outputs)) {
                PaletteRow(kind: .defaultOutput, role: .output, title: "Default Output",
                           detail: model.inventory.device(model.inventory.defaultOutputUID)?.name ?? "None")
                ForEach(model.inventory.outputDevices) { device in
                    PaletteRow(kind: .device(device.ref), role: .output, title: device.name, detail: channels(device.outputChannels))
                }
            }

            Section("Effects", isExpanded: isExpanded(.effects)) {
                PaletteRow(kind: .effects(channels: 2), role: nil, title: "Effects",
                           detail: "A chain for part of the sound")
                    .help("Drop it on a cable to put a chain of effects there: between sources and a virtual device for a sub-mix, or between the device and some of an output's channels")
            }

            Section("Calibrations", isExpanded: isExpanded(.calibrations)) {
                ForEach(model.graph.calibrations) { calibration in
                    CalibrationRow(calibration: calibration)
                }
                Button {
                    model.newCalibration()
                } label: {
                    Label("New Calibration", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("An empty EQ to place between a virtual device and an output, then correct with headphones, a speaker measurement or an EQ file")
            }

            if case .installed(let version) = model.inventory.driver {
                Section("Driver", isExpanded: isExpanded(.driver)) {
                    Label("Junction driver \(version) installed", systemImage: "checkmark.seal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func channels(_ count: Int) -> String { count == 1 ? "1 channel" : "\(count) channels" }

    /// Whether a section is open; closing one (its header's arrow) is remembered.
    private func isExpanded(_ section: SidebarSection) -> Binding<Bool> {
        Binding(get: { !model.closedSidebarSections.contains(section.rawValue) },
                set: { open in
                    if open { model.closedSidebarSections.remove(section.rawValue) }
                    else { model.closedSidebarSections.insert(section.rawValue) }
                })
    }
}

/// The sidebar's sections that can be closed. The driver update notice can't: it asks for something.
enum SidebarSection: String, CaseIterable {
    case virtualDevices, scenes, sources, apps, outputs, effects, calibrations, driver
}

struct VirtualDeviceRow: View {
    @Environment(AppModel.self) private var model
    let device: VirtualDevice
    @State private var renaming = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            NodeIcon(kind: .virtualDevice(device.id), ports: PortCounts(inputs: device.channels, outputs: device.channels), size: 22)
            VStack(alignment: .leading, spacing: 1) {
                if renaming {
                    TextField("Name", text: $text, prompt: Text(device.name))
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onAppear {
                            text = device.name
                            focused = true
                        }
                        .onSubmit { finishRenaming(keep: true) }
                        .onExitCommand { finishRenaming(keep: false) }
                        .onChange(of: focused) { _, now in if !now, renaming { finishRenaming(keep: true) } }
                        .accessibilityLabel("Name")
                        .help("Return to rename, Escape to keep the name")
                } else {
                    Text(device.name).lineLimit(1)
                }
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { device.isEnabled },
                set: { value in model.updateVirtualDevice(device.id, value ? "Turn On" : "Turn Off") { $0.isEnabled = value } }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .help(device.isEnabled ? "On: apps can use it" : "Off: apps don't see it")
        }
        // Dropped on its own canvas, the device moves there.
        .draggable(PaletteItem(kind: .virtualDevice(device.id), role: nil))
        .contextMenu {
            Button(device.isEnabled ? "Turn Off" : "Turn On") {
                model.updateVirtualDevice(device.id, device.isEnabled ? "Turn Off" : "Turn On") { $0.isEnabled.toggle() }
            }
            Button("Rename…") { renaming = true }
            Menu("Apps See It As") {
                ForEach(AppsSee.all, id: \.self) { choice in
                    Toggle(choice.title, isOn: Binding(
                        get: { AppsSee(device) == choice },
                        set: { _ in model.setAppsSee(device.id, choice) }))
                }
            }
            Divider()
            Button("Delete Virtual Device…", role: .destructive) { model.deviceToDelete = device.id }
        }
    }

    private func finishRenaming(keep: Bool) {
        guard renaming else { return }
        renaming = false
        if keep { model.renameVirtualDevice(device.id, to: text) }
    }
}

extension VirtualDeviceRow {
    /// "2 ch · 48 kHz", plus the direction when apps see one side only and "hidden" when they see none.
    var details: String {
        var parts = ["\(device.channels) ch", formatRate(device.sampleRate)]
        switch device.direction {
        case .both: break
        case .inputOnly: parts.append("input only")
        case .outputOnly: parts.append("output only")
        }
        if device.isHidden { parts.append("hidden") }
        return parts.joined(separator: " · ")
    }
}

struct PaletteRow: View {
    @Environment(AppModel.self) private var model
    let kind: NodeKind
    let role: NodeRole?
    let title: String
    let detail: String?

    var body: some View {
        HStack(spacing: 8) {
            NodeIcon(kind: kind, ports: NodeInfo(graph: model.graph, inventory: model.inventory).ports(Node(kind: kind, role: role)), size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button {
                model.addNode(kind, as: role)
            } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.borderless)
            .disabled(model.canvas == nil)
            .help(model.canvasDevice.map { "Add to \($0.name)" } ?? "Create a virtual device first")
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.addNode(kind, as: role) }
        .draggable(PaletteItem(kind: kind, role: role))
        .accessibilityAction(named: "Add to Canvas") { model.addNode(kind, as: role) }
    }
}

/// A calibration: where it plays. Drag it onto a cable from the virtual device to an output (or + to put it into the
/// selected output); click it to edit it in the Calibration view.
struct CalibrationRow: View {
    @Environment(AppModel.self) private var model
    let calibration: Calibration
    @State private var deleting = false

    var body: some View {
        HStack(spacing: 8) {
            NodeIcon(kind: .calibration(calibration.id),
                     ports: PortCounts(inputs: calibration.channels, outputs: calibration.channels), size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(calibration.name).lineLimit(1).strikethrough(!calibration.isOn)
                Text(model.calibrationPlace(calibration.id)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                model.placeCalibration(calibration.id)
            } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.borderless)
            .disabled(model.canvas == nil)
            .help(model.canvasDevice.map { "Place on \($0.name)'s canvas: into the selected output, or beside the outputs" }
                  ?? "Create a virtual device first")
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.showCalibration(calibration.id) }
        .draggable(PaletteItem(kind: .calibration(calibration.id), role: .output))
        .accessibilityAction(named: "Place on Canvas") { model.placeCalibration(calibration.id) }
        .accessibilityAction(named: "Edit") { model.showCalibration(calibration.id) }
        .contextMenu {
            Button("Edit in Calibration View") { model.showCalibration(calibration.id) }
            Button("Place on Canvas") { model.placeCalibration(calibration.id) }
                .disabled(model.canvas == nil)
            Button(calibration.isOn ? "Turn Off" : "Turn On") { model.setCalibrationOn(calibration.id, !calibration.isOn) }
            Divider()
            Button("Delete Calibration\u{2026}", role: .destructive) { deleting = true }
        }
        .confirmationDialog("Delete the calibration \u{201C}\(calibration.name)\u{201D}?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { model.deleteCalibration(calibration.id) }
        } message: {
            Text(CalibrationDeletion.message(calibration, graph: model.graph))
        }
    }
}

struct DriverNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.driverUpdate {
            case .available(let installed, let bundled):
                Label("Driver update available", systemImage: "arrow.down.circle.fill")
                    .font(.callout.weight(.medium))
                note("Installed: \(installed). This copy of Junction has \(bundled). Updating asks for your password and restarts Core Audio (sound stops for a moment); routing starts again on its own.")
                Button(model.isInstallingDriver ? "Installing…" : "Update Driver…") { model.installDriver() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isInstallingDriver || model.isDemo)
            case .appIsOlder(let installed, let bundled):
                Label("Newer driver installed", systemImage: "info.circle.fill")
                    .font(.callout.weight(.medium))
                note("The installed driver (\(installed)) is newer than this copy of Junction (\(bundled)). Open the latest Junction.")
            case .notInstalled, .upToDate:
                Label("Driver not installed", systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.callout.weight(.medium))
                note("Virtual devices need Junction's audio driver. Installing asks for your password and restarts Core Audio (sound stops for a moment).")
                Button(model.isInstallingDriver ? "Installing…" : "Install Driver…") { model.installDriver() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isInstallingDriver || model.isDemo)
            }
        }
        .padding(.vertical, 4)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(6)
            .fixedSize(horizontal: false, vertical: true)
    }
}

func formatRate(_ rate: Double) -> String {
    formatSampleRate(rate)
}
