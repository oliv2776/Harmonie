import Foundation

/// **Apprentissage infrarouge** — la télécommande capture le signal d'une autre
/// télécommande et nous le rend.
///
/// Séquence relevée dans Concordance (`remote_mh.cpp`, `CRemoteMH::LearnIR`) :
///
///   1. ouverture lecture de `/ir/ir_cap`, séquence **0x00** sur l'arch 17
///      (0x90 sur les autres architectures)
///   2. crédit : `FF 04 01 02 01 <handle> 01 00`
///   3. lecture des paquets : ceux dont l'octet d'en-tête vaut `0x90` portent
///      des mots de 16 bits ; `rsp[63]` donne la longueur (paire)
///   4. arrêt : `FF 06 02 02 01 <handle> 01 06`
///
/// Interprétation des mots (voir `_handle_ir_response`) :
///   mot 0 ignoré · mot 1 = durée du premier burst · mot 2 = nombre de cycles
///   → fréquence = cycles × 10⁶ / durée
///   Ensuite : mots pairs = durée d'émission, impairs = durée totale.
///   Les durées sont en microsecondes.
enum ApprentissageIR {

    struct Capture {
        var frequence: Int          // Hz
        var durees: [Int]           // microsecondes, alternance émission/pause
        var date: Date
        var source: String
    }

    /// Interprète les paquets reçus et rend la capture.
    static func interpreter(paquets: [[UInt8]], source: String = "") -> Capture? {
        var mots: [Int] = []
        for p in paquets {
            guard p.count >= 64 else { continue }
            let longueur = Int(p[63])
            guard longueur >= 2, longueur % 2 == 0 else { continue }
            var u = 2
            while u + 1 < min(longueur, 63) {
                mots.append(Int(p[u]) << 8 | Int(p[u + 1]))
                u += 2
            }
        }
        guard mots.count > 3 else { return nil }

        var frequence = 0
        var durees: [Int] = []
        var tDehors = 0
        var tEmission = 0

        for (index, t) in mots.enumerated() {
            switch index {
            case 0:
                continue
            case 1:
                tEmission = t
            case 2:
                if tEmission > 0 { frequence = t * 1_000_000 / tEmission }
                if tEmission > 0 { durees.append(tEmission) }
            default:
                if index % 2 == 1 {
                    // mot impair : durée totale (émission + pause)
                    if tEmission > 0 { tDehors = t - tEmission } else { tDehors += t }
                } else {
                    tEmission = t
                    if tEmission > 0 {
                        durees.append(tDehors)
                        durees.append(tEmission)
                    }
                }
            }
        }
        guard !durees.isEmpty else { return nil }
        return Capture(frequence: frequence, durees: durees,
                       date: Date(), source: source)
    }

    /// Écrit la capture dans un fichier lisible de l'application.
    @discardableResult
    static func enregistrer(_ capture: Capture, nom: String) -> URL? {
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonieInde/ir-appris")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let horodatage = ISO8601DateFormatter().string(from: capture.date)
            .replacingOccurrences(of: ":", with: "-")
        let url = dossier.appendingPathComponent("\(horodatage)-\(nom).json")
        let objet: [String: Any] = [
            "nom": nom,
            "frequence_hz": capture.frequence,
            "durees_us": capture.durees,
            "source": capture.source,
            "date": horodatage,
        ]
        guard let donnees = try? JSONSerialization.data(withJSONObject: objet,
                                                        options: [.prettyPrinted]) else { return nil }
        try? donnees.write(to: url)
        return url
    }
}
