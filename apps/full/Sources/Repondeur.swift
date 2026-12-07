import Foundation
import CryptoKit

/// **Répondeur de synchronisation** — la pièce qui remplace les serveurs
/// Logitech.
///
/// Pendant une synchronisation, la télécommande émet des demandes
/// (`verb: get`) pour ses six ressources, chacune accompagnée d'un `etag` :
///
///   {"verb":"get","uri":"harmony://Account/…/DeviceList","etag":"da65f27c…"}
///
/// L'hôte doit répondre avec la ressource correspondante. C'est exactement ce
/// que faisait le service Logitech ; ici, la réponse vient de la configuration
/// locale de l'utilisateur.
enum Repondeur {

    struct Demande {
        var uri: String
        var etag: String
    }

    /// Extrait les demandes d'une réponse brute de la télécommande.
    ///
    /// La boîte aux lettres ne contient parfois que la FIN du message (124
    /// octets) : le JSON est alors tronqué. On tente l'analyse complète, puis
    /// une extraction tolérante par expressions régulières.
    static func demandes(dans reponse: String) -> [Demande] {
        let completes = demandesJSON(dans: reponse)
        if !completes.isEmpty { return completes }
        // Analyse tolérante : on repère les couples verb/uri même tronqués.
        var trouvees: [Demande] = []
        guard let regex = try? NSRegularExpression(
            pattern: "\"uri\"\\s*:\\s*\"([^\"]+)\"(?:\\s*,\\s*\"etag\"\\s*:\\s*\"([^\"]*)\")?")
        else { return trouvees }
        let plage = NSRange(reponse.startIndex..., in: reponse)
        var vus = Set<String>()
        for m in regex.matches(in: reponse, range: plage) {
            guard let rUri = Range(m.range(at: 1), in: reponse) else { continue }
            var uri = String(reponse[rUri])
            uri = uri.replacingOccurrences(of: "\\/", with: "/")
            guard vus.insert(uri).inserted else { continue }
            var etag = ""
            if m.range(at: 2).location != NSNotFound,
               let rEtag = Range(m.range(at: 2), in: reponse) {
                etag = String(reponse[rEtag])
            }
            trouvees.append(Demande(uri: uri, etag: etag))
        }
        return trouvees
    }

    private static func demandesJSON(dans reponse: String) -> [Demande] {
        // La réponse contient un JSON échappé dans le champ « result ».
        guard let debut = reponse.range(of: "\"result\":\""),
              let fin = reponse.range(of: "\"errorCode\"") else { return [] }
        var brut = String(reponse[debut.upperBound..<fin.lowerBound])
        brut = brut.replacingOccurrences(of: "\\\"", with: "\"")
        brut = brut.replacingOccurrences(of: "\\\\", with: "\\")
        brut = brut.replacingOccurrences(of: "\\/", with: "/")
        brut = brut.trimmingCharacters(in: CharacterSet(charactersIn: "\","))
        guard let donnees = brut.data(using: .utf8),
              let objet = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any],
              let liste = objet["requests"] as? [[String: Any]] else { return [] }
        return liste.compactMap { r in
            guard let uri = r["uri"] as? String else { return nil }
            return Demande(uri: uri, etag: r["etag"] as? String ?? "")
        }
    }

    /// Construit le corps de réponse pour une demande, à partir des ressources
    /// de la configuration locale.
    ///
    /// Un `etag` neuf est fourni : c'est lui que la télécommande mémorisera et
    /// renverra ensuite. Il sert donc de **preuve d'application** : si elle
    /// renvoie nos valeurs, elle détient bien notre configuration.
    static func reponse(pour demande: Demande, ressources: [String: Any],
                        etag: String? = nil) -> String? {
        let cle = demande.uri.replacingOccurrences(of: "harmony://", with: "")
        guard let ressource = ressources[cle] else { return nil }
        // Forme exacte d'une réponse du service (relevée sur la capture) :
        // un objet « responses » contenant statusCode, uri, body-type, etag
        // et la ressource.
        let entree: [String: Any] = [
            "statusCode": "200",          // chaîne, comme dans la référence
            "uri": demande.uri,
            "etag": etag ?? demande.etag,
            "resource": ressource,
        ]
        let enveloppe: [String: Any] = ["responses": [entree]]
        guard let donnees = try? JSONSerialization.data(withJSONObject: enveloppe),
              let texte = String(data: donnees, encoding: .utf8) else { return nil }
        return texte
    }

    // MARK: Etags servis

    static var fichierEtags: URL {
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonieInde")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        return dossier.appendingPathComponent("etags-servis.json")
    }

    /// Etags servis lors de la dernière synchronisation (uri → etag).
    static func etagsServis() -> [String: String] {
        guard let donnees = try? Data(contentsOf: fichierEtags),
              let table = try? JSONSerialization.jsonObject(with: donnees) as? [String: String]
        else { return [:] }
        return table
    }

    static func enregistrer(etags: [String: String]) {
        guard let donnees = try? JSONSerialization.data(withJSONObject: etags,
                                                        options: [.prettyPrinted]) else { return }
        try? donnees.write(to: fichierEtags)
    }

    // MARK: Lot pour le hub radio

    /// Etags fixes des deux ressources que seul le hub sert : la télécommande les
    /// garde d'une synchro à l'autre et répond « inchangée » (304).
    static let etagCapabilityList = "a0c0f1e0-0000-4000-8000-000000000002"
    static let etagAutomationConfig = "a0c0f1e0-0000-4000-8000-000000000001"

    /// Lot à charger dans le hub ESP32 ({"responses":[{uri, etag, resource}]}).
    ///
    /// - L'etag de chaque ressource est dérivé de son contenu (etagContenu) : il ne
    ///   change que si la ressource change, et la télécommande ne retélécharge
    ///   que ce qui a été modifié.
    /// - En synchro radio (mode hub), la télécommande exige en plus CapabilityList et
    ///   AutomationConfig (anciennement fournies par le cloud Logitech) ; un 404 sur
    ///   l'une d'elles bloque la synchro à 48 %. Des versions vides suffisent : seule
    ///   la liste « Capabilities » est lue, et la domotique n'est pas utilisée.
    static func lotPourHub(de configuration: [String: Any]) -> [String: Any] {
        var reponses: [[String: Any]] = []
        var compte: String?
        for var r in (configuration["responses"] as? [[String: Any]]) ?? [] {
            guard let uri = r["uri"] as? String else { continue }
            if let ressource = r["resource"], let etag = etagContenu(ressource) { r["etag"] = etag }
            if compte == nil, let m = uri.range(of: #"Account/(\d+)/"#, options: .regularExpression) {
                compte = String(uri[m]).replacingOccurrences(of: "Account/", with: "")
                    .replacingOccurrences(of: "/", with: "")
            }
            reponses.append(r)
        }
        let uris = reponses.compactMap { $0["uri"] as? String }
        if let compte, !uris.contains(where: { $0.hasSuffix("/CapabilityList") }) {
            reponses.append(["uri": "harmony://Account/\(compte)/CapabilityList",
                             "etag": etagCapabilityList,
                             "resource": ["Capabilities": [Any]()]])
        }
        if !uris.contains(where: { $0.contains("HomeAutomationService/Config") }) {
            reponses.append(["uri": "dynamite://HomeAutomationService/Config/",
                             "etag": etagAutomationConfig,
                             "resource": ["devices": [String: Any](), "gateways": [String: Any](),
                                          "groups": [String: Any](), "scenes2": [String: Any]()]])
        }
        return ["responses": reponses]
    }

    /// Etag stable tiré du contenu (SHA-256 du JSON trié, au format UUID). Les dates
    /// DateCreated / DateModified, régénérées à chaque construction, sont ignorées.
    static func etagContenu(_ ressource: Any) -> String? {
        func sansDates(_ v: Any) -> Any {
            if let d = v as? [String: Any] {
                var r: [String: Any] = [:]
                for (k, x) in d where k != "DateCreated" && k != "DateModified" { r[k] = sansDates(x) }
                return r
            }
            if let l = v as? [Any] { return l.map(sansDates) }
            return v
        }
        guard let donnees = try? JSONSerialization.data(withJSONObject: sansDates(ressource),
                                                        options: [.sortedKeys, .fragmentsAllowed])
        else { return nil }
        let h = Array(SHA256.hash(data: donnees).prefix(16)).map { String(format: "%02x", $0) }.joined()
        let c = Array(h)
        return [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(c[$0]) }.joined(separator: "-")
    }

    /// Compare les etags réellement détenus par la télécommande avec ceux que
    /// nous lui avons servis. Rend le détail de la comparaison.
    static func comparer(demandes: [Demande]) -> (coherents: Int, differents: [String]) {
        let servis = etagsServis()
        var coherents = 0
        var differents: [String] = []
        for d in demandes {
            // « proxy://Finished » signifie que la télécommande a terminé sa
            // synchronisation : elle a donc accepté tout ce que nous avons servi.
            if d.uri.contains("Finished") { coherents += 1; continue }
            let cle = d.uri.replacingOccurrences(of: "harmony://", with: "")
            guard let attendu = servis[cle] else { differents.append("\(cle) : jamais servi"); continue }
            if attendu == d.etag {
                coherents += 1
            } else {
                differents.append("\(cle) : attendu \(attendu.prefix(12)), reçu \(d.etag.prefix(12))")
            }
        }
        return (coherents, differents)
    }

    /// **Ressources binaires** : la télécommande ne télécharge pas les images
    /// depuis le CDN, elle les réclame à l'hôte (relevé : 242 demandes pour
    /// `UserImages/100/<fichier>.png` et sa vignette `_small`).
    ///
    /// On les sert donc depuis une copie locale, encodées en base64, avec le
    /// type « image/png ».
    static var dossierImages: URL {
        let d = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonieInde/images")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Réponse pour une URI d'image : lit la copie locale, sinon la télécharge.
    static func ressourceBinaire(pour demande: Demande, completion: @escaping (String?) -> Void) {
        let nom = (demande.uri as NSString).lastPathComponent
        let local = dossierImages.appendingPathComponent(nom)
        if let donnees = try? Data(contentsOf: local), !donnees.isEmpty {
            completion(encoderImage(donnees, uri: demande.uri, etag: demande.etag))
            return
        }
        guard let url = URL(string: demande.uri) else { completion(nil); return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data, !data.isEmpty else { DispatchQueue.main.async { completion(nil) }; return }
            try? data.write(to: local)
            let reponse = encoderImage(data, uri: demande.uri, etag: demande.etag)
            DispatchQueue.main.async { completion(reponse) }
        }.resume()
    }

    private static func encoderImage(_ donnees: Data, uri: String, etag: String) -> String? {
        let entree: [String: Any] = [
            "statusCode": "200",
            "uri": uri,
            "body-type": "image/png",
            "etag": etag.isEmpty ? UUID().uuidString.lowercased() : etag,
            "resource": donnees.base64EncodedString(),
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: ["responses": [entree]]),
              let texte = String(data: d, encoding: .utf8) else { return nil }
        return texte
    }

    /// Indexe les ressources d'une configuration capturée par URI sans préfixe.
    static func ressources(de configuration: [String: Any]) -> [String: Any] {
        var table: [String: Any] = [:]
        guard let reponses = configuration["responses"] as? [[String: Any]] else { return table }
        for r in reponses {
            guard let uri = r["uri"] as? String else { continue }
            let cle = uri.replacingOccurrences(of: "harmony://", with: "")
            table[cle] = r["resource"]
        }
        return table
    }
}
