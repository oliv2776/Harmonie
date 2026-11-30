import Cocoa

/// **Application locale Harmony** — reproduit les fonctions essentielles de
/// Harmony Desktop **sans page web ni serveur Logitech**.
///
/// Sections :
///   • Télécommande  — détection USB, état lu par le protocole, sauvegarde.
///   • Appareils     — liste éditable (renommer, supprimer).
///   • Activités     — liste éditable (renommer, supprimer).
///   • Configuration — chargement, enregistrement, écriture vers la télécommande.
///
/// Une configuration se charge depuis les fichiers capturés lors d'une
/// synchronisation (`~/Library/Application Support/HarmonyNative/configuration`),
/// puis se modifie et s'écrit localement.
final class LocalApp: NSObject, NSWindowDelegate {

    private let hid: HarmonyHID

    private var window: NSWindow?
    private var sideBar: NSTableView?
    private var tableau: NSTableView?
    private var texte: NSTextView?
    private var statut: NSTextField?
    private var barreActions: NSStackView?
    private var timer: Timer?

    private let sections = ["Télécommande", "Appareils", "Activités", "Configuration"]
    private var selection = 0

    /// Éléments affichés dans la section courante (appareils ou activités).
    private var elements: [[String: Any]] = []
    private var configuration: [String: Any]?
    private var cheminConfiguration: URL?

    init(hid: HarmonyHID) {
        self.hid = hid
        super.init()
    }

    // MARK: - Fenêtre

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            rafraichir()
            return
        }

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Harmony local"
        w.center()
        w.delegate = self
        w.isReleasedWhenClosed = false

        let racine = NSView(frame: w.contentView!.bounds)
        racine.autoresizingMask = [.width, .height]

        // Barre latérale
        let liste = NSTableView()
        liste.headerView = nil
        liste.rowSizeStyle = .medium
        let colonne = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section"))
        colonne.width = 170
        liste.addTableColumn(colonne)
        liste.dataSource = self
        liste.delegate = self
        liste.tag = 1
        liste.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        sideBar = liste

        let defilementLateral = NSScrollView()
        defilementLateral.translatesAutoresizingMaskIntoConstraints = false
        defilementLateral.hasVerticalScroller = true
        defilementLateral.drawsBackground = false
        defilementLateral.documentView = liste

        // Zone centrale : texte d'un côté, tableau de l'autre (même emplacement)
        let defilement = NSScrollView()
        defilement.translatesAutoresizingMaskIntoConstraints = false
        defilement.hasVerticalScroller = true
        defilement.borderType = .bezelBorder

        let tv = NSTextView()
        tv.isEditable = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 12, height: 12)
        texte = tv

        let tab = NSTableView()
        tab.usesAlternatingRowBackgroundColors = true
        tab.rowSizeStyle = .medium
        tab.allowsMultipleSelection = false
        tab.dataSource = self
        tab.delegate = self
        tab.tag = 2
        tab.doubleAction = #selector(actionRenommer)
        tab.target = self
        let colNom = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("nom"))
        colNom.title = "Nom"; colNom.width = 430
        let colDetail = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("detail"))
        colDetail.title = "Détail"; colDetail.width = 380
        tab.addTableColumn(colNom); tab.addTableColumn(colDetail)
        tableau = tab

        defilement.documentView = tv

        // Barre d'actions
        let barre = NSStackView()
        barre.orientation = .horizontal
        barre.spacing = 8
        barre.translatesAutoresizingMaskIntoConstraints = false
        barreActions = barre

        let pied = NSTextField(labelWithString: "")
        pied.translatesAutoresizingMaskIntoConstraints = false
        pied.font = NSFont.systemFont(ofSize: 11)
        pied.textColor = .secondaryLabelColor
        statut = pied

        racine.addSubview(defilementLateral)
        racine.addSubview(defilement)
        racine.addSubview(barre)
        racine.addSubview(pied)

        NSLayoutConstraint.activate([
            defilementLateral.topAnchor.constraint(equalTo: racine.topAnchor, constant: 10),
            defilementLateral.leadingAnchor.constraint(equalTo: racine.leadingAnchor, constant: 10),
            defilementLateral.bottomAnchor.constraint(equalTo: pied.topAnchor, constant: -10),
            defilementLateral.widthAnchor.constraint(equalToConstant: 180),

            defilement.topAnchor.constraint(equalTo: racine.topAnchor, constant: 10),
            defilement.leadingAnchor.constraint(equalTo: defilementLateral.trailingAnchor, constant: 10),
            defilement.trailingAnchor.constraint(equalTo: racine.trailingAnchor, constant: -10),
            defilement.bottomAnchor.constraint(equalTo: barre.topAnchor, constant: -10),

            barre.leadingAnchor.constraint(equalTo: defilement.leadingAnchor),
            barre.bottomAnchor.constraint(equalTo: pied.topAnchor, constant: -8),

            pied.leadingAnchor.constraint(equalTo: defilement.leadingAnchor),
            pied.trailingAnchor.constraint(equalTo: defilement.trailingAnchor),
            pied.bottomAnchor.constraint(equalTo: racine.bottomAnchor, constant: -8),
        ])

        w.contentView = racine
        window = w
        w.makeKeyAndOrderFront(nil)
        // garde une référence au défilement pour permuter documentView
        defilementCentral = defilement

        rafraichir()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.majStatut()
        }
    }

    private var defilementCentral: NSScrollView?

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate(); timer = nil
        window = nil
    }

    // MARK: - Construction des barres d'action

    private func bouton(_ titre: String, _ action: Selector) -> NSButton {
        NSButton(title: titre, target: self, action: action)
    }

    private func installerActions() {
        guard let barre = barreActions else { return }
        barre.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch selection {
        case 0:
            barre.addArrangedSubview(bouton("Lire l'état", #selector(actionEtat)))
            barre.addArrangedSubview(bouton("Sauvegarder", #selector(actionSauvegarde)))
        case 1:
            barre.addArrangedSubview(bouton("Renommer", #selector(actionRenommer)))
            barre.addArrangedSubview(bouton("Supprimer", #selector(actionSupprimer)))
            barre.addArrangedSubview(bouton("Enregistrer la configuration", #selector(actionEnregistrer)))
        case 2:
            barre.addArrangedSubview(bouton("Renommer", #selector(actionRenommer)))
            barre.addArrangedSubview(bouton("Supprimer", #selector(actionSupprimer)))
            barre.addArrangedSubview(bouton("Enregistrer la configuration", #selector(actionEnregistrer)))
        default:
            barre.addArrangedSubview(bouton("Charger…", #selector(actionCharger)))
            barre.addArrangedSubview(bouton("Enregistrer", #selector(actionEnregistrer)))
            let ecrire = bouton("Écrire dans la télécommande", #selector(actionEcrire))
            ecrire.bezelColor = .systemOrange
            barre.addArrangedSubview(ecrire)
        }
    }

    // MARK: - Actions

    @objc private func actionEtat() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            afficherTexte("Télécommande non détectée.\nBranchez-la en USB, puis réessayez.")
            return
        }
        afficherTexte("Lecture de l'état…")
        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { [weak self] data in
            guard let self else { return }
            guard let data, !data.isEmpty else {
                self.afficherTexte("Aucune réponse de la télécommande.\n"
                                 + "Session → Réarmer la télécommande, puis réessayez.")
                return
            }
            self.afficherTexte("ÉTAT DE LA TÉLÉCOMMANDE\n" + String(repeating: "─", count: 44)
                             + "\n" + String(decoding: data, as: UTF8.self))
        }
    }

    @objc private func actionSauvegarde() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            afficherTexte("Télécommande non détectée : sauvegarde impossible.")
            return
        }
        let horodatage = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let destination = LocalApp.dossierSauvegardes.appendingPathComponent(horodatage)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { data in
            if let data, !data.isEmpty { try? data.write(to: destination.appendingPathComponent("sysinfo")) }
        }
        log("sauvegarde locale: \(destination.path)")
        afficherTexte("SAUVEGARDE LANCÉE\n" + String(repeating: "─", count: 44) + "\n\(destination.path)")
    }

    @objc private func actionCharger() {
        let panneau = NSOpenPanel()
        panneau.canChooseFiles = true
        panneau.allowsMultipleSelection = false
        panneau.message = "Choisissez une configuration capturée (configuration-*.json)"
        if FileManager.default.fileExists(atPath: LocalApp.dossierConfiguration.path) {
            panneau.directoryURL = LocalApp.dossierConfiguration
        }
        guard panneau.runModal() == .OK, let url = panneau.url else { return }
        charger(url)
    }

    @objc private func actionEnregistrer() {
        guard let configuration else {
            alerte("Aucune configuration", "Chargez d'abord une configuration capturée.")
            return
        }
        let panneau = NSSavePanel()
        panneau.nameFieldStringValue = "configuration-modifiee.json"
        panneau.directoryURL = LocalApp.dossierConfiguration
        guard panneau.runModal() == .OK, let url = panneau.url else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: configuration,
                                                     options: [.prettyPrinted, .sortedKeys]) else {
            alerte("Enregistrement impossible", "La configuration n'a pas pu être convertie.")
            return
        }
        do {
            try data.write(to: url)
            cheminConfiguration = url
            alerte("Enregistré", "Configuration écrite dans\n\(url.lastPathComponent)")
            rafraichir()
        } catch {
            alerte("Enregistrement impossible", error.localizedDescription)
        }
    }

    @objc private func actionRenommer() {
        guard let element = elementSelectionne() else { return }
        let cle = selection == 1 ? "Name" : "ActivityDisplayName"
        let actuel = (element[cle] as? String) ?? ""
        guard let nouveau = demandeTexte("Nouveau nom", actuel) else { return }
        modifierElement { e in e[cle] = nouveau }
        rafraichir()
    }

    @objc private func actionSupprimer() {
        guard let index = tableau?.selectedRow, index >= 0, index < elements.count else { return }
        let nom = selection == 1
            ? (elements[index]["Name"] as? String ?? "cet appareil")
            : (elements[index]["ActivityDisplayName"] as? String ?? "cette activité")
        let a = NSAlert()
        a.messageText = "Supprimer « \(nom) » ?"
        a.informativeText = "La suppression est locale : rien n'est envoyé avant « Écrire dans la télécommande »."
        a.alertStyle = .warning
        a.addButton(withTitle: "Supprimer")
        a.addButton(withTitle: "Annuler")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        supprimerElement(index)
        rafraichir()
    }

    @objc private func actionEcrire() {
        guard let chemin = cheminConfiguration else {
            alerte("Aucune configuration", "Chargez une configuration avant d'écrire.")
            return
        }
        guard hid.firstReadyDeviceId() != nil else {
            alerte("Télécommande non détectée", "Branchez la télécommande en USB.")
            return
        }
        let a = NSAlert()
        a.messageText = "Écrire dans la télécommande ?"
        a.informativeText = "La configuration de\n\(chemin.lastPathComponent)\nsera envoyée dans la "
            + "télécommande, sans serveur Logitech.\n\n"
            + "⚠️ Une configuration inadaptée peut désactiver la télécommande.\n"
            + "Une sauvegarde préalable est recommandée."
        a.alertStyle = .critical
        a.addButton(withTitle: "Écrire")
        a.addButton(withTitle: "Annuler")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        ecrireConfiguration(chemin)
    }

    // MARK: - Écriture

    private func ecrireConfiguration(_ fichier: URL) {
        guard let deviceId = hid.firstReadyDeviceId(),
              let donnees = try? Data(contentsOf: fichier),
              let contenu = String(data: donnees, encoding: .utf8) else {
            alerte("Écriture impossible", "Configuration ou télécommande indisponible."); return
        }
        let encode = contenu.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? contenu
        let session = UUID().uuidString
        hid.writeHLAPI(deviceId: deviceId, texte: "Content-Length: \(encode.utf8.count)") { [weak self] ok in
            guard let self else { return }
            guard ok else { self.alerte("Refusé", "La télécommande a refusé l'annonce de taille."); return }
            let charge = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId=\(session)&responses=" + encode
            self.hid.writeHLAPI(deviceId: deviceId, texte: charge) { ok2 in
                self.afficherTexte(ok2
                    ? "ÉCRITURE ENVOYÉE\n" + String(repeating: "─", count: 44)
                      + "\n\(charge.utf8.count) octets transmis.\n\nVérifiez la télécommande ; "
                      + "en cas de problème, restaurez une sauvegarde antérieure."
                    : "ÉCRITURE REFUSÉE\nRéarmez la télécommande (Session → Réarmer) puis réessayez.")
            }
        }
    }

    // MARK: - Sections

    private func rafraichir() {
        installerActions()
        let montreTableau = (selection == 1 || selection == 2)
        defilementCentral?.documentView = montreTableau ? tableau : texte
        tableau?.isHidden = !montreTableau
        switch selection {
        case 0: contenuTelecommande()
        case 1: contenuListe(appareils: true)
        case 2: contenuListe(appareils: false)
        default: contenuConfiguration()
        }
        majStatut()
    }

    private func contenuTelecommande() {
        var t = ["TÉLÉCOMMANDE", String(repeating: "═", count: 44), ""]
        t.append(hid.firstReadyDeviceId().map { "État : DÉTECTÉE (\($0))" } ?? "État : NON DÉTECTÉE")
        t.append("")
        t.append("Sauvegardes d'état :")
        let s = (try? FileManager.default.contentsOfDirectory(atPath: LocalApp.dossierSauvegardes.path)) ?? []
        t.append(s.isEmpty ? "  (aucune)" : s.sorted().suffix(6).map { "  • \($0)" }.joined(separator: "\n"))
        t.append("")
        t.append("« Lire l'état » interroge la télécommande par le protocole USB.")
        t.append("« Sauvegarder » archive cet état sur le Mac.")
        afficherTexte(t.joined(separator: "\n"))
    }

    private func contenuListe(appareils: Bool) {
        elements = appareils ? (listeAppareils() ?? []) : (listeActivites() ?? [])
        tableau?.reloadData()
        if elements.isEmpty {
            afficherTexte(configuration == nil
                ? "Chargez une configuration (section Configuration) pour voir \(appareils ? "les appareils" : "les activités")."
                : "Aucun élément.")
        }
    }

    private func contenuConfiguration() {
        var t = ["CONFIGURATION", String(repeating: "═", count: 44), ""]
        if let config = configuration, let chemin = cheminConfiguration {
            let ressources = (config["responses"] as? [[String: Any]]) ?? []
            t.append("Fichier : \(chemin.lastPathComponent)")
            t.append("Ressources : \(ressources.count)")
            t.append("")
            for r in ressources {
                let uri = (r["uri"] as? String ?? "?").replacingOccurrences(of: "harmony://", with: "")
                t.append("  • \(uri)")
            }
        } else {
            t.append("Aucune configuration chargée.")
            t.append("")
            t.append("Capturées :")
            let f = LocalApp.fichiersConfiguration
            t.append(f.isEmpty ? "  (aucune)" :
                     f.suffix(8).map { "  • \($0.lastPathComponent)" }.joined(separator: "\n"))
        }
        afficherTexte(t.joined(separator: "\n"))
    }

    private func afficherTexte(_ t: String) {
        texte?.string = t
        if selection == 1 || selection == 2 { defilementCentral?.documentView = texte }
    }

    private func majStatut() {
        statut?.stringValue = hid.firstReadyDeviceId().map {
            "Télécommande détectée — \($0) · mode local, sans serveur"
        } ?? "Aucune télécommande détectée · mode local, sans serveur"
    }

    // MARK: - Modèle

    private func charger(_ url: URL) {
        guard let data = try? Data(contentsOf: url),
              let objet = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            alerte("Fichier illisible", "Ce fichier n'est pas une configuration Harmony valide.")
            return
        }
        configuration = objet
        cheminConfiguration = url
        rafraichir()
    }

    private func elementSelectionne() -> [String: Any]? {
        guard let i = tableau?.selectedRow, i >= 0, i < elements.count else { return nil }
        return elements[i]
    }

    /// Applique une modification à la ressource correspondante du JSON.
    private func modifierElement(_ modification: (inout [String: Any]) -> Void) {
        guard let index = tableau?.selectedRow, index >= 0, index < elements.count,
              let ressources = configuration?["responses"] as? [[String: Any]] else { return }
        let cible = selection == 1 ? "DeviceList" : "ActivityList"
        for (i, r) in ressources.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains(cible),
                  var res = r["resource"] as? [String: Any] else { continue }
            let cle = selection == 1 ? "DevicesWithFeatures" : "Activities"
            guard var liste = res[cle] as? [[String: Any]], index < liste.count else { continue }
            if selection == 1 {
                var appareil = liste[index]["Device"] as? [String: Any] ?? [:]
                modification(&appareil)
                liste[index]["Device"] = appareil
            } else {
                modification(&liste[index])
            }
            res[cle] = liste
            var nouvelle = ressources
            nouvelle[i]["resource"] = res
            configuration?["responses"] = nouvelle
            return
        }
    }

    private func supprimerElement(_ index: Int) {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else { return }
        let cible = selection == 1 ? "DeviceList" : "ActivityList"
        for (i, r) in ressources.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains(cible),
                  var res = r["resource"] as? [String: Any] else { continue }
            let cle = selection == 1 ? "DevicesWithFeatures" : "Activities"
            guard var liste = res[cle] as? [[String: Any]], index < liste.count else { continue }
            liste.remove(at: index)
            res[cle] = liste
            var nouvelle = ressources
            nouvelle[i]["resource"] = res
            configuration?["responses"] = nouvelle
            return
        }
    }

    private func listeAppareils() -> [[String: Any]]? {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else { return nil }
        for r in ressources {
            guard let uri = r["uri"] as? String, uri.contains("DeviceList") else { continue }
            let res = r["resource"] as? [String: Any] ?? [:]
            return res["DevicesWithFeatures"] as? [[String: Any]] ?? []
        }
        return nil
    }

    private func listeActivites() -> [[String: Any]]? {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else { return nil }
        for r in ressources {
            guard let uri = r["uri"] as? String, uri.contains("ActivityList") else { continue }
            let res = r["resource"] as? [String: Any] ?? [:]
            return res["Activities"] as? [[String: Any]] ?? []
        }
        return nil
    }

    // MARK: - Utilitaires

    static var dossierConfiguration: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/configuration")
    }
    static var dossierSauvegardes: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/sauvegardes")
    }
    static var fichiersConfiguration: [URL] {
        let noms = (try? FileManager.default.contentsOfDirectory(atPath: dossierConfiguration.path)) ?? []
        return noms.filter { $0.hasSuffix(".json") }.sorted()
            .map { dossierConfiguration.appendingPathComponent($0) }
    }

    private func demandeTexte(_ titre: String, _ valeur: String) -> String? {
        let a = NSAlert()
        a.messageText = titre
        let champ = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        champ.stringValue = valeur
        a.accessoryView = champ
        a.addButton(withTitle: "Valider")
        a.addButton(withTitle: "Annuler")
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let t = champ.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func alerte(_ titre: String, _ texte: String) {
        let a = NSAlert(); a.messageText = titre; a.informativeText = texte
        a.alertStyle = .warning; a.addButton(withTitle: "OK"); a.runModal()
    }
}

// MARK: - TableView

extension LocalApp: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView.tag == 1 ? sections.count : elements.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifiant = NSUserInterfaceItemIdentifier("cellule\(tableView.tag)")
        let cellule = tableView.makeView(withIdentifier: identifiant, owner: self) as? NSTableCellView
            ?? NSTableCellView()
        if cellule.textField == nil {
            let champ = NSTextField(labelWithString: "")
            champ.translatesAutoresizingMaskIntoConstraints = false
            cellule.addSubview(champ)
            NSLayoutConstraint.activate([
                champ.leadingAnchor.constraint(equalTo: cellule.leadingAnchor, constant: 6),
                champ.trailingAnchor.constraint(equalTo: cellule.trailingAnchor, constant: -6),
                champ.centerYAnchor.constraint(equalTo: cellule.centerYAnchor),
            ])
            cellule.textField = champ
        }
        if tableView.tag == 1 {
            cellule.textField?.stringValue = sections[row]
            return cellule
        }
        guard row < elements.count else { return cellule }
        let e = elements[row]
        if tableColumn?.identifier.rawValue == "nom" {
            if selection == 1 {
                let d = e["Device"] as? [String: Any] ?? [:]
                cellule.textField?.stringValue = (d["Name"] as? String)
                    ?? "\(d["Manufacturer"] as? String ?? "") \(d["ModelNumber"] as? String ?? "")"
                        .trimmingCharacters(in: .whitespaces)
            } else {
                cellule.textField?.stringValue = (e["ActivityDisplayName"] as? String)
                    ?? (e["Name"] as? String) ?? "sans nom"
            }
        } else {
            if selection == 1 {
                let d = e["Device"] as? [String: Any] ?? [:]
                let cmds = (e["Commands"] as? [Any])?.count ?? 0
                cellule.textField?.stringValue = "\(d["Manufacturer"] as? String ?? "?") · "
                    + "\(d["ModelNumber"] as? String ?? "?") · \(cmds) commandes"
            } else {
                cellule.textField?.stringValue = "ordre \(e["ActivityOrder"] as? Int ?? 0)"
            }
        }
        return cellule
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let table = notification.object as? NSTableView else { return }
        if table.tag == 1 {
            selection = max(0, table.selectedRow)
            rafraichir()
        }
    }
}
