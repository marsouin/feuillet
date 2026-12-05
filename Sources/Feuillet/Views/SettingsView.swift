import SwiftUI
import AppKit
import FeuilletCore

@MainActor
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @AppStorage(Prefs.fontName) private var fontName = "system-serif"
    @AppStorage(Prefs.fontSize) private var fontSize = 17.0
    @AppStorage(Prefs.zoom) private var zoom = 100.0
    @AppStorage(Prefs.transparency) private var transparency = 0.0
    @AppStorage(Prefs.contrast) private var contrast = 0.16
    @State private var language = AppLanguage.current
    @AppStorage(Prefs.lineHeight) private var lineHeight = 1.5
    @AppStorage(Prefs.lineWidth) private var lineWidth = 680.0
    @AppStorage(Prefs.versionMinutes) private var versionMinutes = 5.0
    @AppStorage(Prefs.syncFileNames) private var syncFileNames = true
    @AppStorage(Prefs.author) private var author = ""
    @AppStorage(Prefs.accent) private var accent = Accent.standard
    @AppStorage(Prefs.appIcon) private var appIcon = AppIcon.standard.rawValue
    @AppStorage(Prefs.appearance) private var appearance = AppAppearance.system.rawValue
    @AppStorage(Prefs.backupEnabled) private var backupEnabled = true
    @AppStorage(Prefs.backupFolder) private var backupFolderPath = ""
    @AppStorage(Prefs.lockEnabled) private var lockEnabled = false
    @AppStorage(Prefs.lockDelay) private var lockDelay = 5.0
    @AppStorage(Prefs.backupEncrypted) private var backupEncrypted = false
    @State private var backupToRestore: LibraryBackup?
    @State private var isPassphraseSheetPresented = false
    @State private var isDeletePlainPresented = false
    @State private var typedPassphrase = ""
    @State private var isDefaultMarkdownApp = DefaultMarkdownApp.isFeuillet

    private let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    var body: some View {
        if model.isLocked {
            LockView()
                .frame(width: 520, height: 240)
        } else {
            tabs
        }
    }

    private var tabs: some View {
        TabView {
            editorTab
                .tabItem { Label("Éditeur", systemImage: "textformat") }
            appearanceTab
                .tabItem { Label("Apparence", systemImage: "paintpalette") }
            libraryTab
                .tabItem { Label("Bibliothèque", systemImage: "books.vertical") }
            protectionTab
                .tabItem { Label("Protection", systemImage: "lock.shield") }
        }
        .frame(width: 520)
        // Pas de couleur d'accent ici : les réglages gardent celle de macOS.
    }

    private var protectionTab: some View {
        Form {
            Section("Sauvegarde") {
                Toggle("Sauvegarde automatique, une fois par jour", isOn: $backupEnabled)
                Toggle("Chiffrer les sauvegardes avec une phrase secrète (AES-256)", isOn: encryptionBinding)
                if backupEncrypted {
                    Button("Changer la phrase secrète…") { isPassphraseSheetPresented = true }
                    if plainBackupCount > 0 {
                        HStack {
                            Text("\(plainBackupCount) \(plainBackupCount > 1 ? "sauvegardes en clair restent" : "sauvegarde en clair reste") dans le dossier.")
                                .font(.callout)
                            Spacer()
                            Button("Supprimer…", role: .destructive) { isDeletePlainPresented = true }
                        }
                    }
                }
                LabeledContent("Dossier") {
                    Text(backupFolderPath.isEmpty ? model.backupFolder.path : backupFolderPath)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                LabeledContent("Dernière sauvegarde") {
                    Text(model.backups.first.map(backupLabel) ?? String(localized: "Aucune"))
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Sauvegarder maintenant") { model.backupNow() }
                        .disabled(model.isBackingUp)
                    Button("Choisir un dossier…") { chooseBackupFolder() }
                    if !backupFolderPath.isEmpty {
                        Button("Dossier par défaut") {
                            backupFolderPath = ""
                            model.refreshBackups()
                        }
                    }
                    if model.isBackingUp {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                if !model.backups.isEmpty {
                    HStack {
                        Menu("Restaurer une sauvegarde…") {
                            ForEach(model.backups.prefix(15)) { backup in
                                Button(backupLabel(backup)) { backupToRestore = backup }
                            }
                        }
                        .fixedSize()
                        Button("Afficher dans le Finder") { model.revealInFinder(model.backupFolder) }
                    }
                }
                if let message = model.backupMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Text(backupExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Verrouillage") {
                Toggle("Verrouiller Feuillet avec Touch ID ou le mot de passe du Mac", isOn: $lockEnabled)
                if lockEnabled {
                    Picker("Verrouiller", selection: $lockDelay) {
                        Text("dès que l'app passe à l'arrière-plan").tag(0.0)
                        Text("après 1 minute à l'arrière-plan").tag(1.0)
                        Text("après 5 minutes à l'arrière-plan").tag(5.0)
                        Text("après 15 minutes à l'arrière-plan").tag(15.0)
                        Text("après 1 heure à l'arrière-plan").tag(60.0)
                    }
                }
                Text("Le verrou s'applique aussi à chaque lancement (⌥⌘L pour verrouiller tout de suite). Il masque la fenêtre : les fichiers de la bibliothèque restent lisibles dans le Finder, ce n'est pas un chiffrement.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            restoreTitle,
            isPresented: restoreBinding,
            titleVisibility: .visible
        ) {
            Button("Restaurer") {
                if let backup = backupToRestore { model.restore(backup) }
                backupToRestore = nil
            }
            Button("Annuler", role: .cancel) { backupToRestore = nil }
        } message: {
            Text("Elle est décompressée dans un nouveau dossier à côté de ta bibliothèque, et Feuillet ouvre ce dossier. La bibliothèque actuelle n'est ni modifiée ni supprimée.")
        }
        .sheet(isPresented: $isPassphraseSheetPresented) {
            PassphraseSheet { passphrase in
                if let problem = BackupSecret.save(passphrase) {
                    model.backupMessage = String(localized: "La phrase secrète n'a pas pu être enregistrée dans le trousseau : \(problem)")
                } else {
                    backupEncrypted = true
                    model.backupMessage = nil
                    model.backupNow()
                }
            }
        }
        .alert("Supprimer les sauvegardes en clair ?", isPresented: $isDeletePlainPresented) {
            Button("Supprimer", role: .destructive) { model.deleteUnencryptedBackups() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les archives .zip non chiffrées sont retirées du dossier de sauvegarde. Les sauvegardes chiffrées restent.")
        }
        .alert("Phrase secrète de cette sauvegarde", isPresented: passphraseRequestBinding) {
            SecureField("Phrase secrète", text: $typedPassphrase)
            Button("Restaurer") {
                if let backup = model.passphraseRequest { model.restore(backup, passphrase: typedPassphrase) }
                typedPassphrase = ""
            }
            Button("Annuler", role: .cancel) {
                model.passphraseRequest = nil
                typedPassphrase = ""
            }
        } message: {
            Text("Celle du trousseau ne l'ouvre pas : saisis la phrase en vigueur quand cette sauvegarde a été faite.")
        }
    }

    private var plainBackupCount: Int {
        model.backups.filter { !$0.isEncrypted }.count
    }

    /// Activer le chiffrement passe par la saisie de la phrase ; le désactiver est immédiat.
    private var encryptionBinding: Binding<Bool> {
        Binding(
            get: { backupEncrypted },
            set: { wanted in
                if wanted {
                    isPassphraseSheetPresented = true
                } else {
                    backupEncrypted = false
                }
            }
        )
    }

    private var passphraseRequestBinding: Binding<Bool> {
        Binding(
            get: { model.passphraseRequest != nil },
            set: { if !$0 { model.passphraseRequest = nil } }
        )
    }

    private var backupExplanation: String {
        let place = model.isBackupInICloud ? String(localized: "dans iCloud Drive") : String(localized: "dans ce dossier")
        let format = backupEncrypted
            ? String(localized: "une image disque chiffrée (.dmg) : un double-clic et ta phrase secrète suffisent à l'ouvrir, même sans Feuillet. Sans la phrase, elle est perdue")
            : String(localized: "une archive zip en clair")
        return String(localized: "Chaque sauvegarde est complète (textes, ordre, objectifs, versions) et déposée \(place). C'est \(format). Feuillet les garde toutes pendant 7 jours, puis une par semaine pendant 2 mois, puis une par mois.")
    }

    private var restoreTitle: String {
        guard let backup = backupToRestore else { return String(localized: "Restaurer cette sauvegarde ?") }
        let date = backup.date.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Restaurer la sauvegarde du \(date) ?")
    }

    private var restoreBinding: Binding<Bool> {
        Binding(
            get: { backupToRestore != nil },
            set: { if !$0 { backupToRestore = nil } }
        )
    }

    private func backupLabel(_ backup: LibraryBackup) -> String {
        let date = backup.date.formatted(date: .abbreviated, time: .shortened)
        let size = ByteCountFormatter.string(fromByteCount: Int64(backup.bytes), countStyle: .file)
        return "\(date) · \(size)" + (backup.isEncrypted ? " · " + String(localized: "chiffrée") : "")
    }

    private func chooseBackupFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.backupFolder.deletingLastPathComponent()
        panel.prompt = String(localized: "Choisir")
        panel.message = String(localized: "Choisis le dossier qui recevra les sauvegardes de Feuillet.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        backupFolderPath = url.path
        model.refreshBackups()
    }

    private var appearanceBinding: Binding<String> {
        Binding(
            get: { appearance },
            set: {
                AppAppearance.apply($0)
                appearance = $0
            }
        )
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { language },
            set: {
                AppLanguage.apply($0)
                language = $0
            }
        )
    }

    private var appearanceTab: some View {
        Form {
            Section("Apparence") {
                Picker("Mode", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { choice in
                        Text(choice.name).tag(choice.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Langue", selection: languageBinding) {
                    ForEach(AppLanguage.allCases) { choice in
                        Text(choice.name).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                if language != AppLanguage.atLaunch {
                    HStack {
                        Text("La nouvelle langue s'applique au prochain lancement.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Relancer Feuillet") { AppLanguage.relaunch() }
                            .controlSize(.small)
                    }
                }
                LabeledContent("Transparence") {
                    HStack {
                        Slider(value: $transparency, in: 0...1)
                        Text("\(Int((transparency * 100).rounded())) %")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                Text("Laisse deviner le bureau, flouté, derrière la fenêtre : beaucoup derrière la barre latérale, moins derrière le texte.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent("Contraste") {
                    HStack {
                        Slider(value: $contrast, in: 0...1)
                        Text("\(Int((contrast * 100).rounded())) %")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                Text("Appuie plus ou moins les traits entre colonnes, le champ de recherche, le survol et la sélection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            accentSection
                .onChange(of: accent) { AppIconSwitcher.apply(AppIcon.current) }
            Section("Icône de l'app") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                    ForEach(AppIcon.allCases) { choice in
                        Button {
                            appIcon = choice.rawValue
                            AppIconSwitcher.apply(choice)
                        } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: choice.image(size: 128, accent: AppIconSwitcher.iconAccent(accent)))
                                    .resizable()
                                    .frame(width: 64, height: 64)
                                Text(choice.name)
                                    .font(.caption)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(choice.rawValue == appIcon ? Color.primary.opacity(0.1) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Icône \(choice.name)")
                    }
                }
                Text("Elle prend la couleur d'accent. L'icône change dans le Dock tant que Feuillet est ouverte ; app fermée, le Dock et le Finder affichent l'icône Encre d'origine.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var accentSection: some View {
        Section {
            HStack(alignment: .top, spacing: 18) {
                AccentColorPicker(hex: $accent)
                VStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Accent.color(accent))
                        .frame(width: 64, height: 64)
                    Text(accent.uppercased())
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button("Par défaut") { accent = Accent.standard }
                        .controlSize(.small)
                        .disabled(accent.caseInsensitiveCompare(Accent.standard) == .orderedSame)
                }
                .frame(width: 90)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Couleur d'accent")
        } footer: {
            Text("Curseur, liens, puces, sélection, objectifs et graphiques.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Un curseur sans graduations (macOS en dessine une par cran, en rangée serrée) qui garde des crans :
    /// la valeur est arrondie au multiple de `step` le plus proche.
    private func stepped(_ value: Binding<Double>, by step: Double) -> Binding<Double> {
        Binding(
            get: { value.wrappedValue },
            set: { value.wrappedValue = ($0 / step).rounded() * step }
        )
    }

    /// Le zoom suit ses paliers (50 %, 67 %… 300 %) : le curseur va d'un palier à l'autre.
    private var zoomStop: Binding<Double> {
        Binding(
            get: { Double(Zoom.stops.firstIndex { $0 >= zoom - 0.5 } ?? Zoom.stops.count - 1) },
            set: { zoom = Zoom.stops[min(max(Int($0.rounded()), 0), Zoom.stops.count - 1)] }
        )
    }

    private var editorTab: some View {
        Form {
            Picker("Police", selection: $fontName) {
                ForEach(EditorFont.systemChoices) { choice in
                    Text(choice.label).tag(choice.id)
                }
                Divider()
                ForEach(families, id: \.self) { family in
                    Text(family).tag(family)
                }
            }
            LabeledContent("Taille") {
                HStack {
                    Slider(value: stepped($fontSize, by: 1), in: 12...28)
                    Text("\(Int(fontSize)) pt")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }
            LabeledContent("Zoom") {
                HStack {
                    Slider(value: zoomStop, in: 0...Double(Zoom.stops.count - 1))
                    Text("\(Int(zoom.rounded())) %")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }
            LabeledContent("Interligne") {
                HStack {
                    Slider(value: stepped($lineHeight, by: 0.05), in: 1.1...2.2)
                    Text(lineHeight.formatted(.number.precision(.fractionLength(2))))
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }
            LabeledContent("Largeur du texte") {
                HStack {
                    Slider(value: stepped($lineWidth, by: 20), in: 480...1000)
                    Text("\(Int(lineWidth)) pt")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var libraryTab: some View {
        Form {
            Section("Emplacement") {
                LabeledContent("Dossier") {
                    Text(model.libraryURL.path)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Choisir un autre dossier…") { chooseLibrary() }
                    Button("Afficher dans le Finder") { model.revealInFinder(model.libraryURL) }
                }
                Text("Place la bibliothèque dans iCloud Drive pour la retrouver sur tes autres appareils : ce ne sont que des fichiers Markdown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Fichiers") {
                Toggle("Nommer les fichiers d'après le titre de la feuille", isOn: $syncFileNames)
                TextField("Auteur (pour les exports)", text: $author)
            }

            Section("Fichiers Markdown du Mac") {
                LabeledContent("Ouverture par défaut") {
                    if isDefaultMarkdownApp {
                        Label("Feuillet", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Ouvrir les .md avec Feuillet") {
                            DefaultMarkdownApp.makeFeuillet { isDefaultMarkdownApp = DefaultMarkdownApp.isFeuillet }
                        }
                        .disabled(!DefaultMarkdownApp.isAvailable)
                    }
                }
                Text("Un fichier de la bibliothèque s'ouvre dans la fenêtre principale. Les autres s'ouvrent chacun dans leur fenêtre et sont enregistrés à leur place. Dans le Finder, la barre d'espace affiche les .md mis en page.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onAppear { isDefaultMarkdownApp = DefaultMarkdownApp.isFeuillet }

            Section("Historique") {
                LabeledContent("Version automatique") {
                    HStack {
                        Slider(value: stepped($versionMinutes, by: 1), in: 1...30)
                        Text("toutes les \(Int(versionMinutes)) min")
                            .monospacedDigit()
                            .frame(width: 130, alignment: .trailing)
                    }
                }
                Text("Les versions automatiques s'éclaircissent avec le temps : tout pendant 24 h, puis une par heure sur 7 jours, une par jour sur 30 jours, une par semaine ensuite. Les versions nommées restent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseLibrary() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.libraryURL
        panel.prompt = String(localized: "Choisir")
        panel.message = String(localized: "Choisis le dossier qui contiendra ta bibliothèque Feuillet.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.changeLibrary(to: url)
    }
}

/// Saisie (en double) de la phrase secrète des sauvegardes.
@MainActor
struct PassphraseSheet: View {
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var first = ""
    @State private var second = ""

    private var problem: String? {
        if first.count < 8 { return String(localized: "Au moins 8 caractères.") }
        if first != second { return String(localized: "Les deux saisies ne sont pas identiques.") }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Phrase secrète des sauvegardes")
                .font(.headline)
            Text("Elle chiffre les prochaines sauvegardes et reste dans le trousseau de ce Mac pour les sauvegardes automatiques. Note-la ailleurs : sur un autre Mac, ou si le trousseau est perdu, c'est le seul moyen d'ouvrir tes sauvegardes.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Phrase secrète", text: $first)
            SecureField("Encore une fois", text: $second)
            if let problem, !first.isEmpty {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    onSave(first)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 440)
    }
}
