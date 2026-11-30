import Foundation
import WebKit

/// Rend l'interface de Harmony Desktop disponible **hors ligne**, en local.
///
/// Principe :
///   1. la page et ses ressources sont demandées au schéma `harmonyasset://` ;
///   2. ce schéma lit le fichier sur disque s'il est déjà en cache ;
///   3. sinon il va le chercher en ligne **une fois**, le conserve, puis le sert ;
///   4. hors ligne, tout vient du cache : l'interface s'affiche sans Logitech.
///
/// Les requêtes d'API (lecture) sont mises en cache de la même façon ; les
/// écritures sont transmises quand le réseau est là, et refusées proprement
/// sinon.
enum OfflineAssets {

    static let schema = "harmonyasset"

    /// Page d'entrée servie à la WebView.
    static let pageEntree = "\(schema)://app/index.html"

    /// Page réelle de l'application (celle que la redirection finit par charger).
    static let urlApplication = "https://sl.dhg.myharmony.com/desktop/2/production"
        + "/_en.desktop-app.html"
        + "?discoveryUrl=https://svcs.myharmony.com/Discovery/Discovery.svc"
        + "&susChannel=Production"

    static var dossier: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/site")
    }

    static var estPrepare: Bool {
        FileManager.default.fileExists(atPath: dossier.appendingPathComponent("index.html").path)
    }

    /// Réécrit les URL absolues du HTML vers le schéma local.
    static func reecrire(_ html: String, base: URL) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "https?://([a-z0-9.-]+)(/[^\"')\\s]*)",
            options: [.caseInsensitive]) else { return html }
        var resultat = html
        let plage = NSRange(html.startIndex..., in: html)
        for m in regex.matches(in: html, range: plage).reversed() {
            guard let rHote = Range(m.range(at: 1), in: html),
                  let rChemin = Range(m.range(at: 2), in: html),
                  let rTout = Range(m.range, in: resultat) else { continue }
            resultat.replaceSubrange(rTout,
                with: "\(schema)://\(html[rHote])\(html[rChemin])")
        }
        return resultat
    }

    /// Script injecté : route **toutes** les requêtes de la page vers le schéma
    /// local, et les journalise pour que l'on sache quoi servir.
    static let scriptRoutage = """
    (function(){
      var S = "harmonyasset://";
      function signaler(url, methode) {
        try { window.webkit.messageHandlers.jsHandler.postMessage(
              {dbg:"REQ", m:methode||"GET", url:String(url).slice(0,200)}); } catch(e) {}
      }
      function reecrire(u) {
        if (typeof u !== "string") return u;
        if (u.indexOf("http://") !== 0 && u.indexOf("https://") !== 0) return u;
        return u.replace(/^https?:\\/\\//, S);
      }
      var fetchOriginal = window.fetch;
      if (fetchOriginal) {
        window.fetch = function(){
          try {
            var cible = arguments[0];
            if (typeof cible === "string") {
              signaler(cible, (arguments[1] && arguments[1].method) || "GET");
              arguments[0] = reecrire(cible);
            } else if (cible && cible.url) {
              signaler(cible.url, cible.method);
              var copie = new Request(reecrire(cible.url), cible);
              arguments[0] = copie;
            }
          } catch(e) {}
          return fetchOriginal.apply(this, arguments);
        };
      }
      var openOriginal = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(m, u){
        signaler(u, m);
        try { arguments[1] = reecrire(u); } catch(e) {}
        return openOriginal.apply(this, arguments);
      };
    })();
    """
}

// MARK: - Schéma local

/// Sert le contenu sous `harmonyasset://<hôte>/<chemin>` : disque d'abord,
/// réseau ensuite (avec mise en cache).
final class OfflineSchemeHandler: NSObject, WKURLSchemeHandler {

    private var enCours = Set<String>()
    private let verrou = NSLock()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL)); return
        }

        // Les chemins absolus de la page (« /ff89f20d/… ») sont rattachés au
        // domaine d'origine ; les autres hôtes sont conservés tels quels.
        let hote = url.host ?? "app"
        let cheminRelatif = url.path.isEmpty ? "/index.html" : url.path
        let origine = hote == "app" ? "sl.dhg.myharmony.com" : hote
        let cheminCache = origine + cheminRelatif
        let fichier = OfflineAssets.dossier.appendingPathComponent(cheminCache)

        func servir(_ data: Data) {
            let type = OfflineSchemeHandler.typeMIME(pour: url.pathExtension,
                                                     hote: hote)
            let reponse = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": type,
                               "Access-Control-Allow-Origin": "*",
                               "Access-Control-Allow-Headers": "*",
                               "Cache-Control": "no-cache"])!
            task.didReceive(reponse)
            task.didReceive(data)
            task.didFinish()
        }

        // 1) Cache (l'index est écrit à part, sous « site/index.html »)
        let fichierIndex = OfflineAssets.dossier.appendingPathComponent("index.html")
        if hote == "app", cheminRelatif == "/index.html" || cheminRelatif == "/",
           let data = try? Data(contentsOf: fichierIndex), !data.isEmpty {
            servir(data); return
        }
        if let data = try? Data(contentsOf: fichier), !data.isEmpty {
            servir(data); return
        }

        // 2) Réseau (une seule fois), sauf hors ligne
        guard let distant = URL(string: "https://\(origine)\(url.path)"
                              + (url.query.map { "?\($0)" } ?? "")) else {
            log("site local: ressource absente \(cheminCache)")
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }

        var requete = URLRequest(url: distant)
        requete.httpMethod = task.request.httpMethod ?? "GET"
        requete.httpBody = task.request.httpBody
        for (cle, valeur) in task.request.allHTTPHeaderFields ?? [:] {
            if cle.lowercased().hasPrefix("sec-") || cle.lowercased() == "host" { continue }
            requete.setValue(valeur, forHTTPHeaderField: cle)
        }
        if requete.httpMethod == "GET" { requete.cachePolicy = .reloadIgnoringLocalCacheData }

        URLSession.shared.dataTask(with: requete) { data, response, erreur in
            guard let data, !data.isEmpty else {
                log("site local: hors ligne et absent du cache -> \(hote)\(url.path)")
                task.didFailWithError(erreur ?? URLError(.notConnectedToInternet))
                return
            }
            // On ne conserve que les lectures : les écritures dépendent d'un état.
            if (requete.httpMethod ?? "GET") == "GET" {
                try? FileManager.default.createDirectory(
                    at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: fichier)
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
            let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
                ?? OfflineSchemeHandler.typeMIME(pour: url.pathExtension, hote: hote)
            let reponse = HTTPURLResponse(
                url: url, statusCode: code, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": type,
                               "Access-Control-Allow-Origin": "*",
                               "Access-Control-Allow-Headers": "*"])!
            task.didReceive(reponse)
            task.didReceive(data)
            task.didFinish()
        }.resume()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    static func typeMIME(pour extensionFichier: String, hote: String = "") -> String {
        switch extensionFichier.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js":   return "application/javascript; charset=utf-8"
        case "css":  return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "png":  return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "svg":  return "image/svg+xml"
        case "gif":  return "image/gif"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf":  return "font/ttf"
        case "ico":  return "image/x-icon"
        default:
            return hote.contains("svcs") || hote.contains("myharmony")
                ? "application/json; charset=utf-8" : "application/octet-stream"
        }
    }
}
