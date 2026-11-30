import Foundation

/// Accès à la télécommande branchée en USB, **sans page web ni serveur**.
///
/// Sert à écrire la configuration locale dans le matériel, par le protocole
/// enregistré dans PROTOCOL.md.
@MainActor
final class Telecommande: ObservableObject {
    @Published var presente = false
    @Published var identifiant: String?
    @Published var etat = "Recherche de la télécommande…"

    private let hid = HarmonyHID()

    init() {
        rafraichir()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rafraichir() }
        }
    }

    func rafraichir() {
        let id = hid.firstReadyDeviceId()
        identifiant = id
        presente = id != nil
        etat = presente
            ? "Télécommande détectée (\(id ?? ""))"
            : "Aucune télécommande détectée · branchez-la en USB"
    }

    /// Lit `/sys/sysinfo` par le protocole natif.
    func lireEtat(completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion("Télécommande absente."); return
        }
        // Une tentative de lecture peut echouer juste apres l'enumeration :
        // on laisse a la telecommande le temps de s'initialiser.
        usleep(1_500_000)
        hid.readRemoteFile(deviceId: id, path: "/sys/sysinfo") { data in
            Task { @MainActor in
                guard let data, !data.isEmpty else { completion("Lecture vide."); return }
                completion(String(decoding: data, as: UTF8.self))
            }
        }
    }

    /// Écrit un texte dans la télécommande et rend le résultat.
    func ecrire(_ texte: String, completion: @escaping (Bool, String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion(false, "Aucune télécommande détectée.")
            return
        }
        hid.writeHLAPI(deviceId: id, texte: texte) { ok in
            Task { @MainActor in
                completion(ok, ok ? "Écriture acceptée par la télécommande."
                                  : "La télécommande a refusé l'écriture.")
            }
        }
    }
}
