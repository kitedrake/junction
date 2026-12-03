import AppKit
import Charts
import JunctionCore
import SwiftUI

/// One curve on a frequency response graph: levels in dB at frequencies in Hz.
struct ResponseCurve: Identifiable {
    var name: String
    var color: Color
    var frequencies: [Double]
    var levels: [Double]
    /// Drawn dashed (a target, or a curve for reference).
    var isDashed = false
    /// Thinner and fainter: one of many (a single measurement behind its average), or a curve in the background.
    var isFaint = false

    var id: String { name }
}

/// A filter's point on the graph: where it sits (its frequency and, for a bell or shelf, its gain; a cut sits on its
/// own curve at its frequency) and how VoiceOver names it.
struct GraphHandle: Identifiable {
    var id: Int
    var frequency: Double
    var gain: Double
    var label: String
    var kind: CalibrationFilter.Kind = .peaking
    var isOn = true
    /// "Bell, 1.2 kHz, −3 dB, Q 1.4".
    var summary = ""

    /// Cuts have no gain: dragging moves them sideways only.
    var movesVertically: Bool { !kind.isCut }
}

/// What the user can do to the filters' points: select one (click), move it (drag; arrow keys nudge it), make it
/// wider or narrower (scroll over it, or ⌥-drag), change its type, switch it off or delete it (right-click, or the
/// Delete key for the selected one), and add a bell (double-click). Moves and width changes are reported while they
/// happen and once more, `ended`, when they finish: one undo step each.
struct GraphFilterEditing {
    var selection: Binding<Int?>
    var color: Color = .teal
    var move: (_ id: Int, _ frequency: Double, _ gain: Double, _ ended: Bool) -> Void
    /// The filter's Q times a factor (above 1: narrower).
    var narrow: (_ id: Int, _ factor: Double, _ ended: Bool) -> Void
    /// A double-click at a frequency and level; nil when there is no room for another filter.
    var add: ((_ frequency: Double, _ gain: Double) -> Void)?
    var changeKind: (_ id: Int, _ kind: CalibrationFilter.Kind) -> Void
    var toggle: (_ id: Int) -> Void
    var delete: (_ id: Int) -> Void
}

/// The correction's range as two edges the user drags: the bottom one (nil: the whole range's bottom) and the top one.
/// The new range is reported once, when an edge is let go.
struct GraphRangeEditing {
    var low: Double?
    var high: Double
    /// What the bottom edge is called at the bottom of the whole range ("Speaker's limit" for a measured profile,
    /// whose fit starts where the speaker does).
    var wholeLowLabel = "20 Hz"
    var change: (_ low: Double?, _ high: Double) -> Void
}

/// Frequency responses on a logarithmic axis from 20 Hz to 20 kHz with a dB axis that fits the curves (at least
/// ±6 dB), each curve named in the legend. Colours come from the caller; the grid and labels follow the appearance.
/// Optionally the frequencies outside a band are shaded, the band's edges can be dragged (`range`), and filters can be
/// edited on the graph as an equaliser's are (`handles`, `editing`).
struct FrequencyResponseGraph: View {
    let curves: [ResponseCurve]
    /// Its height; nil: as tall as it is given (at least 180 pt).
    var height: CGFloat? = 150
    /// What VoiceOver calls it; the value lists the curves.
    var accessibilityTitle = "Frequency response"
    var showsLegend = true
    /// Frequencies outside it are shaded (a correction's range). With `range`, its edges are used instead.
    var band: ClosedRange<Double>?
    var range: GraphRangeEditing?
    var handles: [GraphHandle] = []
    var editing: GraphFilterEditing?

    /// The level range when a drag started: kept while dragging, so the axis doesn't move under the pointer as the
    /// curves change.
    @State private var lockedLevels: ClosedRange<Double>?
    /// The handle being dragged: where it was and whether ⌥ made the drag change its width.
    @State private var handleDrag: HandleDrag?
    /// The range while an edge is dragged.
    @State private var draftRange: (low: Double?, high: Double)?
    @State private var draggedEdge: CalibrationLimits.Edge?
    @State private var hoveredEdge: CalibrationLimits.Edge?
    @State private var scroll = ScrollWidth()
    @FocusState private var isFocused: Bool

    private struct HandleDrag {
        let id: Int
        let start: CGPoint
        var widening: Bool
        var lastY: CGFloat
        var moved = false
    }

    private static let ticks: [Double] = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]

    var body: some View {
        let levels = lockedLevels ?? levelRange
        Chart {
            RuleMark(y: .value("dB", 0))
                .foregroundStyle(.secondary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 0.5))
            ForEach(curves) { curve in
                ForEach(Self.points(of: curve, in: levels)) { point in
                    Self.mark(point, of: curve)
                }
            }
        }
        .chartForegroundStyleScale(domain: curves.map(\.name), range: curves.map(\.color))
        .chartXScale(domain: 20...20_000, type: .log)
        .chartYScale(domain: levels)
        .chartXAxis {
            AxisMarks(values: Self.ticks) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let hertz = value.as(Double.self) { Text(Self.label(hertz)).font(.system(size: 9)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let dB = value.as(Double.self) { Text("\(Int(dB.rounded()))").font(.system(size: 9)) }
                }
            }
        }
        .chartLegend(showsLegend ? .visible : .hidden)
        .chartLegend(position: .bottom, alignment: .leading, spacing: 6)
        .chartBackground { proxy in
            if let shaded { BandShading(proxy: proxy, band: shaded) }
        }
        .chartOverlay { proxy in
            if editing != nil || range != nil { editingLayer(proxy, levels: levels) }
        }
        .frame(minHeight: height ?? 180, maxHeight: height ?? .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(curves.map(\.name).joined(separator: ", "))
        .modifier(GraphKeys(isOn: editing != nil, isFocused: $isFocused, selected: selected, editing: editing))
        .onDisappear { scroll.stop() }
    }

    /// The band shown shaded: the dragged range, the range's, or the given band.
    private var shaded: ClosedRange<Double>? {
        guard let range else { return band }
        let (low, high) = draftRange ?? (range.low, range.high)
        guard low != nil || high < CalibrationGrid.high else { return nil }
        return (low ?? CalibrationGrid.low)...high
    }

    private var selected: GraphHandle? {
        guard let id = editing?.selection.wrappedValue else { return nil }
        return handles.first { $0.id == id }
    }

    // MARK: Curves

    /// One point of a curve, its level clamped to the graph's range.
    private struct Point: Identifiable {
        let id: Int
        let frequency: Double
        let level: Double
    }

    // Built in small typed steps: as one expression inside the Chart, older compilers time out type-checking it.
    private static func points(of curve: ResponseCurve, in range: ClosedRange<Double>) -> [Point] {
        let pairs: [(Double, Double)] = Array(zip(curve.frequencies, curve.levels))
        var points: [Point] = []
        points.reserveCapacity(pairs.count)
        for (index, pair) in pairs.enumerated() {
            let level: Double = min(max(pair.1, range.lowerBound), range.upperBound)
            points.append(Point(id: index, frequency: pair.0, level: level))
        }
        return points
    }

    private static func mark(_ point: Point, of curve: ResponseCurve) -> some ChartContent {
        let width: CGFloat = curve.isFaint ? 0.75 : 1.5
        let dash: [CGFloat] = curve.isDashed ? [4, 3] : []
        let opacity: Double = curve.isFaint ? 0.45 : 1
        let x: PlottableValue<Double> = .value("Frequency", point.frequency)
        let y: PlottableValue<Double> = .value("Level", point.level)
        let series: PlottableValue<String> = .value("Curve", curve.name)
        return LineMark(x: x, y: y, series: series)
            .foregroundStyle(by: series)
            .lineStyle(StrokeStyle(lineWidth: width, dash: dash))
            .opacity(opacity)
            .interpolationMethod(.monotone)
    }

    /// The curves' extent (and the handles'), rounded out to 3 dB and at least ±6 dB.
    private var levelRange: ClosedRange<Double> {
        let levels = (curves.flatMap(\.levels) + handles.map(\.gain)).filter(\.isFinite)
        let low = min(-6, floor(((levels.min() ?? 0) - 1) / 3) * 3)
        let high = max(6, ceil(((levels.max() ?? 0) + 1) / 3) * 3)
        return max(low, -48)...min(high, 24)
    }

    /// "20", "500", "1k", "20k".
    static func label(_ hertz: Double) -> String {
        hertz >= 1000 ? "\(Int(hertz / 1000))k" : "\(Int(hertz))"
    }

    // MARK: Editing

    /// The overlay's coordinates: the graph's, of which the plot area is a part.
    private static let space = "frequency-response-overlay"

    /// The plot area's background (click: deselect, double-click: add a bell), the range's edges, then the handles.
    private func editingLayer(_ proxy: ChartProxy, levels: ClosedRange<Double>) -> some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                ZStack(alignment: .topLeading) {
                    background(proxy, frame: frame)
                    if let range {
                        edge(.low, of: range, proxy: proxy, frame: frame, levels: levels)
                        edge(.high, of: range, proxy: proxy, frame: frame, levels: levels)
                    }
                    if let editing {
                        ForEach(handles) { handle in
                            if let point = Self.point(of: handle, proxy: proxy, frame: frame, levels: levels) {
                                handleView(handle, at: point, editing: editing, proxy: proxy, frame: frame, levels: levels)
                            }
                        }
                    }
                }
                .coordinateSpace(.named(Self.space))
            }
        }
    }

    private func background(_ proxy: ChartProxy, frame: CGRect) -> some View {
        Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .gesture(SpatialTapGesture(count: 2, coordinateSpace: .named(Self.space)).onEnded { value in
                guard let add = editing?.add, let (frequency, level) = Self.value(proxy, at: value.location, in: frame) else { return }
                add(frequency, level)
                isFocused = true
            }.exclusively(before: TapGesture().onEnded {
                editing?.selection.wrappedValue = nil
            }))
            .onContinuousHover(coordinateSpace: .named(Self.space)) { phase in
                hover(phase, proxy: proxy, frame: frame)
            }
            .help(editing?.add == nil ? "" : "Double-click to add a bell. Drag a point to move its filter; scroll over it, or ⌥-drag, to make it wider or narrower.")
            .accessibilityHidden(true)
    }

    /// Where a handle sits in the overlay (its gain kept within the axis).
    private static func point(of handle: GraphHandle, proxy: ChartProxy, frame: CGRect,
                              levels: ClosedRange<Double>) -> CGPoint? {
        guard let x = proxy.position(forX: handle.frequency),
              let y = proxy.position(forY: min(max(handle.gain, levels.lowerBound), levels.upperBound)) else { return nil }
        return CGPoint(x: frame.minX + x, y: frame.minY + y)
    }

    private func handleView(_ handle: GraphHandle, at point: CGPoint, editing: GraphFilterEditing, proxy: ChartProxy,
                            frame: CGRect, levels: ClosedRange<Double>) -> some View {
        let isSelected = editing.selection.wrappedValue == handle.id
        return HandleDot(label: handle.label, color: editing.color, isOn: handle.isOn, isSelected: isSelected,
                         isDragged: handleDrag?.id == handle.id)
            .frame(width: 24, height: 24)
            .contentShape(Circle())
            .position(point)
            .gesture(handleGesture(handle, editing: editing, proxy: proxy, frame: frame, levels: levels))
            .pointerStyle(handleDrag?.id == handle.id ? .grabActive : .grabIdle)
            .contextMenu { menu(for: handle, editing: editing) }
            .accessibilityElement()
            .accessibilityLabel("Filter \(handle.label)")
            .accessibilityValue(handle.summary)
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction { editing.selection.wrappedValue = handle.id }
            .accessibilityAdjustableAction { direction in
                // Up and down change a bell's or shelf's gain by half a dB, a cut's frequency by a twelfth of an octave.
                let step: Double = direction == .increment ? 1 : -1
                if handle.movesVertically {
                    editing.move(handle.id, handle.frequency, handle.gain + step * 0.5, true)
                } else {
                    editing.move(handle.id, handle.frequency * pow(2, step / 12), handle.gain, true)
                }
            }
            .accessibilityAction(named: "Narrower") { editing.narrow(handle.id, 1.25, true) }
            .accessibilityAction(named: "Wider") { editing.narrow(handle.id, 0.8, true) }
            .accessibilityAction(named: handle.isOn ? "Turn Off" : "Turn On") { editing.toggle(handle.id) }
            .accessibilityAction(named: "Delete") { editing.delete(handle.id) }
    }

    @ViewBuilder
    private func menu(for handle: GraphHandle, editing: GraphFilterEditing) -> some View {
        Picker("Type", selection: Binding(get: { handle.kind }, set: { editing.changeKind(handle.id, $0) })) {
            ForEach(CalibrationFilter.customKinds, id: \.self) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .pickerStyle(.inline)
        Divider()
        Button(handle.isOn ? "Turn Off" : "Turn On") { editing.toggle(handle.id) }
        Button("Delete", role: .destructive) { editing.delete(handle.id) }
    }

    /// Selects the handle when pressed; dragging moves it (sideways only for a cut), ⌥-dragging up or down makes it
    /// narrower or wider.
    private func handleGesture(_ handle: GraphHandle, editing: GraphFilterEditing, proxy: ChartProxy, frame: CGRect,
                               levels: ClosedRange<Double>) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if handleDrag?.id != handle.id {
                    guard let start = Self.point(of: handle, proxy: proxy, frame: frame, levels: levels) else { return }
                    editing.selection.wrappedValue = handle.id
                    isFocused = true
                    lockedLevels = levels
                    handleDrag = HandleDrag(id: handle.id, start: start,
                                            widening: NSEvent.modifierFlags.contains(.option), lastY: value.location.y)
                }
                guard var drag = handleDrag else { return }
                if !drag.moved, hypot(value.translation.width, value.translation.height) < 2 { return }
                drag.moved = true
                if drag.widening {
                    let factor = pow(2, Double(drag.lastY - value.location.y) / 80)
                    drag.lastY = value.location.y
                    editing.narrow(handle.id, factor, false)
                } else {
                    let to = CGPoint(x: drag.start.x + value.translation.width,
                                     y: handle.movesVertically ? drag.start.y + value.translation.height : drag.start.y)
                    if let (frequency, level) = Self.value(proxy, at: to, in: frame) {
                        editing.move(handle.id, frequency, handle.movesVertically ? level : handle.gain, false)
                    }
                }
                handleDrag = drag
            }
            .onEnded { value in
                defer {
                    handleDrag = nil
                    lockedLevels = nil
                }
                guard let drag = handleDrag, drag.moved else { return }
                if drag.widening {
                    editing.narrow(handle.id, 1, true)
                } else {
                    let to = CGPoint(x: drag.start.x + value.translation.width,
                                     y: handle.movesVertically ? drag.start.y + value.translation.height : drag.start.y)
                    if let (frequency, level) = Self.value(proxy, at: to, in: frame) {
                        editing.move(handle.id, frequency, handle.movesVertically ? level : handle.gain, true)
                    }
                }
            }
    }

    /// Scrolling over the selected handle makes it narrower (up) or wider (down).
    private func hover(_ phase: HoverPhase, proxy: ChartProxy, frame: CGRect) {
        guard case .active(let location) = phase, let editing, let handle = selected,
              let point = Self.point(of: handle, proxy: proxy, frame: frame, levels: lockedLevels ?? levelRange),
              hypot(point.x - location.x, point.y - location.y) <= 16 else {
            scroll.target = nil
            return
        }
        scroll.target = { factor, ended in editing.narrow(handle.id, factor, ended) }
        scroll.start()
    }

    /// A range edge: a line with a grip, dragged sideways. Its frequency shows while it is dragged or hovered, and
    /// whenever the range isn't the whole one.
    private func edge(_ edge: CalibrationLimits.Edge, of range: GraphRangeEditing, proxy: ChartProxy, frame: CGRect,
                      levels: ClosedRange<Double>) -> some View {
        let current = draftRange ?? (range.low, range.high)
        let hertz = edge == .low ? current.low ?? CalibrationGrid.low : current.high
        let x = frame.minX + (proxy.position(forX: min(max(hertz, CalibrationGrid.low), CalibrationGrid.high)) ?? 0)
        let atEnd = edge == .low ? current.low == nil : current.high >= CalibrationGrid.high
        let active = draggedEdge == edge || hoveredEdge == edge
        let text = edge == .low && current.low == nil ? range.wholeLowLabel : CalibrationLimits.label(hertz)
        return ZStack(alignment: .top) {
            Rectangle()
                .fill(active ? Color.accentColor : Color.secondary.opacity(atEnd ? 0.35 : 0.6))
                .frame(width: active ? 2 : 1)
            // The grip stays plain to see at the graph's ends, where the edges wait to be dragged in.
            Capsule()
                .fill(active ? Color.accentColor : Color.secondary.opacity(atEnd ? 0.65 : 0.85))
                .frame(width: 6, height: 22)
                .padding(.top, 2)
            if active || !atEnd {
                Text(text)
                    .font(.system(size: 9, weight: .medium))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.background.opacity(0.85), in: Capsule())
                    .fixedSize()
                    .offset(x: edge == .low ? 30 : -30, y: 3)
            }
        }
        .frame(width: 12, height: frame.height)
        .contentShape(Rectangle())
        .position(x: x, y: frame.midY)
        .pointerStyle(.columnResize)
        .onHover { hoveredEdge = $0 ? edge : (hoveredEdge == edge ? nil : hoveredEdge) }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                draggedEdge = edge
                lockedLevels = lockedLevels ?? levels
                guard let (frequency, _) = Self.value(proxy, at: value.location, in: frame) else { return }
                draftRange = CalibrationLimits.dragged(edge, to: frequency, low: range.low, high: range.high)
            }
            .onEnded { _ in
                if let draft = draftRange, draft.low != range.low || draft.high != range.high { range.change(draft.low, draft.high) }
                draftRange = nil
                draggedEdge = nil
                lockedLevels = nil
            })
        .help(edge == .low ? "Drag to correct only above a frequency" : "Drag to correct only below a frequency")
        .accessibilityElement()
        .accessibilityLabel(edge == .low ? "Range bottom" : "Range top")
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? pow(2, 1 / 3.0) : pow(2, -1 / 3.0)
            let moved = CalibrationLimits.dragged(edge, to: hertz * step, low: range.low, high: range.high)
            if moved.low != range.low || moved.high != range.high { range.change(moved.low, moved.high) }
        }
    }

    /// The frequency and level at a point of the overlay, kept within the plot area's axes.
    private static func value(_ proxy: ChartProxy, at point: CGPoint, in frame: CGRect) -> (Double, Double)? {
        let x = min(max(point.x - frame.minX, 0), frame.width), y = min(max(point.y - frame.minY, 0), frame.height)
        guard let frequency: Double = proxy.value(atX: x), let level: Double = proxy.value(atY: y) else { return nil }
        return (min(max(frequency, 20), 20_000), level)
    }
}

/// Delete removes the selected filter and the arrow keys nudge it (a twelfth of an octave sideways, half a dB up or
/// down) while the graph has the keyboard (a click on a point gives it).
private struct GraphKeys: ViewModifier {
    let isOn: Bool
    let isFocused: FocusState<Bool>.Binding
    let selected: GraphHandle?
    let editing: GraphFilterEditing?

    func body(content: Content) -> some View {
        if isOn {
            content
                .focusable()
                .focused(isFocused)
                .focusEffectDisabled()
                .onDeleteCommand {
                    if let selected, let editing { editing.delete(selected.id) }
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    guard let selected, let editing else { return .ignored }
                    var frequency = selected.frequency, gain = selected.gain
                    switch press.key {
                    case .leftArrow: frequency /= pow(2, 1 / 12.0)
                    case .rightArrow: frequency *= pow(2, 1 / 12.0)
                    case .upArrow: gain += 0.5
                    default: gain -= 0.5
                    }
                    if !selected.movesVertically, press.key == .upArrow || press.key == .downArrow { return .ignored }
                    editing.move(selected.id, frequency, gain, true)
                    return .handled
                }
        } else {
            content
        }
    }
}

/// Turns scroll-wheel and trackpad scrolling over the selected handle into width changes, ending each run of them as
/// one undo step a moment after the scrolling stops. AppKit's local event monitor sees the scrolling before the
/// window does; SwiftUI has no modifier for it.
@MainActor
private final class ScrollWidth {
    /// What a width change does; nil when the pointer isn't over the selected handle.
    var target: ((_ factor: Double, _ ended: Bool) -> Void)?
    private var monitor: Any?
    private var finish: DispatchWorkItem?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 40 : event.scrollingDeltaY / 4
            let handled = MainActor.assumeIsolated { self?.scrolled(Double(delta)) ?? false }
            return handled ? nil : event
        }
    }

    /// One scroll step: false when it isn't over the selected handle (it scrolls as usual then).
    private func scrolled(_ delta: Double) -> Bool {
        guard let target, delta != 0 else { return false }
        target(pow(2, delta / 2), false)
        finish?.cancel()
        let finish = DispatchWorkItem { target(1, true) }
        self.finish = finish
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: finish)
        return true
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        finish?.perform()
        finish = nil
        target = nil
    }
}

/// Shades the frequencies outside a band.
private struct BandShading: View {
    let proxy: ChartProxy
    let band: ClosedRange<Double>

    var body: some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                let low = proxy.position(forX: max(20, band.lowerBound)) ?? 0
                let high = proxy.position(forX: min(20_000, band.upperBound)) ?? frame.width
                ZStack(alignment: .topLeading) {
                    if low > 0.5 {
                        Rectangle().fill(.secondary.opacity(0.12)).frame(width: low, height: frame.height)
                            .offset(x: frame.minX, y: frame.minY)
                    }
                    if high < frame.width - 0.5 {
                        Rectangle().fill(.secondary.opacity(0.12)).frame(width: frame.width - high, height: frame.height)
                            .offset(x: frame.minX + high, y: frame.minY)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A filter's point: a numbered dot, hollow when its filter is off, ringed when selected.
private struct HandleDot: View {
    let label: String
    let color: Color
    let isOn: Bool
    let isSelected: Bool
    let isDragged: Bool

    var body: some View {
        ZStack {
            if isSelected { Circle().strokeBorder(color, lineWidth: 2).frame(width: 23, height: 23) }
            ZStack {
                Circle().fill(isOn ? color : Color(nsColor: .windowBackgroundColor))
                Circle().strokeBorder(isOn ? Color.white.opacity(0.9) : color, lineWidth: 1.5)
                Text(label).font(.system(size: 9, weight: .bold)).foregroundStyle(isOn ? .white : color)
            }
            .frame(width: isDragged ? 18 : 15, height: isDragged ? 18 : 15)
            .shadow(color: .black.opacity(0.25), radius: isDragged ? 2 : 1, y: 1)
        }
    }
}
