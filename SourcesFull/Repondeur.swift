import Foundation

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
    static func demandes(dans reponse: String) -> [Demande] {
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
    static func reponse(pour demande: Demande, ressources: [String: Any]) -> String? {
        let cle = demande.uri.replacingOccurrences(of: "harmony://", with: "")
        guard let ressource = ressources[cle] else { return nil }
        let entree: [String: Any] = [
            "uri": demande.uri,
            "etag": demande.etag,
            "resource": ressource,
        ]
        guard let donnees = try? JSONSerialization.data(withJSONObject: [entree]),
              let texte = String(data: donnees, encoding: .utf8) else { return nil }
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
