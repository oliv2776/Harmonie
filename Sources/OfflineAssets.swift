import Foundation
import WebKit

/// Rend l'interface de Harmony Desktop disponible **hors ligne**, en local.
///
/// Principe :
///   1. au premier lancement (avec réseau), la coquille de l'application est
///      téléchargée : page HTML, scripts, feuilles de style, polices, images ;
///   2. elle est réécrite pour pointer vers un schéma local `harmonyasset://` ;
///   3. la WebView la charge depuis ce schéma, sans contacter Logitech.
///
/// Les appels d'API seront servis ensuite par le même mécanisme (schéma local),
/// à partir des ressources capturées lors des synchronisations.
final class OfflineAssets: NSObject {

    static let partage = OfflineAssets()
    static let schema = "harmonyasset"

    /// Page d'entrée servie à la WebView.
    static let pageEntree = "\(schema)://app/index.html"

    /// Page réelle de l'application (celle que la redirection finit par charger).
    private let base = URL(string:
        "https://sl.dhg.myharmony.com/desktop/2/production/_en.desktop-app.html"
        + "?discoveryUrl=https://svcs.myharmony.com/Discovery/Discovery.svc"
        + "&susChannel=Production")!

    var dossier: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/site")
    }

    private var cheminIndex: URL { dossier.appendingPathComponent("index.html") }

    var estPrepare: Bool { FileManager.default.fileExists(atPath: cheminIndex.path) }

    // MARK: Préparation

    /// Télécharge la coquille si nécessaire, puis appelle `completion`.
    func preparer(siNecessaire: Bool = true, completion: @escaping (Bool) -> Void) {
        if estPrepare {
            log("site local: déjà en cache (\(dossier.path))")
            completion(true)
            return
        }
        guard siNecessaire else { completion(false); return }

        log("site local: téléchargement de la coquille depuis \(base.absoluteString)")
        URLSession.shared.dataTask(with: base) { [weak self] data, reponse, erreur in
            guard let self else { return }
            guard let data, let html = String(data: data, encoding: .utf8) else {
                log("site local: téléchargement impossible (\(erreur?.localizedDescription ?? "réponse vide"))")
                completion(false); return
            }
            try? FileManager.default.createDirectory(at: self.dossier, withIntermediateDirectories: true)

            // Le HTML final peut être une redirection : on retient l'URL effective.
            let urlFinale = reponse?.url ?? self.base
            var baseURL = urlFinale.deletingLastPathComponent()

            let ressources = OfflineAssets.ressources(dans: html, base: baseURL)
            log("site local: \(ressources.count) ressource(s) à récupérer")

            let groupe = DispatchGroup()
            var reussies = 0
            let verrou = NSLock()

            for url in ressources {
                groupe.enter()
                self.telecharger(url) { ok in
                    verrou.lock(); reussies += ok ? 1 : 0; verrou.unlock()
                    groupe.leave()
                }
            }

            groupe.notify(queue: .global()) {
                // Le HTML est enregistré en dernier, une fois les ressources prêtes.
                if let racine = URL(string: "/", relativeTo: urlFinale)?.absoluteString {
                    _ = racine
                }
                let adapte = OfflineAssets.reecrire(html, base: urlFinale)
                try? adapte.write(to: self.cheminIndex, atomically: true, encoding: .utf8)
                log("site local: coquille prête (\(reussies)/\(ressources.count) ressources, index.html écrit)")
                completion(true)
            }
        }.resume()
    }

    // MARK: Téléchargement d'une ressource

    private func telecharger(_ url: URL, completion: @escaping (Bool) -> Void) {
        // Chemin local reconstruit à partir de l'URL complète.
        guard let hote = url.host else { completion(false); return }
        let chemin = hote + url.path
        let destination = dossier.appendingPathComponent(chemin)
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data, !data.isEmpty else { completion(false); return }
            do {
                try data.write(to: destination)
                completion(true)
            } catch {
                completion(false)
            }
        }.resume()
    }

    // MARK: Analyse et réécriture du HTML

    /// Extrait les URL de scripts, styles, polices et images.
    static func ressources(dans html: String, base: URL) -> [URL] {
        var trouvees: [URL] = []
        let motifs = [
            "(?:src|href)\\s*=\\s*[\"']([^\"']+\\.(?:js|css|png|jpg|jpeg|svg|gif|woff2?|ttf|ico))",
            "url\\(([^)\"']+\\.(?:png|jpg|jpeg|svg|gif|woff2?|ttf))\\)",
        ]
        for motif in motifs {
            guard let regex = try? NSRegularExpression(pattern: motif,
                                                       options: [.caseInsensitive]) else { continue }
            let plage = NSRange(html.startIndex..., in: html)
            for m in regex.matches(in: html, range: plage) {
                guard let r = Range(m.range(at: 1), in: html) else { continue }
                let brut = String(html[r])
                guard !brut.hasPrefix("data:"), !brut.hasPrefix("#") else { continue }
                if let url = URL(string: brut, relativeTo: base)?.absoluteURL,
                   url.host != nil {
                    trouvees.append(url)
                }
            }
        }
        // Unicité
        var vus = Set<String>()
        return trouvees.filter { vus.insert($0.absoluteString).inserted }
    }

    /// Remplace les URL absolues par le schéma local.
    static func reecrire(_ html: String, base: URL) -> String {
        var resultat = html
        guard let regex = try? NSRegularExpression(
            pattern: "https?://([a-z0-9.-]+)(/[^\"')\\s]*)",
            options: [.caseInsensitive]) else { return html }
        let plage = NSRange(html.startIndex..., in: html)
        let correspondances = regex.matches(in: html, range: plage).reversed()
        for m in correspondances {
            guard let rHote = Range(m.range(at: 1), in: html),
                  let rChemin = Range(m.range(at: 2), in: html) else { continue }
            let remplacement = "\(schema)://\(html[rHote])\(html[rChemin])"
            if let rTout = Range(m.range, in: resultat) {
                resultat.replaceSubrange(rTout, with: remplacement)
            }
        }
        return resultat
    }
}

// MARK: - Schéma local

/// Sert les fichiers du cache sous `harmonyasset://<hôte>/<chemin>`.
final class OfflineSchemeHandler: NSObject, WKURLSchemeHandler {

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL)); return
        }
        if url.path.hasPrefix("/api/") {
            // Réponses d'API locales : servies plus tard depuis les données
            // capturées. Pour l'instant, réponse neutre.
            let corps = Data("{}".utf8)
            let reponse = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                          headerFields: ["Content-Type": "application/json"])!
            task.didReceive(reponse); task.didReceive(corps); task.didFinish()
            return
        }
        let hote = url.host ?? "app"
        let chemin = hote + (url.path.isEmpty ? "/index.html" : url.path)
        let fichier = OfflineAssets.partage.dossier.appendingPathComponent(chemin)

        func servir(_ data: Data) {
            let type = OfflineSchemeHandler.typeMIME(pour: url.pathExtension)
            let reponse = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                          headerFields: ["Content-Type": type,
                                                         "Access-Control-Allow-Origin": "*"])!
            task.didReceive(reponse); task.didReceive(data); task.didFinish()
        }

        if let data = try? Data(contentsOf: fichier), !data.isEmpty {
            servir(data); return
        }

        // Absent du cache : on va le chercher en ligne, puis on le conserve.
        guard hote.contains(".") ,
              let distant = URL(string: "https://\(hote)\(url.path)"
                              + (url.query.map { "?\($0)" } ?? "")) else {
            log("site local: ressource absente \(chemin)")
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        log("site local: récupération \(hote)\(url.path)")
        URLSession.shared.dataTask(with: distant) { data, _, _ in
            guard let data, !data.isEmpty else {
                task.didFailWithError(URLError(.cannotLoadFromNetwork)); return
            }
            try? FileManager.default.createDirectory(
                at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fichier)
            servir(data)
        }.resume()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    static func typeMIME(pour extensionFichier: String) -> String {
        switch extensionFichier.lowercased() {
        case "html": return "text/html"
        case "js":   return "application/javascript"
        case "css":  return "text/css"
        case "png":  return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "svg":  return "image/svg+xml"
        case "gif":  return "image/gif"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf":  return "font/ttf"
        case "ico":  return "image/x-icon"
        default:     return "application/octet-stream"
        }
    }
}
