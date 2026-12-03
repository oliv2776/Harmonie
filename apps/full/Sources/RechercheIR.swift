import Foundation

/// Recherche intelligente des codes infrarouges dans les bases publiques,
/// puis conversion au format attendu par la télécommande Harmony.
///
/// Deux sources complémentaires :
///   • `irdb` (probonopd) — protocoles et codes par constructeur. La conversion
///     est **vérifiée sur le matériel** : Harmony stocke le code SIRC inversé
///     bit à bit (0xA90 ↔ device 1 / commande 21 par exemple).
///   • `Flipper-IRDB` — 8 901 appareils nommés **par modèle**, ce qui permet
///     une recherche « constructeur + modèle ».
enum RechercheIR {

    // MARK: Types

    struct Jeu: Identifiable, Hashable {
        let id = UUID()
        let fabricant: String
        let type: String
        let jeu: String
        var libelle: String { "\(type) · jeu \(jeu)" }
    }

    struct Modele: Identifiable, Hashable {
        let id = UUID()
        let chemin: String
        var libelle: String {
            (chemin.split(separator: "/").last.map(String.init) ?? chemin)
                .replacingOccurrences(of: ".ir", with: "")
                .replacingOccurrences(of: "_", with: " ")
        }
        var categorie: String {
            chemin.split(separator: "/").first.map(String.init)?.replacingOccurrences(
                of: "_", with: " ") ?? ""
        }
    }

    /// Commandes converties pour un jeu donné.
    struct Resultat {
        var modeles: [Modele] = []
        var jeux: [Jeu] = []
        var commandes: [CommandeIR] = []
        var message: String = ""
    }

    // MARK: Protocoles pris en charge

    static let correspondance: [String: String] = [
        "Sony12": "Sony 12 Bit",
        "Sony15": "Sony 15 Bit",
        "Sony20": "Sony 20 Bit",
        "NEC1": "Toshiba 32 Bit",
        "NEC2": "Toshiba 32 Bit",
    ]

    // MARK: Recherche par modèle (Flipper-IRDB)

    private static var cacheModeles: [String]?

    static func chercherModeles(fabricant: String, modele: String,
                                completion: @escaping ([Modele]) -> Void) {
        let marque = fabricant.lowercased().trimmingCharacters(in: .whitespaces)
        let modeleRech = modele.lowercased().trimmingCharacters(in: .whitespaces)

        func filtrer(_ chemins: [String]) -> [Modele] {
            chemins.filter { chemin in
                let bas = chemin.lowercased()
                if !marque.isEmpty && !bas.contains(marque) { return false }
                if !modeleRech.isEmpty && !bas.contains(modeleRech) { return false }
                return !marque.isEmpty || !modeleRech.isEmpty
            }.map { Modele(chemin: $0) }
        }

        if let cache = cacheModeles {
            completion(Array(filtrer(cache).prefix(200))); return
        }
        let url = URL(string:
            "https://api.github.com/repos/Lucaslhm/Flipper-IRDB/git/trees/main?recursive=1")!
        URLSession.shared.dataTask(with: url) { data, _, _ in
            var chemins: [String] = []
            if let data,
               let objet = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arbre = objet["tree"] as? [[String: Any]] {
                chemins = arbre.compactMap { $0["path"] as? String }
                    .filter { $0.hasSuffix(".ir") }
                cacheModeles = chemins
            }
            let resultat = Array(filtrer(chemins).prefix(200))
            DispatchQueue.main.async { completion(resultat) }
        }.resume()
    }

    // MARK: Recherche de jeux de codes (irdb)

    private static var cacheIndex: [String]?

    static func chercherJeux(fabricant: String, completion: @escaping ([Jeu]) -> Void) {
        let marque = fabricant.lowercased().trimmingCharacters(in: .whitespaces)

        func filtrer(_ lignes: [String]) -> [Jeu] {
            lignes.compactMap { ligne -> Jeu? in
                let morceaux = ligne.split(separator: "/")
                guard morceaux.count == 3 else { return nil }
                let marqueLigne = String(morceaux[0])
                guard marque.isEmpty || marqueLigne.lowercased().contains(marque) else { return nil }
                return Jeu(fabricant: marqueLigne,
                           type: String(morceaux[1]),
                           jeu: String(morceaux[2]).replacingOccurrences(of: ".csv", with: ""))
            }
        }

        if let cache = cacheIndex {
            completion(Array(filtrer(cache).prefix(200))); return
        }
        let url = URL(string: "https://cdn.jsdelivr.net/gh/probonopd/irdb@master/codes/index")!
        URLSession.shared.dataTask(with: url) { data, _, _ in
            var lignes: [String] = []
            if let data, let texte = String(data: data, encoding: .utf8) {
                lignes = texte.split(separator: "\n").map(String.init)
                cacheIndex = lignes
            }
            let resultat = Array(filtrer(lignes).prefix(200))
            DispatchQueue.main.async { completion(resultat) }
        }.resume()
    }

    // MARK: Index complets (pour les listes en cascade)

    /// Tous les jeux de codes de la base irdb : fabricant / type / jeu.
    static func tousLesJeux(completion: @escaping ([Jeu]) -> Void) {
        func convertir(_ lignes: [String]) -> [Jeu] {
            lignes.compactMap { ligne -> Jeu? in
                let morceaux = ligne.split(separator: "/")
                guard morceaux.count == 3 else { return nil }
                return Jeu(fabricant: String(morceaux[0]), type: String(morceaux[1]),
                           jeu: String(morceaux[2]).replacingOccurrences(of: ".csv", with: ""))
            }
        }
        if let cache = cacheIndex { completion(convertir(cache)); return }
        guard let url = URL(string: "https://cdn.jsdelivr.net/gh/probonopd/irdb@master/codes/index")
        else { completion([]); return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            var lignes: [String] = []
            if let data, let texte = String(data: data, encoding: .utf8) {
                lignes = texte.split(separator: "\n").map(String.init)
                cacheIndex = lignes
            }
            let jeux = convertir(lignes)
            DispatchQueue.main.async { completion(jeux) }
        }.resume()
    }

    /// Tous les modèles de la base Flipper-IRDB (noms seulement).
    static func tousLesModeles(completion: @escaping ([Modele]) -> Void) {
        if let cache = cacheModeles { completion(cache.map { Modele(chemin: $0) }); return }
        guard let url = URL(string: "https://api.github.com/repos/Lucaslhm/Flipper-IRDB/git/trees/main?recursive=1")
        else { completion([]); return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            var chemins: [String] = []
            if let data,
               let objet = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arbre = objet["tree"] as? [[String: Any]] {
                chemins = arbre.compactMap { $0["path"] as? String }.filter { $0.hasSuffix(".ir") }
                cacheModeles = chemins
            }
            let modeles = chemins.map { Modele(chemin: $0) }
            DispatchQueue.main.async { completion(modeles) }
        }.resume()
    }

    // MARK: Codes d'un jeu

    static func chargerCodes(_ jeu: Jeu, completion: @escaping ([CommandeIR]) -> Void) {
        let chemin = "\(jeu.fabricant)/\(jeu.type)/\(jeu.jeu).csv"
        guard let encode = chemin.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string:
                "https://cdn.jsdelivr.net/gh/probonopd/irdb@master/codes/" + encode) else {
            completion([]); return
        }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            var commandes: [CommandeIR] = []
            if let data, let texte = String(data: data, encoding: .utf8) {
                for ligne in texte.split(separator: "\n").dropFirst() {
                    let champs = ligne.split(separator: ",")
                    guard champs.count >= 5,
                          let device = Int(champs[2]), let sub = Int(champs[3]),
                          let fonction = Int(champs[4]) else { continue }
                    let protocole = String(champs[1])
                    guard let harmony = correspondance[protocole],
                          let code = encoder(protocole: protocole, device: device,
                                             subdevice: sub, commande: fonction) else { continue }
                    commandes.append(CommandeIR(
                        nom: String(champs[0]).replacingOccurrences(of: "KEY ", with: ""),
                        protocole: harmony,
                        keyCode: "G:\(harmony):()(0x\(code))():3"))
                }
            }
            DispatchQueue.main.async { completion(commandes) }
        }.resume()
    }

    // MARK: Encodage (vérifié sur le matériel)

    static func encoder(protocole: String, device: Int, subdevice: Int, commande: Int) -> String? {
        switch protocole {
        case "Sony12":
            return String(format: "%03X", inverser((device << 7) | (commande & 0x7F), bits: 12))
        case "Sony15", "Sony20":
            let d = subdevice >= 0 ? subdevice & 0xFF : 0
            let valeur = (d << 12) | ((device & 0x1F) << 7) | (commande & 0x7F)
            return protocole == "Sony15"
                ? String(format: "%04X", inverser(valeur, bits: 20))
                : String(format: "%05X", inverser(valeur, bits: 20))
        case "NEC1", "NEC2":
            let dev = device & 0xFF, cmd = commande & 0xFF
            let valeur = UInt32((dev << 24) | ((~dev & 0xFF) << 16) | (cmd << 8) | (~cmd & 0xFF))
            return String(format: "%08X", inverser(valeur, bits: 32))
        default:
            return nil
        }
    }

    static func inverser(_ valeur: Int, bits: Int) -> Int {
        var v = valeur, r = 0
        for _ in 0..<bits { r = (r << 1) | (v & 1); v >>= 1 }
        return r
    }

    static func inverser(_ valeur: UInt32, bits: Int) -> UInt32 {
        var v = valeur, r: UInt32 = 0
        for _ in 0..<bits { r = (r << 1) | (v & 1); v >>= 1 }
        return r
    }
}
