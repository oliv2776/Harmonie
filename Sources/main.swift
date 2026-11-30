import Cocoa
import WebKit

// MARK: - Journalisation

let logPath = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/HarmonyNative.log").path
let logQueue = DispatchQueue(label: "log")
private let df: DateFormatter = {
    let d = DateFormatter()
    d.dateFormat = "HH:mm:ss.SSS"
    return d
}()

/// Journal **tamponné**. La version précédente ouvrait, écrivait puis refermait
/// le fichier à CHAQUE ligne : sur une synchronisation (des dizaines de milliers
/// de lignes) cela représentait autant d'ouvertures de fichiers sérialisées, et
/// ralentissait tout le dialogue USB. On garde désormais un descripteur ouvert
/// et on vide le tampon par lots.
private let logHandle: FileHandle? = {
    // Ne JAMAIS tronquer : on ouvre en écriture et on se place à la fin.
    if !FileManager.default.fileExists(atPath: logPath) {
        FileManager.default.createFile(atPath: logPath, contents: nil)
    }
    let h = FileHandle(forWritingAtPath: logPath)
    h?.seekToEndOfFile()
    return h
}()
private var logBuffer = ""
private var logPending = 0
private let logBufferMax = 64
private var logFlushTimer: DispatchSourceTimer?

private func flushLog() {
    // Appelé depuis logQueue.
    guard !logBuffer.isEmpty, let h = logHandle else { return }
    let data = logBuffer.data(using: .utf8) ?? Data()
    logBuffer = ""
    logPending = 0
    try? h.write(contentsOf: data)
}

private func ensureFlushTimer() {
    guard logFlushTimer == nil else { return }
    let t = DispatchSource.makeTimerSource(queue: logQueue)
    t.schedule(deadline: .now() + 0.3, repeating: 0.3)
    t.setEventHandler { flushLog() }
    t.resume()
    logFlushTimer = t
}

func log(_ message: String) {
    let line = "[\(df.string(from: Date()))] \(message)\n"
    logQueue.async {
        logBuffer += line
        logPending += 1
        if logPending >= logBufferMax { flushLog() } else { ensureFlushTimer() }
    }
}

// MARK: - Application

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    let hid = HarmonyHID()
    var bridge: Bridge!
    /// Mode local : fenêtre native qui n'ouvre aucune page et ne contacte
    /// aucun serveur Logitech.
    private var appLocale: LocalApp?

    static let setupURL = "https://sl.dhg.myharmony.com/desktop/2/production"
    static let clientVersion = "1.0.303"

    func applicationDidFinishLaunching(_ notification: Notification) {
        log("=== démarrage HarmonyNative (arm64, sans Rosetta) ===")

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        // Schéma local : la coquille de l'interface est servie depuis le disque.
        config.setURLSchemeHandler(OfflineSchemeHandler(), forURLScheme: OfflineAssets.schema)
        let ucc = WKUserContentController()
        config.userContentController = ucc
        ucc.addUserScript(WKUserScript(source: Bridge.essentialScript,
                                       injectionTime: .atDocumentStart,
                                       forMainFrameOnly: true))
        // Sondes de diagnostic : uniquement sur demande explicite (HARMONY_TRACE=1).
        // Injectées en permanence, elles faisaient échouer la page
        // (« Callback was already called ») et empêchaient la synchro.
        // En mode local, toutes les requêtes de la page passent par le schéma
        // local : c'est ce qui rend l'interface utilisable sans Logitech.
        if ProcessInfo.processInfo.environment["HARMONY_LOCAL"] == "1" {
            ucc.addUserScript(WKUserScript(source: OfflineAssets.scriptRoutage,
                                           injectionTime: .atDocumentStart,
                                           forMainFrameOnly: true))
        }
        let trace = ProcessInfo.processInfo.environment["HARMONY_TRACE"] == "1"
        if trace {
            log("mode diagnostic actif (HARMONY_TRACE=1)")
            ucc.addUserScript(WKUserScript(source: Bridge.diagnosticScript,
                                           injectionTime: .atDocumentStart,
                                           forMainFrameOnly: true))
        }

        webView = WKWebView(frame: .zero, configuration: config)
        if #available(macOS 13.3, *) { webView.isInspectable = true }

        // Premier lancement : on efface cookies et stockage local, sinon un
        // jeton restauré d'une session précédente provoque une erreur au
        // démarrage (InitiateLogin en 400 → E1400).
        // En développement, on efface les données de site à chaque lancement
        // pour repartir d'une session propre (aucun jeton résiduel).
        let clearWebData = ProcessInfo.processInfo.environment["HARMONY_CLEAR_DATA"] == "1"
        if clearWebData {
            let store = WKWebsiteDataStore.default()
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                log("données de site effacées")
            }
        }

        bridge = Bridge(hid: hid, webView: webView)
        installerMenu()

        bridge.startControlChannel()
        NotificationCenter.default.addObserver(forName: Notification.Name("HarmonyBackupRequested"),
                                               object: nil, queue: .main) { [weak self] _ in
            self?.backupRemote()
        }

        hid.onDevicesChanged = { [weak self] summary in
            self?.window.title = "Harmony (natif arm64) — \(summary)"
        }
        hid.onDeviceReady = { [weak self] in
            guard let self else { return }
            log("télécommande prête → en attente du chargement de la configuration")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.bridge?.triggerLoginWithRemote()
            }
        }
        webView.uiDelegate = bridge
        webView.navigationDelegate = bridge
        ucc.add(bridge, name: "jsHandler")

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = "Harmony (natif arm64)"
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Le client officiel ajoute ce suffixe à l'User-Agent : la page s'en sert
        // pour détecter l'app de bureau.
        webView.evaluateJavaScript("navigator.userAgent") { ua, _ in
            let base = (ua as? String) ?? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)"
            // Le suffixe applicatif est NÉCESSAIRE : sans lui, la page affiche
            // « version obsolète de Harmony Desktop » et bloque tout.
            self.webView.customUserAgent = "\(base) MHDesktopClient/\(Self.clientVersion)"
            log("User-Agent = \(self.webView.customUserAgent ?? "")")
            // Mode local : on n'ouvre AUCUNE page et on ne contacte aucun
            // serveur Logitech. Seule la fenêtre native est affichée.
            if ProcessInfo.processInfo.environment["HARMONY_LOCAL"] == "1" {
                log("mode local : interface Logitech servie depuis le disque")
                // L'interface web locale (coquille mise en cache) n'est pas
                // encore fiable : on ouvre l'éditeur natif, stable.
                self.window?.orderOut(nil)
                self.ouvrirModeLocal()
                return
            }
            self.webView.load(URLRequest(url: URL(string: Self.setupURL)!))
        }
    }

    /// Menu minimal : recharger la page, relancer la connexion par la
    /// télécommande, ouvrir le journal.
    private func installerMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "À propos", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quitter Harmony Native", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let actionsItem = NSMenuItem()
        mainMenu.addItem(actionsItem)
        let actionsMenu = NSMenu(title: "Session")
        actionsMenu.addItem(withTitle: "Recharger la page", action: #selector(reloadPage), keyEquivalent: "r")
        actionsMenu.addItem(withTitle: "Connexion par la télécommande", action: #selector(loginWithRemote), keyEquivalent: "t")
        actionsMenu.addItem(.separator())
        actionsMenu.addItem(withTitle: "Ouvrir le journal", action: #selector(openLog), keyEquivalent: "l")
        actionsMenu.addItem(.separator())
        actionsMenu.addItem(withTitle: "Sauvegarder la configuration de la télécommande", action: #selector(backupRemote), keyEquivalent: "s")
        actionsMenu.addItem(withTitle: "Réarmer la télécommande (débranchement logiciel)", action: #selector(reArm), keyEquivalent: "d")
        actionsMenu.addItem(.separator())
        actionsMenu.addItem(withTitle: "Mode local (hors ligne, sans Logitech)", action: #selector(ouvrirModeLocal), keyEquivalent: "L")
        actionsItem.submenu = actionsMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func reloadPage() {
        log("rechargement de la page demandé")
        webView?.reload()
    }

    @objc private func loginWithRemote() {
        bridge?.triggerLoginWithRemote()
    }

    /// Sauvegarde locale : lit les fichiers d'état de la télécommande et les
    /// archive horodatés. C'est la première brique d'une configuration locale
    /// (aucune donnée n'est écrite sur la télécommande).
    @objc private func backupRemote() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            log("sauvegarde impossible : aucune télécommande disponible")
            return
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = Bridge.controlDir.appendingPathComponent("sauvegardes/\(stamp)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let paths = ["/sys/sysinfo", "/sys/hlapi"]
        log("sauvegarde de la configuration vers \(dir.path)")
        for path in paths {
            hid.readRemoteFile(deviceId: deviceId, path: path) { data in
                guard let data, !data.isEmpty else {
                    log("  \(path) : rien à sauvegarder")
                    return
                }
                let name = path.replacingOccurrences(of: "/", with: "_")
                let file = dir.appendingPathComponent(name)
                try? data.write(to: file)
                log("  \(path) : \(data.count) octets sauvegardés")
            }
        }
    }

    /// Réarmement explicite : équivalent logiciel d'un débranchement, à utiliser
    /// quand la télécommande est réellement muette (pas pendant une synchro).
    /// Prépare la coquille de l'interface : télécharge la page réelle une fois
    /// (si le réseau est disponible) et l'écrit comme `index.html` local.
    private func preparerInterfaceLocale(completion: @escaping (Bool) -> Void) {
        if OfflineAssets.estPrepare {
            log("mode local : interface déjà en cache")
            completion(true); return
        }
        guard let url = URL(string: OfflineAssets.urlApplication) else {
            completion(false); return
        }
        log("mode local : téléchargement de la coquille")
        URLSession.shared.dataTask(with: url) { data, _, erreur in
            guard let data, let html = String(data: data, encoding: .utf8) else {
                log("mode local : coquille indisponible (\(erreur?.localizedDescription ?? "vide"))")
                completion(false); return
            }
            try? FileManager.default.createDirectory(at: OfflineAssets.dossier,
                                                     withIntermediateDirectories: true)
            // On réécrit les URL absolues vers le schéma local.
            let adapte = OfflineAssets.reecrire(html, base: url)
            try? adapte.write(to: OfflineAssets.dossier.appendingPathComponent("index.html"),
                              atomically: true, encoding: .utf8)
            log("mode local : coquille écrite (\(html.count) caractères)")
            completion(true)
        }.resume()
    }

    /// Ouvre la fenêtre locale : aucune page web, aucun serveur.
    @objc private func ouvrirModeLocal() {
        if appLocale == nil {
            appLocale = LocalApp(hid: hid)
        }
        log("ouverture du mode local (hors ligne)")
        appLocale?.show()
    }

    @objc private func reArm() {
        log("réarmement demandé par l'utilisateur")
        hid.reArmDevice()
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: logPath))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// macOS remet ici les URL ouvertes par le navigateur, notamment le retour
    /// d'authentification `com.logitech.harmony://lidsoauth?code=…`.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            log("URL reçue du système: \(url.absoluteString.prefix(160))")
            bridge?.handleOAuthCallback(url)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        hid.shutdown()
        log("=== arrêt ===")
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
