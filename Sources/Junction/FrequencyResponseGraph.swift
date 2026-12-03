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
    /// Thinner and fainter: one of many (a single measurement behind its average).
    var isFaint = false

    var id: String { name }
}

/// A point on the graph the user can drag: a custom filter's frequency and gain.
struct GraphHandle: Identifiable {
    var id: Int
    var frequency: Double
    var gain: Double
    var label: String
    var isOn = true
}

/// Frequency responses on a logarithmic axis from 20 Hz to 20 kHz with a dB axis that fits the curves (at least
/// ±6 dB), each curve named in the legend. Colours come from the caller; the grid and labels follow the appearance.
/// Optionally the frequencies outside a band are shaded, and handles can be dragged (each drag step and the release
/// reported with the frequency and level under the pointer) or added by double-clicking.
struct FrequencyResponseGraph: View {
    let curves: [ResponseCurve]
    var height: CGFloat = 150
    /// What VoiceOver calls it; the value lists the curves.
    var accessibilityTitle = "Frequency response"
    /// Frequencies outside it are shaded (a correction's range).
    var band: ClosedRange<Double>?
    var handles: [GraphHandle] = []
    var handleColor: Color = .teal
    /// A handle moved to a frequency and level; `ended` when it is let go.
    var onDrag: ((_ id: Int, _ frequency: Double, _ level: Double, _ ended: Bool) -> Void)?
    /// A double-click at a frequency and level.
    var onDoubleClick: ((_ frequency: Double, _ level: Double) -> Void)?

    /// The handle being dragged and the level range when it was picked up: kept while dragging, so the axis doesn't
    /// move under the pointer as the curves change.
    @State private var dragging: (id: Int, range: ClosedRange<Double>)?

    private static let ticks: [Double] = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]

    var body: some View {
        let range = dragging?.range ?? levelRange
        Chart {
            RuleMark(y: .value("dB", 0))
                .foregroundStyle(.secondary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 0.5))
            ForEach(curves) { curve in
                ForEach(Self.points(of: curve, in: range)) { point in
                    Self.mark(point, of: curve)
                }
            }
        }
        .chartForegroundStyleScale(domain: curves.map(\.name), range: curves.map(\.color))
        .chartXScale(domain: 20...20_000, type: .log)
        .chartYScale(domain: range)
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
        .chartLegend(position: .bottom, alignment: .leading, spacing: 6)
        .chartBackground { proxy in
            if let band { BandShading(proxy: proxy, band: band) }
        }
        .chartOverlay { proxy in
            if !handles.isEmpty || onDrag != nil || onDoubleClick != nil { handleLayer(proxy, range: range) }
        }
        .frame(height: height)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(curves.map(\.name).joined(separator: ", "))
    }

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

    /// The handles, and what dragging and double-clicking do, over the plot area.
    private func handleLayer(_ proxy: ChartProxy, range: ClosedRange<Double>) -> some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .gesture(drag(proxy, frame: frame, range: range))
                        .simultaneousGesture(SpatialTapGesture(count: 2, coordinateSpace: .named(Self.space)).onEnded { value in
                            guard let onDoubleClick,
                                  let (frequency, level) = Self.value(proxy, at: value.location, in: frame) else { return }
                            onDoubleClick(frequency, level)
                        })
                        .help(onDoubleClick == nil ? "" : "Drag a point to move its filter. Double-click to add a bell there.")
                    ForEach(handles) { handle in
                        if let x = proxy.position(forX: handle.frequency),
                           let y = proxy.position(forY: min(max(handle.gain, range.lowerBound), range.upperBound)) {
                            HandleDot(label: handle.label, color: handleColor, isOn: handle.isOn,
                                      isDragged: dragging?.id == handle.id)
                                .position(x: frame.minX + x, y: frame.minY + y)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .coordinateSpace(.named(Self.space))
            }
        }
    }

    /// The overlay's coordinates: the graph's, of which the plot area is a part.
    private static let space = "frequency-response-overlay"

    /// Picks up the handle nearest the pointer (within 12 pt) and reports where it goes.
    private func drag(_ proxy: ChartProxy, frame: CGRect, range: ClosedRange<Double>) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragging == nil {
                    let start = CGPoint(x: value.startLocation.x - frame.minX, y: value.startLocation.y - frame.minY)
                    let nearest = handles.compactMap { handle -> (Int, CGFloat)? in
                        guard let x = proxy.position(forX: handle.frequency), let y = proxy.position(forY: handle.gain) else { return nil }
                        return (handle.id, hypot(x - start.x, y - start.y))
                    }.min { $0.1 < $1.1 }
                    guard let nearest, nearest.1 <= 12 else { return }
                    dragging = (nearest.0, range)
                }
                guard let id = dragging?.id,
                      let (frequency, level) = Self.value(proxy, at: value.location, in: frame) else { return }
                onDrag?(id, frequency, level, false)
            }
            .onEnded { value in
                guard let id = dragging?.id else { return }
                if let (frequency, level) = Self.value(proxy, at: value.location, in: frame) { onDrag?(id, frequency, level, true) }
                dragging = nil
            }
    }

    /// The frequency and level at a point of the overlay, kept within the plot area's axes.
    private static func value(_ proxy: ChartProxy, at point: CGPoint, in frame: CGRect) -> (Double, Double)? {
        let x = min(max(point.x - frame.minX, 0), frame.width), y = min(max(point.y - frame.minY, 0), frame.height)
        guard let frequency: Double = proxy.value(atX: x), let level: Double = proxy.value(atY: y) else { return nil }
        return (min(max(frequency, 20), 20_000), level)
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

/// A draggable point: a numbered dot, hollow when its filter is off.
private struct HandleDot: View {
    let label: String
    let color: Color
    let isOn: Bool
    let isDragged: Bool

    var body: some View {
        ZStack {
            Circle().fill(isOn ? color : Color(nsColor: .windowBackgroundColor))
            Circle().strokeBorder(isOn ? Color.white.opacity(0.9) : color, lineWidth: 1.5)
            Text(label).font(.system(size: 9, weight: .bold)).foregroundStyle(isOn ? .white : color)
        }
        .frame(width: isDragged ? 18 : 15, height: isDragged ? 18 : 15)
        .shadow(color: .black.opacity(0.25), radius: isDragged ? 2 : 1, y: 1)
    }
}
