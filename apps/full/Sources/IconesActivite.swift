import AppKit

/// **Icônes officielles des activités.**
///
/// Elles viennent de l'application Logitech elle-même : sa feuille de style
/// définit **113 icônes** de 86×86 dans deux sprites (`activity-icons1.png` et
/// `activity-icons2.png`), chaque règle CSS associant un identifiant (le
/// « GUID » utilisé dans le champ `Icon` d'une activité) à une position.
///
/// Le sprite a été téléchargé et découpé ; les fichiers sont livrés avec
/// l'application dans `Contents/Resources/icones/`.
enum IconesActivite {

    struct Icone: Identifiable, Hashable {
        let id: Int
        let fichier: String
        let guid: String
        var image: NSImage? {
            // On utilise le nom de fichier réel : certaines icônes s'appellent
            // « icone-007.png », d'autres « logo-youtube.png ».
            let base = (fichier as NSString).deletingPathExtension
            guard let url = Bundle.main.url(forResource: base, withExtension: "png",
                                            subdirectory: "icones") else { return nil }
            return NSImage(contentsOf: url)
        }
    }

    static let toutes: [Icone] = charger()

    private static func charger() -> [Icone] {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "json",
                                        subdirectory: "icones"),
              let donnees = try? Data(contentsOf: url),
              let liste = try? JSONSerialization.jsonObject(with: donnees) as? [[String: Any]]
        else { return [] }
        return liste.enumerated().compactMap { index, e in
            guard let fichier = e["fichier"] as? String,
                  let guid = e["guid"] as? String else { return nil }
            return Icone(id: index, fichier: fichier, guid: guid)
        }
    }

    static func icone(pour guid: String?) -> Icone? {
        guard let guid, !guid.isEmpty else { return nil }
        return toutes.first { $0.guid.lowercased() == guid.lowercased() }
    }
}
