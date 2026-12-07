import Cocoa
import WebKit

// Avant tout accès aux données (journal compris) : reprise de celles de l'ancien nom
// (Harmony Native), session Logitech de WebKit comprise.
let migration = Harmonie.migrer(Harmonie.natif)

// MARK: - Journalisation

let logPath = Harmonie.journal(Harmonie.natif.journal).path
let logQueue = DispatchQueue(label: "log", qos: .utility)
private let df: DateFormatter = {
    let d = DateFormatter()
    d.dateFormat = "HH:mm:ss.SSS"
    return d
}()

/// Journal : un seul descripteur gardé ouvert (l'ancienne version rouvrait et
/// refermait le fichier à chaque ligne), rotation au-delà de 5 Mo.
enum Journal {
    static var handle: FileHandle?
    static let tailleMax: UInt64 = 5 * 1024 * 1024

    static func ouvrir() -> FileHandle? {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: logPath),
           let taille = attrs[.size] as? UInt64, taille > tailleMax {
            let ancien = logPath + ".1"
            try? fm.removeItem(atPath: ancien)
            try? fm.moveItem(atPath: logPath, toPath: ancien)
        }
        if !fm.fileExists(atPath: logPath) {
            fm.createFile(atPath: logPath, contents: nil)
        }
        guard let fh = FileHandle(forWritingAtPath: logPath) else { return nil }
        _ = try? fh.seekToEnd()
        return fh
    }
}

func log(_ message: String) {
    let maintenant = Date()
    logQueue.async {
        let ligne = "[\(df.string(from: maintenant))] \(message)\n"
        if Journal.handle == nil { Journal.handle = Journal.ouvrir() }
        guard let fh = Journal.handle, let data = ligne.data(using: .utf8) else { return }
        do { try fh.write(contentsOf: data) }
        catch { Journal.handle = nil }   // fichier supprimé : on rouvrira
    }
}

// MARK: - Application

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    let hid = HarmonyHID()
    var bridge: Bridge!

    static let setupURL = "https://sl.dhg.myharmony.com/desktop/2/production"
    static let clientVersion = "1.0.303"

    func applicationDidFinishLaunching(_ notification: Notification) {
        log("=== démarrage Harmonie natif (arm64, sans Rosetta) ===")
        for m in migration { log("migration du nom : \(m)") }

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let ucc = WKUserContentController()
        config.userContentController = ucc
        ucc.addUserScript(WKUserScript(source: Bridge.essentialScript,
                                       injectionTime: .atDocumentStart,
                                       forMainFrameOnly: true))
        // Sondes de diagnostic : uniquement sur demande explicite (HARMONIE_TRACE=1).
        // Injectées en permanence, elles faisaient échouer la page
        // (« Callback was already called ») et empêchaient la synchro.
        let trace = Harmonie.env("TRACE") == "1"
        if trace {
            log("mode diagnostic actif (HARMONIE_TRACE=1)")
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
        let clearWebData = Harmonie.env("CLEAR_DATA") == "1"
        if clearWebData {
            let store = WKWebsiteDataStore.default()
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                log("données de site effacées")
            }
        }

        bridge = Bridge(hid: hid, webView: webView)
        installerMenu()

        // Canal de pilotage par fichier : sondé deux fois par seconde, donc
        // réservé au diagnostic (HARMONIE_CONTROL=1).
        if Harmonie.env("CONTROL") == "1" {
            bridge.startControlChannel()
        }
        NotificationCenter.default.addObserver(forName: Notification.Name("HarmonieSauvegardeDemandee"),
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.backupRemote() }
        }

        hid.onDevicesChanged = { [weak self] summary in
            self?.window.title = "Harmonie natif (arm64) — \(summary)"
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
        window.title = "Harmonie natif (arm64)"
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Le client officiel ajoute ce suffixe à l'User-Agent : la page s'en sert
        // pour détecter l'app de bureau.
        webView.evaluateJavaScript("navigator.userAgent") { ua, _ in
            let base = (ua as? String) ?? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)"
            self.webView.customUserAgent = "\(base) MHDesktopClient/\(Self.clientVersion)"
            log("User-Agent = \(self.webView.customUserAgent ?? "")")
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
        appMenu.addItem(withTitle: "Quitter Harmonie natif", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
