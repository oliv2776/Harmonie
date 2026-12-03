import Foundation

/// **Archive IR de Logitech** — la source authentique des codes.
///
/// Le dépôt `pickysysadmin/logitech-harmony-ir-archive` contient la base de
/// données IR de Logitech elle-même : **278 220 appareils**, 13,3 millions de
/// commandes, et les 684 définitions de protocoles d'origine.
///
/// Ce qui change tout : chaque commande porte son **keycode Harmony natif**,
/// exactement dans le format que notre application écrit dans la télécommande.
/// Plus besoin de convertir ni de reconstruire les protocoles.
///
/// Vérifié sur la Sony TV de l'utilisateur : les keycodes de l'archive
/// (`PowerToggle`, `PowerOn`, `PowerOff`) sont identiques à ceux de sa
/// télécommande (0xA90, 0x750, 0xF50).
enum ArchiveIR {

    static let base = "https://raw.githubusercontent.com/pickysysadmin/logitech-harmony-ir-archive/main/"

    /// Une commande prête à l'emploi.
    struct Commande: Identifiable, Hashable {
        let id = UUID()
        let nom: String
        let protocole: String
        let keycode: String
        let pronto: String?
    }

    /// Une entrée de la liste des entrées vidéo d'un appareil.
    struct Entree: Identifiable, Hashable {
        let id = UUID()
        let nom: String
        /// Séquence de commandes, avec temporisations éventuelles.
        let etapes: [EtapeEntree]

        enum EtapeEntree: Hashable {
            case commande(String)
            case attente(Int)
        }
    }

    struct FicheAppareil {
        var fabricant: String
        var modele: String
        var typeAppareil: Int           // 1 = TV, 2 = magnétoscope, 3 = CD, 4 = DVD…
        var commandes: [Commande]
        var entrees: [Entree]
        var allumageDirect: Bool        // true = PowerOn/PowerOff discrets
    }

    // MARK: Fabricants et modèles

    static var cacheFabricants: [String]?

    static func chercherFabricants(contenant texte: String,
                                   completion: @escaping ([String]) -> Void) {
        let requete = texte.lowercased().trimmingCharacters(in: .whitespaces)
        func filtrer(_ liste: [String]) -> [String] {
            guard !requete.isEmpty else { return [] }
            return liste.filter { $0.lowercased().contains(requete) }.sorted()
        }
        if let cache = cacheFabricants {
            completion(Array(filtrer(cache).prefix(60))); return
        }
        telecharger("index.json") { data in
            var noms: [String] = []
            if let data,
               let liste = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                noms = liste.compactMap { $0["n"] as? String }
                cacheFabricants = noms
            }
            completion(Array(filtrer(noms).prefix(60)))
        }
    }

    /// Modèles d'un fabricant, filtrés par nom et par type d'appareil.
    static func chercherModeles(fabricant: String, modele: String, typeSouhaite: Int?,
                                completion: @escaping ([(modele: String, fichier: String)]) -> Void) {
        let requete = modele.lowercased().trimmingCharacters(in: .whitespaces)
        let chemin = "devices/\(encoder(fabricant))/index.json"
        telecharger(chemin) { data in
            guard let data,
                  let liste = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                completion([]); return
            }
            var resultat: [(String, String)] = []
            for entree in liste {
                guard let nom = entree["m"] as? String,
                      let fichier = entree["f"] as? String else { continue }
                if !requete.isEmpty && !nom.lowercased().contains(requete) { continue }
                resultat.append((nom, fichier))
                if resultat.count >= 80 { break }
            }
            completion(resultat)
        }
    }

    // MARK: Chargement d'un appareil

    static func charger(fabricant: String, fichier: String,
                        completion: @escaping (FicheAppareil?) -> Void) {
        let chemin = "devices/\(encoder(fabricant))/\(encoder(fichier))"
        telecharger(chemin) { data in
            guard let data,
                  let objet = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(nil); return
            }
            let modele = objet["model"] as? String ?? fichier
            let typeAppareil = objet["deviceType"] as? Int ?? 0
            let power = objet["power"] as? [String: Any] ?? [:]
            let allumageDirect = (power["type"] as? String) == "discrete"

            var entrees: [Entree] = []
            if let bloc = objet["inputs"] as? [String: Any],
               let liste = bloc["list"] as? [[String: Any]] {
                for e in liste {
                    guard let nom = e["name"] as? String,
                          let etapes = e["commands"] as? [Any] else { continue }
                    var sequence: [Entree.EtapeEntree] = []
                    for etape in etapes {
                        if let nomCommande = etape as? String {
                            sequence.append(.commande(nomCommande))
                        } else if let dico = etape as? [String: Any],
                                  let delai = dico["delayMs"] as? Int {
                            sequence.append(.attente(delai))
                        }
                    }
                    entrees.append(Entree(nom: nom, etapes: sequence))
                }
            }

            guard let codeset = objet["codeset"] as? String else {
                completion(FicheAppareil(fabricant: fabricant, modele: modele,
                                         typeAppareil: typeAppareil, commandes: [],
                                         entrees: entrees, allumageDirect: allumageDirect))
                return
            }
            telecharger(codeset) { dataCodes in
                var commandes: [Commande] = []
                if let dataCodes,
                   let cs = try? JSONSerialization.jsonObject(with: dataCodes) as? [String: Any],
                   let liste = cs["commands"] as? [[String: Any]] {
                    commandes = liste.compactMap { c in
                        guard let nom = c["name"] as? String,
                              let keycode = c["keycode"] as? String else { return nil }
                        return Commande(nom: nom,
                                        protocole: c["protocol"] as? String ?? "",
                                        keycode: keycode,
                                        pronto: c["pronto"] as? String)
                    }
                }
                completion(FicheAppareil(fabricant: fabricant, modele: modele,
                                         typeAppareil: typeAppareil, commandes: commandes,
                                         entrees: entrees, allumageDirect: allumageDirect))
            }
        }
    }

    // MARK: Outils

    private static func encoder(_ texte: String) -> String {
        texte.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?
            .replacingOccurrences(of: "?", with: "%3F")
            .replacingOccurrences(of: "#", with: "%23") ?? texte
    }

    private static func telecharger(_ chemin: String, completion: @escaping (Data?) -> Void) {
        guard let url = URL(string: base + encoder(chemin)) else { completion(nil); return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            DispatchQueue.main.async { completion(data) }
        }.resume()
    }
}
