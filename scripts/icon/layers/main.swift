import AppKit

// Écrit les calques de l'icône pour Icon Composer (SVG et PNG, toile de 1024 px, sans effets), à partir du
// dessin de AppIconArt.swift : le guillemet en pixels et le curseur.
//   layers <dossier de sortie>

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let palette = (glyph: "#FFFFFF", caret: "#E52B2B")

func number(_ value: CGFloat) -> String {
    value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
}

let cell = AppIcon.cell
let glyphRects = AppIcon.glyphCells.map { cellPosition in
    CGRect(
        x: AppIcon.glyphOrigin.x + CGFloat(cellPosition.column) * cell,
        y: AppIcon.glyphOrigin.y + CGFloat(cellPosition.row) * cell,
        width: cell, height: cell
    )
}
let layers: [(name: String, color: String, rects: [CGRect])] = [
    ("calque-1-guillemets", palette.glyph, glyphRects),
    ("calque-2-curseur", palette.caret, [AppIcon.caretRect]),
]

for layer in layers {
    // SVG, en unités de 256 comme le dessin.
    let shapes = layer.rects.map {
        "<rect x=\"\(number($0.minX))\" y=\"\(number($0.minY))\" width=\"\(number($0.width))\" height=\"\(number($0.height))\"/>"
    }.joined()
    let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 256 256\"><g fill=\"\(layer.color)\" shape-rendering=\"crispEdges\">\(shapes)</g></svg>\n"
    try svg.write(to: folder.appendingPathComponent(layer.name + ".svg"), atomically: true, encoding: .utf8)

    // PNG de 1024 px, fond transparent.
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(1) }
    let cg = context.cgContext
    cg.translateBy(x: 0, y: 1024)
    cg.scaleBy(x: 4, y: -4)
    let hex = UInt32(layer.color.dropFirst(), radix: 16) ?? 0
    cg.setFillColor(CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1))
    cg.fill(layer.rects)
    try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(layer.name + ".png"))
}
