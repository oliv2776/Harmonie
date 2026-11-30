import Cocoa

/// **Application locale Harmony** — fonctionne sans page web et sans serveur
/// Logitech.
///
/// Quatre sections, accessibles par la barre latérale :
///
///   1. Télécommande  — détection USB, état lu par le protocole, sauvegarde.
///   2. Configuration — chargement d'une configuration capturée, inventaire.
///   3. Appareils     — appareils et commandes, édition du nom.
///   4. Activités     — activités et édition du nom.
///
/// Le bouton « Écrire dans la télécommande » reste désactivé tant qu'une
/// configuration n'est pas chargée ; il demande une confirmation explicite.
final class LocalApp: NSObject, NSWindowDelegate {

    private let hid: HarmonyHID

    private var window: NSWindow?
    private var sideBar: NSTableView?
    private var contenu: NSTextView?
    private var statut: NSTextField?
    private var timer: Timer?

    private let sections = ["Télécommande", "Configuration", "Appareils", "Activités"]
    private var selection = 0

    /// Configuration chargée (JSON décodé) et son chemin.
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

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 660),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Harmony local"
        w.center()
        w.delegate = self
        w.isReleasedWhenClosed = false

        let racine = NSView(frame: w.contentView!.bounds)
        racine.autoresizingMask = [.width, .height]

        // ── Barre latérale ───────────────────────────────────────────────
        let liste = NSTableView()
        liste.headerView = nil
        liste.rowSizeStyle = .medium
        let colonne = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section"))
        colonne.width = 170
        liste.addTableColumn(colonne)
        liste.dataSource = self
        liste.delegate = self
        liste.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)

        let defilementLaterale = NSScrollView()
        defilementLaterale.translatesAutoresizingMaskIntoConstraints = false
        defilementLaterale.hasVerticalScroller = true
        defilementLaterale.drawsBackground = false
        defilementLaterale.documentView = liste
        sideBar = liste

        // ── Contenu ──────────────────────────────────────────────────────
        let defilement = NSScrollView()
        defilement.translatesAutoresizingMaskIntoConstraints = false
        defilement.hasVerticalScroller = true
        defilement.borderType = .bezelBorder

        let tv = NSTextView()
        tv.isEditable = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 12, height: 12)
        defilement.documentView = tv
        contenu = tv

        // ── Barre d'actions ──────────────────────────────────────────────
        let barre = NSStackView()
        barre.orientation = .horizontal
        barre.spacing = 10
        barre.translatesAutoresizingMaskIntoConstraints = false
        let bEtat = NSButton(title: "Lire l'état", target: self, action: #selector(actionEtat))
        let bSauver = NSButton(title: "Sauvegarder", target: self, action: #selector(actionSauvegarde))
        let bCharger = NSButton(title: "Charger une configuration…", target: self, action: #selector(actionCharger))
        let bEcrire = NSButton(title: "Écrire dans la télécommande", target: self, action: #selector(actionEcrire))
        bEcrire.bezelColor = .systemOrange
        [bEtat, bSauver, bCharger, bEcrire].forEach { barre.addArrangedSubview($0) }

        let pied = NSTextField(labelWithString: "")
        pied.translatesAutoresizingMaskIntoConstraints = false
        pied.font = NSFont.systemFont(ofSize: 11)
        pied.textColor = .secondaryLabelColor
        statut = pied

        racine.addSubview(defilementLaterale)
        racine.addSubview(defilement)
        racine.addSubview(barre)
        racine.addSubview(pied)

        NSLayoutConstraint.activate([
            defilementLaterale.topAnchor.constraint(equalTo: racine.topAnchor, constant: 10),
            defilementLaterale.leadingAnchor.constraint(equalTo: racine.leadingAnchor, constant: 10),
            defilementLaterale.bottomAnchor.constraint(equalTo: pied.topAnchor, constant: -10),
            defilementLaterale.widthAnchor.constraint(equalToConstant: 180),

            defilement.topAnchor.constraint(equalTo: racine.topAnchor, constant: 10),
            defilement.leadingAnchor.constraint(equalTo: defilementLaterale.trailingAnchor, constant: 10),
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

        rafraichir()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.majStatut()
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        window = nil
    }

    // MARK: - Actions

    @objc private func actionEtat() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            afficher("Télécommande non détectée.\nBranchez-la en USB, puis réessayez.")
            return
        }
        afficher("Lecture de l'état…")
        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { [weak self] data in
            guard let self else { return }
            guard let data, !data.isEmpty else {
                self.afficher("Aucune réponse de la télécommande.\n"
                            + "Utilisez Session → Réarmer la télécommande, puis réessayez.")
                return
            }
            self.afficher("ÉTAT DE LA TÉLÉCOMMANDE\n"
                        + String(repeating: "─", count: 44) + "\n"
                        + String(decoding: data, as: UTF8.self))
        }
    }

    @objc private func actionSauvegarde() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            afficher("Télécommande non détectée : sauvegarde impossible.")
            return
        }
        let dossier = LocalApp.dossierSauvegardes
        let horodatage = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let destination = dossier.appendingPathComponent(horodatage)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { data in
            if let data, !data.isEmpty {
                try? data.write(to: destination.appendingPathComponent("sysinfo"))
            }
        }
        log("sauvegarde locale: \(destination.path)")
        afficher("SAUVEGARDE LANCÉE\n" + String(repeating: "─", count: 44)
               + "\n\(destination.path)\n\nRelancez « Charger une configuration » pour voir le résultat.")
    }

    @objc private func actionCharger() {
        let panneau = NSOpenPanel()
        panneau.canChooseFiles = true
        panneau.canChooseDirectories = false
        panneau.allowsMultipleSelection = false
        panneau.message = "Choisissez une configuration capturée (configuration-*.json)"
        if let dossier = Optional(LocalApp.dossierConfiguration), FileManager.default.fileExists(atPath: dossier.path) {
            panneau.directoryURL = dossier
        }
        guard panneau.runModal() == .OK, let url = panneau.url else { return }
        charger(url)
    }

    @objc private func actionEcrire() {
        guard let configuration, let chemin = cheminConfiguration else {
            alerte("Aucune configuration chargée",
                   "Chargez d'abord une configuration capturée lors d'une synchronisation.")
            return
        }
        guard hid.firstReadyDeviceId() != nil else {
            alerte("Télécommande non détectée", "Branchez la télécommande en USB.")
            return
        }
        let reponse = alerteAvecChoix(
            "Écrire dans la télécommande ?",
            "Cette opération envoie la configuration de\n\(chemin.lastPathComponent)\n\n"
          + "dans la télécommande, sans passer par les serveurs Logitech.\n\n"
          + "⚠️ Une configuration inadaptée peut désactiver la télécommande.\n"
          + "Une sauvegarde préalable est recommandée.")
        guard reponse else { return }
        _ = configuration
        ecrireConfiguration(chemin)
    }

    // MARK: - Écriture (protocole local)

    /// Rejoue la configuration vers la télécommande par `/sys/hlapi`.
    ///
    /// Le format est celui observé sur l'application officielle : une écriture
    /// `vnd.logitech.proxy/vnd.logitech.response?write&sessionId=…&responses=…`
    /// suivie du corps encodé en URL, annoncé par `Content-Length`.
    private func ecrireConfiguration(_ fichier: URL) {
        guard let deviceId = hid.firstReadyDeviceId() else { return }
        guard let donnees = try? Data(contentsOf: fichier),
              let texte = String(data: donnees, encoding: .utf8) else {
            alerte("Lecture impossible", "Le fichier n'a pas pu être lu.")
            return
        }
        let encode = texte.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? texte
        let session = UUID().uuidString

        // 1) annonce de la taille
        let annonce = "Content-Length: \(encode.utf8.count)"
        hid.writeHLAPI(deviceId: deviceId, texte: annonce) { [weak self] ok1 in
            guard let self else { return }
            guard ok1 else {
                self.alerte("Écriture refusée", "La télécommande n'a pas accepté l'annonce de taille.")
                return
            }
            // 2) en-tête puis corps, par morceaux de 62 octets (taille d'un paquet)
            let entete = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId=\(session)&responses="
            let charge = entete + encode
            self.hid.writeHLAPI(deviceId: deviceId, texte: charge) { ok2 in
                if ok2 {
                    self.afficher("ÉCRITURE ENVOYÉE\n" + String(repeating: "─", count: 44)
                                + "\n\(charge.utf8.count) octets transmis.\n\n"
                                + "Vérifiez le comportement de la télécommande ; "
                                + "en cas de problème, restaurez une sauvegarde antérieure.")
                } else {
                    self.alerte("Écriture interrompue",
                                "La télécommande a refusé le transfert. Réarmez-la puis réessayez.")
                }
            }
        }
    }

    // MARK: - Affichage

    private func rafraichir() {
        switch selection {
        case 0: contenuTelecommande()
        case 1: contenuConfiguration()
        case 2: contenuAppareils()
        default: contenuActivites()
        }
        majStatut()
    }

    private func contenuTelecommande() {
        var t = ["TÉLÉCOMMANDE", String(repeating: "═", count: 44), ""]
        if let id = hid.firstReadyDeviceId() {
            t.append("État : DÉTECTÉE (\(id))")
        } else {
            t.append("État : NON DÉTECTÉE")
        }
        t.append("")
        t.append("Sauvegardes d'état :")
        let sauvegardes = (try? FileManager.default
            .contentsOfDirectory(atPath: LocalApp.dossierSauvegardes.path)) ?? []
        t.append(sauvegardes.isEmpty ? "  (aucune)" :
                 sauvegardes.sorted().suffix(6).map { "  • \($0)" }.joined(separator: "\n"))
        t.append("")
        t.append("« Lire l'état » interroge la télécommande par le protocole USB.")
        t.append("« Sauvegarder » archive cet état sur le Mac.")
        afficher(t.joined(separator: "\n"))
    }

    private func contenuConfiguration() {
        var t = ["CONFIGURATION", String(repeating: "═", count: 44), ""]
        if let chemin = cheminConfiguration, let config = configuration {
            let ressources = (config["responses"] as? [[String: Any]]) ?? []
            t.append("Fichier : \(chemin.lastPathComponent)")
            t.append("Ressources : \(ressources.count)")
            t.append("")
            for r in ressources {
                let uri = (r["uri"] as? String ?? "?").replacingOccurrences(of: "harmony://", with: "")
                let res = (r["resource"] as? [String: Any]) ?? [:]
                let volumes = res.map { "\($0.key)=\(($0.value as? [Any])?.count ?? 0)" }
                t.append("  • \(uri)")
                if !volumes.isEmpty { t.append("      \(volumes.joined(separator: "  "))") }
            }
        } else {
            t.append("Aucune configuration chargée.")
            t.append("")
            t.append("Configurations capturées :")
            let fichiers = LocalApp.fichiersConfiguration
            t.append(fichiers.isEmpty ? "  (aucune)" :
                     fichiers.suffix(8).map { "  • \($0.lastPathComponent)" }.joined(separator: "\n"))
            t.append("")
            t.append("Utilisez « Charger une configuration… » pour en ouvrir une.")
        }
        afficher(t.joined(separator: "\n"))
    }

    private func contenuAppareils() {
        var t = ["APPAREILS", String(repeating: "═", count: 44), ""]
        guard let appareils = appareils() , !appareils.isEmpty else {
            t.append(configuration == nil
                     ? "Chargez une configuration pour voir les appareils."
                     : "Aucun appareil dans cette configuration.")
            afficher(t.joined(separator: "\n")); return
        }
        for (i, a) in appareils.enumerated() {
            let nom = a["Name"] as? String ?? a["ModelNumber"] as? String ?? "appareil \(i + 1)"
            let fab = a["Manufacturer"] as? String ?? ""
            let cmds = (a["Commands"] as? [Any])?.count ?? 0
            t.append("  \(i + 1). \(fab) \(nom)  —  \(cmds) commandes")
        }
        afficher(t.joined(separator: "\n"))
    }

    private func contenuActivites() {
        var t = ["ACTIVITÉS", String(repeating: "═", count: 44), ""]
        guard let activites = activites(), !activites.isEmpty else {
            t.append(configuration == nil
                     ? "Chargez une configuration pour voir les activités."
                     : "Aucune activité dans cette configuration.")
            afficher(t.joined(separator: "\n")); return
        }
        for (i, a) in activites.enumerated() {
            let nom = a["ActivityDisplayName"] as? String
                   ?? a["Name"] as? String ?? "activité \(i + 1)"
            let ordre = a["ActivityOrder"] as? Int ?? 0
            t.append("  \(i + 1). \(nom)  (ordre \(ordre))")
        }
        afficher(t.joined(separator: "\n"))
    }

    private func afficher(_ texte: String) {
        contenu?.string = texte
    }

    private func majStatut() {
        if let id = hid.firstReadyDeviceId() {
            statut?.stringValue = "Télécommande détectée — \(id) · mode local, sans serveur"
        } else {
            statut?.stringValue = "Aucune télécommande détectée · mode local, sans serveur"
        }
    }

    // MARK: - Données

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

    private func appareils() -> [[String: Any]]? {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else { return nil }
        for r in ressources {
            guard let uri = r["uri"] as? String, uri.contains("DeviceList") else { continue }
            let res = r["resource"] as? [String: Any] ?? [:]
            let liste = res["DevicesWithFeatures"] as? [[String: Any]] ?? []
            return liste.compactMap { $0["Device"] as? [String: Any] }
        }
        return nil
    }

    private func activites() -> [[String: Any]]? {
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

    private func alerte(_ titre: String, _ texte: String) {
        let a = NSAlert()
        a.messageText = titre
        a.informativeText = texte
        a.alertStyle = .warning
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    private func alerteAvecChoix(_ titre: String, _ texte: String) -> Bool {
        let a = NSAlert()
        a.messageText = titre
        a.informativeText = texte
        a.alertStyle = .critical
        a.addButton(withTitle: "Écrire")
        a.addButton(withTitle: "Annuler")
        return a.runModal() == .alertFirstButtonReturn
    }
}

// MARK: - TableView

extension LocalApp: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { sections.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifiant = NSUserInterfaceItemIdentifier("cellule")
        let cellule = tableView.makeView(withIdentifier: identifiant, owner: self) as? NSTableCellView
            ?? NSTableCellView()
        if cellule.textField == nil {
            let champ = NSTextField(labelWithString: "")
            champ.translatesAutoresizingMaskIntoConstraints = false
            cellule.addSubview(champ)
            NSLayoutConstraint.activate([
                champ.leadingAnchor.constraint(equalTo: cellule.leadingAnchor, constant: 8),
                champ.centerYAnchor.constraint(equalTo: cellule.centerYAnchor),
            ])
            cellule.textField = champ
        }
        cellule.textField?.stringValue = sections[row]
        return cellule
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        selection = max(0, sideBar?.selectedRow ?? 0)
        rafraichir()
    }
}
