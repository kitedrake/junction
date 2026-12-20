import JunctionCore
import SwiftUI

/// A scene being named: a new one from the current setup, or one being renamed.
enum SceneNaming: Identifiable {
    case new
    case rename(UUID)

    var id: String {
        switch self {
        case .new: "new"
        case .rename(let id): id.uuidString
        }
    }
}

/// The scenes as menu items (the Routing menu and the menu bar extra): the current one checked, the active one marked
/// "(changed)" once the setup differs from it, ⌃⌘1…⌃⌘9 for the first nine, then updating the active scene with the
/// changes and saving the current setup as a new scene (not from the menu bar: its sheet needs the window).
struct SceneMenuItems: View {
    @Environment(AppModel.self) private var model
    var shortcuts = false
    var offersNew = true

    var body: some View {
        let current = model.currentScene, changed = model.changedScene
        Text("Scenes")
        ForEach(Array(model.graph.scenes.enumerated()), id: \.element.id) { index, scene in
            let title = changed == scene.id ? "\(scene.name) (changed)" : scene.name
            let item = Toggle(title, isOn: Binding(get: { current == scene.id }, set: { _ in model.switchToScene(scene.id) }))
            if shortcuts, index < 9 {
                item.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .control])
            } else {
                item
            }
        }
        if let changed, let scene = model.graph.scenes.first(where: { $0.id == changed }) {
            Button("Update \u{201C}\(scene.name)\u{201D} from Current Setup") { model.updateScene(changed) }
        }
        if offersNew {
            Button("New Scene from Current Setup…") { model.sceneNaming = .new }
                .disabled(model.graph.virtualDevices.isEmpty)
        }
    }
}

/// The sidebar's Scenes section: click a scene to switch to it; the active one, once the setup differs from it, shows
/// as changed with an Update button. Its context menu updates, renames or deletes a scene.
struct ScenesSection: View {
    @Environment(AppModel.self) private var model
    let isExpanded: Binding<Bool>

    var body: some View {
        let current = model.currentScene, changed = model.changedScene
        Section(isExpanded: isExpanded) {
            ForEach(model.graph.scenes) { scene in
                row(scene, isCurrent: current == scene.id, isChanged: changed == scene.id)
            }
            if model.graph.scenes.isEmpty {
                Text("Save the current setup to switch back to it later: which devices are on, and each canvas with its cables, levels and effects.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(5)
            }
            Button {
                model.sceneNaming = .new
            } label: {
                Label("New Scene", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .disabled(model.graph.virtualDevices.isEmpty)
        } header: {
            Text("Scenes")
        }
    }

    private func row(_ scene: RoutingScene, isCurrent: Bool, isChanged: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                model.switchToScene(scene.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isCurrent ? "checkmark.circle.fill" : isChanged ? "pencil.circle.fill" : "circle")
                        .foregroundStyle(isCurrent || isChanged ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(scene.name).lineLimit(1)
                        if isChanged {
                            Text("Changed").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCurrent ? "The current setup is this scene"
                  : isChanged ? "You changed the setup since \(scene.name). Click to go back to it as saved, or Update to keep the changes in it."
                  : "Switch to \(scene.name)")
            .accessibilityValue(isCurrent ? "Current" : isChanged ? "Changed" : "")
            if isChanged {
                Button("Update") { model.updateScene(scene.id) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .controlSize(.small)
                    .help("Keep the changes in \(scene.name)")
                    .accessibilityLabel("Update \(scene.name) from Current Setup")
            }
            if model.midiLearning == .scene(scene.id) {
                Image(systemName: "pianokeys.inverse").symbolEffect(.pulse).foregroundStyle(.tint)
                    .help("Move a control on your MIDI controller to switch to this scene")
            } else if let mapping = model.midiMapping(for: .scene(scene.id)) {
                Image(systemName: "pianokeys").foregroundStyle(.secondary)
                    .help("MIDI: \(mapping.trigger.title)")
            }
        }
        .contextMenu {
            Button(isChanged ? "Go Back to \(scene.name) as Saved" : "Switch to \(scene.name)") { model.switchToScene(scene.id) }
            Button("Update from Current Setup") { model.updateScene(scene.id) }
            Button("Rename…") { model.sceneNaming = .rename(scene.id) }
            Divider()
            Button(model.midiLearning == .scene(scene.id) ? "Stop MIDI Learn" : "Learn MIDI Control") {
                model.learnMIDI(.scene(scene.id))
            }
            if let mapping = model.midiMapping(for: .scene(scene.id)) {
                Button("Forget MIDI Control (\(mapping.trigger.title))") { model.removeMIDIMapping(mapping.id) }
            }
            Divider()
            Button("Delete Scene", role: .destructive) { model.deleteScene(scene.id) }
        }
    }
}

/// Names a new scene, or renames one.
struct SceneNameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let naming: SceneNaming
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch naming {
            case .new:
                Text("New Scene").font(.title2.weight(.semibold))
                Text("Saves which virtual devices are on, their volumes and mutes, and every canvas with its cables, levels, mutes and effects. Switch back to it from the Routing menu, the menu bar or the sidebar. A scene keeps where calibrations are wired, but not their EQ: each calibration stays as it is when you switch.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .rename:
                Text("Rename Scene").font(.title2.weight(.semibold))
            }
            LabeledContent("Name") { TextField("Scene", text: $name).frame(maxWidth: 240) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Save" : "Rename") {
                    switch naming {
                    case .new: model.addScene(named: name)
                    case .rename(let id): model.renameScene(id, to: name)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            }
        }
        .padding(22)
        .frame(width: 420)
        .onAppear {
            switch naming {
            case .new: name = Scenes.newName(in: model.graph)
            case .rename(let id): name = model.graph.scenes.first { $0.id == id }?.name ?? ""
            }
        }
    }

    private var isNew: Bool {
        if case .new = naming { return true }
        return false
    }
}
