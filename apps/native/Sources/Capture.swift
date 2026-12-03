import Foundation

/// Capture des échanges USB entre la page officielle et la télécommande.
///
/// Activée uniquement avec `HARMONY_CAPTURE=1`. Chaque appel `execute` de la
/// page est écrit sur une ligne JSON (requête et réponse en hexadécimal) dans
///   ~/Library/Application Support/HarmonyNative/captures/session-<date>.jsonl
///
/// Ce fichier sert ensuite à `Tools/USB/extraire-ressources.py`, qui reconstitue
/// les ressources (`ActivityList`, `DeviceList`, `Settings`…) envoyées à la
/// télécommande. Elles pourront être servies par le hub sans passer par les
/// serveurs de Logitech.
///
/// La capture se fait à l'entrée de `execute`, donc AVANT les corrections que
/// `HarmonyHID.performOperation` applique aux trames (handle, séquence). Le
/// contenu utile (le texte écrit dans /sys/hlapi) n'est pas modifié par elles.
enum Capture {
    static let actif: Bool = ProcessInfo.processInfo.environment["HARMONY_CAPTURE"] == "1"

    private static let file: FileHandle? = {
        guard actif else { return nil }
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/captures")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let chemin = dossier.appendingPathComponent("session-\(f.string(from: Date())).jsonl")
        FileManager.default.createFile(atPath: chemin.path, contents: nil)
        log("capture USB active → \(chemin.path)")
        return try? FileHandle(forWritingTo: chemin)
    }()

    private static let queue = DispatchQueue(label: "capture")

    /// Une ligne par échange : `{"t":…, "dev":…, "req":"<hex>", "rep":"<hex>"}`.
    static func enregistrer(deviceId: String, requete: String, reponse: String) {
        guard actif, let file else { return }
        let ligne: [String: Any] = [
            "t": Date().timeIntervalSince1970,
            "dev": deviceId,
            "req": requete,
            "rep": reponse,
        ]
        queue.async {
            guard let data = try? JSONSerialization.data(withJSONObject: ligne) else { return }
            file.write(data)
            file.write(Data([0x0A]))
        }
    }
}
