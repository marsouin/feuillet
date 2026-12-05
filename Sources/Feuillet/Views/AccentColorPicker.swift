import SwiftUI
import AppKit

/// Sélecteur de la couleur d'accent : un carré saturation × luminosité et une barre de teinte.
/// La couleur est enregistrée en hexadécimal à chaque mouvement.
struct AccentColorPicker: View {
    @Binding var hex: String
    @State private var hue = 0.0
    @State private var saturation = 1.0
    @State private var brightness = 1.0
    /// Dernière valeur écrite par le sélecteur, pour ne pas recharger sa propre couleur (la teinte
    /// se perdrait sur les gris).
    @State private var written = ""

    var body: some View {
        VStack(spacing: 10) {
            field
                .frame(height: 132)
            hueBar
                .frame(height: 14)
        }
        .onAppear(perform: load)
        .onChange(of: hex) { if hex != written { load() } }
    }

    private var field: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Color(hue: hue, saturation: 1, brightness: 1)
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                knob(Color(hue: hue, saturation: saturation, brightness: brightness))
                    .position(x: saturation * size.width, y: (1 - brightness) * size.height)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08)))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                saturation = clamp(drag.location.x / size.width)
                brightness = 1 - clamp(drag.location.y / size.height)
                write()
            })
        }
    }

    private var hueBar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack {
                Capsule()
                    .fill(LinearGradient(
                        colors: stride(from: 0.0, through: 1.0, by: 1.0 / 12).map { Color(hue: $0, saturation: 1, brightness: 1) },
                        startPoint: .leading,
                        endPoint: .trailing
                    ))
                knob(Color(hue: hue, saturation: 1, brightness: 1))
                    .position(x: 7 + hue * (width - 14), y: geometry.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                hue = clamp((drag.location.x - 7) / (width - 14))
                write()
            })
        }
    }

    private func knob(_ fill: Color) -> some View {
        Circle()
            .fill(fill)
            .frame(width: 16, height: 16)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .allowsHitTesting(false)
    }

    private func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    private func load() {
        guard let color = Accent.nsColor(hex).usingColorSpace(.sRGB) else { return }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        // Sur un gris, la teinte n'a pas de sens : on garde celle du sélecteur.
        if s > 0.01, b > 0.01 { hue = Double(h) }
        saturation = Double(s)
        brightness = Double(b)
        written = hex
    }

    private func write() {
        let color = NSColor(colorSpace: .sRGB, hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
        let value = String(
            format: "#%02X%02X%02X",
            Int((color.redComponent * 255).rounded()),
            Int((color.greenComponent * 255).rounded()),
            Int((color.blueComponent * 255).rounded())
        )
        written = value
        hex = value
    }
}
