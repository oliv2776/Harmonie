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
