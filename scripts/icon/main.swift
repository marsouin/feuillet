import AppKit

// Rend une icône de AppIconArt.swift en PNG.
//   render <nom de l'icône> <dossier de sortie>
// Écrit les tailles d'un .iconset (icon_16x16.png … icon_512x512@2x.png) et AppIcon-1024.png.

let arguments = CommandLine.arguments
guard arguments.count == 3, let icon = AppIcon(rawValue: arguments[1]) else {
    FileHandle.standardError.write(Data("usage : render <\(AppIcon.allCases.map(\.rawValue).joined(separator: "|"))> <dossier>\n".utf8))
    exit(1)
}
let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)

func writePNG(pixels: Int, to url: URL) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { throw CocoaError(.fileWriteUnknown) }
    bitmap.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    icon.image(size: CGFloat(pixels)).draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url)
}

for points in [16, 32, 128, 256, 512] {
    try writePNG(pixels: points, to: folder.appendingPathComponent("icon_\(points)x\(points).png"))
    try writePNG(pixels: points * 2, to: folder.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
try writePNG(pixels: 1024, to: folder.appendingPathComponent("AppIcon-1024.png"))
