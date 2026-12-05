import SwiftUI
import AppKit
import FeuilletCore

struct EditorSettings: Equatable {
    var fontName = "system-serif"
    var fontSize: Double = 17
    var lineHeight: Double = 1.5
    var lineWidth: Double = 680
    var typewriter = false
    var focusParagraph = false
    var accent = Accent.standard
    /// Masque les marqueurs Markdown (#, **, `…), sauf dans le paragraphe où se trouve le curseur.
    var hideMarkup = true
}

/// Commandes envoyées à l'éditeur depuis les menus.
extension Notification.Name {
    static let feuilletWrapSelection = Notification.Name("feuillet.wrapSelection")
    static let feuilletPrefixLine = Notification.Name("feuillet.prefixLine")
    /// Place le curseur à une position du texte (objet : Int) et l'amène en haut de la fenêtre.
    static let feuilletScrollTo = Notification.Name("feuillet.scrollTo")
}

/// Éditeur Markdown : un NSTextView (TextKit 1) avec coloration discrète du balisage,
/// colonne de texte centrée, mode machine à écrire et mise en avant du paragraphe courant.
@MainActor
struct MarkdownEditor: NSViewRepresentable {
    var text: String
    /// Change quand le texte est remplacé de l'extérieur (ouverture, restauration, rechargement).
    /// La frappe ne le change pas : l'éditeur est alors la source du texte, inutile de le lui renvoyer.
    var textRevision = 0
    var sheetID: UUID?
    /// Position du curseur à rétablir quand l'éditeur est recréé (entrée ou sortie du mode concentration, déverrouillage).
    var initialCaret = 0
    /// Fenêtre floutée : l'éditeur ne reprend pas le clavier s'il est recréé pendant ce temps.
    var isBlurred = false
    /// Faux quand la feuille a été ouverte depuis la barre latérale : le clavier y reste.
    var takesFocus = true
    var settings: EditorSettings
    var onTextChange: (String) -> Void
    var onSelectionChange: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        layoutManager.delegate = context.coordinator
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        // Ne met en page que ce qui est visible : un long chapitre s'ouvre et défile sans tout calculer.
        layoutManager.allowsNonContiguousLayout = true

        let textView = EditorTextView(frame: .zero, textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isContinuousSpellCheckingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = true
        textView.isAutomaticDashSubstitutionEnabled = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        // Le fond est celui de la vue SwiftUI autour (opaque ou translucide, voir WindowBackground).
        textView.drawsBackground = false
        textView.insertionPointColor = .controlAccentColor
        textView.delegate = context.coordinator
        storage.delegate = context.coordinator

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.documentView = textView
        scrollView.contentView.postsFrameChangedNotifications = true

        let coordinator = context.coordinator
        coordinator.textView = textView
        coordinator.scrollView = scrollView
        coordinator.settings = settings
        coordinator.sheetID = sheetID
        coordinator.textRevision = textRevision
        coordinator.observe(scrollView)
        let blurred = isBlurred || !takesFocus
        let caret = initialCaret
        coordinator.setText(text, resetView: true)
        DispatchQueue.main.async {
            // On reprend là où on en était : curseur, défilement et clavier.
            let length = (textView.string as NSString).length
            if caret > 0, caret <= length {
                textView.setSelectedRange(NSRange(location: caret, length: 0))
                textView.scrollRangeToVisible(NSRange(location: caret, length: 0))
            }
            if !blurred { textView.window?.makeFirstResponder(textView) }
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }

        if coordinator.settings != settings {
            coordinator.settings = settings
            coordinator.restyle()
            coordinator.updateInsets()
        }
        let sheetChanged = coordinator.sheetID != sheetID
        if sheetChanged || coordinator.textRevision != textRevision {
            coordinator.sheetID = sheetID
            coordinator.textRevision = textRevision
            coordinator.setText(text, resetView: sheetChanged)
            if sheetChanged && takesFocus {
                DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
            }
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NSLayoutManagerDelegate {
        var parent: MarkdownEditor
        weak var textView: NSTextView?
        weak var scrollView: NSScrollView?
        var settings = EditorSettings()
        var sheetID: UUID?
        var textRevision = 0
        /// Nombre de clôtures de blocs de code au dernier coloriage (voir `MarkdownHighlighter.restyleRange`).
        private var fenceCount: Int?
        private var isSettingText = false
        private var isRestyling = false
        /// Paragraphe dont le balisage est actuellement affiché (mode « masquer le balisage »).
        private var revealedParagraph: NSRange?

        init(_ parent: MarkdownEditor) {
            self.parent = parent
        }

        func observe(_ scrollView: NSScrollView) {
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(frameDidChange(_:)), name: NSView.frameDidChangeNotification, object: scrollView.contentView)
            center.addObserver(self, selector: #selector(wrapSelection(_:)), name: .feuilletWrapSelection, object: nil)
            center.addObserver(self, selector: #selector(prefixLine(_:)), name: .feuilletPrefixLine, object: nil)
            center.addObserver(self, selector: #selector(scrollTo(_:)), name: .feuilletScrollTo, object: nil)
        }

        // MARK: Contenu

        func setText(_ text: String, resetView: Bool) {
            guard let textView else { return }
            revealedParagraph = nil
            fenceCount = nil
            // Texte rechargé (modification extérieure, restauration) : le curseur reste où il était.
            let previousSelection = textView.selectedRange()
            isSettingText = true
            textView.string = text
            isSettingText = false
            if !resetView {
                let length = (text as NSString).length
                textView.setSelectedRange(NSRange(location: min(previousSelection.location, length), length: 0))
            }
            restyle()
            updateInsets()
            if resetView {
                textView.undoManager?.removeAllActions()
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scroll(.zero)
            }
            updateFocus()
        }

        func textDidChange(_ notification: Notification) {
            guard !isSettingText, let textView else { return }
            parent.onTextChange(textView.string)
            if settings.typewriter { centerCaret(animated: false) }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isSettingText, let textView else { return }
            parent.onSelectionChange(textView.selectedRange().location)
            revealMarkupAroundCaret()
            updateFocus()
            if settings.typewriter { centerCaret(animated: true) }
        }

        func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
            guard editedMask.contains(.editedCharacters) else { return }
            // Pendant la frappe, le curseur est dans le paragraphe modifié : son balisage reste visible.
            let ns = textStorage.string as NSString
            let reveal = NSMaxRange(editedRange) <= ns.length ? ns.paragraphRange(for: editedRange) : nil
            applyStyles(to: textStorage, edited: editedRange, reveal: reveal)
        }

        /// Paragraphe(s) couvert(s) par la sélection.
        private func caretParagraph() -> NSRange? {
            guard let textView else { return nil }
            let ns = textView.string as NSString
            let selection = textView.selectedRange()
            let location = min(selection.location, ns.length)
            return ns.paragraphRange(for: NSRange(location: location, length: min(selection.length, ns.length - location)))
        }

        /// En mode « masquer le balisage » : quand le curseur change de paragraphe, on masque les
        /// marqueurs de celui qu'il quitte et on affiche ceux de celui où il arrive.
        private func revealMarkupAroundCaret() {
            guard settings.hideMarkup, !isRestyling, let textView, let storage = textView.textStorage,
                  let current = caretParagraph() else { return }
            if let revealed = revealedParagraph, NSEqualRanges(revealed, current) { return }
            let previous = revealedParagraph
            revealedParagraph = current
            isRestyling = true
            storage.beginEditing()
            if let previous, NSMaxRange(previous) <= storage.length {
                applyStyles(to: storage, edited: previous, reveal: current)
                applyStyles(to: storage, edited: current, reveal: current)
            } else {
                applyStyles(to: storage, reveal: current)
            }
            storage.endEditing()
            isRestyling = false
            // Sans cela, on taperait avec la police minuscule d'un marqueur masqué voisin.
            textView.typingAttributes = baseAttributes()
        }

        // MARK: Style

        func restyle() {
            guard let textView, let storage = textView.textStorage else { return }
            revealedParagraph = caretParagraph()
            storage.beginEditing()
            applyStyles(to: storage, reveal: revealedParagraph)
            storage.endEditing()
            textView.typingAttributes = baseAttributes()
            textView.insertionPointColor = Accent.nsColor(settings.accent)
            textView.selectedTextAttributes = [.backgroundColor: NSColor.dynamic(Accent.nsColor(settings.accent), alpha: 0.25)]
        }

        private func font(traits: NSFontDescriptor.SymbolicTraits = [], scale: CGFloat = 1) -> NSFont {
            let size = CGFloat(settings.fontSize) * scale
            let base = EditorFont.base(named: settings.fontName, size: size)
            guard !traits.isEmpty else { return base }
            let descriptor = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(traits))
            return NSFont(descriptor: descriptor, size: size) ?? base
        }

        private func monoFont() -> NSFont {
            NSFont.monospacedSystemFont(ofSize: CGFloat(settings.fontSize) * 0.9, weight: .regular)
        }

        private func paragraphStyle() -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            style.lineHeightMultiple = CGFloat(settings.lineHeight)
            style.paragraphSpacing = CGFloat(settings.fontSize) * 0.55
            return style
        }

        private func baseAttributes() -> [NSAttributedString.Key: Any] {
            [
                .font: font(),
                .foregroundColor: NSColor.textColor,
                .paragraphStyle: paragraphStyle(),
            ]
        }

        private func attributes(for style: MarkdownStyle) -> [NSAttributedString.Key: Any] {
            switch style {
            case .heading(let level):
                let scale: CGFloat = level == 1 ? 1.5 : (level == 2 ? 1.28 : (level == 3 ? 1.12 : 1))
                return [.font: font(traits: .bold, scale: scale)]
            case .bold:
                return [.font: font(traits: .bold)]
            case .italic:
                return [.font: font(traits: .italic)]
            case .strikethrough:
                return [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: NSColor.secondaryLabelColor]
            case .code, .codeBlock:
                return [.font: monoFont(), .foregroundColor: NSColor.secondaryLabelColor]
            case .quote:
                return [.font: font(traits: .italic), .foregroundColor: NSColor.secondaryLabelColor]
            case .link:
                return [.foregroundColor: Accent.nsColor(settings.accent)]
            case .linkURL:
                return [.foregroundColor: NSColor.tertiaryLabelColor]
            case .listMarker:
                return [.foregroundColor: Accent.nsColor(settings.accent)]
            case .rule:
                return [.foregroundColor: NSColor.tertiaryLabelColor]
            case .comment, .inlineComment:
                return [.font: font(traits: .italic), .foregroundColor: NSColor.tertiaryLabelColor]
            case .highlight:
                return [.backgroundColor: NSColor.dynamic(.systemYellow, alpha: 0.38)]
            case .markup:
                return [.foregroundColor: NSColor.tertiaryLabelColor]
            }
        }

        /// Recolore le texte. Pendant la frappe (`edited`), on se limite au paragraphe touché, ou au bloc de code
        /// qui le contient ; si une clôture ``` a changé, jusqu'à la fin du texte.
        ///
        /// `reveal` : en mode « masquer le balisage », la zone (le paragraphe du curseur) où les marqueurs restent visibles.
        private func applyStyles(to storage: NSTextStorage, edited: NSRange? = nil, reveal: NSRange? = nil) {
            let ns = storage.string as NSString
            var range = NSRange(location: 0, length: ns.length)
            if let edited, NSMaxRange(edited) <= ns.length {
                let zone = MarkdownHighlighter.restyleRange(in: ns, edited: edited, previousFences: fenceCount)
                range = zone.range
                fenceCount = zone.fences
            } else {
                fenceCount = MarkdownHighlighter.fenceLocations(in: ns).count
            }
            storage.setAttributes(baseAttributes(), range: range)
            guard range.length > 0 else { return }
            let spans = MarkdownHighlighter.spans(in: ns.substring(with: range))
            for span in spans {
                let target = NSRange(location: span.range.location + range.location, length: span.range.length)
                guard NSMaxRange(target) <= ns.length else { continue }
                storage.addAttributes(attributes(for: span.style), range: target)
            }
            guard settings.hideMarkup else { return }

            // Masquer = police minuscule et couleur transparente : le marqueur ne prend plus de place,
            // mais reste dans le texte. Les lignes de clôture des blocs de code (```) restent visibles.
            let hidden: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 0.1), .foregroundColor: NSColor.clear]
            let fences = spans.filter { $0.style == .codeBlock }.map(\.range)
            for span in spans where span.style == .markup || span.style == .linkURL {
                if fences.contains(where: { NSEqualRanges($0, span.range) }) { continue }
                let target = NSRange(location: span.range.location + range.location, length: span.range.length)
                guard target.length > 0, NSMaxRange(target) <= ns.length else { continue }
                if let reveal, target.location >= reveal.location, NSMaxRange(target) <= NSMaxRange(reveal) { continue }
                storage.addAttributes(hidden, range: target)
            }
        }

        // MARK: Mise en page

        /// Avec un interligne élargi, TextKit pose les lettres en bas de la ligne et met tout l'espace en plus
        /// au-dessus : le curseur, haut comme la ligne, dépassait alors loin au-dessus du texte. On répartit
        /// cet espace moitié dessus, moitié dessous : texte et curseur sont centrés dans la ligne.
        func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
            lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
            baselineOffset: UnsafeMutablePointer<CGFloat>,
            in textContainer: NSTextContainer,
            forGlyphRange glyphRange: NSRange
        ) -> Bool {
            let multiple = CGFloat(settings.lineHeight)
            guard multiple > 1, let storage = layoutManager.textStorage, glyphRange.length > 0 else { return false }
            let characters = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            // La plus grande police de la ligne (les marqueurs masqués ont une police minuscule).
            var tallest: NSFont?
            storage.enumerateAttribute(.font, in: characters, options: []) { value, _, _ in
                if let font = value as? NSFont, font.pointSize > (tallest?.pointSize ?? 0) { tallest = font }
            }
            guard let font = tallest else { return false }
            let extra = layoutManager.defaultLineHeight(for: font) * (multiple - 1)
            baselineOffset.pointee -= extra / 2
            return true
        }

        @objc private func frameDidChange(_ notification: Notification) {
            updateInsets()
        }

        /// Centre une colonne de largeur fixe. La marge du haut suit la hauteur de la fenêtre (12 %, entre 48 et
        /// 144 pt) et les côtés gardent au moins autant, sans dépasser 8 % de la largeur : une petite fenêtre reste
        /// équilibrée. En mode machine à écrire, une demi-hauteur de marge.
        func updateInsets() {
            guard let textView, let scrollView else { return }
            let visible = scrollView.contentView.bounds.size
            let gap = min(max(48, visible.height * 0.12), 144)
            let side = min(gap, min(max(24, visible.width * 0.08), 144))
            let horizontal = max(side, (visible.width - CGFloat(settings.lineWidth)) / 2)
            let vertical = settings.typewriter ? max(gap, visible.height / 2 - CGFloat(settings.fontSize)) : gap
            let inset = NSSize(width: horizontal.rounded(), height: vertical.rounded())
            if textView.textContainerInset != inset {
                textView.textContainerInset = inset
            }
        }

        private func centerCaret(animated: Bool) {
            guard let textView, let scrollView, let layoutManager = textView.layoutManager else { return }
            let selection = textView.selectedRange()
            guard selection.length == 0 else { return }
            // Mise en page autour du curseur seulement (la mise en page est non contiguë).
            let length = (textView.string as NSString).length
            let start = max(0, min(selection.location, length) - 1)
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: start, length: min(2, length - start)))
            var lineRect: NSRect
            if layoutManager.numberOfGlyphs == 0 || selection.location >= (textView.string as NSString).length {
                // Curseur en fin de texte : la ligne « en plus » n'existe que si le texte finit par un retour.
                lineRect = layoutManager.extraLineFragmentRect
                if lineRect.isEmpty, layoutManager.numberOfGlyphs > 0 {
                    lineRect = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.numberOfGlyphs - 1, effectiveRange: nil)
                }
            } else {
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: selection.location)
                lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            }
            let caretY = lineRect.midY + textView.textContainerOrigin.y
            let clip = scrollView.contentView
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            let target = min(max(0, caretY - clip.bounds.height / 2), maxY)
            guard abs(clip.bounds.origin.y - target) > 1 else { return }
            let origin = NSPoint(x: 0, y: target)
            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    clip.animator().setBoundsOrigin(origin)
                }
            } else {
                clip.setBoundsOrigin(origin)
            }
            scrollView.reflectScrolledClipView(clip)
        }

        /// Atténue tout sauf le paragraphe du curseur (attributs temporaires : le texte n'est pas touché).
        private func updateFocus() {
            guard let textView, let layoutManager = textView.layoutManager else { return }
            let ns = textView.string as NSString
            let full = NSRange(location: 0, length: ns.length)
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            guard settings.focusParagraph, ns.length > 0 else { return }
            let selection = textView.selectedRange()
            let location = min(selection.location, ns.length)
            let paragraph = ns.paragraphRange(for: NSRange(location: location, length: min(selection.length, ns.length - location)))
            let dim = NSColor.dynamic(.textColor, alpha: 0.28)
            if paragraph.location > 0 {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: dim, forCharacterRange: NSRange(location: 0, length: paragraph.location))
            }
            let end = NSMaxRange(paragraph)
            if end < ns.length {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: dim, forCharacterRange: NSRange(location: end, length: ns.length - end))
            }
        }

        // MARK: Commandes

        private var isActiveEditor: Bool {
            guard let textView, let window = textView.window else { return false }
            return window.isKeyWindow
        }

        /// Saut vers un titre du plan : curseur au début de la ligne, ligne en haut de la fenêtre.
        @objc private func scrollTo(_ notification: Notification) {
            guard isActiveEditor, let textView, let scrollView, let location = notification.object as? Int,
                  let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
            let length = (textView.string as NSString).length
            let target = NSRange(location: min(max(0, location), length), length: 0)
            textView.setSelectedRange(target)
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: target.location, length: min(1, length - target.location)), actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            let clip = scrollView.contentView
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            let y = min(max(0, rect.minY + textView.textContainerOrigin.y - textView.textContainerInset.height), maxY)
            clip.setBoundsOrigin(NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            textView.window?.makeFirstResponder(textView)
        }

        /// Entoure la sélection d'un marqueur (**gras**, *italique*, `code`…), ou le retire s'il y est déjà.
        @objc private func wrapSelection(_ notification: Notification) {
            guard isActiveEditor, let textView, let marker = notification.object as? String else { return }
            let selection = textView.selectedRange()
            let ns = textView.string as NSString
            let selected = ns.substring(with: selection)
            let length = (marker as NSString).length

            if selected.hasPrefix(marker), selected.hasSuffix(marker), selection.length >= 2 * length {
                let inner = (selected as NSString).substring(with: NSRange(location: length, length: selection.length - 2 * length))
                replace(selection, with: inner, select: NSRange(location: selection.location, length: (inner as NSString).length))
            } else {
                replace(selection, with: marker + selected + marker, select: NSRange(location: selection.location + length, length: selection.length))
            }
        }

        /// Pose (ou retire) un préfixe de ligne : « # », « > », « - »…
        @objc private func prefixLine(_ notification: Notification) {
            guard isActiveEditor, let textView, let prefix = notification.object as? String else { return }
            let ns = textView.string as NSString
            let caret = textView.selectedRange().location
            let lineRange = ns.lineRange(for: NSRange(location: min(caret, ns.length), length: 0))
            let line = ns.substring(with: lineRange)
            var stripped = line
            // Un titre remplace un autre titre.
            if prefix.hasPrefix("#") {
                stripped = line.replacingOccurrences(of: #"^#{1,6}[ \t]+"#, with: "", options: .regularExpression)
            }
            let replacement = line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : prefix + stripped
            let delta = (replacement as NSString).length - lineRange.length
            replace(lineRange, with: replacement, select: NSRange(location: max(lineRange.location, caret + delta), length: 0))
        }

        private func replace(_ range: NSRange, with string: String, select: NSRange) {
            guard let textView, textView.shouldChangeText(in: range, replacementString: string) else { return }
            textView.replaceCharacters(in: range, with: string)
            textView.didChangeText()
            textView.setSelectedRange(select)
        }

        /// Entrée dans une liste : continue la liste, ou la termine si l'élément est vide.
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let ns = textView.string as NSString
            let selection = textView.selectedRange()
            guard selection.length == 0 else { return false }
            let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
            let line = ns.substring(with: NSRange(location: lineRange.location, length: selection.location - lineRange.location))
            guard let match = line.range(of: #"^[ \t]*([-*+]|\d{1,9}[.)])[ \t]+(\[[ xX]\][ \t]+)?"#, options: .regularExpression) else { return false }
            let marker = String(line[match])
            let content = line[match.upperBound...]

            if content.trimmingCharacters(in: .whitespaces).isEmpty {
                // Élément vide : on sort de la liste.
                replace(NSRange(location: lineRange.location, length: selection.location - lineRange.location), with: "", select: NSRange(location: lineRange.location, length: 0))
                return true
            }
            var next = marker.replacingOccurrences(of: #"\[[xX]\]"#, with: "[ ]", options: .regularExpression)
            if let number = next.range(of: #"\d+"#, options: .regularExpression), let value = Int(next[number]) {
                next.replaceSubrange(number, with: String(value + 1))
            }
            let insertion = "\n" + next
            replace(selection, with: insertion, select: NSRange(location: selection.location + (insertion as NSString).length, length: 0))
            return true
        }
    }
}

enum EditorFont {
    struct Choice: Identifiable {
        let id: String
        let label: String
    }

    static let systemChoices = [
        Choice(id: "system-serif", label: String(localized: "Sérif système (New York)")),
        Choice(id: "system-sans", label: String(localized: "Sans sérif système (San Francisco)")),
        Choice(id: "system-mono", label: String(localized: "Chasse fixe système (SF Mono)")),
    ]

    static func base(named name: String, size: CGFloat) -> NSFont {
        switch name {
        case "system-serif":
            return system(design: .serif, size: size)
        case "system-sans":
            return NSFont.systemFont(ofSize: size)
        case "system-mono":
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        default:
            return NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size)
                ?? NSFont(name: name, size: size)
                ?? system(design: .serif, size: size)
        }
    }

    private static func system(design: NSFontDescriptor.SystemDesign, size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size)
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
}

/// Le texte de l'éditeur. Un NSTextView tel quel place mal les clics après l'animation de la barre latérale
/// (mode concentration, barre masquée) : AppKit garde une marge de gauche prise en pleine animation, et le
/// curseur atterrit une centaine de points à droite du pointeur. Avec `mouseDown` réécrit, même pour ne rien y
/// changer, AppKit prend un autre chemin pour les clics, et le problème disparaît.
final class EditorTextView: NSTextView {
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }
}
