import SwiftUI
import AppKit

// MARK: - Application

/// **Harmony Full Native** — application autonome, sans page web et sans
/// serveur Logitech : appareils, activités et codes infrarouges en local.
@MainActor
final class AppDelegateFull: NSObject, NSApplicationDelegate {

    var fenetre: NSWindow?
    let modele = Modele()
    let telecommande = Telecommande()

    func applicationDidFinishLaunching(_ notification: Notification) {
        installerMenu()

        let fenetre = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .resizable, .miniaturizable,
                        .fullSizeContentView],
            backing: .buffered, defer: false)
        fenetre.title = "Harmony Full"
        fenetre.titlebarAppearsTransparent = true
        fenetre.titleVisibility = .hidden
        fenetre.contentMinSize = NSSize(width: 1000, height: 640)
        fenetre.center()
        fenetre.isReleasedWhenClosed = false
        fenetre.contentView = NSHostingView(rootView: VuePrincipale(modele: modele, telecommande: telecommande))
        fenetre.makeKeyAndOrderFront(nil)
        self.fenetre = fenetre

        // Mesure de la taille maximale acceptée par une écriture.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_SIZE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.telecommande.rafraichir()
                let tailles = [200, 1000, 4000, 16000, 30000]
                var index = 0
                func suivant() {
                    guard index < tailles.count else {
                        log("TEST_SIZE: terminé"); NSApp.terminate(nil); return
                    }
                    let n = tailles[index]; index += 1
                    let texte = String(repeating: "A", count: n)
                    Task { @MainActor in
                        self.telecommande.ecrireBrut(texte) { ok in
                            log("TEST_SIZE: \(n) octets → \(ok ? "accepté" : "refusé")")
                            usleep(400_000); suivant()
                        }
                    }
                }
                suivant()
            }
        }
        // Création des activités manquantes puis synchronisation.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_ACTIVITES"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                Task { @MainActor in
                    let m = self.modele
                    self.telecommande.rafraichir()
                    m.dedoublonner()
                    log("ACT: appareils = \(m.appareils.count) après dédoublonnage")
                    let noms = Set(m.activites.map(\.nom))
                    let recepteur = m.appareils.first { $0.nomAffiche.lowercased().contains("récepteur") }
                    let tv = m.appareils.first { $0.nomAffiche.lowercased().contains("tv") }
                    let apple = m.appareils.first { $0.nomAffiche.lowercased().contains("apple") }
                    if !noms.contains("Vinyle"), let r = recepteur {
                        m.ajouterActivite(nom: "Vinyle", type: 4, appareilIDs: [r.id])
                        log("ACT: « Vinyle » créée")
                    }
                    if !noms.contains("Regarder Netflix"), let t = tv {
                        var ids = [t.id]
                        if let a = apple { ids.append(a.id) }
                        m.ajouterActivite(nom: "Regarder Netflix", type: 12, appareilIDs: ids)
                        log("ACT: « Regarder Netflix » créée")
                    }
                    m.enregistrer()
                    log("ACT: activités = \(m.activites.map(\.nom))")

                    self.telecommande.synchroniser(
                        ressources: Repondeur.ressources(de: m.configurationAEnvoyer)) { rapport in
                        log("ACT: synchronisation -> \(rapport.replacingOccurrences(of: "\\n", with: " | "))")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                            self.telecommande.verifierEtats { resultat in
                                log("ACT: vérification -> \(resultat.replacingOccurrences(of: "\\n", with: " | "))")
                                NSApp.terminate(nil)
                            }
                        }
                    }
                }
            }
        }
        // Cycle demandé : enregistrer, supprimer un appareil, synchroniser,
        // vérifier par les etags, restaurer, revérifier.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_VERIF"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                Task { @MainActor in
                    let m = self.modele
                    self.telecommande.rafraichir()
                    log("VERIF 0) état de départ : \(m.appareils.count) appareils")
                    m.enregistrer()
                    log("VERIF 1) enregistré : \(m.statut)")

                    guard let supprime = m.appareils.last else { NSApp.terminate(nil); return }
                    m.supprimer(supprime)
                    log("VERIF 2) supprimé « \(supprime.nomAffiche) » → \(m.appareils.count) appareils")

                    let ressources = Repondeur.ressources(de: m.configurationAEnvoyer)
                    log("VERIF 3) synchronisation avec ETAGS NEUFS…")
                    self.telecommande.synchroniser(ressources: ressources) { rapport in
                        log("VERIF 3) \(rapport.replacingOccurrences(of: "\\n", with: " | "))")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                            log("VERIF 4) vérification de ce que détient la télécommande…")
                            self.telecommande.verifierEtats { resultat in
                                log("VERIF 4) \(resultat.replacingOccurrences(of: "\\n", with: " | "))")
                                // Restauration
                                m.appareils.append(supprime)
                                m.enregistrer()
                                log("VERIF 5) restauré « \(supprime.nomAffiche) » → \(m.appareils.count) appareils")
                                self.telecommande.synchroniser(ressources: ressources) { r2 in
                                    log("VERIF 5) \(r2.replacingOccurrences(of: "\\n", with: " | "))")
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                                        self.telecommande.verifierEtats { final in
                                            log("VERIF 6) \(final.replacingOccurrences(of: "\\n", with: " | "))")
                                            NSApp.terminate(nil)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        // Apprentissage infrarouge.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_IR"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.telecommande.rafraichir()
                log("TEST_IR: début de la capture (8 s) — appuyez sur une touche")
                self.telecommande.apprendreTouche(nom: "test") { rapport in
                    log("TEST_IR: \(rapport.replacingOccurrences(of: "\n", with: " | "))")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
                }
            }
        }
        // Réglage de l'horloge de la télécommande.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_HORLOGE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.telecommande.rafraichir()
                self.telecommande.reglerHorloge { rapport in
                    log("TEST_HORLOGE: \(rapport)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
                }
            }
        }
        // Export du lot pour le hub radio : les ressources que l'app sert en USB, avec
        // les etags servis, plus CapabilityList et AutomationConfig (Repondeur.lotPourHub).
        // HARMONY_EXPORT_LOT=/chemin/lot.json : écrit le fichier puis quitte.
        if let chemin = ProcessInfo.processInfo.environment["HARMONY_EXPORT_LOT"], !chemin.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                Task { @MainActor in
                    let lot = Repondeur.lotPourHub(de: self.modele.configurationAEnvoyer)
                    if let data = try? JSONSerialization.data(withJSONObject: lot, options: [.sortedKeys]) {
                        do {
                            try data.write(to: URL(fileURLWithPath: chemin))
                            log("EXPORT_LOT: \(data.count) octets -> \(chemin)")
                        } catch {
                            log("EXPORT_LOT: échec \(error.localizedDescription)")
                        }
                    } else {
                        log("EXPORT_LOT: configuration non sérialisable")
                    }
                    NSApp.terminate(nil)
                }
            }
        }
        // Synchronisation native : répondre aux demandes de la télécommande.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_SYNC"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.telecommande.rafraichir()
                let ressources = Repondeur.ressources(de: self.modele.configurationAEnvoyer)
                log("TEST_SYNC: \(ressources.count) ressource(s) locale(s)")
                self.telecommande.synchroniser(ressources: ressources) { rapport in
                    log("TEST_SYNC: \(rapport.replacingOccurrences(of: "\\n", with: " | "))")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
                }
            }
        }
        // Cycle de vérification : enregistrer, supprimer un appareil, écrire,
        // relire, restaurer, réécrire.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_CYCLE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                Task { @MainActor in
                    self.telecommande.rafraichir()
                    let m = self.modele
                    log("CYCLE 1) configuration chargée : \(m.appareils.count) appareils")
                    m.enregistrer()
                    log("CYCLE 2) enregistrement local : \(m.statut)")

                    guard let supprime = m.appareils.last else {
                        log("CYCLE: aucun appareil"); NSApp.terminate(nil); return
                    }
                    log("CYCLE 3) suppression de « \(supprime.nomAffiche) »")
                    m.supprimer(supprime)
                    log("CYCLE: reste \(m.appareils.count) appareils")

                    m.ecrireDansLaTelecommande(self.telecommande)
                    log("CYCLE 4) écriture lancée (après suppression)")

                    DispatchQueue.main.asyncAfter(deadline: .now() + 220) {
                        log("CYCLE 5) écriture terminée : \(m.statut)")
                        log("CYCLE 5) détail : \(m.journal.replacingOccurrences(of: "\\n", with: " | "))")
                        log("CYCLE 6) lecture de la télécommande pour vérification…")
                        self.telecommande.collecterDemandes(tours: 6) { reponses in
                            log("CYCLE 6) réponses lues : \(reponses.count)")
                            for r in reponses.prefix(3) {
                                log("CYCLE 6) \(r.prefix(160))")
                            }
                            // Restauration
                            log("CYCLE 7) restauration de « \(supprime.nomAffiche) »")
                            m.appareils.append(supprime)
                            m.enregistrer()
                            m.ecrireDansLaTelecommande(self.telecommande)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 220) {
                                log("CYCLE 8) réécriture : \(m.statut)")
                                log("CYCLE 8) détail : \(m.journal.replacingOccurrences(of: "\\n", with: " | "))")
                                NSApp.terminate(nil)
                            }
                        }
                    }
                }
            }
        }
        // Test d'écriture d'une configuration complète.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_WRITE_CONF"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.telecommande.rafraichir()
                let captures = Modele.captures
                guard let fichier = captures.last,
                      let contenu = try? String(contentsOf: fichier, encoding: .utf8) else {
                    log("TEST_WRITE_CONF: aucune capture"); NSApp.terminate(nil); return
                }
                _ = contenu
                // Modification faite dans l'application, puis écrite.
                if !self.modele.activites.isEmpty {
                    self.modele.renommerActivite(0, "Essai harmonie native")
                    log("TEST_WRITE_CONF: activité 1 renommée par l'application")
                }
                self.modele.ecrireDansLaTelecommande(self.telecommande)
                DispatchQueue.main.asyncAfter(deadline: .now() + 200) {
                    log("TEST_WRITE_CONF: statut = \(self.modele.statut)")
                    log("TEST_WRITE_CONF: \(self.modele.journal)")
                    NSApp.terminate(nil)
                }
            }
        }
        // Test du dialogue proxy : demande d'une ressource à la télécommande.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_PROXY"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.telecommande.rafraichir()
                self.telecommande.collecterDemandes(tours: 10) { resultat in
                    log("TEST_SYNC: \(resultat.count) réponse(s) collectée(s)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
                }
            }
        }
        // Vérification de la lecture par la couche USB de l'application.
        if ProcessInfo.processInfo.environment["HARMONY_TEST_READ"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.telecommande.rafraichir()
                log("TEST_READ: présente = \(self.telecommande.presente)")
                self.telecommande.lireEtat { texte in
                    log("TEST_READ: résultat = \(texte.prefix(300))")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
                }
            }
        }
        // Vérification automatique du chemin d'écriture (usage : test).
        if ProcessInfo.processInfo.environment["HARMONY_TEST_WRITE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.telecommande.rafraichir()
                log("TEST: télécommande présente = \(self.telecommande.presente)")
                self.modele.ecrireDansLaTelecommande(self.telecommande)
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                    log("TEST: statut = \(self.modele.statut) | \(self.modele.journal.prefix(120))")
                    NSApp.terminate(nil)
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        log("Harmony Full démarré — configuration locale : \(Modele.fichier.path)")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func installerMenu() {
        let principal = NSMenu()
        let app = NSMenuItem()
        principal.addItem(app)
        let menuApp = NSMenu()
        menuApp.addItem(withTitle: "À propos de Harmony Full",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        menuApp.addItem(.separator())
        menuApp.addItem(withTitle: "Quitter Harmony Full",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = menuApp

        let fichier = NSMenuItem()
        principal.addItem(fichier)
        let menuFichier = NSMenu(title: "Fichier")
        menuFichier.addItem(withTitle: "Enregistrer la configuration",
                            action: #selector(enregistrerAction), keyEquivalent: "s")
        let sous = NSMenuItem(title: "Enregistrer sous…",
                              action: #selector(enregistrerSousAction), keyEquivalent: "S")
        sous.keyEquivalentModifierMask = [.command, .shift]
        menuFichier.addItem(sous)
        menuFichier.addItem(.separator())
        menuFichier.addItem(withTitle: "Ouvrir le dossier de configuration",
                            action: #selector(ouvrirDossier), keyEquivalent: "o")
        menuFichier.items.forEach { $0.target = self }
        fichier.submenu = menuFichier

        NSApp.mainMenu = principal
    }

    @objc private func enregistrerAction() { modele.enregistrer() }

    @objc private func enregistrerSousAction() {
        let panneau = NSSavePanel()
        panneau.nameFieldStringValue = "configuration-harmony.json"
        if panneau.runModal() == .OK, let url = panneau.url {
            modele.exporterVers(url)
        }
    }

    @objc private func ouvrirDossier() {
        NSWorkspace.shared.activateFileViewerSelecting([Modele.fichier])
    }
}

// MARK: - Journal

func log(_ message: String) {
    let dossier = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs")
    let fichier = dossier.appendingPathComponent("HarmonyFull.log")
    let horodatage = ISO8601DateFormatter().string(from: Date())
    let ligne = "[\(horodatage)] \(message)\n"
    if let handle = try? FileHandle(forWritingTo: fichier) {
        handle.seekToEndOfFile()
        handle.write(Data(ligne.utf8))
        try? handle.close()
    } else {
        try? ligne.write(to: fichier, atomically: true, encoding: .utf8)
    }
}

// MARK: - Point d'entrée

let application = NSApplication.shared
MainActor.assumeIsolated {
    let delegue = AppDelegateFull()
    application.delegate = delegue
    application.setActivationPolicy(.regular)
}
application.run()
