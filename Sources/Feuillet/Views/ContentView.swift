import SwiftUI
import AppKit
import CoreImage
import FeuilletCore

@MainActor
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var versionLabel = ""
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage(Prefs.showSidebar) private var showSidebar = true
    @AppStorage(Prefs.sidebarWidth) private var sidebarWidth = 250.0
    @AppStorage(Prefs.accent) private var accent = Accent.standard
    private let windowBackground = WindowBackground()

    var body: some View {
        Group {
            if model.isLocked {
                LockView()
            } else {
                mainContent
            }
        }
        .tint(Accent.tint(accent))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.appDidResignActive()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.appDidBecomeActive()
        }
        .onAppear {
            FileOpener.openMainWindow = { openWindow(id: "main") }
        }
        .task {
            model.refreshBackups()
            model.autoBackupIfNeeded()
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        @Bindable var model = model

        // Deux colonnes, comme Writer : la barre latérale (groupes et feuilles en un arbre), puis le texte.
        // Une mise en page à nous plutôt qu'un NavigationSplitView : pas de panneau de verre ni de séparateurs
        // système à neutraliser, et chaque colonne pose simplement son fond.
        let sidebarShown = showSidebar && !model.isFocusMode
        let inspectorShown = showInspector && !model.isFocusMode
        HStack(spacing: 0) {
            if sidebarShown {
                // Le trait se pose sur le bord de la barre latérale, par-dessus son fond : dans une colonne à
                // lui, il n'aurait rien derrière et se dessinerait sur le bureau, bien trop sombre.
                SidebarView()
                    .frame(width: sidebarWidth)
                    .sidebarBackground(windowBackground)
                    .overlay(alignment: .trailing) { SidebarResizer(width: $sidebarWidth) }
                    .transition(.move(edge: .leading))
                    .zIndex(1)
            }
            EditorPane()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentBackground(windowBackground)
            if inspectorShown {
                InspectorView()
                    .scrollContentBackground(.hidden)
                    .frame(width: 290)
                    .contentBackground(windowBackground)
                    .overlay(alignment: .leading) { ColumnLine() }
                    .transition(.move(edge: .trailing))
            }
        }
        // Les boutons de la fenêtre flottent sur la barre latérale ; le bouton qui la masque se range à côté.
        .overlay(alignment: .topLeading) {
            if !model.isFocusMode {
                SidebarToggle()
                    .padding(.leading, 76)
                    .padding(.top, 3)
                    .ignoresSafeArea()
            }
        }
        .animation(.easeOut(duration: 0.2), value: sidebarShown)
        .animation(.easeOut(duration: 0.2), value: inspectorShown)
        .navigationTitle(model.editingSheet?.title ?? "Feuillet")
        // Transparente, la barre latérale laisse voir le bureau flouté.
        .translucentWindow()
        .tint(Accent.tint(accent))
        .onChange(of: model.selectedSheetIDs) {
            model.selectionDidChange()
        }
        .onChange(of: model.selectedGroupID) {
            model.groupSelectionDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            model.flush()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.flush()
        }
        .sheet(item: $model.exportRequest) { request in
            ExportView(request: request)
        }
        .sheet(item: $model.comparison) { request in
            VersionCompareView(request: request)
        }
        .alert("Enregistrer une version", isPresented: $model.isVersionPromptPresented) {
            TextField("Nom (facultatif)", text: $versionLabel)
            Button("Enregistrer") {
                model.saveVersion(label: versionLabel)
                versionLabel = ""
            }
            Button("Annuler", role: .cancel) {
                versionLabel = ""
            }
        } message: {
            Text("Une version nommée n'est jamais effacée par le ménage automatique de l'historique.")
        }
        .alert("Un problème est survenu", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("La feuille a changé sur le disque", isPresented: $model.hasExternalConflict) {
            Button("Reprendre la version du disque") { model.reloadEditingSheetFromDisk() }
            Button("Garder ma version") { model.keepEditorVersion() }
        } message: {
            Text("Une autre app (ou iCloud, depuis un autre appareil) a modifié « \(model.editingSheet?.title ?? "cette feuille") » pendant que tu l'éditais. Si tu gardes ta version, l'autre reste dans l'historique des versions.")
        }
        .overlay(alignment: .top) {
            if model.isPalettePresented {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.06)
                        .ignoresSafeArea()
                        .onTapGesture { model.isPalettePresented = false }
                    CommandPalette()
                        .padding(.top, 70)
                }
                .transition(.opacity)
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }
}

/// Le bord droit de la barre latérale : un trait (réglé par le contraste) qu'on tire pour l'élargir.
private struct SidebarResizer: View {
    @Binding var width: Double
    @State private var start: Double?
    @State private var isHovering = false

    var body: some View {
        ColumnLine()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        guard inside != isHovering else { return }
                        isHovering = inside
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let origin = start ?? width
                                start = origin
                                width = min(max(origin + drag.translation.width, 180), 420)
                            }
                            .onEnded { _ in start = nil }
                    )
            }
    }
}

/// Trait vertical entre deux colonnes, d'un pixel, de toute la hauteur de la fenêtre.
struct ColumnLine: View {
    @Environment(\.displayScale) private var displayScale
    private let contrast = Contrast()

    var body: some View {
        Rectangle()
            .fill(contrast.line)
            .frame(width: 1 / displayScale)
            .ignoresSafeArea()
    }
}

/// Le flou de confidentialité : une photo floutée de chaque fenêtre, posée par-dessus son contenu.
/// Le contenu lui-même n'est pas touché, donc rien ne bouge dessous ; un clic, ou ⌘L, retire la photo.
@MainActor
enum PrivacyBlur {
    /// Force du flou, en points.
    static let radius = 5.0
    static let fadeDuration = 0.18
    private static var overlays: [BlurOverlayView] = []

    static func show(onDismiss: @escaping @MainActor () -> Void) {
        hide(animated: false)
        for window in NSApp.windows where window.isVisible && window.level == .normal {
            guard let content = window.contentView,
                  content.bounds.width > 1, content.bounds.height > 1 else { continue }
            let overlay = BlurOverlayView(frame: content.bounds, image: blurredSnapshot(of: content))
            overlay.onClick = onDismiss
            overlay.alphaValue = 0
            content.addSubview(overlay, positioned: .above, relativeTo: nil)
            overlays.append(overlay)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = fadeDuration
                overlay.animator().alphaValue = 1
            }
        }
    }

    static func hide(animated: Bool = true) {
        let leaving = overlays
        overlays = []
        for overlay in leaving {
            guard animated else {
                overlay.removeFromSuperview()
                continue
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = fadeDuration
                overlay.animator().alphaValue = 0
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64((fadeDuration + 0.05) * 1_000_000_000))
                overlay.removeFromSuperview()
            }
        }
    }

    /// Photographie la vue telle qu'elle est affichée, puis la floute.
    private static func blurredSnapshot(of view: NSView) -> NSImage? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let source = rep.cgImage else { return nil }
        let scale = Double(rep.pixelsWide) / Double(max(view.bounds.width, 1))
        let input = CIImage(cgImage: source)
        // Bords prolongés avant le flou, sinon ils s'éclaircissent.
        let blurred = input
            .clampedToExtent()
            .applyingGaussianBlur(sigma: radius * scale)
            .cropped(to: input.extent)
        guard let output = CIContext().createCGImage(blurred, from: input.extent) else { return nil }
        return NSImage(cgImage: output, size: view.bounds.size)
    }
}

/// La photo floutée d'une fenêtre. Opaque : même si la photo manquait, le texte resterait caché.
private final class BlurOverlayView: NSView {
    var onClick: (@MainActor () -> Void)?

    init(frame: NSRect, image: NSImage?) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        if let image {
            let imageView = NSImageView(frame: bounds)
            imageView.image = image
            imageView.imageScaling = .scaleAxesIndependently
            imageView.autoresizingMask = [.width, .height]
            addSubview(imageView)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) n'est pas utilisé")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    /// Tous les clics arrivent ici, pas dans la photo ni dans ce qu'elle recouvre.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

/// L'écran affiché à la place du contenu tant que l'app est verrouillée.
@MainActor
struct LockView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("Feuillet est verrouillée")
                .font(.title3.weight(.semibold))
            Button("Déverrouiller") { model.unlock() }
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.unlock() }
    }
}
