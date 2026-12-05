import AppKit

/// Les icônes de l'app : un guillemet ouvrant en pixels suivi du curseur (un tiret bas), en trois couleurs.
/// Elles sont dessinées en code, ce qui permet d'en changer à chaud et de les afficher même hors bundle
/// (Xcode, `swift run`). « Encre » correspond à Support/AppIcon.icns, que `scripts/make-icon.sh` fabrique
/// à partir de ce fichier : il ne dépend que d'AppKit pour pouvoir être compilé seul.
enum AppIcon: String, CaseIterable, Identifiable {
    case encre, papier, vermillon

    static let standard = AppIcon.encre

    var id: String { rawValue }

    var name: String {
        switch self {
        case .encre: return String(localized: "Encre")
        case .papier: return String(localized: "Papier")
        case .vermillon: return String(localized: "Vermillon")
        }
    }

    /// Couleurs en 0xRRGGBB. Le fond est un dégradé vertical qui atteint sa seconde couleur à `groundEnd`
    /// (en part de la hauteur) ; le liseré souligne le bord du fond.
    private struct Palette {
        var ground: (UInt32, UInt32)
        var groundEnd: CGFloat = 1
        var glyph: UInt32
        var caret: UInt32
        var rim: (UInt32, CGFloat) = (0x000000, 0.1)
    }

    private var palette: Palette {
        switch self {
        case .encre: return Palette(ground: (0x3A3A3A, 0x000000), groundEnd: 0.58, glyph: 0xFFFFFF, caret: 0xE52B2B, rim: (0xFFFFFF, 0.14))
        case .papier: return Palette(ground: (0xFFFFFF, 0xDDDEE6), glyph: 0x1B1C20, caret: 0xE52B2B)
        case .vermillon: return Palette(ground: (0xEA5555, 0xD72828), glyph: 0xFFFFFF, caret: 0x1C0906)
        }
    }

    /// Mélange deux couleurs 0xRRGGBB (`amount` : part de la seconde).
    private static func mix(_ a: UInt32, _ b: UInt32, _ amount: CGFloat) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = CGFloat((a >> shift) & 0xFF), y = CGFloat((b >> shift) & 0xFF)
            return UInt32((x + (y - x) * amount).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }

    // Dessin, en unités de 256 sur le corps de l'icône, origine en haut à gauche.

    /// Côté d'un pixel du guillemet.
    static let cell: CGFloat = 8
    /// Coin haut gauche du guillemet.
    static let glyphOrigin = CGPoint(x: 57, y: 76)
    static let caretRect = CGRect(x: 155, y: 156, width: 44, height: 8)

    /// Les pixels du guillemet « : deux chevrons de 11 lignes, deux pixels d'épaisseur, décalés de 4 colonnes.
    static var glyphCells: [(column: Int, row: Int)] {
        var cells: [(Int, Int)] = []
        for row in 0..<11 {
            let indent = abs(row - 5)
            for chevron in [0, 4] {
                cells.append((chevron + indent, row))
                cells.append((chevron + indent + 1, row))
            }
        }
        return cells
    }

    /// `accent` (0xRRGGBB) : la couleur d'accent de l'app, qui remplace le rouge d'origine. Encre et Papier
    /// la prennent pour le curseur, Vermillon pour tout son fond. Nil : les couleurs d'origine.
    func image(size: CGFloat = 512, accent: UInt32? = nil) -> NSImage {
        var palette = self.palette
        if let accent {
            switch self {
            case .encre, .papier:
                palette.caret = accent
            case .vermillon:
                // Le dégradé d'origine va d'un ton plus clair à un ton plus soutenu que l'accent.
                palette.ground = (Self.mix(accent, 0xFFFFFF, 0.2), Self.mix(accent, 0x000000, 0.06))
            }
        }
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // Le corps occupe 824/1024 de l'image, comme les icônes macOS. On dessine ensuite
            // en unités de 256, origine en haut à gauche ; `unit` = points par unité.
            let unit = rect.width * 824 / 1024 / 256
            context.translateBy(x: rect.width * 100 / 1024, y: rect.height - rect.width * 100 / 1024)
            context.scaleBy(x: unit, y: -unit)

            func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
                CGColor(
                    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                    green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255,
                    alpha: alpha
                )
            }

            // Fond, avec son ombre portée
            let body = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 256, height: 256), cornerWidth: 57.6, cornerHeight: 57.6, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -3 * unit), blur: 7 * unit, color: color(0x000000, 0.3))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.addPath(body)
            context.clip()
            let stops = [color(palette.ground.0), color(palette.ground.1)] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops, locations: [0, 1]) {
                context.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: 0, y: 256 * palette.groundEnd),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            context.endTransparencyLayer()
            context.restoreGState()

            // Liseré, à l'intérieur du bord
            context.saveGState()
            context.addPath(body)
            context.clip()
            context.addPath(body)
            context.setStrokeColor(color(palette.rim.0, palette.rim.1))
            context.setLineWidth(2)
            context.strokePath()
            context.restoreGState()

            // Guillemet en pixels, à plat
            let cell = Self.cell
            for (column, row) in Self.glyphCells {
                context.addRect(CGRect(x: Self.glyphOrigin.x + CGFloat(column) * cell, y: Self.glyphOrigin.y + CGFloat(row) * cell, width: cell, height: cell))
            }
            context.setFillColor(color(palette.glyph))
            context.fillPath()

            // Curseur
            context.setFillColor(color(palette.caret))
            context.fill(Self.caretRect)
            return true
        }
    }
}
