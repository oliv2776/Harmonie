import Foundation

/// Noms du projet Harmonie (Harmony = Logitech) et reprise des données enregistrées sous les
/// anciens noms (Harmony Full → Harmonie indé, Harmony Native → Harmonie natif).
///
/// `migrer` est appelée en tout premier au lancement : elle déplace une seule fois le dossier
/// de données, le journal, les données WebKit (session Logitech) et les préférences, sans
/// jamais écraser ce qui existe déjà sous le nouveau nom.
enum Harmonie {
    struct App {
        let dossier: String, ancienDossier: String
        let journal: String, ancienJournal: String
        let bundle: String, ancienBundle: String
        let prefixe: String, ancienPrefixe: String   // clés de préférences « <prefixe>.<nom> »
    }

    static let inde = App(dossier: "HarmonieInde", ancienDossier: "HarmonyFull",
                          journal: "HarmonieInde.log", ancienJournal: "HarmonyFull.log",
                          bundle: "com.local.harmonieinde", ancienBundle: "com.local.harmonyfull",
                          prefixe: "HarmonieInde", ancienPrefixe: "HarmonyFull")
    static let natif = App(dossier: "HarmonieNatif", ancienDossier: "HarmonyNative",
                           journal: "HarmonieNatif.log", ancienJournal: "HarmonyNative.log",
                           bundle: "com.local.harmonienatif", ancienBundle: "com.local.harmonynative",
                           prefixe: "HarmonieNatif", ancienPrefixe: "HarmonyNative")

    static var maison: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// ~/Library/Application Support/<dossier>
    static func support(_ dossier: String) -> URL {
        maison.appendingPathComponent("Library/Application Support").appendingPathComponent(dossier)
    }

    /// ~/Library/Logs/<nom>
    static func journal(_ nom: String) -> URL {
        maison.appendingPathComponent("Library/Logs").appendingPathComponent(nom)
    }

    /// Dossier de données d'Harmonie natif, lu aussi par Harmonie indé : l'ancien tant que
    /// natif n'a pas été relancé depuis le renommage.
    static var supportNatif: URL {
        let nouveau = support(natif.dossier)
        if FileManager.default.fileExists(atPath: nouveau.path) { return nouveau }
        let ancien = support(natif.ancienDossier)
        return FileManager.default.fileExists(atPath: ancien.path) ? ancien : nouveau
    }

    /// Variable d'environnement HARMONIE_<nom> ; l'ancienne HARMONY_<nom> reste acceptée.
    static func env(_ nom: String) -> String? {
        let e = ProcessInfo.processInfo.environment
        return e["HARMONIE_" + nom] ?? e["HARMONY_" + nom]
    }

    /// Déplace les données de l'ancien nom vers le nouveau ; rend ce qui a été fait (pour le journal).
    @discardableResult
    static func migrer(_ app: App) -> [String] {
        var faits: [String] = []
        let fm = FileManager.default
        func deplacer(_ a: URL, _ b: URL) {
            guard fm.fileExists(atPath: a.path), !fm.fileExists(atPath: b.path) else { return }
            try? fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try fm.moveItem(at: a, to: b)
                faits.append("\(a.lastPathComponent) → \(b.path)")
            } catch {
                faits.append("échec \(a.path) : \(error.localizedDescription)")
            }
        }
        deplacer(support(app.ancienDossier), support(app.dossier))
        deplacer(journal(app.ancienJournal), journal(app.journal))
        deplacer(journal(app.ancienJournal + ".1"), journal(app.journal + ".1"))
        // WebKit range cookies et stockage du site par identifiant d'application : sans ce
        // déplacement, Harmonie natif perdrait la session Logitech.
        let lib = maison.appendingPathComponent("Library")
        for sous in ["WebKit", "HTTPStorages"] {
            deplacer(lib.appendingPathComponent(sous).appendingPathComponent(app.ancienBundle),
                     lib.appendingPathComponent(sous).appendingPathComponent(app.bundle))
        }
        deplacer(lib.appendingPathComponent("HTTPStorages/\(app.ancienBundle).binarycookies"),
                 lib.appendingPathComponent("HTTPStorages/\(app.bundle).binarycookies"))
        // Préférences : copiées une fois depuis l'ancien domaine, clés renommées.
        let d = UserDefaults.standard
        let marque = app.prefixe + ".migrationFaite"
        if !d.bool(forKey: marque) {
            if let anciennes = d.persistentDomain(forName: app.ancienBundle) {
                for (cle, valeur) in anciennes {
                    let nouvelle = cle.hasPrefix(app.ancienPrefixe + ".")
                        ? app.prefixe + cle.dropFirst(app.ancienPrefixe.count) : cle
                    if d.object(forKey: nouvelle) == nil { d.set(valeur, forKey: nouvelle) }
                }
                faits.append("préférences \(app.ancienBundle) → \(app.bundle)")
            }
            d.set(true, forKey: marque)
        }
        return faits
    }
}
