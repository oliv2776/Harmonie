import Foundation

/// Recherche et conversion de codes infrarouges à partir de bases publiques,
/// pour construire des commandes au format Harmony **sans serveur Logitech**.
///
/// Base utilisée : `irdb` (probonopd), 3 206 appareils, licence libre.
/// Format d'une ligne de code :
///
///     fonctionname,protocol,device,subdevice,function
///     KEY POWER,Sony12,1,-1,21
///
/// Correspondance établie sur le matériel de l'utilisateur : Harmony stocke le
/// code SIRC **inversé bit à bit**. Vérifié sur trois commandes Sony :
///   0xA90 → 0x095 = (device 1 << 7) | commande 21   (Power)
///   0x750 → 0x0AE = commande 46                     (PowerOn)
///   0xF50 → 0x0AF = commande 47                     (PowerOff)
enum CodesIR {

    /// Protocoles pris en charge et leur nom côté Harmony.
    static let protocoles: [String: String] = [
        "Sony12": "Sony 12 Bit",
        "Sony15": "Sony 15 Bit",
        "Sony20": "Sony 20 Bit",
        "NEC1": "Toshiba 32 Bit",
        "NEC2": "Toshiba 32 Bit",
    ]

    struct AppareilTrouve: Identifiable, Hashable {
        let id = UUID()
        let fabricant: String
        let type: String
        let jeu: String          // "device,subdevice"
        var libelle: String { "\(fabricant) · \(type) · jeu \(jeu)" }
    }

    struct CodeTrouve: Identifiable, Hashable {
        let id = UUID()
        let fonction: String
        let protocole: String
        let harmony: String      // "Sony 12 Bit"
        let keyCode: String      // "G:Sony 12 Bit:()(0x095)():3"
    }

    // MARK: Index

    static let urlIndex = URL(string:
        "https://cdn.jsdelivr.net/gh/probonopd/irdb@master/codes/index")!

    /// Liste des jeux de codes pour un constructeur (recherche insensible à la casse).
    static func chercher(fabricant: String, completion: @escaping ([AppareilTrouve]) -> Void) {
        let requete = fabricant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !requete.isEmpty else { completion([]); return }
        URLSession.shared.dataTask(with: urlIndex) { data, _, _ in
            guard let data, let texte = String(data: data, encoding: .utf8) else {
                completion([]); return
            }
            var trouves: [AppareilTrouve] = []
            for ligne in texte.split(separator: "\n") {
                let morceaux = ligne.split(separator: "/")
                guard morceaux.count == 3 else { continue }
                let marque = String(morceaux[0])
                guard marque.lowercased().contains(requete) else { continue }
                let type = String(morceaux[1])
                let jeu = String(morceaux[2]).replacingOccurrences(of: ".csv", with: "")
                trouves.append(AppareilTrouve(fabricant: marque, type: type, jeu: jeu))
                if trouves.count >= 200 { break }
            }
            DispatchQueue.main.async { completion(trouves) }
        }.resume()
    }

    // MARK: Recherche par modèle (Flipper-IRDB)

    struct ModeleTrouve: Identifiable, Hashable {
        let id = UUID()
        let chemin: String        // "TVs/Sony/Sony_Bravia_KD-55XF80xx.ir"
        var type: String { chemin.split(separator: "/").first.map(String.init) ?? "" }
        var marque: String { chemin.split(separator: "/").dropFirst().first.map(String.init) ?? "" }
        var fichier: String { chemin.split(separator: "/").last.map(String.init) ?? chemin }
        var libelle: String {
            fichier.replacingOccurrences(of: ".ir", with: "")
                .replacingOccurrences(of: "_", with: " ")
        }
    }

    static var cacheModeles: [String]?

    /// Recherche **par modèle** dans Flipper-IRDB (8 901 appareils, licence CC0).
    /// Une seule requête récupère l'arborescence, conservée en mémoire.
    static func chercherModeles(fabricant: String, modele: String,
                                completion: @escaping ([ModeleTrouve]) -> Void) {
        let marque = fabricant.trimmingCharacters(in: .whitespaces).lowercased()
        let modeleRech = modele.trimmingCharacters(in: .whitespaces).lowercased()

        func filtrer(_ chemins: [String]) -> [ModeleTrouve] {
            chemins.compactMap { chemin -> ModeleTrouve? in
                let bas = chemin.lowercased()
                if !marque.isEmpty && !bas.contains(marque) { return nil }
                if !modeleRech.isEmpty && !bas.contains(modeleRech) { return nil }
                if marque.isEmpty && modeleRech.isEmpty { return nil }
                return ModeleTrouve(chemin: chemin)
            }
        }

        if let cache = cacheModeles {
            DispatchQueue.main.async { completion(Array(filtrer(cache).prefix(300))) }
            return
        }
        let url = URL(string:
            "https://api.github.com/repos/Lucaslhm/Flipper-IRDB/git/trees/main?recursive=1")!
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data,
                  let objet = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arbre = objet["tree"] as? [[String: Any]] else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let chemins = arbre.compactMap { $0["path"] as? String }
                .filter { $0.hasSuffix(".ir") }
            cacheModeles = chemins
            DispatchQueue.main.async { completion(Array(filtrer(chemins).prefix(300))) }
        }.resume()
    }

    // MARK: Codes

    static let urlCodes = "https://cdn.jsdelivr.net/gh/probonopd/irdb@master/codes/"

    /// Récupère et convertit les codes d'un jeu donné.
    static func codes(pour appareil: AppareilTrouve,
                      completion: @escaping ([CodeTrouve]) -> Void) {
        let chemin = "\(appareil.fabricant)/\(appareil.type)/\(appareil.jeu).csv"
        let url = URL(string: urlCodes + chemin.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed)!)!
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data, let texte = String(data: data, encoding: .utf8) else {
                completion([]); return
            }
            var resultat: [CodeTrouve] = []
            for ligne in texte.split(separator: "\n").dropFirst() {
                let champs = ligne.split(separator: ",")
                guard champs.count >= 5 else { continue }
                let fonction = String(champs[0])
                let protocole = String(champs[1])
                guard let device = Int(champs[2]),
                      let sub = Int(champs[3]),
                      let cmd = Int(champs[4]),
                      let harmony = protocoles[protocole] else { continue }
                if let code = encoder(protocole: protocole, device: device,
                                      subdevice: sub, commande: cmd) {
                    resultat.append(CodeTrouve(fonction: fonction, protocole: protocole,
                                               harmony: harmony,
                                               keyCode: "G:\(harmony):()(0x\(code))():3"))
                }
            }
            DispatchQueue.main.async { completion(resultat) }
        }.resume()
    }

    /// Construit le code hexadécimal dans la représentation Harmony
    /// (bit inversé, comme observé sur le matériel).
    static func encoder(protocole: String, device: Int, subdevice: Int, commande: Int) -> String? {
        switch protocole {
        case "Sony12":
            let valeur = (device << 7) | (commande & 0x7F)
            return String(format: "%03X", inverser(valeur, bits: 12))
        case "Sony15":
            let d = subdevice >= 0 ? subdevice & 0xFF : 0
            let valeur = (d << 12) | ((device & 0x1F) << 7) | (commande & 0x7F)
            return String(format: "%04X", inverser(valeur, bits: 20))
        case "Sony20":
            let d = subdevice >= 0 ? subdevice & 0xFF : 0
            let valeur = (d << 12) | ((device & 0x1F) << 7) | (commande & 0x7F)
            return String(format: "%05X", inverser(valeur, bits: 20))
        case "NEC1", "NEC2":
            let dev = device & 0xFF, cmd = commande & 0xFF
            let valeur = (dev << 24) | ((~dev & 0xFF) << 16) | (cmd << 8) | (~cmd & 0xFF)
            return String(format: "%08X", inverser(UInt32(valeur), bits: 32))
        default:
            return nil
        }
    }

    /// Inverse l'ordre des bits (Harmony stocke les codes dans ce sens).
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
