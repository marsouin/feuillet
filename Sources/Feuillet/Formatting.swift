import SwiftUI
import AppKit
import FeuilletCore

enum Fmt {
    /// Singulier ou pluriel selon la langue de l'interface : en français, 0 et 1 sont au singulier ;
    /// en anglais, seul 1 l'est.
    static func isSingular(_ value: Double) -> Bool {
        AppLanguage.isFrench ? abs(value) < 2 : value == 1
    }

    static func words(_ count: Int) -> String {
        count.formatted() + " " + (isSingular(Double(count)) ? String(localized: "mot") : String(localized: "mots"))
    }

    static func characters(_ count: Int) -> String {
        count.formatted() + " " + (isSingular(Double(count)) ? String(localized: "signe") : String(localized: "signes"))
    }

    /// Feuillets de 1 500 signes (« pages » en anglais).
    static func feuillets(_ value: Double) -> String {
        let text = value.formatted(.number.precision(.fractionLength(1)))
        return text + " " + (isSingular(value) ? String(localized: "feuillet") : String(localized: "feuillets"))
    }

    /// Durée courte : « 12 min », « 1 h 05 ».
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 1 { return String(localized: "moins d'une minute") }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h " + String(format: "%02d", minutes % 60)
    }

    static func readingTime(_ seconds: TimeInterval) -> String {
        if seconds <= 0 { return duration(seconds) }
        let time = duration(seconds)
        return String(localized: "\(time) de lecture")
    }

    static func signed(_ delta: Int) -> String {
        delta > 0 ? "+\(delta.formatted())" : delta.formatted()
    }

    static func goalSummary(_ goal: Goal) -> String {
        let amount = goal.unit == .words ? words(goal.target) : characters(goal.target)
        return goal.mode == .atLeast ? String(localized: "Au moins \(amount)") : String(localized: "Au plus \(amount)")
    }
}

/// Langue de l'interface : celle du Mac, ou anglais ou français quel que soit le réglage du Mac.
/// Elle se règle par la clé AppleLanguages des préférences de l'app, lue par macOS au lancement :
/// le changement prend effet au redémarrage de Feuillet.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, english, french

    var id: String { rawValue }

    /// Chaque langue est écrite dans sa propre langue, comme dans les réglages de macOS.
    var name: String {
        switch self {
        case .system: return String(localized: "Système")
        case .english: return "English"
        case .french: return "Français"
        }
    }

    private static let key = "AppleLanguages"

    static var current: AppLanguage {
        guard let stored = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[key] as? [String],
              let first = stored.first else { return .system }
        return first.hasPrefix("fr") ? .french : .english
    }

    /// La langue en vigueur depuis le lancement : un changement ne s'applique qu'au redémarrage.
    /// (Lue une fois, au premier accès, avant tout changement : AppDelegate y touche au lancement.)
    static let atLaunch = AppLanguage.current

    static func apply(_ language: AppLanguage) {
        switch language {
        case .system: UserDefaults.standard.removeObject(forKey: key)
        case .english: UserDefaults.standard.set(["en"], forKey: key)
        case .french: UserDefaults.standard.set(["fr"], forKey: key)
        }
    }

    /// La langue dans laquelle l'interface est affichée en ce moment.
    static var isFrench: Bool {
        (Bundle.main.preferredLocalizations.first ?? "fr").hasPrefix("fr")
    }

    /// Relance Feuillet (pour appliquer une nouvelle langue).
    @MainActor
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// Apparence de l'app : celle de macOS, ou claire ou sombre quel que soit le réglage du Mac.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var name: String {
        switch self {
        case .system: return String(localized: "Système")
        case .light: return String(localized: "Claire")
        case .dark: return String(localized: "Sombre")
        }
    }

    @MainActor
    static func apply(_ rawValue: String) {
        switch AppAppearance(rawValue: rawValue) ?? .system {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    @MainActor
    static func applyAtLaunch() {
        apply(UserDefaults.standard.string(forKey: Prefs.appearance) ?? AppAppearance.system.rawValue)
    }
}

extension NSColor {
    /// Une couleur système atténuée qui continue de suivre l'apparence, claire ou sombre.
    /// (`withAlphaComponent` seul peut figer la couleur dans l'apparence du moment.)
    static func dynamic(_ base: NSColor, alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            var resolved = base.withAlphaComponent(alpha)
            appearance.performAsCurrentDrawingAppearance {
                resolved = (base.usingColorSpace(.sRGB) ?? base).withAlphaComponent(alpha)
            }
            return resolved
        }
    }
}

/// Couleur d'accent de l'app : « system » (celle de macOS) ou un code hexadécimal `#RRGGBB`.
enum Accent {
    static let system = "system"
    /// L'accent par défaut : le rouge du curseur de l'icône.
    static let standard = "#E52B2B"

    /// Couleur AppKit. Les teintes sombres sont éclaircies en mode sombre pour rester lisibles.
    static func nsColor(_ value: String) -> NSColor {
        guard let base = parse(value) else { return .controlAccentColor }
        return NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            guard isDark else { return base }
            // Plus la teinte est sombre, plus on la remonte vers le blanc.
            let luminance = 0.2126 * base.redComponent + 0.7152 * base.greenComponent + 0.0722 * base.blueComponent
            let lift = max(0, min(0.55, 0.62 - luminance))
            return base.blended(withFraction: lift, of: .white) ?? base
        }
    }

    static func color(_ value: String) -> Color {
        Color(nsColor: nsColor(value))
    }

    /// Teinte à passer à `.tint(_:)` : nil laisse la couleur du système.
    static func tint(_ value: String) -> Color? {
        parse(value) == nil ? nil : color(value)
    }

    /// La couleur d'accent en 0xRRGGBB (celle de macOS si l'accent suit le système), pour l'icône.
    static func rgb(_ value: String) -> UInt32 {
        let base = parse(value) ?? NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .orange
        let r = UInt32((base.redComponent * 255).rounded())
        let g = UInt32((base.greenComponent * 255).rounded())
        let b = UInt32((base.blueComponent * 255).rounded())
        return r << 16 | g << 8 | b
    }

    static func hex(from color: Color) -> String {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return system }
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private static func parse(_ value: String) -> NSColor? {
        var text = value.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("#") else { return nil }
        text.removeFirst()
        guard text.count == 6, let number = UInt32(text, radix: 16) else { return nil }
        return NSColor(
            srgbRed: CGFloat((number >> 16) & 0xFF) / 255,
            green: CGFloat((number >> 8) & 0xFF) / 255,
            blue: CGFloat(number & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Couleurs de l'interface, à la manière de Writer : un seul fond pour le texte, la liste et l'inspecteur,
/// presque blanc en clair, presque noir en sombre. Le reste (traits, textes secondaires) vient du système.
enum Theme {
    static let background = NSColor(name: "feuilletBackground") { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0x14 / 255, green: 0x14 / 255, blue: 0x14 / 255, alpha: 1)
            : NSColor.white
    }

    /// Fond opaque : palette ⌘P, plan des titres déplié.
    static var backgroundColor: Color { Color(nsColor: background) }

    /// Fond selon le réglage de transparence (0 : opaque ; 1 : le plus transparent). `depth` dit jusqu'où
    /// l'endroit peut s'effacer ; `reach`, à quel point du curseur il y arrive (1 : tout au bout).
    static func windowColor(transparency: Double, depth: Double, reach: Double = 1) -> Color {
        let progress = min(max(transparency, 0) / reach, 1)
        let opacity = 1 - progress * depth
        return Color(nsColor: .dynamic(background, alpha: opacity))
    }
}

/// Les fonds de la fenêtre, suivis en direct. Comme dans Writer, le curseur de transparence rend la fenêtre
/// translucide sur le bureau flouté : la barre latérale s'efface vite (30 % de voile dès le premier tiers),
/// la zone principale (liste et texte) progressivement, jusqu'à 70 %, pour rester la plus lisible.
/// À 0 %, ce sont les mêmes fonds, opaques : le curseur ne fait que les éclaircir, sans saut.
@MainActor
struct WindowBackground: DynamicProperty {
    @AppStorage(Prefs.transparency) private var transparency = 0.0

    var sidebar: Color { Theme.windowColor(transparency: transparency, depth: 0.7, reach: 0.33) }
    var isTranslucent: Bool { transparency > 0.001 }
    var content: Color { Theme.windowColor(transparency: transparency, depth: 0.3) }
}

/// Le contraste de l'interface, comme le « Contrast » de Writer : un multiplicateur d'opacité pour les traits,
/// les champs, le survol et la sélection. À déclarer comme propriété d'une vue.
@MainActor
struct Contrast: DynamicProperty {
    @AppStorage(Prefs.contrast) private var value = 0.16

    /// Traits de séparation.
    var line: Color { Color.primary.opacity(0.02 + value * 0.3) }
    /// Champs (recherche) et lignes survolées.
    var fill: Color { Color.primary.opacity(0.02 + value * 0.3) }
    /// Ligne sélectionnée, teintée de l'accent.
    func selection(_ accent: String) -> Color { Accent.color(accent).opacity(0.1 + value * 0.6) }
}

/// Prépare la fenêtre qui contient cette vue à la translucidité : fenêtre transparente, sans le fond de
/// SwiftUI, avec un flou de ce qu'il y a derrière. Ce sont les colonnes qui posent ensuite leurs fonds.
/// Le flou passe par CoreGraphics (comme les terminaux Ghostty ou iTerm2) : les matériaux de macOS ajoutent
/// leur propre teinte grise, qui cachait le bureau.
private struct WindowTranslucency: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.apply() }

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            // Le numéro de fenêtre, dont le flou a besoin, n'existe qu'une fois la fenêtre affichée.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            guard let window else { return }
            if window.isOpaque { window.isOpaque = false }
            window.backgroundColor = .clear
            // SwiftUI peint le fond de la fenêtre dans une vue à part, sous le contenu : on la masque.
            for view in window.contentView?.superview?.subviews ?? []
            where String(describing: type(of: view)).contains("WindowBackgroundModifier") {
                view.isHidden = true
            }
            BackgroundBlur.set(window, radius: 28)
        }
    }
}

/// Flou de l'arrière-plan d'une fenêtre, par une fonction privée de CoreGraphics, cherchée à l'exécution :
/// si elle disparaît d'une version de macOS, la fenêtre reste transparente, sans flou.
@MainActor
private enum BackgroundBlur {
    private typealias MainConnection = @convention(c) () -> UInt32
    private typealias SetRadius = @convention(c) (UInt32, UInt32, Int32) -> Int32

    private static let mainConnection: MainConnection? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSMainConnectionID")
        .map { unsafeBitCast($0, to: MainConnection.self) }
    private static let setRadius: SetRadius? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSSetWindowBackgroundBlurRadius")
        .map { unsafeBitCast($0, to: SetRadius.self) }

    static func set(_ window: NSWindow, radius: Int) {
        guard window.windowNumber > 0, let mainConnection, let setRadius else { return }
        _ = setRadius(mainConnection(), UInt32(window.windowNumber), Int32(radius))
    }
}

extension View {
    /// À poser sur la vue racine d'une fenêtre : la rend transparente et retire le fond que SwiftUI met sous
    /// toute fenêtre (chaque colonne pose ensuite le sien).
    func translucentWindow() -> some View {
        modifier(TranslucentWindowModifier())
    }

    /// Fond de la zone principale : liste des feuilles, texte, inspecteur, fenêtre sans barre latérale.
    func contentBackground(_ background: WindowBackground) -> some View {
        self.background(background.content.ignoresSafeArea())
    }

    /// Fond de la barre latérale.
    func sidebarBackground(_ background: WindowBackground) -> some View {
        self.background(background.sidebar.ignoresSafeArea())
    }
}

private struct TranslucentWindowModifier: ViewModifier {
    func body(content: Content) -> some View {
        let base = content.background(WindowTranslucency())
        if #available(macOS 15, *) {
            base.containerBackground(Color.clear, for: .window)
        } else {
            base
        }
    }
}

/// Zoom du texte de l'éditeur, en pour cent : ⌘+, ⌘- et ⌘0 passent d'un cran à l'autre.
enum Zoom {
    static let stops: [Double] = [50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300]

    /// ⌘+ (1), ⌘- (-1), ⌘0 (0) : change le zoom enregistré, que suivent tous les éditeurs ouverts.
    static func apply(_ direction: Int) {
        let defaults = UserDefaults.standard
        let current = defaults.object(forKey: Prefs.zoom) as? Double ?? 100
        defaults.set(direction == 0 ? 100 : step(current, by: direction), forKey: Prefs.zoom)
    }

    static func step(_ current: Double, by direction: Int) -> Double {
        if direction > 0 { return stops.first { $0 > current + 0.5 } ?? stops.last! }
        return stops.last { $0 < current - 0.5 } ?? stops.first!
    }
}
