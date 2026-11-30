import Cocoa
import WebKit

/// Pont JS ↔ natif : remplace la totalité de ce que font
/// `Harmony Desktop` + UsbDeviceFramework + SdeFramework.
///
/// La page appelle `prompt(JSON)` avec une enveloppe :
///   { "type":"SJbridge", "funcName":"…", "data":{…} }
/// et attend une chaîne en retour.
final class Bridge: NSObject, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {

    private let hid: HarmonyHID
    private weak var webView: WKWebView?
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        return URLSession(configuration: cfg)
    }()

    init(hid: HarmonyHID, webView: WKWebView) {
        self.hid = hid
        self.webView = webView
        super.init()
    }

    /// Espion injecté dans la page : rend visible la vue JavaScript du protocole.
    /// Il n'intervient pas dans le fonctionnement, il ne fait que rapporter.
    /// Injections strictement indispensables : elles ne modifient que deux
    /// points précis, sans toucher au reste de la page.
    ///
    ///  1. Le numéro de série lu nativement est replacé dans l'unité avant que
    ///     la page ne s'en serve pour retrouver le compte associé.
    ///  2. La journalisation analytique, qui lève une exception dans notre
    ///     contexte (données de consentement absentes), est rendue non bloquante.
    ///
    /// Toutes les sondes de diagnostic sont dans `diagnosticScript`, activées
    /// uniquement avec `HARMONY_TRACE=1`. Elles étaient injectées en permanence
    /// et faisaient échouer la page (« Callback was already called »).
    static let essentialScript = """
    (function(){
      function send(o){ try{ window.webkit.messageHandlers.jsHandler.postMessage(o) }catch(e){} }

      (function patchRemoteCommunicator(){
        var RC;
        try { RC = require("desktopapplibs/remote-communicator"); } catch(e) { return setTimeout(patchRemoteCommunicator, 250); }
        if (!RC || !RC.prototype || !RC.prototype.unitInitialized) return setTimeout(patchRemoteCommunicator, 250);
        if (RC.prototype.__harmonyPatched) return;
        RC.prototype.__harmonyPatched = true;
        var original = RC.prototype.unitInitialized;
        RC.prototype.unitInitialized = function(unit){
          try {
            if (unit && !unit.guid && window.__harmonySerial) {
              unit.guid = window.__harmonySerial;
            }
          } catch(e) {}
          return original.apply(this, arguments);
        };
      })();

      (function patchAnalytics(){
        var app = window.app;
        if (!app || !app.userFlow) return setTimeout(patchAnalytics, 250);
        if (app.userFlow.__harmonyPatched) return;
        app.userFlow.__harmonyPatched = true;
        var original = app.userFlow.postAnalyticLog;
        if (typeof original === 'function') {
          app.userFlow.postAnalyticLog = function(){
            try { return original.apply(this, arguments); }
            catch(e) {}
          };
        }
      })();
    })();
    """

    static let diagnosticScript = """
    (function(){
      function send(o){ try{ window.webkit.messageHandlers.jsHandler.postMessage(o) }catch(e){} }
      function boot(){
        var c; try { c = require("desktopapplibs/ds/connector") } catch(e){ return setTimeout(boot, 250) }
        if (!c || !c.JSPerformOperation || c.__spied) return setTimeout(boot, 250)
        c.__spied = true;
        var op = c.JSPerformOperation;
        c.JSPerformOperation = function(deviceId, request, n, timeout, endPacket){
          // Journalisation des trames d'ouverture et d'écriture (diagnostic).
          try {
            var hex = String(request||"").toLowerCase();
            if (hex.indexOf("ff03") === 0 || hex.indexOf("ff01") === 0) {
              send({dbg:"FRAME", kind:(hex.indexOf("ff03")===0?"write-ack":"open"), hex:hex.slice(0,240)});
            }
          } catch(e) {}
          var r = op.apply(this, arguments);
          send({dbg:"JSPO", deviceId:deviceId, reqLen:(request||"").length,
                n:n, timeout:timeout, endPacket:endPacket,
                resp:(r||"").slice(0,128), respLen:(r||"").length,
                stack:(new Error()).stack.split("\\n").slice(2,5).join(" <- ")});
          return r;
        };
        var gd = c.JSGetRemote;
        c.JSGetRemote = function(){
          var r = gd.apply(this, arguments);
          send({dbg:"JSGET", resp:(r||"").slice(0,128)});
          return r;
        };
      }
      // Exceptions non interceptées : la page ne les journalise pas elle-même.
      try {
        window.addEventListener('error', function(e){
          send({dbg:"JSERR", msg:String(e.message||'').slice(0,200),
                where:String(e.filename||'').slice(-50)+':'+e.lineno+':'+e.colno,
                stack:((e.error&&e.error.stack)||'').slice(0,500)});
        });
        window.addEventListener('unhandledrejection', function(e){
          send({dbg:"JSREJ", msg:String((e.reason&&e.reason.message)||e.reason||'').slice(0,300)});
        });
      } catch(e) {}

      // Console de la page → journal natif : la page diagnostique elle-même
      // ses échecs de protocole (séquences, vérifications, parseurs).
      try {
        ['log','info','warn','error','debug','trace'].forEach(function(k){
          var orig = console[k];
          console[k] = function(){
            try {
              // La page joint une trace détaillée aux erreurs : on l'éclate
              // pour qu'elle ne soit pas tronquée.
              Array.prototype.slice.call(arguments).forEach(function(x){
                try {
                  if (x && typeof x === 'object' && Array.isArray(x.trace)) {
                    x.trace.forEach(function(t, i){
                      send({dbg:"TRACE", i:i, t:String(t).slice(0,240)});
                    });
                  }
                } catch(e) {}
              });
            } catch(e) {}
            try {
              var parts = Array.prototype.slice.call(arguments).map(function(x){
                try { return typeof x === 'object' ? JSON.stringify(x) : String(x); }
                catch(e) { return String(x); }
              });
              send({dbg:"CONSOLE", level:k, msg:parts.join(' ').slice(0,1800)});
            } catch(e) {}
            if (orig) return orig.apply(console, arguments);
          };
        });
      } catch(e) {}

      // Rapport des échecs réseau : c'est la cause des erreurs E1400.
      try {
        var XO = XMLHttpRequest.prototype.open, XS = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function(m, u){
          this.__url = u; this.__method = m; return XO.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function(body){
          var self = this;
          try { self.__body = typeof body === "string" ? body.slice(0, 400) : String(body); } catch(e) { self.__body = "?"; }
          this.addEventListener("loadend", function(){
            var u = String(self.__url);
            // Échecs : à surveiller en priorité (cause des E1400).
            if (self.status === 0 || self.status >= 400) {
              send({dbg:"XHR", method:self.__method, status:self.status, url:u.slice(0,220)});
            } else if (/svcs[.]myharmony[.]com/i.test(u)) {
              send({dbg:"AUTH", status:self.status, method:self.__method,
                    url:u.slice(0,150),
                    request:(self.__body||"").slice(0,300),
                    reply:(self.responseText||"").slice(0,240)});
            } else if (/DesktopServiceConfig[.]xml$/i.test(u)) {
              send({dbg:"CONFIG-READY", url:u.slice(0,220)});
            } else if (/template|dynamite|desktopservice|rom/i.test(u)) {
              // Succès intéressants : chargement des templates ROM du protocole.
              send({dbg:"XHR-OK", status:self.status, url:u.slice(0,220)});
            }
          });
          return XS.apply(this, arguments);
        };
      } catch(e) {}
      // Journalise les variables que la page extrait des réponses
      // (handle de fichier, taille, attributs d'unité…).
      (function patchSetActions(){
        var A;
        try { A = require("desktopapplibs/ds/actions"); } catch(e) { return setTimeout(patchSetActions, 250); }
        if (!A || !A.SetAction || !A.SetAction.prototype) return setTimeout(patchSetActions, 250);
        var proto = A.SetAction.prototype;
        if (proto.__harmonySetPatched) return;
        proto.__harmonySetPatched = true;
        var original = proto.doAction;
        proto.doAction = function(a){
          var r = original.apply(this, arguments);
          try { send({dbg:"SET", key:String(this.key), value:String(this.value).slice(0,60)}); } catch(e) {}
          return r;
        };
      })();

      // Le numéro de série lu nativement est réinjecté dans l'unité avant que
      // la page ne l'utilise pour rechercher le compte associé.
      (function patchRemoteCommunicator(){
        var RC;
        try { RC = require("desktopapplibs/remote-communicator"); } catch(e) { return setTimeout(patchRemoteCommunicator, 250); }
        if (!RC || !RC.prototype || !RC.prototype.unitInitialized) return setTimeout(patchRemoteCommunicator, 250);
        if (RC.prototype.__harmonyPatched) return;
        RC.prototype.__harmonyPatched = true;
        var original = RC.prototype.unitInitialized;
        RC.prototype.unitInitialized = function(unit){
          try {
            if (unit && !unit.guid && window.__harmonySerial) {
              unit.guid = window.__harmonySerial;
              send({dbg:"SERIAL", injected:window.__harmonySerial});
            }
          } catch(e) {}
          return original.apply(this, arguments);
        };
      })();

      // La journalisation analytique lève une exception dans notre contexte
      // (données de consentement absentes) et fait échouer toute la navigation.
      // On la rend non bloquante.
      (function patchAnalytics(){
        var app = window.app;
        if (!app || !app.userFlow) return setTimeout(patchAnalytics, 250);
        if (app.userFlow.__harmonyPatched) return;
        app.userFlow.__harmonyPatched = true;
        var original = app.userFlow.postAnalyticLog;
        if (typeof original === 'function') {
          app.userFlow.postAnalyticLog = function(){
            try { return original.apply(this, arguments); }
            catch(e) { send({dbg:"JSERR", msg:"postAnalyticLog neutralisé: "+String(e).slice(0,150)}); }
          };
        }
      })();

      boot();
    })();
    """

    // MARK: - prompt() → natif

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {

        guard let raw = prompt.data(using: .utf8),
              let env = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              let funcName = env["funcName"] as? String else {
            log("PROMPT non-JSON (\(prompt.count) car.) : \(prompt.prefix(160))")
            completionHandler(nil)
            return
        }

        let args = env["data"] as? [String: Any] ?? [:]

        // WebKit lève une exception — et tue l'application — si le gestionnaire
        // de réponse est appelé deux fois. Nos traitements étant asynchrones,
        // une double réponse était possible : c'est la cause des plantages
        // (SIGABRT) pendant les synchronisations. Ce verrou garantit une
        // réponse unique par requête.
        var dejaRepondu = false
        let verrou = NSLock()
        func repondre(_ valeur: String?) {
            verrou.lock()
            if dejaRepondu {
                verrou.unlock()
                log("→ double réponse ignorée (\(funcName))")
                return
            }
            dejaRepondu = true
            verrou.unlock()
            completionHandler(valeur)
        }

        switch funcName {
        case "getDevicesInfo":
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { repondre(nil) }
            let info = hid.devicesInfoString()
            log("→ getDevicesInfo = \(info.isEmpty ? "(aucun)" : info)")
            // Rappel immédiat : la page interroge très souvent cette fonction.
            DispatchQueue.main.async { repondre(info) }

        case "addUsbDevice":
            // La page demande l'ajout d'un périphérique par (vid, pid) et attend
            // en retour sa fiche, comme le fait Harmony Desktop. Rendre une
            // chaîne vide laissait la page sans unité : elle réclamait alors un
            // rebranchement à chaque fois.
            hid.addUsbDevice(vendorId: Self.int(args["vid"]), productId: Self.int(args["pid"]))
            let fiche = hid.devicesInfoString()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                repondre(fiche)
            }

        case "execute":
            // Filet de sécurité : WebKit lève une exception si le gestionnaire
            // n'est jamais appelé (appareil muet, opération abandonnée). On
            // garantit une réponse même dans ce cas.
            let delai = min(Double(max(Self.int(args["timeout"]), 1000)) / 1000.0 + 10, 130)
            DispatchQueue.main.asyncAfter(deadline: .now() + delai) { repondre(nil) }
            hid.performOperation(deviceId: Self.string(args["deviceId"]),
                                 requestHex: Self.string(args["request"]),
                                 responsePackets: Self.int(args["numberOfResponsePackets"]),
                                 endPacketHex: Self.string(args["endPacket"]),
                                 timeoutMs: Self.int(args["timeout"])) { result in
                repondre(result ?? "")
            }

        case "cancel":
            hid.cancel(deviceId: Self.string(args["deviceId"]))
            repondre("")

        case "proxy":
            proxy(args) { body in repondre(body) }

        default:
            log("PROMPT: fonction inconnue « \(funcName) » (\(env["type"] ?? "-"))")
            repondre(nil)
        }
    }

    // MARK: - proxy HTTP (contourne la politique CORS de la WebView)

    private func proxy(_ args: [String: Any], completion: @escaping (String?) -> Void) {
        guard let urlString = args["url"] as? String, let url = URL(string: urlString) else {
            log("proxy: URL invalide"); completion(nil); return
        }
        let payload = args["data"] as? [String: Any] ?? [:]
        var request = URLRequest(url: url)
        request.setValue("MHDesktopClient/1.0.303", forHTTPHeaderField: "X-Harmony-Client")

        if let method = payload["method"] as? String, method.uppercased() == "POST" {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body = payload["body"] ?? payload["data"] ?? [:]
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        log("proxy → \(request.httpMethod ?? "GET") \(url.absoluteString.prefix(140))")
        session.dataTask(with: request) { data, response, error in
            if let error {
                log("proxy erreur: \(error.localizedDescription)")
                completion(nil); return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            log("proxy ← \(code) \(text.count) car.")
            completion(text)
        }.resume()
    }

    // MARK: - Canal jsHandler (redirections / exit:// / command://)

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        let body = message.body
        if let data = try? JSONSerialization.data(withJSONObject: body),
           let text = String(data: data, encoding: .utf8) {
            log("jsHandler ← \(text.prefix(700))")
        } else {
            log("jsHandler ← \(body)")
        }

        if let dict = body as? [String: Any], let dbg = dict["dbg"] as? String {
            if dbg == "CONFIG-READY" {
                configReady = true
                log("configuration du service de bureau chargée → prêt à connecter")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.triggerLoginWithRemote()
                }
            }
        }
    }

    // MARK: - Navigation : schémas propriétaires

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow); return
        }

        switch scheme {
        case "http", "https", "about", "file", "blob", "data":
            decisionHandler(.allow)

        case "redirect":
            // `app.redirect()` préfixe les liens externes de « redirect: » :
            // le client de bureau doit les ouvrir dans le navigateur système.
            var target = url.absoluteString
            if let range = target.range(of: "redirect:") { target.removeSubrange(range) }
            log("lien externe → navigateur: \(target.prefix(140))")
            if let external = URL(string: target) { NSWorkspace.shared.open(external) }
            decisionHandler(.cancel)

        case "com.logitech.harmony", "harmony":
            handleOAuthCallback(url)
            decisionHandler(.cancel)

        case "exit":
            let code = url.absoluteString
            log("la page demande la fin de session: \(code.prefix(120))")
            decisionHandler(.cancel)

        default:
            // command://show_browser et autres commandes internes.
            log("navigation interne ignorée: \(url.absoluteString.prefix(140))")
            decisionHandler(.cancel)
        }
    }

    /// Referme la vue d'erreur (`#btnRetry` → `onRetry` → `popPage()`).
    func dismissErrorPage() {
        let script = "(function(){var b=document.getElementById('btnRetry');if(b){b.click();return 'retry'}var x=document.getElementById('btnExit');if(x){x.click();return 'exit'}return 'none'})()"
        webView?.evaluateJavaScript(script) { result, _ in
            log("vue d'erreur refermée: \(result ?? "?")")
        }
    }

    // MARK: - Connexion par la télécommande

    /// La page affiche un lien « Connexion à l'aide de la télécommande »
    /// (`#loginWithRemoteLink`). Le client de bureau doit engager cette voie ;
    /// on déclenche le même gestionnaire que le clic de l'utilisateur.
    private var loginAttempts = 0
    private var configReady = false
    private var nudgeInFlight = false

    /// Réessaie jusqu'à ce que la vue de connexion soit rendue : au démarrage
    /// la page n'a pas encore construit son DOM.
    func triggerLoginWithRemote(retry: Bool = true) {
        // La page doit avoir fini de charger sa configuration de service :
        // cliquer avant provoque une erreur fatale côté page.
        guard configReady || !retry else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.triggerLoginWithRemote(retry: true)
            }
            return
        }
        if loginAttempts > 30 { return }
        loginAttempts += 1
        let script = """
        (function(){
          var el = document.getElementById('loginWithRemoteLink');
          if (el) { el.click(); return 'clicked'; }
          var alt = document.querySelector('[id*=loginWithRemote], [id*=LoginWithRemote]');
          if (alt) { alt.click(); return 'clicked-alt'; }
          return 'absent';
        })()
        """
        webView?.evaluateJavaScript(script) { [weak self] result, error in
            guard let self else { return }
            if let error {
                log("connexion par télécommande: erreur \(error.localizedDescription)")
            } else if let outcome = result as? String, outcome.hasPrefix("clicked") {
                log("connexion par télécommande: déclenchée (\(outcome))")
            } else if retry {
                log("connexion par télécommande: lien absent, nouvelle tentative")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    self.triggerLoginWithRemote(retry: true)
                }
            }
        }
    }

    // MARK: - Retour d'authentification Logitech (OAuth par navigateur)

    /// Le navigateur revient sur `com.logitech.harmony://lidsoauth?code=…`.
    /// La page attend alors `lidsCallback('code:<code>,<langue>')`.
    func handleOAuthCallback(_ url: URL) {
        log("retour OAuth: \(url.absoluteString.prefix(160))")
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let code = components.queryItems?.first(where: { $0.name == "code" })?.value
        guard let code, !code.isEmpty else {
            log("retour OAuth sans code")
            return
        }
        let language = Locale.current.language.languageCode?.identifier ?? "en-US"
        let script = "if (window.lidsCallback) { lidsCallback('code:\(code),\(language)'); }"
        log("injection lidsCallback (code de \(code.count) car.)")
        webView?.evaluateJavaScript(script) { _, error in
            if let error { log("lidsCallback: erreur \(error.localizedDescription)") }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        log("page chargée: \(webView.url?.absoluteString ?? "-")")
        startProbes()
        publishSerial()

        // Au démarrage, la page affiche son écran « connectez votre
        // télécommande » et attend un événement de branchement : sans cela elle
        // y restait jusqu'à une minute avant d'atteindre la galerie. On simule
        // donc un bref débranchement peu après le chargement, ce qui déclenche
        // immédiatement l'initialisation de l'unité.
        // Relance au démarrage DÉSACTIVÉE : elle masquait la télécommande et
        // faisait osciller la page entre galerie et écran de connexion.
        // L'unité s'initialise désormais correctement sans cela.
    }

    /// Rend le numéro de série disponible pour le script espion.
    private func publishSerial() {
        guard let serial = UserDefaults.standard.string(forKey: "deviceSerial") else { return }
        let escaped = serial.replacingOccurrences(of: "\\", with: "\\\\")
                          .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "window.__harmonySerial = \"\(escaped)\""
        webView?.evaluateJavaScript(script) { _, error in
            if let error {
                log("publication du série: erreur \(error.localizedDescription)")
            } else {
                log("numéro de série publié dans la page: \(serial)")
            }
        }
    }

    // MARK: - Canal de pilotage local (diagnostic / automatisation)

    /// Répertoire d'échange avec l'extérieur.
    static let controlDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HarmonyNative")

    /// Surveille `command.js` : si le fichier change, son contenu est évalué
    /// dans la page et le résultat écrit dans `command.out`.
    /// Permet de piloter l'interface pas à pas et de vérifier chaque écran.
    func startControlChannel() {
        try? FileManager.default.createDirectory(at: Self.controlDir, withIntermediateDirectories: true)
        var lastDate: Date? = nil
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            let file = Self.controlDir.appendingPathComponent("command.js")
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let date = attrs[.modificationDate] as? Date else { return }
            if let last = lastDate, date <= last { return }
            lastDate = date
            guard let script = try? String(contentsOf: file, encoding: .utf8) else { return }
            if script.trimmingCharacters(in: .whitespacesAndNewlines) == "__sauvegarde__" {
                // Déclencheur de test pour l'action « Sauvegarder la configuration ».
                NotificationCenter.default.post(name: Notification.Name("HarmonyBackupRequested"), object: nil)
                try? "sauvegarde demandée".write(to: Self.controlDir.appendingPathComponent("command.out"),
                                                 atomically: true, encoding: .utf8)
                return
            }
            log("canal de pilotage: exécution d'un script (\(script.count) car.)")
            self?.webView?.evaluateJavaScript(script) { result, error in
                let out = Self.controlDir.appendingPathComponent("command.out")
                let text: String
                if let error { text = "ERROR: \(error.localizedDescription)" }
                else { text = String(describing: result ?? "nil") }
                try? text.write(to: out, atomically: true, encoding: .utf8)
            }
            // Capture d'écran simultanée pour vérification.
            self?.snapshotScreen()
        }
    }

    /// Écrit le texte visible de la page dans `screen.txt`.
    func snapshotScreen() {
        let js = "(function(){try{return JSON.stringify({url:location.href,text:(document.body&&document.body.innerText||'').replace(/\\s+/g,' ').slice(0,1500)})}catch(e){return String(e)}})()"
        webView?.evaluateJavaScript(js) { result, _ in
            let out = Self.controlDir.appendingPathComponent("screen.txt")
            try? String(describing: result ?? "").write(to: out, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Sonde d'état (diagnostic)

    private var probeTimer: Timer?

    func startProbes() {
        guard probeTimer == nil else { return }
        // Toutes les 25 s suffit : chaque sonde évalue du JavaScript dans la
        // page et vient s'intercaler dans le dialogue USB pendant une synchro.
        probeTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            self?.probe()
        }
    }

    private func probe() {
        // Signale les ressources nouvellement chargées (scripts, fragments) :
        // permet de repérer un module récupéré au moment de la synchronisation.
        let seen = "window.__harmonySeen = window.__harmonySeen || {};"
        let js = "(function(){try{"
            + seen
            + "var fresh=[];performance.getEntriesByType('resource').forEach(function(r){"
            + "if(!window.__harmonySeen[r.name]){window.__harmonySeen[r.name]=1;fresh.push(r.name);}});"
            + "if(fresh.length){try{window.webkit.messageHandlers.jsHandler.postMessage({dbg:'NEWRES',urls:fresh.slice(0,8)});}catch(e){}}"
            + "return JSON.stringify({url:location.href,text:(document.body&&document.body.innerText||'').replace(/\\s+/g,' ').slice(0,320)})"
            + "}catch(e){return 'ERR '+e}})()"
        webView?.evaluateJavaScript(js) { [weak self] result, error in
            if let s = result as? String {
                log("PROBE \(s)")
                // La page bascule sur une vue d'erreur quand la connexion
                // automatique échoue : on la referme pour revenir à l'écran
                // de connexion, où l'utilisateur peut saisir ses identifiants.
                if s.contains("ERREUR") || s.contains("ERROR") {
                    self?.dismissErrorPage()
                }
                // La page attend un « unité initialisée » pour reprendre la
                // synchro. Si elle est bloquée sur l'écran de reconnexion alors
                // que la télécommande est présente, on simule un bref
                // débranchement pour déclencher cet événement.
                // La page attend un « unité initialisée » pour reprendre la
                // synchro après un redémarrage. Si elle reste bloquée sur son
                // écran de reconnexion alors que la télécommande est présente,
                // on simule un bref débranchement pour déclencher cet événement.
                // Les réénumérations automatiques étant désormais désactivées,
                // cette relance ne se dispute plus avec elles.
                // La page affiche plusieurs variantes du même écran d'attente.
                let attenteBranchement = s.contains("RECONNECT")
                    || s.contains("Connect your Harmony remote")
                    || s.contains("Connectez votre télécommande")
                if false && attenteBranchement && !(self?.nudgeInFlight ?? false) {
                    self?.nudgeInFlight = true
                    self?.hid.nudgeReconnect()
                    // Le blocage doit couvrir les 13 s d'absence simulée,
                    // sinon une seconde relance partirait pendant la première.
                    // Une seule relance toutes les 45 s : enchaîner les
                    // simulations renvoyait la page à l'écran de connexion.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
                        self?.nudgeInFlight = false
                    }
                }
            } else if let error {
                log("PROBE erreur: \(error.localizedDescription)")
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        log("échec navigation: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        log("échec navigation provisoire: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        log("alert JS: \(message.prefix(200))")
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        log("confirm JS: \(message.prefix(200))")
        completionHandler(true)
    }

    // MARK: - Utilitaires

    private static func int(_ value: Any?) -> Int {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) ?? 0 }
        return 0
    }

    private static func string(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }
}
