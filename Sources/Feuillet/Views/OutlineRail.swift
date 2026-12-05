import SwiftUI
import FeuilletCore

/// Plan de la feuille dans la marge de droite : un trait à peine visible par titre, plus long pour les
/// grands titres. Au survol, les intitulés apparaissent ; un clic amène au titre.
@MainActor
struct OutlineRail: View {
    let headings: [Heading]
    @State private var isExpanded = false
    private let contrast = Contrast()

    var body: some View {
        if headings.count >= 2 {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .trailing, spacing: isExpanded ? 4 : 6) {
                    ForEach(Array(headings.enumerated()), id: \.offset) { _, heading in
                        row(heading)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxHeight: 460)
            .background {
                if isExpanded {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Theme.backgroundColor)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(contrast.line))
                        .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
                }
            }
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.15)) { isExpanded = hovering }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Plan de la feuille")
        }
    }

    private func row(_ heading: Heading) -> some View {
        Button {
            NotificationCenter.default.post(name: .feuilletScrollTo, object: heading.location)
        } label: {
            HStack(spacing: 8) {
                if isExpanded {
                    Text(heading.title.isEmpty ? SheetText.untitled : heading.title)
                        .font(.callout)
                        .foregroundStyle(heading.level <= 2 ? .secondary : .tertiary)
                        .lineLimit(1)
                        .frame(maxWidth: 220, alignment: .trailing)
                        .padding(.leading, CGFloat(heading.level - 1) * 10)
                }
                Capsule()
                    .fill(isExpanded ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.quaternary))
                    .frame(width: CGFloat(max(8, 20 - (heading.level - 1) * 4)), height: 1)
            }
            .padding(.vertical, isExpanded ? 2 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(heading.title)
    }
}

/// Le texte s'estompe en haut et en bas de l'éditeur. C'est un masque, pas une couleur posée par-dessus :
/// sur une fenêtre transparente, une couleur s'ajouterait au fond et dessinerait une bande plus claire.
struct EdgeFadeMask: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
        }
    }
}
