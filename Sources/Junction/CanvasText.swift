import SwiftUI

// Sharp text on a zoomed canvas.
//
// SwiftUI draws each piece of text into a bitmap the size it is laid out at, then moves that bitmap around. The canvas
// zooms with a scale effect, so that bitmap was stretched, and text went soft at any zoom but 100 % (shapes and symbols
// are drawn again at the new size and stayed sharp). Text on the canvas is instead laid out at its size on screen, the
// zoom times bigger, and shrunk back by the zoom: on screen its bitmap is drawn one to one. The zoomed layer's display
// scale is the screen's times the zoom (`CanvasView`), so SwiftUI places everything in it on whole screen pixels and the
// text isn't smudged across two.

extension EnvironmentValues {
    /// The zoom the canvas's text is drawn for: 1 outside the canvas's zoomed layer.
    @Entry var canvasTextZoom: CGFloat = 1
}

extension View {
    /// A system font for text on the canvas, drawn sharp at the canvas's zoom. Put it on text (after the text's own
    /// modifiers, before frames and padding), not on a stack: whatever it wraps is laid out at the zoomed size.
    func canvasFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(CanvasFont(size: size, weight: weight, design: design))
    }

    /// The canvas's zoomed layer, scaled by `scale` with its text drawn for `textZoom` (the same, once zooming stops).
    func canvasZoom(_ scale: CGFloat, textZoom: CGFloat, screenScale: CGFloat) -> some View {
        environment(\.canvasTextZoom, textZoom)
            .environment(\.displayScale, screenScale * textZoom)
            .scaleEffect(scale, anchor: .topLeading)
    }

    /// Something shown from inside the zoomed layer in a window of its own (a popover): back to the screen's scale.
    /// `displayScale` and `textZoom` are the zoomed layer's, read where it is presented.
    func outsideCanvasZoom(displayScale: CGFloat, textZoom: CGFloat) -> some View {
        environment(\.displayScale, displayScale / textZoom)
            .environment(\.canvasTextZoom, 1)
    }
}

private struct CanvasFont: ViewModifier {
    @Environment(\.canvasTextZoom) private var zoom
    @Environment(\.displayScale) private var displayScale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        // The same views at every zoom (1 included), so nothing inside loses its state when the zoom changes.
        Unzoomed(zoom: zoom) {
            content
                .font(.system(size: size * zoom, weight: weight, design: design))
                .environment(\.displayScale, displayScale / zoom)  // the screen's pixels, in the enlarged text's points
        }
        .scaleEffect(1 / zoom, anchor: .topLeading)
    }
}

/// Lays its content out `zoom` times bigger than it is offered and takes up `zoom` times less than that: the scale
/// effect after it shrinks the drawing to match. Alignment guides (text baselines) come out scaled the same way.
private struct Unzoomed: Layout {
    let zoom: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(enlarged(proposal)) }
        return CGSize(width: (sizes.map(\.width).max() ?? 0) / zoom, height: (sizes.map(\.height).max() ?? 0) / zoom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The proposal it was measured with, not the bounds: bounds rounded to the pixel would cut the text short.
        for subview in subviews { subview.place(at: bounds.origin, anchor: .topLeading, proposal: enlarged(proposal)) }
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? {
        subviews.first.map { bounds.minX + $0.dimensions(in: enlarged(proposal))[guide] / zoom }
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? {
        subviews.first.map { bounds.minY + $0.dimensions(in: enlarged(proposal))[guide] / zoom }
    }

    private func enlarged(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { $0 * zoom }, height: proposal.height.map { $0 * zoom })
    }
}
