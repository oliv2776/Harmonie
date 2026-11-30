import Cocoa

/// Fenêtre **locale** : elle n'ouvre aucune page web et ne contacte aucun
/// serveur Logitech. Elle s'appuie uniquement sur le protocole USB de la
/// télécommande et sur les fichiers déjà présents sur le Mac.
///
/// Rôle actuel :
///   • détecter la télécommande branchée et afficher son état ;
///   • lire ses informations par le protocole (`/sys/sysinfo`) ;
///   • lister les configurations capturées localement et les résumer ;
///   • déclencher une sauvegarde quand une télécommande est disponible.
final class LocalConsole: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private var textView: NSTextView?
    private var timer: Timer?
    private let hid: HarmonyHID

    init(hid: HarmonyHID) {
        self.hid = hid
        super.init()
    }

    // MARK: - Ouverture

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            rafraichir()
            return
        }

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Harmony local — hors ligne"
        w.center()
        w.delegate = self
        w.isReleasedWhenClosed = false

        let racine = NSView(frame: w.contentView!.bounds)
        racine.autoresizingMask = [.width, .height]

        // Barre de boutons
        let barre = NSStackView()
        barre.orientation = .horizontal
        barre.spacing = 10
        barre.translatesAutoresizingMaskIntoConstraints = false

        let boutonEtat = NSButton(title: "État de la télécommande", target: self, action: #selector(actionEtat))
        let boutonSauvegarde = NSButton(title: "Sauvegarder maintenant", target: self, action: #selector(actionSauvegarde))
        let boutonRafraichir = NSButton(title: "Rafraîchir", target: self, action: #selector(actionRafraichir))
        [boutonEtat, boutonSauvegarde, boutonRafraichir].forEach { barre.addArrangedSubview($0) }

        // Zone de texte
        let defilement = NSScrollView()
        defilement.translatesAutoresizingMaskIntoConstraints = false
        defilement.hasVerticalScroller = true
        defilement.borderType = .bezelBorder

        let tv = NSTextView()
        tv.isEditable = false
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 10, height: 10)
        defilement.documentView = tv
        textView = tv

        racine.addSubview(barre)
        racine.addSubview(defilement)
        NSLayoutConstraint.activate([
            barre.topAnchor.constraint(equalTo: racine.topAnchor, constant: 12),
            barre.leadingAnchor.constraint(equalTo: racine.leadingAnchor, constant: 12),
            defilement.topAnchor.constraint(equalTo: barre.bottomAnchor, constant: 10),
            defilement.leadingAnchor.constraint(equalTo: racine.leadingAnchor, constant: 12),
            defilement.trailingAnchor.constraint(equalTo: racine.trailingAnchor, constant: -12),
            defilement.bottomAnchor.constraint(equalTo: racine.bottomAnchor, constant: -12),
        ])

        w.contentView = racine
        window = w
        w.makeKeyAndOrderFront(nil)
        rafraichir()
        // Rafraîchissement automatique : la détection USB arrive après le
        // démarrage, inutile de cliquer.
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.rafraichir()
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        window = nil
    }

    // MARK: - Actions

    @objc private func actionRafraichir() { rafraichir() }

    @objc private func actionEtat() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            afficher(rapport(entete: "TÉLÉCOMMANDE NON DÉTECTÉE",
                             corps: "Branchez la télécommande en USB, puis relancez cette action."))
            return
        }
        afficher("Lecture de l'état de la télécommande…")
        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { [weak self] data in
            guard let self else { return }
            guard let data, !data.isEmpty else {
                self.afficher(self.rapport(entete: "LECTURE IMPOSSIBLE",
                                           corps: "La télécommande n'a pas répondu. Utilisez\n"
                                                + "Session → Réarmer la télécommande, puis réessayez."))
                return
            }
            let texte = String(decoding: data, as: UTF8.self)
            self.afficher(self.rapport(entete: "ÉTAT DE LA TÉLÉCOMMANDE\n(local, sans serveur)",
                                       corps: texte, pied: self.sauvegardesResume()))
        }
    }

    @objc private func actionSauvegarde() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            afficher(rapport(entete: "TÉLÉCOMMANDE NON DÉTECTÉE",
                             corps: "Branchez la télécommande en USB, puis relancez la sauvegarde."))
            return
        }
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/sauvegardes")
        let horodatage = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let destination = dossier.appendingPathComponent(horodatage)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { data in
            if let data, !data.isEmpty {
                try? data.write(to: destination.appendingPathComponent("sysinfo"))
            }
            log("sauvegarde locale: \(destination.path)")
        }
        afficher(rapport(entete: "SAUVEGARDE LANCÉE",
                         corps: "Dossier :\n\(destination.path)",
                         pied: "Le contenu apparaîtra après quelques secondes.\nRelancez « Rafraîchir »."))
    }

    // MARK: - Affichage

    private func rafraichir() {
        var lignes: [String] = []
        lignes.append("HARMONY LOCAL — MODE HORS LIGNE")
        lignes.append(String(repeating: "═", count: 46))
        lignes.append("Aucune page web, aucun serveur Logitech.")
        lignes.append("Tout passe par le protocole USB de la télécommande.\n")

        if let deviceId = hid.firstReadyDeviceId() {
            lignes.append("Télécommande : DÉTECTÉE (\(deviceId))")
        } else {
            lignes.append("Télécommande : NON DÉTECTÉE")
        }
        lignes.append("")
        lignes.append("Sauvegardes d'état :")
        lignes.append(sauvegardesResume())
        lignes.append("")
        lignes.append("Configurations capturées :")
        lignes.append(configurationsResume())
        lignes.append("")
        lignes.append(String(repeating: "─", count: 46))
        lignes.append("« État de la télécommande » lit /sys/sysinfo par le protocole.")
        lignes.append("« Sauvegarder maintenant » archive cet état sur le Mac.")

        afficher(lignes.joined(separator: "\n"))
    }

    private func afficher(_ texte: String) {
        textView?.string = texte
    }

    private func rapport(entete: String, corps: String, pied: String? = nil) -> String {
        var t = [entete, String(repeating: "═", count: 46), corps]
        if let pied { t.append(""); t.append(pied) }
        return t.joined(separator: "\n")
    }

    // MARK: - Contenu local

    private func sauvegardesResume() -> String {
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/sauvegardes")
        let contenu = (try? FileManager.default.contentsOfDirectory(atPath: dossier.path)) ?? []
        guard !contenu.isEmpty else { return "  (aucune)" }
        return contenu.sorted().suffix(5)
            .map { "  • \($0)" }.joined(separator: "\n")
    }

    private func configurationsResume() -> String {
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/configuration")
        let fichiers = ((try? FileManager.default.contentsOfDirectory(atPath: dossier.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.sorted()
        guard !fichiers.isEmpty else {
            return "  (aucune — une synchronisation via l'application officielle en crée une)"
        }
        var lignes: [String] = []
        for nom in fichiers.suffix(6) {
            let chemin = dossier.appendingPathComponent(nom)
            let taille = (try? FileManager.default.attributesOfItem(atPath: chemin.path)[.size] as? Int) ?? 0
            var detail = ""
            if let data = try? Data(contentsOf: chemin),
               let objet = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let reponses = objet["responses"] as? [[String: Any]] {
                let uris = reponses.compactMap { ($0["uri"] as? String)?
                    .replacingOccurrences(of: "harmony://", with: "")
                    .split(separator: "/").dropFirst().prefix(2).joined(separator: "/") }
                detail = "\n      ressources : " + uris.joined(separator: ", ")
            }
            lignes.append("  • \(nom)  (\(taille) octets)\(detail)")
        }
        return lignes.joined(separator: "\n")
    }
}
