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
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable,
                        .fullSizeContentView],
            backing: .buffered, defer: false)
        fenetre.title = "Harmony Full"
        fenetre.titlebarAppearsTransparent = true
        fenetre.titleVisibility = .hidden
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
