import JunctionCore
import SwiftUI

// The Calibration view: one output's correction on a large graph, beside the canvas and the mixer (⌘3). At the top,
// which output, its correction (where it came from: headphones, a speaker measurement or an EQ file), its target
// (flat, a saved one or the user's own) and how much of it plays. The graph shows the correction and the target, the
// range's edges to drag, and the user's own filters to edit as an equaliser's are. Under it, the range, the selected
// filter's exact values and the target's tilt, bass and treble. The sound is the Calibration effect's, as before.

/// The Calibration view of the shown canvas.
struct CalibrationView: View {
    var body: some View {
        // The window sizes its columns from the view's widths, not the content's (long one-line texts make that
        // wide), so the view asks for none: at the window's minimum size it gets about 410 pt, and the content fits
        // in 400 (`CalibrationLayoutCheck`). Narrower than that (side columns widened), it scrolls sideways.
        GeometryReader { proxy in
            if proxy.size.width + 0.5 >= Self.width {
                CalibrationContent()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            } else {
                ScrollView(.horizontal) {
                    CalibrationContent()
                        .frame(width: Self.width, height: proxy.size.height, alignment: .topLeading)
                }
            }
        }
        .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The narrowest the content lays itself out in.
    static let width: CGFloat = 400
}

/// The shown output's Calibration, or a note when the canvas has no outputs.
struct CalibrationContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let node = model.calibrationNode {
            CalibrationEditor(node: node)
                .id(node.id)
        } else {
            ContentUnavailableView {
                Label("No Outputs", systemImage: "tuningfork")
            } description: {
                Text("Add headphones, speakers or Default Output to this canvas, then calibrate them here.")
            }
        }
    }
}

/// One output's Calibration.
private struct CalibrationEditor: View {
    @Environment(AppModel.self) private var model
    let node: Node
    /// The custom filters while one is dragged or scrolled on the graph: heard at once, saved when it is let go.
    @State private var draft: [CalibrationFilter]?

    /// The filter selected on the graph (its index among the custom filters).
    private var selected: Int? {
        get { model.calibrationFilter?.node == node.id ? model.calibrationFilter?.index : nil }
        nonmutating set { model.calibrationFilter = newValue.map { (node.id, $0) } }
    }

    private var selection: Binding<Int?> {
        Binding(get: { selected }, set: { selected = $0 })
    }

    var body: some View {
        let effect = node.calibrationEffect
        VStack(alignment: .leading, spacing: 10) {
            CalibrationHeader(node: node, effect: effect)
            if let effect, let profile = effect.calibration {
                let filters = draft ?? profile.customFilters ?? []
                let shown = profile.withCustomFilters(filters)
                let range = model.calibrationRange(effect.id, of: profile)
                FrequencyResponseGraph(curves: CalibrationCurves.curves(shown, amount: amount(effect),
                                                                         target: target(effect.id, of: shown),
                                                                         selected: selected.flatMap { filters[safe: $0] },
                                                                         selectedNumber: (selected ?? 0) + 1),
                                       height: nil,
                                       accessibilityTitle: "Calibration of \(model.info.name(node))",
                                       range: GraphRangeEditing(
                                           low: range.low, high: range.high,
                                           wholeLowLabel: Self.refits(profile) ? "Speaker's limit" : "20 Hz",
                                           change: { model.setCalibrationRange($0, $1, effect: effect.id, in: node.id) }),
                                       handles: CalibrationCurves.handles(filters),
                                       editing: editing(profile, effect: effect.id))
                    .frame(minHeight: 190, maxHeight: .infinity)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    RangeLine(profile: profile, effect: effect.id, node: node.id)
                    Spacer(minLength: 8)
                    AddFilterMenu(profile: profile) { add($0, to: profile, effect: effect.id) }
                }
                FilterBar(profile: profile, filters: filters, selected: selection) { changed, name in
                    model.setCustomFilters(changed, effect: effect.id, in: node.id, name)
                }
                if profile.hasTargetShape {
                    TargetControls(profile: profile, shape: target(effect.id, of: profile), node: node.id, effect: effect.id)
                }
                CalibrationFooter(node: node, profile: profile)
            } else {
                NoCorrection(node: node, effect: effect)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: node.calibrationEffect?.calibration?.customFilters ?? []) { _, filters in
            if let selected, selected >= filters.count { self.selected = nil }
        }
    }

    /// A measured profile, fitted again from its measurements for a new range or target.
    static func refits(_ profile: CalibrationProfile) -> Bool { profile.canRefit && !profile.isAdjustable }

    /// The Amount (0…1), as it moves.
    private func amount(_ effect: Effect) -> Double {
        let parameter = EffectKind.calibration.parameters[0]
        return (model.fader(AppModel.effectKey(effect.id, parameter)).value ?? effect.value(parameter)) / 100
    }

    /// The target's tilt, bass and treble: the one being fitted, while it is.
    private func target(_ effect: UUID, of profile: CalibrationProfile) -> CalibrationTarget {
        Self.refits(profile) ? model.pendingFits[effect]?.target ?? profile.targetShape : profile.targetShape
    }

    private func editing(_ profile: CalibrationProfile, effect: UUID) -> GraphFilterEditing {
        GraphFilterEditing(
            selection: selection,
            color: CalibrationCurves.filterColor,
            move: { id, frequency, gain, ended in
                change(id, in: profile, effect: effect, ended: ended, "Move Filter") { filter in
                    filter.frequency = Self.rounded(frequency)
                    if !filter.kind.isCut { filter.gain = (gain * 10).rounded() / 10 }
                }
            },
            narrow: { id, factor, ended in
                change(id, in: profile, effect: effect, ended: ended, "Change Filter Width") { filter in
                    filter.q = ((filter.q * factor) * 100).rounded() / 100
                }
            },
            add: Self.canAdd(to: profile) ? { frequency, gain in
                add(.peaking, at: frequency, gain: gain, to: profile, effect: effect)
            } : nil,
            changeKind: { id, kind in
                change(id, in: profile, effect: effect, ended: true, "Change Filter Type") { $0 = $0.changed(to: kind) }
            },
            toggle: { id in
                let on = !(profile.customFilters?[safe: id]?.isOn ?? true)
                change(id, in: profile, effect: effect, ended: true, on ? "Turn On Filter" : "Turn Off Filter") { $0.isOn = on }
            },
            delete: { id in
                var filters = profile.customFilters ?? []
                guard filters.indices.contains(id) else { return }
                filters.remove(at: id)
                selected = nil
                model.setCustomFilters(filters, effect: effect, in: node.id, "Delete Filter")
            })
    }

    /// Changes one custom filter: heard at once while a drag or scroll goes on, saved (one undo step) when it ends.
    private func change(_ index: Int, in profile: CalibrationProfile, effect: UUID, ended: Bool, _ name: String,
                        _ edit: (inout CalibrationFilter) -> Void) {
        var filters = draft ?? profile.customFilters ?? []
        guard filters.indices.contains(index) else { return }
        edit(&filters[index])
        filters[index] = filters[index].clampedForCustom()
        if ended {
            draft = nil
            if filters != profile.customFilters ?? [] { model.setCustomFilters(filters, effect: effect, in: node.id, name) }
            model.auditionCustomFilters(nil, effect: effect, in: node.id)
        } else {
            draft = filters
            model.auditionCustomFilters(filters, effect: effect, in: node.id)
        }
    }

    private func add(_ kind: CalibrationFilter.Kind, to profile: CalibrationProfile, effect: UUID) {
        let frequency: Double = switch kind {
        case .peaking: 1_000
        case .lowShelf: 100
        case .highShelf: 8_000
        case .highPass: 30
        case .lowPass: 16_000
        }
        add(kind, at: frequency, gain: 0, to: profile, effect: effect)
    }

    private func add(_ kind: CalibrationFilter.Kind, at frequency: Double, gain: Double, to profile: CalibrationProfile,
                     effect: UUID) {
        let filter = CalibrationFilter.custom(kind, frequency: Self.rounded(frequency), gain: (gain * 10).rounded() / 10)
        let filters = (profile.customFilters ?? []) + [filter.clampedForCustom()]
        model.setCustomFilters(filters, effect: effect, in: node.id, "Add Filter")
        selected = filters.count - 1
    }

    /// Whether another switched-on filter fits (and the list isn't full).
    static func canAdd(to profile: CalibrationProfile) -> Bool {
        let filters = profile.customFilters ?? []
        return filters.count < CalibrationProfile.maximumCustomFilters && profile.roomForCustomFilters > filters.filter(\.isOn).count
    }

    /// A dragged or typed frequency: whole hertz below 1 kHz, tens above.
    static func rounded(_ frequency: Double) -> Double {
        frequency < 1_000 ? frequency.rounded() : (frequency / 10).rounded() * 10
    }
}

/// The curves and points the Calibration view and the inspector draw.
enum CalibrationCurves {
    static let filterColor = Color.teal
    static let targetColor = Color.orange
    static let correctionColor = Color.accentColor

    /// What plays (at Amount) and what it aims for. A preset: the preset itself (faint), the target and the correction.
    /// A measured profile: each channel's measurement, the target, the correction (per channel where they differ) and
    /// the result with it. The selected filter's own curve, faint, when one is selected.
    static func curves(_ profile: CalibrationProfile, amount: Double, target shape: CalibrationTarget,
                       selected: CalibrationFilter? = nil, selectedNumber: Int = 1) -> [ResponseCurve] {
        let scaled = profile.scaled(by: amount)
        let frequencies = CalibrationGrid.frequencies
        var shaped = profile
        if profile.isAdjustable { shaped.adjustment = shape } else { shaped.target = shape }
        let target = ResponseCurve(name: "Target", color: targetColor, frequencies: frequencies,
                                   levels: shaped.targetCurve(sampleRate: 48_000), isDashed: true)
        let filter = selected.map {
            ResponseCurve(name: "Filter \(selectedNumber)", color: filterColor, frequencies: frequencies,
                          levels: CalibrationFilter.response(of: [$0], sampleRate: 48_000, at: frequencies), isFaint: true)
        }
        let averages = profile.measurements.filter { $0.position == nil }.sorted { $0.channel < $1.channel }.prefix(2)
        if averages.isEmpty || profile.isAdjustable {
            return [ResponseCurve(name: "Preset", color: .secondary, frequencies: frequencies,
                                  levels: scaled.presetCurve(channel: 0, sampleRate: 48_000), isFaint: true),
                    target,
                    ResponseCurve(name: "Correction", color: correctionColor, frequencies: frequencies,
                                  levels: scaled.curve(channel: 0, sampleRate: 48_000))]
                + (filter.map { [$0] } ?? [])
        }
        let colors: [Color] = [correctionColor, .pink, .green, .yellow]
        let channels = Set(profile.channels.map(\.filters)).count > 1 || Set(profile.channels.map(\.level)).count > 1
            ? min(profile.channels.count, colors.count) : 1
        // Every curve that plays, reading the preamp once (it weighs every channel's filters).
        let played = scaled.curves(channels: Array(0..<channels) + averages.prefix(1).map(\.channel), sampleRate: 48_000)
        var curves = averages.map { measurement in
            ResponseCurve(name: averages.count == 1 ? "Measured" : "Measured \(measurement.channel + 1)",
                          color: measurement.channel == 0 ? .secondary : .brown, frequencies: frequencies,
                          levels: centered(measurement), isFaint: true)
        }
        curves.append(target)
        curves += (0..<channels).map { channel in
            ResponseCurve(name: channels == 1 ? "Correction" : "Correction \(channel + 1)", color: colors[channel],
                          frequencies: frequencies, levels: played[channel])
        }
        if let first = averages.first, let correction = played.last {
            curves.append(ResponseCurve(name: "Result", color: .purple, frequencies: frequencies,
                                        levels: zip(centered(first), correction).map(+)))
        }
        return curves + (filter.map { [$0] } ?? [])
    }

    /// The custom filters' points: a bell or shelf at its gain, a cut on its own curve at its frequency.
    static func handles(_ filters: [CalibrationFilter]) -> [GraphHandle] {
        filters.enumerated().map { index, filter in
            GraphHandle(id: index, frequency: filter.frequency, gain: filter.kind.isCut ? 20 * log10(filter.q) : filter.gain,
                        label: "\(index + 1)", kind: filter.kind, isOn: filter.isOn, summary: summary(filter))
        }
    }

    /// "Bell, 1.2 kHz, −3 dB, Q 1.41" (off: ", off").
    static func summary(_ filter: CalibrationFilter) -> String {
        var parts = [filter.kindTitle, CalibrationLimits.label(filter.frequency)]
        if !filter.kind.isCut { parts.append(String(format: "%+.1f dB", filter.gain)) }
        parts.append(String(format: "Q %.2f", filter.q))
        if !filter.isOn { parts.append("off") }
        return parts.joined(separator: ", ")
    }

    /// A measurement on the grid, moved so its midrange sits at 0 dB (the correction's scale).
    static func centered(_ measurement: CalibrationMeasurement) -> [Double] {
        let levels = measurement.curve.resampled().levels
        let midrange = zip(CalibrationGrid.frequencies, levels).filter { CalibrationAnalysis.midrange.contains($0.0) }.map(\.1)
        let offset = midrange.isEmpty ? 0 : midrange.reduce(0, +) / Double(midrange.count)
        return levels.map { $0 - offset }
    }
}

// MARK: Header

/// Which output, its correction and target, then how much of it plays and whether it is on.
private struct CalibrationHeader: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let effect: Effect?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                OutputMenu(node: node)
                Spacer(minLength: 4)
                if let effect, effect.calibration != nil {
                    AmountSlider(node: node.id, effect: effect)
                    Toggle("On", isOn: Binding(get: { !effect.bypass },
                                               set: { model.setEffectBypass(effect.id, in: node.id, !$0) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .help(effect.bypass ? "Calibration is off: turn it on" : "Calibration is on: turn it off")
                        .accessibilityLabel("Calibration")
                }
            }
            if let effect, let profile = effect.calibration {
                // Side by side; in a narrow window one above the other, and a long correction name shortened last.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        correction(effect, profile, fixed: true)
                        target(effect, profile)
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        correction(effect, profile, fixed: true)
                        target(effect, profile)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        correction(effect, profile, fixed: false)
                        target(effect, profile)
                    }
                }
            }
        }
    }

    private func correction(_ effect: Effect, _ profile: CalibrationProfile, fixed: Bool) -> some View {
        LabeledMenu(title: "Correction") {
            CorrectionMenu(node: node, effect: effect, profile: profile, fixed: fixed)
        }
    }

    private func target(_ effect: Effect, _ profile: CalibrationProfile) -> some View {
        LabeledMenu(title: "Target") {
            TargetMenu(node: node.id, effect: effect.id, profile: profile)
        }
    }
}

/// A small caption before a menu.
private struct LabeledMenu<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.secondary).fixedSize()
            content
        }
    }
}

/// The output shown, and the canvas's other outputs to pick instead.
private struct OutputMenu: View {
    @Environment(AppModel.self) private var model
    let node: Node

    var body: some View {
        let info = model.info
        Menu {
            ForEach(model.calibrationOutputs) { output in
                Button {
                    model.showCalibration(output.id)
                } label: {
                    if output.id == node.id {
                        Label(info.name(output), systemImage: "checkmark")
                    } else {
                        Text(output.calibrationEffect?.calibration == nil ? info.name(output) : "\(info.name(output)) · calibrated")
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                NodeIcon(kind: node.kind, ports: info.ports(node), size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(info.name(node)).font(.headline).lineLimit(1)
                    Text(info.subtitle(node)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: 170, alignment: .leading)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choose the output to calibrate")
        .accessibilityLabel("Output: \(info.name(node))")
    }
}

/// The Calibration effect's Amount, compact.
private struct AmountSlider: View {
    @Environment(AppModel.self) private var model
    let node: UUID
    let effect: Effect

    var body: some View {
        let parameter = EffectKind.calibration.parameters[0]
        let key = AppModel.effectKey(effect.id, parameter)
        let value = model.fader(key).value ?? effect.value(parameter)
        // In a narrow window the caption goes (the help and VoiceOver still name it) and the slider narrows.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text("Amount").font(.callout).foregroundStyle(.secondary)
                slider(parameter, value: value, width: 110)
            }
            slider(parameter, value: value, width: 60)
        }
        .help("Amount: how much of the correction plays. Your own filters always play in full.")
    }

    private func slider(_ parameter: EffectParameter, value: Double, width: CGFloat) -> some View {
        HStack(spacing: 6) {
            Slider(value: Binding(get: { value }, set: { model.setEffectParameter(effect.id, in: node, parameter, $0.rounded()) }),
                   in: parameter.range, onEditingChanged: { if !$0 { model.endEditing() } })
                .controlSize(.small)
                .frame(width: width)
                .accessibilityLabel("Amount")
                .accessibilityValue(parameter.text(value))
            Text(parameter.text(value)).font(.callout).monospacedDigit().frame(width: 38, alignment: .trailing)
        }
    }
}

/// Where the correction came from, and what can be done with it.
private struct CorrectionMenu: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let effect: Effect
    let profile: CalibrationProfile
    /// At its own width; otherwise it takes the width there is and shortens the name.
    var fixed = true

    var body: some View {
        Menu(profile.name) {
            Text(CalibrationFooter.origin(profile))
            Divider()
            CorrectionActions(node: node, effect: effect)
            if profile.kind == .speakers, profile.canRefit {
                Button("Adjust Measurement…") { model.adjustCalibration(effect.id, in: node.id) }
            }
            Divider()
            if profile.channels.count > 1 {
                Menu("Export EQ File") {
                    ForEach(profile.channels.indices, id: \.self) { channel in
                        Button("Channel \(channel + 1)…") { model.exportEQPreset(profile, channel: channel) }
                    }
                }
            } else {
                Button("Export EQ File…") { model.exportEQPreset(profile) }
            }
            Divider()
            Button("Remove Calibration", role: .destructive) { model.removeCalibration(effect.id, from: node.id) }
        }
        .fixedSize(horizontal: fixed, vertical: true)
        .help("\(CalibrationFooter.origin(profile)). Choose another correction, export it, or remove it.")
    }
}

/// The ways to get a correction.
private struct CorrectionActions: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let effect: Effect?

    var body: some View {
        Button("Choose Headphones…") { model.chooseHeadphones(node.id, effect: effect?.id) }
            .help("Picks a ready-made EQ preset for your headphone model from the headphone library")
        Button("Calibrate Speakers…") { model.calibrateSpeakers(node.id) }
            .disabled(model.currentDevice(node) == nil)
            .help("Measures the speakers with a measurement microphone and fits a correction")
        Button("Import EQ File…") { model.loadEQPreset(into: effect?.id, in: node.id) }
            .help("Reads a text file with a Preamp line and Filter lines (bells, shelves, low and high cuts)")
    }
}

/// The target: flat, a saved one or the user's own. Saved targets work on any output.
private struct TargetMenu: View {
    @Environment(AppModel.self) private var model
    let node: UUID
    let effect: UUID
    let profile: CalibrationProfile
    @State private var naming: TargetNaming?
    @State private var deleting: SavedTarget?

    var body: some View {
        let library = model.targetLibrary
        let current = profile.hasFlatTarget ? "flat" : library.matching(profile)?.id.uuidString ?? "custom"
        HStack(spacing: 2) {
            Menu(library.name(for: profile)) {
                Picker("Target", selection: Binding(get: { current }, set: { choice in
                    if choice == "flat" {
                        model.applyTarget(nil, effect: effect, in: node)
                    } else if let saved = library.targets.first(where: { $0.id.uuidString == choice }) {
                        model.applyTarget(saved, effect: effect, in: node)
                    }
                })) {
                    Text("Flat").tag("flat")
                    ForEach(library.targets) { target in
                        Text(target.name).tag(target.id.uuidString)
                    }
                    if current == "custom" { Text("Custom (not saved)").tag("custom") }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Button("Save Target…") { naming = .save }
                if !library.targets.isEmpty {
                    Menu("Rename") {
                        ForEach(library.targets) { target in
                            Button("\(target.name)…") { naming = .rename(target) }
                        }
                    }
                    Menu("Delete") {
                        ForEach(library.targets) { target in
                            Button("\(target.name)…") { deleting = target }
                        }
                    }
                }
            }
            .fixedSize()
            .help("What the output should sound like: flat, or with your tilt, bass, treble and filters. Saved targets work on any output.")
            Button {
                naming = .save
            } label: {
                Image(systemName: "square.and.arrow.down")
            }
            .buttonStyle(.borderless)
            .help("Save this target to use it on any output")
            .accessibilityLabel("Save Target")
            .popover(item: $naming, arrowEdge: .bottom) { naming in
                TargetNameForm(naming: naming, profile: profile) { self.naming = nil }
                    .environment(model)
            }
        }
        .confirmationDialog("Delete the target \u{201C}\(deleting?.name ?? "")\u{201D}?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let deleting { model.deleteTarget(deleting.id) }
                deleting = nil
            }
        } message: {
            Text("Outputs using it keep sounding the same; it just leaves the list.")
        }
    }
}

/// Saving the current target, or renaming a saved one.
private enum TargetNaming: Identifiable {
    case save
    case rename(SavedTarget)

    var id: String {
        switch self {
        case .save: "save"
        case .rename(let target): target.id.uuidString
        }
    }
}

private struct TargetNameForm: View {
    @Environment(AppModel.self) private var model
    let naming: TargetNaming
    let profile: CalibrationProfile
    let done: () -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        let library = model.targetLibrary
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = library.index(named: trimmed).map { library.targets[$0] }
        VStack(alignment: .leading, spacing: 10) {
            switch naming {
            case .save:
                Text("Save Target").font(.headline)
                Text("Keeps this tilt, bass, treble and your filters, to use on any output.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .rename(let target):
                Text("Rename \u{201C}\(target.name)\u{201D}").font(.headline)
            }
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(commit)
            if let existing, !isRenamingItself(existing) {
                Text(isSaving ? "Replaces the saved target \u{201C}\(existing.name)\u{201D}."
                              : "Another target has this name.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: done)
                    .keyboardShortcut(.cancelAction)
                Button(isSaving ? "Save" : "Rename", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || (!isSaving && existing.map { !isRenamingItself($0) } == true))
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear {
            switch naming {
            case .save: name = library.matching(profile)?.name ?? ""
            case .rename(let target): name = target.name
            }
            focused = true
        }
    }

    private var isSaving: Bool { if case .save = naming { true } else { false } }

    private func isRenamingItself(_ target: SavedTarget) -> Bool {
        if case .rename(let renamed) = naming { renamed.id == target.id } else { false }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch naming {
        case .save: model.saveTarget(named: trimmed, from: profile)
        case .rename(let target): guard model.renameTarget(target.id, to: trimmed) else { return }
        }
        done()
    }
}

// MARK: Under the graph

/// The range, with "Fitting…" while it is fitted, Whole Range, and what it is in a popover.
private struct RangeLine: View {
    @Environment(AppModel.self) private var model
    let profile: CalibrationProfile
    let effect: UUID
    let node: UUID
    @State private var explains = false

    var body: some View {
        let range = model.calibrationRange(effect, of: profile)
        let low = range.low.map(CalibrationLimits.label) ?? (CalibrationEditor.refits(profile) ? "the speaker's limit" : "20 Hz")
        let whole = range.low == nil && range.high >= CalibrationGrid.high
        HStack(spacing: 6) {
            Text("Range").font(.callout.weight(.medium))
            Text(whole ? "Whole range" : "\(low) – \(CalibrationLimits.label(range.high))")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button {
                explains.toggle()
            } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .help("What the range does")
            .accessibilityLabel("About the range")
            .popover(isPresented: $explains, arrowEdge: .bottom) {
                Text(CalibrationEditor.refits(profile)
                     ? "The correction works only between the graph's two edges: drag them to choose. Outside, the sound stays as it is. Your measurements are fitted again within the range. With the bottom edge at the far left, the correction starts where the speakers do (their −6 dB point)."
                     : "The correction works only between the graph's two edges: drag them to choose. Outside, the sound stays as it is. The preset is fitted to its own curve within the range. Your target and filters play everywhere.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280)
                    .padding(12)
            }
            if model.pendingFits[effect] != nil {
                ProgressView().controlSize(.mini)
                Text("Fitting…").font(.caption).foregroundStyle(.secondary)
            } else if !whole {
                Button("Whole Range") { model.setCalibrationRange(nil, CalibrationGrid.high, effect: effect, in: node) }
                    .controlSize(.small)
                    .help("Corrects every frequency again")
            }
        }
    }
}

/// Adds a filter of the user's own.
private struct AddFilterMenu: View {
    let profile: CalibrationProfile
    let add: (CalibrationFilter.Kind) -> Void

    var body: some View {
        let canAdd = CalibrationEditor.canAdd(to: profile)
        Menu {
            ForEach(CalibrationFilter.customKinds, id: \.self) { kind in
                Button(kind.title) { add(kind) }
            }
        } label: {
            Label("Add Filter", systemImage: "plus")
        }
        .fixedSize()
        .controlSize(.small)
        .disabled(!canAdd)
        .help(canAdd ? "Adds a bell, shelf or cut of your own to the target (or double-click the graph)" : "No room for another filter")
    }
}

/// The selected filter's exact values, or how to get one.
private struct FilterBar: View {
    let profile: CalibrationProfile
    let filters: [CalibrationFilter]
    @Binding var selected: Int?
    let onChange: ([CalibrationFilter], String) -> Void

    var body: some View {
        HStack(spacing: 4) {
            if let index = selected, let filter = filters[safe: index] {
                Text("\(index + 1)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(filter.isOn ? CalibrationCurves.filterColor : Color.secondary))
                    .accessibilityHidden(true)
                Picker("Type", selection: Binding(get: { filter.kind }, set: { set(index, filter.changed(to: $0), "Change Filter Type") })) {
                    ForEach(CalibrationFilter.customKinds, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Filter \(index + 1) type")
                field(index, filter, \.frequency, "Frequency in hertz", .number.precision(.fractionLength(0)), width: 52)
                Text("Hz").foregroundStyle(.secondary).fixedSize()
                if !filter.kind.isCut {
                    field(index, filter, \.gain, "Gain in decibels", .number.precision(.fractionLength(1)), width: 40)
                    Text("dB").foregroundStyle(.secondary).fixedSize()
                }
                Text("Q").foregroundStyle(.secondary).fixedSize()
                field(index, filter, \.q, "Q: higher is narrower", .number.precision(.fractionLength(2)), width: 40)
                Toggle("On", isOn: Binding(get: { filter.isOn }, set: { on in
                    var changed = filter
                    changed.isOn = on
                    set(index, changed, on ? "Turn On Filter" : "Turn Off Filter")
                }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .help(filter.isOn ? "On: turn off" : "Off: turn on")
                .accessibilityLabel("Filter \(index + 1) on")
                Button {
                    var all = filters
                    all.remove(at: index)
                    selected = nil
                    onChange(all, "Delete Filter")
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete this filter")
                .accessibilityLabel("Delete filter \(index + 1)")
                Spacer(minLength: 0)
            } else {
                Text(filters.isEmpty
                     ? "Double-click the graph to add a bell to the target, or use Add Filter. Drag the graph's edges to limit the range."
                     : "Click a numbered point to edit its filter: drag it, scroll over it to change its width, or right-click it. Drag the graph's edges to limit the range.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .font(.callout)
        .controlSize(.small)
        .frame(minHeight: 24)
    }

    private func set(_ index: Int, _ filter: CalibrationFilter, _ name: String) {
        var all = filters
        all[index] = filter.clampedForCustom()
        onChange(all, name)
    }

    private func field(_ index: Int, _ filter: CalibrationFilter, _ path: WritableKeyPath<CalibrationFilter, Double>,
                       _ label: String, _ format: FloatingPointFormatStyle<Double>, width: CGFloat) -> some View {
        TextField(label, value: Binding(get: { filter[keyPath: path] }, set: { value in
            var changed = filter
            changed[keyPath: path] = value
            set(index, changed, "Change Filter")
        }), format: format)
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .frame(width: width)
        .accessibilityLabel("Filter \(index + 1) \(label)")
    }
}

/// Filters of the user's own that don't fit beside the correction's.
private struct NoRoomNote: View {
    let profile: CalibrationProfile
    let left: Int

    var body: some View {
        Label(left == 1 ? "1 filter doesn't play" : "\(left) filters don't play", systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
            .help("The correction already uses \(CalibrationLimits.maximumFilters - profile.roomForCustomFilters) of its \(CalibrationLimits.maximumFilters) filters.")
    }
}

/// The target's tilt, bass and treble (each shelf's frequency under it), and Reset. On a preset they play on top; a
/// measured profile is fitted again to them.
private struct TargetControls: View {
    @Environment(AppModel.self) private var model
    let profile: CalibrationProfile
    let shape: CalibrationTarget
    let node: UUID
    let effect: UUID

    private static let bassChoices: [Double] = [60, 80, 105, 150, 200, 300]
    private static let trebleChoices: [Double] = [3_000, 5_000, 8_000, 10_000, 12_000]

    var body: some View {
        if profile.isAdjustable, !profile.adjustmentFits {
            Text("The preset uses \(profile.presetSections) of the \(CalibrationLimits.maximumFilters) filters, which leaves no room for a tilt and shelves; your own filters still work.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(alignment: .top, spacing: 10) {
                SettingSlider(name: "Tilt", value: binding(\.tilt), range: SpeakerCalibrationSettings.tiltRange, step: 0.1,
                              format: "%+.1f dB/oct")
                    .help("Tilts the target about 1 kHz: negative is warmer, positive brighter")
                shelf("Bass", \.lowShelf, default: CalibrationTarget.defaultBassFrequency, choices: Self.bassChoices)
                shelf("Treble", \.highShelf, default: CalibrationTarget.defaultTrebleFrequency, choices: Self.trebleChoices)
                Button("Reset") { model.setCalibrationTarget(.flat, effect: effect, in: node) }
                    .controlSize(.small)
                    .disabled(shape.isNeutral)
                    .padding(.top, 14)
                    .help("Takes the tilt, bass and treble off (your filters stay)")
            }
            .controlSize(.small)
            .font(.callout)
        }
    }

    private func shelf(_ name: String, _ path: WritableKeyPath<CalibrationTarget, CalibrationTarget.Shelf?>,
                       default frequency: Double, choices: [Double]) -> some View {
        let current = shape[keyPath: path] ?? CalibrationTarget.Shelf(frequency: frequency, gain: 0)
        return VStack(alignment: .leading, spacing: 2) {
            SettingSlider(name: name, value: Binding(get: { current.gain }, set: { gain in
                var shelf = current
                shelf.gain = gain
                set(path, shelf)
            }), range: SpeakerCalibrationSettings.shelfRange, step: 0.5, format: "%+.1f dB")
            Picker("\(name) shelf at", selection: Binding(get: { current.frequency }, set: { hertz in
                var shelf = current
                shelf.frequency = hertz
                set(path, shelf)
            })) {
                ForEach(Array(Set(choices + [current.frequency])).sorted(), id: \.self) { hertz in
                    Text("at \(CalibrationLimits.label(hertz))").tag(hertz)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(current.gain == 0)
        }
    }

    private func binding(_ path: WritableKeyPath<CalibrationTarget, Double>) -> Binding<Double> {
        Binding(get: { shape[keyPath: path] }, set: { value in
            var changed = shape
            changed[keyPath: path] = value
            model.setCalibrationTarget(changed, effect: effect, in: node)
        })
    }

    private func set(_ path: WritableKeyPath<CalibrationTarget, CalibrationTarget.Shelf?>, _ shelf: CalibrationTarget.Shelf) {
        var changed = shape
        changed[keyPath: path] = shelf
        model.setCalibrationTarget(changed, effect: effect, in: node)
    }
}

/// Who made the correction, whether it suits the output, and how many filters it plays.
private struct CalibrationFooter: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let profile: CalibrationProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            let current = model.currentDevice(node)
            if profile.isForAnotherDevice(than: current?.uid) {
                Label(Self.mismatch(profile, node: node, current: current?.name), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // On one line; in a narrow window the credit goes above the count.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    origin
                    Spacer(minLength: 8)
                    count
                }
                VStack(alignment: .leading, spacing: 3) {
                    origin
                    count
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var origin: some View {
        if let credit = profile.library {
            LibraryCredit(credit: credit, compact: true)
        } else {
            Text(Self.origin(profile)).lineLimit(1)
        }
    }

    private var count: some View {
        let left = (profile.customFilters ?? []).filter(\.isOn).count - profile.playedCustomFilters.count
        let sections = (0..<max(1, profile.channels.count)).map { profile.playedFilters(channel: $0).filter(\.isOn).count }.max() ?? 0
        return HStack(spacing: 10) {
            if left > 0 { NoRoomNote(profile: profile, left: left) }
            Text("\(sections) of \(CalibrationLimits.maximumFilters) filters · preamp \(String(format: "%.1f", profile.playedPreamp)) dB")
                .monospacedDigit()
                .lineLimit(1)
                .help("Filters the busiest channel plays, and how far the level comes down to leave room for boosts")
        }
    }

    /// "Headphones, from the headphone library · 25 Nov 2026 · for Studio Cans".
    static func origin(_ profile: CalibrationProfile) -> String {
        let kind = switch profile.kind {
        case .speakers: "Speakers, measured in the room"
        case .headphones: profile.library == nil ? "Headphones, from an EQ file" : "Headphones, from the headphone library"
        case .imported: "From an imported measurement"
        }
        var parts = [kind, profile.date.formatted(date: .abbreviated, time: .omitted)]
        if let device = profile.deviceName ?? profile.deviceUID { parts.append("for \(device)") }
        return parts.joined(separator: " · ")
    }

    static func mismatch(_ profile: CalibrationProfile, node: Node, current: String?) -> String {
        let made = profile.deviceName ?? "another device"
        let now = current ?? "no device"
        let place = node.kind == .defaultOutput ? "Default Output plays on \(now) now (Sound settings)" : "This output is \(now)"
        return "Made for \(made). \(place), so the correction may not suit it."
    }
}

/// An output without a correction: the ways to get one.
private struct NoCorrection: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let effect: Effect?

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "tuningfork").font(.system(size: 40)).foregroundStyle(.tertiary)
            Text("Make this output sound the way it should").font(.title3.weight(.semibold))
            Text("Choose your headphones for a ready-made correction, or measure your speakers with a measurement microphone. Then shape the target with a tilt, bass, treble and filters of your own.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose Headphones…") { model.chooseHeadphones(node.id, effect: effect?.id) }
                    .buttonStyle(.borderedProminent)
                Button("Calibrate Speakers…") { model.calibrateSpeakers(node.id) }
                    .disabled(model.currentDevice(node) == nil)
                Button("Import EQ File…") { model.loadEQPreset(into: effect?.id, in: node.id) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A library preset's credit: its author first, then its details and page, then (quieter) the database it came from.
/// Compact: on one line.
struct LibraryCredit: View {
    let credit: HeadphoneLibraryCredit
    var compact = false

    var body: some View {
        let author = "Preset by \(credit.author.isEmpty ? "an unknown author" : credit.author)"
        Group {
            if compact {
                HStack(spacing: 6) {
                    Text(author).fontWeight(.semibold).foregroundStyle(.primary).layoutPriority(1)
                    if !credit.details.isEmpty { Text(credit.details).lineLimit(1) }
                    links.fixedSize()
                }
                .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(author).font(.callout.weight(.semibold)).lineLimit(1)
                    if !credit.details.isEmpty {
                        Text(credit.details).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) { links }.font(.caption)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(author)
    }

    @ViewBuilder private var links: some View {
        if let link = credit.link.flatMap(URL.init(string:)), link.scheme?.hasPrefix("http") == true {
            Link("Author's page", destination: link)
                .help(link.absoluteString)
        }
        Link("from \(HeadphoneLibrary.projectName)", destination: HeadphoneLibrary.projectURL)
            .foregroundStyle(.secondary)
            .help("Presets from \(HeadphoneLibrary.projectName): \(HeadphoneLibrary.projectDescription)")
    }
}

// MARK: Elsewhere

/// Calibration in the inspector's effect chain: the correction and target, a small graph, and the way to the
/// Calibration view.
struct CalibrationSummary: View {
    @Environment(AppModel.self) private var model
    let node: Node
    let effect: Effect

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let profile = effect.calibration {
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.name).font(.callout.weight(.medium)).lineLimit(1)
                    Text("Target: \(model.targetLibrary.name(for: profile))").font(.caption).foregroundStyle(.secondary)
                }
                let parameter = EffectKind.calibration.parameters[0]
                let amount = (model.fader(AppModel.effectKey(effect.id, parameter)).value ?? effect.value(parameter)) / 100
                let curves = CalibrationCurves.curves(profile, amount: amount, target: profile.targetShape)
                    .filter { $0.name == "Target" || $0.name.hasPrefix("Correction") }
                FrequencyResponseGraph(curves: curves, height: 70, accessibilityTitle: "Calibration of \(model.info.name(node))",
                                       showsLegend: false)
                if profile.isForAnotherDevice(than: model.currentDevice(node)?.uid) {
                    Label("Made for \(profile.deviceName ?? "another device")", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } else {
                Text("No correction yet, so the audio passes through.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button(effect.calibration == nil ? "Set Up in Calibration View" : "Edit in Calibration View") {
                model.showCalibration(node.id)
            }
            .controlSize(.small)
            .help("Opens this output in the Calibration view (⌘3)")
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
