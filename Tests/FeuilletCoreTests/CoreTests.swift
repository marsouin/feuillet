import XCTest
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import FeuilletCore

final class CoreTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("feuillet-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Stats

    func testStats() {
        let stats = TextStats(text: "# Titre\n\nL'arbre est grand. Vraiment ? Oui !\n\n— Deuxième paragraphe…")
        XCTAssertEqual(stats.words, 8) // « # », « ? », « ! » et « — » ne sont pas des mots
        XCTAssertEqual(stats.paragraphs, 3)
        XCTAssertEqual(stats.sentences, 4)
        XCTAssertEqual(TextStats(text: "").words, 0)
        XCTAssertEqual(TextStats(text: "abc de").characters, 6)
        XCTAssertEqual(TextStats(text: "abc de").charactersNoSpaces, 5)
        XCTAssertEqual(TextStats(text: String(repeating: "a", count: 3000)).feuillets, 2, accuracy: 0.001)
    }

    func testTitleAndPreview() {
        let text = "\n## Le *vrai* titre\n\nPremière ligne.\nSeconde ligne."
        XCTAssertEqual(SheetText.title(of: text), "Le *vrai* titre")
        XCTAssertEqual(SheetText.preview(of: text), "Première ligne. Seconde ligne.")
        XCTAssertEqual(SheetText.title(of: "  \n"), "Sans titre")
        XCTAssertEqual(SheetText.fileStem(for: "Chapitre 1 : l'arrivée / départ ?"), "Chapitre 1 l'arrivée départ")
    }

    // MARK: Objectifs

    func testGoal() {
        let goal = Goal(unit: .words, mode: .atLeast, target: 1000, deadline: Date(timeIntervalSinceNow: 4 * 86_400))
        let stats = TextStats(words: 400, characters: 2400, charactersNoSpaces: 2000, sentences: 30, paragraphs: 6)
        XCTAssertEqual(goal.progress(for: stats), 0.4, accuracy: 0.0001)
        XCTAssertFalse(goal.isMet(by: stats))
        XCTAssertEqual(goal.remaining(for: stats), 600)
        XCTAssertEqual(goal.perDay(for: stats), 120) // 600 mots sur 5 jours, aujourd'hui compris
        XCTAssertTrue(Goal(unit: .characters, mode: .atMost, target: 3000).isMet(by: stats))
    }

    // MARK: Bibliothèque

    func testLibraryRoundTrip() throws {
        let store = try LibraryStore(root: root)
        let groupID = try store.createGroup(in: root, name: "Roman")
        var tree = try store.loadTree()
        let group = try XCTUnwrap(tree.findGroup(groupID))
        XCTAssertEqual(group.name, "Roman")

        let a = try store.createSheet(in: group.url, text: "# Un\n\nalpha beta")
        let b = try store.createSheet(in: group.url, text: "# Deux\n\ngamma", after: a)
        let c = try store.createSheet(in: group.url, text: "# Trois", after: b)
        tree = try store.loadTree()
        XCTAssertEqual(tree.findGroup(groupID)?.sheets.map(\.id), [a, b, c])
        XCTAssertEqual(tree.findSheet(a)?.title, "Un")
        XCTAssertEqual(tree.findSheet(a)?.stats.words, 3)
        XCTAssertEqual(tree.findSheet(a)?.url.lastPathComponent, "Un.md")

        // Ordre
        try store.setSheetOrder(in: group.url, ids: [c, a, b])
        tree = try store.loadTree()
        XCTAssertEqual(tree.findGroup(groupID)?.sheets.map(\.id), [c, a, b])

        // Attributs
        let urlA = try XCTUnwrap(tree.findSheet(a)).url
        try store.setGlued(true, sheetAt: urlA)
        try store.setGoal(Goal(target: 500), sheetAt: urlA)
        try store.setGoal(Goal(target: 50_000), groupAt: group.url)
        tree = try store.loadTree()
        XCTAssertEqual(tree.findSheet(a)?.glued, true)
        XCTAssertEqual(tree.findSheet(a)?.goal?.target, 500)
        XCTAssertEqual(tree.findGroup(groupID)?.goal?.target, 50_000)

        // Le fichier suit le titre, l'identité et les attributs restent.
        try store.writeText("# Prologue\n\nalpha beta", to: urlA)
        let renamed = try store.syncFileName(of: urlA, title: "Prologue")
        XCTAssertEqual(renamed.lastPathComponent, "Prologue.md")
        XCTAssertEqual(try store.syncFileName(of: renamed, title: "Prologue"), renamed)
        tree = try store.loadTree()
        XCTAssertEqual(tree.findSheet(a)?.title, "Prologue")
        XCTAssertEqual(tree.findSheet(a)?.goal?.target, 500)
        XCTAssertEqual(tree.findGroup(groupID)?.sheets.map(\.id), [c, a, b])

        // Déplacement vers la racine
        let moved = try store.moveSheet(at: renamed, to: root)
        tree = try store.loadTree()
        XCTAssertEqual(tree.sheets.map(\.id), [a])
        XCTAssertEqual(tree.parent(ofSheet: a)?.id, LibraryStore.rootID)
        XCTAssertEqual(tree.findSheet(a)?.goal?.target, 500)
        XCTAssertEqual(try store.readText(at: moved), "# Prologue\n\nalpha beta")

        // Renommage de groupe
        let newGroupURL = try store.renameGroup(at: group.url, to: "Roman noir")
        tree = try store.loadTree()
        XCTAssertEqual(tree.findGroup(groupID)?.name, "Roman noir")
        XCTAssertEqual(tree.findGroup(groupID)?.sheets.map(\.id), [c, b])

        // Fusion
        let urls = try XCTUnwrap(tree.findGroup(groupID)).sheets.map(\.url)
        try store.mergeSheets(urls)
        tree = try store.loadTree()
        XCTAssertEqual(tree.findGroup(groupID)?.sheets.map(\.id), [c])
        XCTAssertEqual(try store.readText(at: urls[0]), "# Trois\n\n# Deux\n\ngamma\n")
        XCTAssertEqual(tree.allSheets.count, 2)
        _ = newGroupURL
    }

    func testExternalFilesAreAdopted() throws {
        let store = try LibraryStore(root: root)
        try Data("# Venu d'ailleurs".utf8).write(to: root.appendingPathComponent("import.md"))
        try Data("ignoré".utf8).write(to: root.appendingPathComponent("image.png"))
        let first = try store.loadTree()
        XCTAssertEqual(first.sheets.map(\.title), ["Venu d'ailleurs"])
        // L'identifiant attribué est stable d'un chargement à l'autre.
        XCTAssertEqual(try store.loadTree().sheets.first?.id, first.sheets.first?.id)
    }

    func testUniqueNames() throws {
        let store = try LibraryStore(root: root)
        let a = try store.createSheet(in: root, text: "# Même titre")
        let b = try store.createSheet(in: root, text: "# Même titre")
        let tree = try store.loadTree()
        XCTAssertEqual(tree.findSheet(a)?.url.lastPathComponent, "Même titre.md")
        XCTAssertEqual(tree.findSheet(b)?.url.lastPathComponent, "Même titre 2.md")
        // La variante numérotée n'est pas renommée en boucle.
        let urlB = try XCTUnwrap(tree.findSheet(b)).url
        XCTAssertEqual(try store.syncFileName(of: urlB, title: "Même titre"), urlB)
    }

    // MARK: Versions

    func testVersions() throws {
        let store = try LibraryStore(root: root)
        let versions = VersionStore(supportDirectory: store.supportDirectory)
        let id = UUID()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertNotNil(try versions.autoSnapshotIfNeeded(sheetID: id, text: "un", minInterval: 300, now: t0))
        // Trop tôt
        XCTAssertNil(try versions.autoSnapshotIfNeeded(sheetID: id, text: "un deux", minInterval: 300, now: t0 + 60))
        // Assez tard mais texte identique
        XCTAssertNil(try versions.autoSnapshotIfNeeded(sheetID: id, text: "un", minInterval: 300, now: t0 + 400))
        XCTAssertNotNil(try versions.autoSnapshotIfNeeded(sheetID: id, text: "un deux", minInterval: 300, now: t0 + 400))
        let manual = try XCTUnwrap(try versions.snapshot(sheetID: id, text: "un deux trois", label: "Premier jet", manual: true, now: t0 + 500))
        XCTAssertEqual(manual.words, 3)

        let all = versions.versions(for: id)
        XCTAssertEqual(all.map(\.words), [3, 2, 1])
        XCTAssertEqual(all.first?.label, "Premier jet")
        XCTAssertEqual(all.first?.isManual, true)
        XCTAssertEqual(try versions.text(of: all[1]), "un deux")

        try versions.delete(all[1], sheetID: id)
        XCTAssertEqual(versions.versions(for: id).count, 2)
    }

    func testPruning() throws {
        let store = try LibraryStore(root: root)
        let versions = VersionStore(supportDirectory: store.supportDirectory)
        let id = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let threeDaysAgo = now - 3 * 86_400
        // Aligné sur un début d'heure pour que les quatre instantanés tombent dans la même tranche.
        let hourStart = Date(timeIntervalSince1970: (threeDaysAgo.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        for k in 0..<4 {
            try versions.snapshot(sheetID: id, text: "ancien \(k)", manual: false, now: hourStart + Double(k) * 600)
        }
        try versions.snapshot(sheetID: id, text: "nommé", label: "À garder", manual: false, now: hourStart + 2500)
        for k in 0..<3 {
            try versions.snapshot(sheetID: id, text: "récent \(k)", manual: false, now: now - Double(3 - k) * 600)
        }
        XCTAssertEqual(versions.versions(for: id).count, 8)
        XCTAssertEqual(versions.prune(sheetID: id, now: now), 3)
        let texts = try versions.versions(for: id).map { try versions.text(of: $0) }
        XCTAssertEqual(texts, ["récent 2", "récent 1", "récent 0", "nommé", "ancien 3"])
    }

    func testDiff() {
        let old = "Un paragraphe stable.\nIl fait beau ce matin.\nÀ supprimer."
        let new = "Un paragraphe stable.\nIl fait très beau ce soir.\nNouveau."
        let blocks = TextDiff.blocks(old: old, new: new)
        XCTAssertEqual(blocks.first, .same("Un paragraphe stable."))
        guard case .changed(let tokens) = blocks[1] else { return XCTFail("bloc modifié attendu") }
        XCTAssertEqual(tokens.filter { $0.kind == .added }.map(\.text).joined(), "très soir.")
        XCTAssertEqual(tokens.filter { $0.kind == .removed }.map(\.text).joined(), "matin.")
        // Recomposer « ajouté + inchangé » redonne le nouveau paragraphe.
        XCTAssertEqual(tokens.filter { $0.kind != .removed }.map(\.text).joined(), "Il fait très beau ce soir.")
        XCTAssertEqual(tokens.filter { $0.kind != .added }.map(\.text).joined(), "Il fait beau ce matin.")
        XCTAssertEqual(TextDiff.blocks(old: "a", new: "a"), [.same("a")])
        XCTAssertEqual(TextDiff.blocks(old: "a", new: "a\nb"), [.same("a"), .changed([DiffToken(kind: .added, text: "b")])])
    }

    func testDiffDisplay() {
        let old = "Un.\n\nDeux.\n\nTrois.\n\nQuatre.\n\nCinq mots ici.\n\nSix.\n\nÀ retirer."
        let new = "Un.\n\nDeux.\n\nTrois.\n\nQuatre.\n\nCinq mots là-bas, vraiment.\n\nSix.\n\nSept."
        let blocks = TextDiff.blocks(old: old, new: new)

        // Sans repli : tous les paragraphes, sans les lignes vides.
        let all = TextDiff.items(blocks)
        XCTAssertEqual(all.count, 7)
        XCTAssertFalse(all.contains { if case .unchanged = $0 { return true } else { return false } })

        // Avec un paragraphe de contexte : les quatre premiers se replient en trois, « Quatre. » reste.
        let condensed = TextDiff.items(blocks, context: 1)
        XCTAssertEqual(condensed.first, .unchanged(3))
        XCTAssertEqual(condensed.count, 5)
        XCTAssertEqual(condensed[1], .block(.same("Quatre.")))
        XCTAssertEqual(condensed[3], .block(.same("Six.")))
        guard case .block(let changed) = condensed[2] else { return XCTFail("paragraphe modifié attendu") }
        XCTAssertTrue(changed.isChange)
        XCTAssertEqual(changed.oldTokens.map(\.text).joined(), "Cinq mots ici.")
        XCTAssertEqual(changed.newTokens.map(\.text).joined(), "Cinq mots là-bas, vraiment.")

        // Sans contexte, il ne reste que les modifications.
        XCTAssertEqual(TextDiff.items(blocks, context: 0).count, 4)

        let summary = TextDiff.summary(blocks)
        XCTAssertEqual(summary.changedParagraphs, 2)
        XCTAssertEqual(summary.addedWords, 3)
        XCTAssertEqual(summary.removedWords, 3)

        // Un saut de ligne en plus n'est pas une modification à montrer.
        let spaced = TextDiff.blocks(old: "a\nb", new: "a\n\nb")
        XCTAssertEqual(TextDiff.summary(spaced).changedParagraphs, 0)
        XCTAssertEqual(TextDiff.items(spaced, context: 1), [.unchanged(2)])
        XCTAssertEqual(TextDiff.items(spaced), [.block(.same("a")), .block(.same("b"))])
    }

    // MARK: Sauvegardes

    func testBackups() throws {
        let library = root.appendingPathComponent("Bibliothèque")
        let folder = root.appendingPathComponent("Sauvegardes")
        let store = try LibraryStore(root: library)
        let group = try store.createGroup(in: library, name: "Roman")
        let groupURL = try XCTUnwrap(try store.loadTree().findGroup(group)).url
        try store.createSheet(in: groupURL, text: "# Chapitre 1\n\nIl pleuvait.")
        let t0 = Date()

        // Première sauvegarde, puis plus rien tant que rien ne change ou que c'est trop tôt.
        let first = try XCTUnwrap(try BackupStore.createIfNeeded(library: library, in: folder, minInterval: 3600, now: t0 + 10))
        XCTAssertGreaterThan(first.bytes, 100)
        XCTAssertEqual(BackupStore.list(in: folder).map(\.url), [first.url])
        XCTAssertNil(try BackupStore.createIfNeeded(library: library, in: folder, minInterval: 3600, now: t0 + 600))
        XCTAssertNil(try BackupStore.createIfNeeded(library: library, in: folder, minInterval: 3600, now: t0 + 7200))

        // Un texte modifié après la sauvegarde en déclenche une nouvelle.
        let sheetURL = try XCTUnwrap(try store.loadTree().allSheets.first).url
        try store.writeText("# Chapitre 1\n\nIl pleuvait toujours.", to: sheetURL)
        try FileManager.default.setAttributes([.modificationDate: t0 + 3000], ofItemAtPath: sheetURL.path)
        let second = try XCTUnwrap(try BackupStore.createIfNeeded(library: library, in: folder, minInterval: 3600, now: t0 + 7200))
        XCTAssertEqual(BackupStore.list(in: folder).map(\.url), [second.url, first.url])

        // Restauration dans un nouveau dossier : textes, ordre et identifiants reviennent.
        let restored = root.appendingPathComponent("Restaurée")
        try BackupStore.restore(first, to: restored)
        let tree = try LibraryStore(root: restored).loadTree()
        XCTAssertEqual(tree.findGroup(group)?.name, "Roman")
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(tree.allSheets.first).url, encoding: .utf8), "# Chapitre 1\n\nIl pleuvait.")
        XCTAssertThrowsError(try BackupStore.restore(first, to: restored))

        // Jamais de sauvegarde à l'intérieur de la bibliothèque.
        XCTAssertThrowsError(try BackupStore.create(library: library, in: library.appendingPathComponent("Sauvegardes")))
    }

    func testEncryptedBackups() throws {
        let library = root.appendingPathComponent("Bibliothèque")
        let folder = root.appendingPathComponent("Sauvegardes")
        let store = try LibraryStore(root: library)
        try store.createSheet(in: library, text: "# Secret\n\nÀ ne pas lire.")
        #if os(macOS)
        // Aller-retour complet avec hdiutil : chiffrer, refuser une mauvaise phrase, restaurer avec la bonne.
        let backup = try BackupStore.create(library: library, in: folder, passphrase: "une phrase très secrète")
        XCTAssertTrue(backup.isEncrypted)
        XCTAssertEqual(backup.url.pathExtension, "dmg")
        XCTAssertEqual(BackupStore.list(in: folder).first?.isEncrypted, true)
        let data = try Data(contentsOf: backup.url)
        XCTAssertNil(data.range(of: Data("ne pas lire".utf8)))
        let restored = root.appendingPathComponent("Restaurée")
        XCTAssertThrowsError(try BackupStore.restore(backup, to: restored, passphrase: "mauvaise phrase"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: restored.path))
        try BackupStore.restore(backup, to: restored, passphrase: "une phrase très secrète")
        let tree = try LibraryStore(root: restored).loadTree()
        XCTAssertEqual(tree.allSheets.map(\.title), ["Secret"])
        #else
        XCTAssertThrowsError(try BackupStore.create(library: library, in: folder, passphrase: "une phrase très secrète"))
        XCTAssertTrue(BackupStore.list(in: folder).isEmpty)
        #endif

        // Les deux formats cohabitent dans le dossier.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("Feuillet-2026-01-02-030405.dmg"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("Feuillet-2026-01-01-030405.zip"))
        let old = BackupStore.list(in: folder).filter { $0.url.lastPathComponent.contains("2026-01-0") }
        XCTAssertEqual(old.map(\.isEncrypted), [true, false])
        XCTAssertEqual(BackupStore.delete(old.filter { !$0.isEncrypted }), 1)
        XCTAssertEqual(BackupStore.list(in: folder).filter { !$0.isEncrypted }.count, 0)
    }

    func testBackupPruning() throws {
        let folder = root.appendingPathComponent("Sauvegardes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        // Une sauvegarde par jour pendant 120 jours.
        for day in 0..<120 {
            let date = calendar.date(byAdding: .day, value: -day, to: now)!
            try Data("x".utf8).write(to: folder.appendingPathComponent("Feuillet-\(formatter.string(from: date)).zip"))
        }
        try Data("x".utf8).write(to: folder.appendingPathComponent("autre-fichier.zip"))
        XCTAssertEqual(BackupStore.list(in: folder).count, 120)
        let removed = BackupStore.prune(in: folder, now: now, calendar: calendar)
        let kept = BackupStore.list(in: folder)
        XCTAssertEqual(removed + kept.count, 120)
        // 7 jours complets + une par semaine sur 8 semaines + une par mois au-delà : une vingtaine au total.
        XCTAssertEqual(kept.filter { now.timeIntervalSince($0.date) < 7 * 86_400 }.count, 7)
        XCTAssertTrue((15...22).contains(kept.count), "\(kept.count) sauvegardes gardées")
        XCTAssertEqual(BackupStore.prune(in: folder, now: now, calendar: calendar), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("autre-fichier.zip").path))
    }

    // MARK: Journal

    func testWritingLog() throws {
        let store = try LibraryStore(root: root)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        let day1 = calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 10))!
        let day2 = calendar.date(byAdding: .day, value: 1, to: day1)!
        let id = UUID()

        var log = WritingLog(supportDirectory: store.supportDirectory, calendar: calendar)
        log.setBaseline(100, for: id)
        XCTAssertEqual(log.record(sheetID: id, words: 350, now: day1), 250)
        XCTAssertEqual(log.record(sheetID: id, words: 300, now: day1), -50)
        XCTAssertEqual(log.record(sheetID: id, words: 420, now: day2), 120)
        // Une feuille inconnue prend son état actuel comme point de départ.
        XCTAssertEqual(log.record(sheetID: UUID(), words: 9000, now: day2), 0)

        log = WritingLog(supportDirectory: store.supportDirectory, calendar: calendar) // relu depuis le disque
        XCTAssertEqual(log.words(on: day1), 200)
        XCTAssertEqual(log.words(on: day2), 120)
        XCTAssertEqual(log.lastDays(3, now: day2).map(\.words), [0, 200, 120])
        XCTAssertEqual(log.streak(now: day2), 2)
        XCTAssertEqual(log.streak(now: calendar.date(byAdding: .day, value: 1, to: day2)!), 2)
        XCTAssertEqual(log.streak(now: calendar.date(byAdding: .day, value: 2, to: day2)!), 0)
    }

    // MARK: Coloration

    func testHighlighter() {
        let text = "# Titre\n\nDu **gras**, de l'*italique* et du `code **brut**`.\n\n> citation\n- liste\n%% note à moi\n```\n**pas gras**\n```\n[lien](https://exemple.fr)"
        let spans = MarkdownHighlighter.spans(in: text)
        let ns = text as NSString
        func texts(_ style: MarkdownStyle) -> [String] {
            spans.filter { $0.style == style }.map { ns.substring(with: $0.range) }
        }
        XCTAssertEqual(texts(.heading(1)), ["# Titre"])
        XCTAssertEqual(texts(.bold), ["gras"])
        XCTAssertEqual(texts(.italic), ["italique"])
        XCTAssertEqual(texts(.code), ["`code **brut**`"])
        XCTAssertEqual(texts(.quote), ["> citation"])
        XCTAssertEqual(texts(.listMarker), ["- "])
        XCTAssertEqual(texts(.comment), ["%% note à moi"])
        XCTAssertEqual(texts(.codeBlock), ["```", "**pas gras**", "```"])
        XCTAssertEqual(texts(.link), ["lien"])
        XCTAssertEqual(texts(.linkURL), ["https://exemple.fr"])
        XCTAssertTrue(texts(.markup).contains("#"))
        // Le blanc après # et après > compte comme balisage, pour pouvoir masquer le tout.
        XCTAssertEqual(texts(.markup).filter { $0 == " " }.count, 2)
        XCTAssertTrue(texts(.markup).contains(">"))
        XCTAssertEqual(texts(.markup).filter { $0 == "**" }.count, 2)

        // Pas de faux positifs sur le gras ni sur les mots_avec_soulignés.
        let tricky = MarkdownHighlighter.spans(in: "**gras** et mot_avec_soulignés puis 2 * 3 * 4")
        XCTAssertTrue(tricky.filter { $0.style == .italic }.isEmpty)
        XCTAssertEqual(MarkdownHighlighter.spans(in: ""), [])
    }

    func testHighlightAndInlineComments() {
        let text = "Un ::passage **clé**:: et une note ++à vérifier++ ici, `a::b::c` et `x++y++`."
        let spans = MarkdownHighlighter.spans(in: text)
        let ns = text as NSString
        func texts(_ style: MarkdownStyle) -> [String] {
            spans.filter { $0.style == style }.map { ns.substring(with: $0.range) }
        }
        XCTAssertEqual(texts(.highlight), ["passage **clé**"])
        XCTAssertEqual(texts(.inlineComment), ["++à vérifier++"])
        XCTAssertEqual(texts(.bold), ["clé"])
        // Ni l'heure, ni le C++ ne déclenchent quoi que ce soit.
        let prose = MarkdownHighlighter.spans(in: "Rendez-vous à 12:30 : on parlera de C++ et de i++ ; puis de std::vector.")
        XCTAssertTrue(prose.filter { $0.style == .highlight || $0.style == .inlineComment }.isEmpty)

        // Export : les notes disparaissent, le surlignage devient <mark> (ou s'efface).
        let stripped = MarkdownRenderer.strippingComments(text)
        XCTAssertEqual(stripped, "Un ::passage **clé**:: et une note ici, `a::b::c` et `x++y++`.")
        XCTAssertEqual(MarkdownRenderer.strippingComments("- item\n    ++note en retrait++ suite"), "- item\n    suite")

        var document = ExportDocument(title: "T", chapters: [ExportChapter(title: "T", markdown: stripped + "\n\nVoir ::ceci:: !")])
        let html = Exporter.html(document, theme: .roman)
        XCTAssertTrue(html.contains("Un <mark>passage <strong>clé</strong></mark> et une note ici, <code>a::b::c</code>"))
        XCTAssertTrue(html.contains("Voir <mark>ceci</mark>\u{202F}!"))
        XCTAssertEqual(Exporter.markdown(document), "Un ==passage **clé**== et une note ici, `a::b::c` et `x++y++`.\n\nVoir ==ceci== !\n")

        document.keepHighlights = false
        XCTAssertFalse(Exporter.html(document, theme: .roman).contains("<mark>"))
        XCTAssertTrue(Exporter.html(document, theme: .roman).contains("Un passage <strong>clé</strong> et"))
        XCTAssertEqual(Exporter.markdown(document), "Un passage **clé** et une note ici, `a::b::c` et `x++y++`.\n\nVoir ceci !\n")
    }

    // MARK: Rendu et export

    func testMarkdownRendering() {
        let html = MarkdownRenderer.html(from: "# Titre\n\nUn *mot* et ~~barré~~.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nNote[^1].\n\n[^1]: La note.")
        XCTAssertTrue(html.contains("<h1>Titre</h1>"))
        XCTAssertTrue(html.contains("<em>mot</em>"))
        XCTAssertTrue(html.contains("<del>barré</del>"))
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("footnote"))
        XCTAssertTrue(MarkdownRenderer.html(from: "l'arbre", smart: true).contains("l’arbre"))
        XCTAssertFalse(MarkdownRenderer.html(from: "<script>x</script>", allowHTML: false).contains("<script>"))
    }

    func testFrenchSpacingAndComments() {
        let spaced = MarkdownRenderer.frenchSpacing("Quoi ? Oui : « vraiment » !\n```\na ? b : c\n```\n| :--- |\nvoir ![img](a.png)")
        XCTAssertTrue(spaced.contains("Quoi\u{202F}? Oui\u{00A0}: «\u{00A0}vraiment\u{00A0}»\u{202F}!"))
        XCTAssertTrue(spaced.contains("a ? b : c"))
        XCTAssertTrue(spaced.contains("| :--- |"))
        XCTAssertTrue(spaced.contains("voir ![img](a.png)"))
        XCTAssertEqual(MarkdownRenderer.strippingComments("a\n%% secret\nb\n```\n%% gardé\n```"), "a\nb\n```\n%% gardé\n```")
    }

    private func sheet(_ title: String, glued: Bool = false) -> Sheet {
        Sheet(id: UUID(), url: root.appendingPathComponent("\(title).md"), title: title, preview: "", stats: .zero, modified: Date(), glued: glued, goal: nil)
    }

    func testChaptersAndHTML() {
        let chapters = Exporter.chapters(from: [
            (sheet("Un", glued: true), "# Un\n\ndébut\n%% à revoir"),
            (sheet("Suite"), "la suite"),
            (sheet("Deux"), "# Deux\n\nfin"),
        ])
        XCTAssertEqual(chapters.map(\.title), ["Un", "Deux"])
        XCTAssertEqual(chapters[0].markdown, "# Un\n\ndébut\n\nla suite")

        let document = ExportDocument(title: "Mon <livre>", author: "A. D.", chapters: chapters, includeTitlePage: true)
        let html = Exporter.html(document, theme: .roman)
        XCTAssertTrue(html.contains("<title>Mon &lt;livre&gt;</title>"))
        XCTAssertEqual(html.components(separatedBy: "<section class=\"chapter\">").count - 1, 2)
        XCTAssertTrue(html.contains("class=\"title-page\""))
        XCTAssertFalse(html.contains("à revoir"))
        XCTAssertEqual(Exporter.markdown(document), "# Un\n\ndébut\n\nla suite\n\n# Deux\n\nfin\n")
    }

    func testEPUB() throws {
        let document = ExportDocument(
            title: "Essai & erreurs",
            author: "A. D.",
            chapters: [
                ExportChapter(title: "Un", markdown: "# Un\n\nBonjour !\n\nNote[^1].\n\n[^1]: Ici.\n\n- [x] fait\n\n---\n\nligne  \nsuivante"),
                ExportChapter(title: "Deux", markdown: "# Deux\n\n<div>brut</div>\n\nUn ::passage *surligné*:: ici."),
            ],
            includeTitlePage: true
        )
        let destination = root.appendingPathComponent("livre.epub")
        try Exporter.writeEPUB(document, theme: .roman, to: destination)
        let data = try Data(contentsOf: destination)
        XCTAssertGreaterThan(data.count, 1000)
        // Archive zip dont la première entrée est « mimetype », stockée telle quelle.
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        XCTAssertEqual(String(decoding: data.subdata(in: 30..<58), as: UTF8.self), "mimetypeapplication/epub+zip")

        // Chaque fichier XHTML doit être du XML bien formé.
        let unpacked = root.appendingPathComponent("unpacked")
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", destination.path, "-d", unpacked.path]
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)
        let oebps = unpacked.appendingPathComponent("OEBPS")
        let names = try FileManager.default.contentsOfDirectory(atPath: oebps.path).sorted()
        XCTAssertEqual(names, ["chap-001.xhtml", "chap-002.xhtml", "content.opf", "nav.xhtml", "style.css", "title.xhtml"])
        for name in names where name != "style.css" {
            let parser = XMLParser(data: try Data(contentsOf: oebps.appendingPathComponent(name)))
            XCTAssertTrue(parser.parse(), "\(name) : \(parser.parserError?.localizedDescription ?? "")")
        }
    }

    // MARK: Quick Look

    func testFrontmatter() {
        XCTAssertEqual(MarkdownRenderer.strippingFrontmatter("---\ntags: [a]\ndate: 2026\n---\n# Titre"), "# Titre")
        XCTAssertEqual(MarkdownRenderer.strippingFrontmatter("---\r\ntitle: x\r\n...\r\nTexte"), "Texte")
        // Un filet en tête de feuille n'est pas un en-tête.
        let rule = "---\nUn paragraphe.\n\n---\nUn autre."
        XCTAssertEqual(MarkdownRenderer.strippingFrontmatter(rule), rule)
        // En-tête jamais refermé : on laisse tout.
        XCTAssertEqual(MarkdownRenderer.strippingFrontmatter("---\ntitle: x\nTexte"), "---\ntitle: x\nTexte")
    }

    func testQuickLookPage() {
        let page = Exporter.quickLookPage(
            markdown: "---\ntitle: x\n---\n# Titre <ici>\n\nUn ::passage:: et ++une note++ ici.\n\n%% secret\n",
            title: "Mon <texte>"
        )
        XCTAssertTrue(page.contains("<title>Mon &lt;texte&gt;</title>"))
        XCTAssertTrue(page.contains("<h1>Titre <ici></h1>"))
        XCTAssertTrue(page.contains("<mark>passage</mark>"))
        XCTAssertTrue(page.contains("prefers-color-scheme: dark"))
        XCTAssertFalse(page.contains("title: x"))
        XCTAssertFalse(page.contains("secret"))
        XCTAssertFalse(page.contains("une note"))
    }

    // MARK: Performance de l'éditeur

    func testRestyleRange() {
        let plain = "Un.\n\nDeux.\n\nTrois." as NSString
        let edit = NSRange(location: 6, length: 1)
        XCTAssertEqual(MarkdownHighlighter.restyleRange(in: plain, edited: edit, previousFences: 0).range, NSRange(location: 5, length: 6))

        let code = "Avant.\n```\nlet a = 1\nlet b = 2\n```\nAprès.\n" as NSString
        let fences = MarkdownHighlighter.fenceLocations(in: code)
        XCTAssertEqual(fences, [7, 31])
        // Dans le bloc : tout le bloc, clôtures comprises.
        let inside = MarkdownHighlighter.restyleRange(in: code, edited: NSRange(location: 22, length: 0), previousFences: 2)
        XCTAssertEqual(code.substring(with: inside.range), "```\nlet a = 1\nlet b = 2\n```\n")
        // Hors du bloc : le paragraphe seul.
        let after = MarkdownHighlighter.restyleRange(in: code, edited: NSRange(location: 36, length: 0), previousFences: 2)
        XCTAssertEqual(code.substring(with: after.range), "Après.\n")
        // Une clôture apparue : jusqu'à la fin.
        let changed = MarkdownHighlighter.restyleRange(in: code, edited: NSRange(location: 0, length: 0), previousFences: 1)
        XCTAssertEqual(changed.range, NSRange(location: 0, length: code.length))
        XCTAssertEqual(changed.fences, 2)
    }

    func testHeadings() {
        let text = "# Titre\n\nTexte #pas un titre\n\n## Partie ##\n```\n# commentaire de code\n```\n### Fin"
        let headings = MarkdownHighlighter.headings(in: text)
        XCTAssertEqual(headings.map(\.title), ["Titre", "Partie", "Fin"])
        XCTAssertEqual(headings.map(\.level), [1, 2, 3])
        XCTAssertEqual(headings[1].location, (text as NSString).range(of: "## Partie").location)
    }

    func testSummaryCache() throws {
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        let library = root.appendingPathComponent("lib", isDirectory: true)
        let store = try LibraryStore(root: library, cacheDirectory: cache)
        try store.writeText("# Premier\n", to: library.appendingPathComponent("a.md"))
        XCTAssertEqual(try store.loadTree().sheets.first?.title, "Premier")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).count, 1)

        // Un fichier modifié est relu.
        try store.writeText("# Deuxième version\n", to: library.appendingPathComponent("a.md"))
        XCTAssertEqual(try store.loadTree().sheets.first?.title, "Deuxième version")

        // Un autre lancement reprend le cache : on le vérifie en le falsifiant.
        let file = try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)[0]
        let forged = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "Deuxième version", with: "Depuis le cache")
        try forged.write(to: file, atomically: true, encoding: .utf8)
        let reopened = try LibraryStore(root: library, cacheDirectory: cache)
        XCTAssertEqual(try reopened.loadTree().sheets.first?.title, "Depuis le cache")
    }

    // MARK: Recherche

    func testFuzzyScore() {
        XCTAssertNotNil(Search.fuzzyScore("ete", in: "Un été au Havre"))
        XCTAssertNil(Search.fuzzyScore("xyz", in: "Chapitre 1"))
        XCTAssertEqual(Search.fuzzyScore("", in: "Chapitre"), 0)
        // Le début du titre l'emporte sur une suite de lettres éparpillées.
        let prefix = Search.fuzzyScore("chap", in: "Chapitre 12")!
        let scattered = Search.fuzzyScore("chap", in: "Le chat a peur")!
        XCTAssertGreaterThan(prefix, scattered)
        // Début de mot plutôt que milieu de mot.
        XCTAssertGreaterThan(Search.fuzzyScore("pa", in: "Deuxième partie")!, Search.fuzzyScore("pa", in: "Repas")!)
    }

    func testPassages() {
        let text = "Il était une fois.\nUne fée passa ; la fée sourit.\nFin."
        let found = Search.passages(of: "FEE", in: text)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].location, (text as NSString).range(of: "fée").location)
        XCTAssertFalse(found[0].snippet.contains("\n"))
        XCTAssertEqual(Search.passages(of: "fée", in: text, limit: 1).count, 1)
        XCTAssertTrue(Search.passages(of: "absent", in: text).isEmpty)
    }
}
