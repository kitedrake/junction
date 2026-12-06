// Draws the Junction app icon as an Icon Composer document with a light and a dark version (icon/AppIcon.icon): two
// cables joining into one that ends in a jack plug. Run by icon/make-icns.sh, which compiles it.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let document = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

// MARK: Family style
// The sibling apps' icon scripts share this part word for word: a plain tile, white in light mode and near-black in
// dark mode, with one symbol drawn in outlines (ink, or off-white in dark mode) and only its inner shapes filled in the
// app's colour. Only `accent` and the symbol differ between apps. Change all of them together.
//
// The output is an Icon Composer document: icon.json says which layer goes in which mode, and each layer is a
// 1024-pixel PNG of the whole tile (macOS cuts the rounded square out and adds the margin). actool compiles it.

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}
let white = rgb(0xffffff)
let inkLight = rgb(0x0b0b0c)  // outlines on the white tile
let inkDark = rgb(0xf4f4f2)  // outlines on the dark tile
let line: CGFloat = 6  // outline width, in symbol units

/// Draws one layer into `Assets/<name>`. `body` works in symbol units: a 100 × 100 grid with y running down, shown at
/// 78 % of the tile's width and centred on it.
func layer(_ name: String, _ body: (CGContext) -> Void) {
    let pixels = 1024
    let cg = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.translateBy(x: 0, y: CGFloat(pixels)); cg.scaleBy(x: 1, y: -1)
    cg.translateBy(x: CGFloat(pixels) / 2, y: CGFloat(pixels) / 2)
    cg.scaleBy(x: CGFloat(pixels) / 100 * 0.78, y: CGFloat(pixels) / 100 * 0.78)
    cg.translateBy(x: -50, y: -50)
    cg.setLineWidth(line); cg.setLineCap(.round); cg.setLineJoin(.round)
    body(cg)
    let url = document.appendingPathComponent("Assets/\(name)")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, cg.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(url.path)") }
}

func roundedRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
}
/// A point on a circle; angles are in degrees and run clockwise from three o'clock, as on screen.
func onCircle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ degrees: CGFloat) -> CGPoint {
    CGPoint(x: cx + r * cos(degrees * .pi / 180), y: cy + r * sin(degrees * .pi / 180))
}
/// Adds an arc from `from` degrees, turning `sweep` degrees (positive is clockwise on screen).
func addArc(_ path: CGMutablePath, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, from: CGFloat, sweep: CGFloat,
            move: Bool = true) {
    let steps = max(2, Int(abs(sweep)))
    for i in 0...steps {
        let point = onCircle(cx, cy, r, from + sweep * CGFloat(i) / CGFloat(steps))
        if i == 0 && move { path.move(to: point) } else { path.addLine(to: point) }
    }
}
func lines(_ points: [CGFloat]...) -> CGPath {
    let path = CGMutablePath()
    for run in points {
        path.move(to: CGPoint(x: run[0], y: run[1]))
        for i in stride(from: 2, to: run.count, by: 2) { path.addLine(to: CGPoint(x: run[i], y: run[i + 1])) }
    }
    return path
}
func fill(_ cg: CGContext, _ path: CGPath, _ colour: CGColor) { cg.addPath(path); cg.setFillColor(colour); cg.fillPath() }
func stroke(_ cg: CGContext, _ path: CGPath, _ colour: CGColor, width: CGFloat = line) {
    cg.addPath(path); cg.setStrokeColor(colour); cg.setLineWidth(width); cg.strokePath()
}
/// Makes `path` transparent again, so the layer below (or the tile) shows through.
func clear(_ cg: CGContext, _ path: CGPath) {
    cg.saveGState(); cg.setBlendMode(.clear); cg.addPath(path); cg.fillPath(); cg.restoreGState()
}

/// Writes the document: the tile in both modes, the colour layer, then the outline layer, which has a version for
/// each mode. No glass, shine or shadow: the icon stays flat.
func writeIcon(colour: (CGContext) -> Void, outlines: (CGContext, CGColor) -> Void) {
    try? FileManager.default.removeItem(at: document)
    try! FileManager.default.createDirectory(at: document.appendingPathComponent("Assets"), withIntermediateDirectories: true)
    layer("colour.png", colour)
    layer("outlines-light.png") { outlines($0, inkLight) }
    layer("outlines-dark.png") { outlines($0, inkDark) }
    let json = """
    {
      "fill-specializations" : [
        { "value" : { "solid" : "srgb:1.00000,1.00000,1.00000,1.00000" } },
        { "appearance" : "dark", "value" : { "solid" : "srgb:0.07059,0.07059,0.07843,1.00000" } }
      ],
      "groups" : [
        {
          "layers" : [
            { "glass" : false, "image-name" : "colour.png", "name" : "colour" },
            { "glass" : false, "image-name-specializations" : [
                { "value" : "outlines-light.png" }, { "appearance" : "dark", "value" : "outlines-dark.png" }
              ], "name" : "outlines" }
          ],
          "shadow" : { "kind" : "none", "opacity" : 0.5 },
          "specular" : false,
          "translucency" : { "enabled" : false, "value" : 0.5 }
        }
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }

    """
    try! json.write(to: document.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
}

// MARK: Symbol

let accent = rgb(0x2563eb)  // blue

// Two cables come in from the left and join into one, which ends in a jack plug: a Y audio cable. Only the plug's
// grip is in colour.
let grip = roundedRect(50, 42.5, 22, 15, 4)

writeIcon(colour: { cg in
    fill(cg, grip, accent)
}, outlines: { cg, ink in
    let cables = CGMutablePath()
    for y: CGFloat in [30, 70] {
        cables.move(to: CGPoint(x: 8, y: y))
        cables.addCurve(to: CGPoint(x: 36, y: 50), control1: CGPoint(x: 26, y: y), control2: CGPoint(x: 22, y: 50))
    }
    cables.addPath(lines([36, 50, 50, 50]))
    stroke(cg, cables, ink)
    // The collar after the grip, then the shaft, with a thin ring cut out near its tip.
    stroke(cg, lines([72, 46, 75, 46, 75, 54, 72, 54], [79, 50, 91, 50]), ink)
    cg.saveGState(); cg.setBlendMode(.clear); cg.setLineWidth(1.6); cg.setLineCap(.butt)
    cg.addPath(lines([87, 44, 87, 56])); cg.strokePath(); cg.restoreGState()
    clear(cg, grip); stroke(cg, grip, ink)
})
