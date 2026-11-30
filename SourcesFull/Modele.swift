import SwiftUI
import AppKit

// MARK: - Modèle

/// Un code infrarouge prêt à être envoyé.
struct CommandeIR: Identifiable, Codable, Hashable {
    var id = UUID()
    var nom: String          // "Power", "VolumeUp"…
    var protocole: String    // "Sony 12 Bit"
    var keyCode: String      // "G:Sony 12 Bit:()(0x95)():3"
}

/// Un appareil de la configuration locale.
struct Appareil: Identifiable, Codable, Hashable {
    var id = UUID()
    var fabricant: String
    var modele: String
    var commandes: [CommandeIR] = []
    var nomAffiche: String { "\(fabricant) \(modele)".trimmingCharacters(in: .whitespaces) }
    var power: CommandeIR? {
        commandes.first { $0.nom.lowercased().contains("power") } ?? commandes.first
    }
}

/// Une activité : une suite d'actions à exécuter sur plusieurs appareils.
struct Activite: Identifiable, Codable, Hashable {
    struct Etape: Identifiable, Codable, Hashable {
        var id = UUID()
        var appareilID: UUID
        var commandeID: UUID?
        var libelle: String
    }
    var id = UUID()
    var nom: String
    var etapes: [Etape] = []
}

/// Configuration locale complète, enregistrée sur le Mac.
struct Configuration: Codable {
    var appareils: [Appareil] = []
    var activites: [Activite] = []
    var version = 1
}

// MARK: - Envoi vers la télécommande

extension Modele {
    /// Écrit la configuration capturée dans la télécommande, par le protocole.
    ///
    /// Le format attendu par le matériel est la réponse proxy de Logitech :
    /// en-tête `vnd.logitech.proxy/vnd.logitech.response?write&sessionId=…`
    /// puis le corps encodé en URL, précédé de `Content-Length`.
    func ecrireDansLaTelecommande(_ telecommande: Telecommande) {
        guard let url = Self.captures.last else {
            journal = "Aucune configuration capturée à écrire."
            return
        }
        guard let donnees = try? Data(contentsOf: url),
              let contenu = String(data: donnees, encoding: .utf8) else {
            journal = "Lecture impossible : \(url.lastPathComponent)"
            return
        }
        let encode = contenu.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? contenu
        let session = UUID().uuidString
        statut = "Écriture en cours…"
        journal = "Envoi de \(encode.utf8.count) octets vers la télécommande…"
        telecommande.ecrire("Content-Length: \(encode.utf8.count)") { ok1, message1 in
            guard ok1 else {
                self.statut = "Écriture refusée"
                self.journal = message1
                return
            }
            let charge = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId="
                + session + "&responses=" + encode
            telecommande.ecrire(charge) { ok2, message2 in
                self.statut = ok2 ? "Configuration écrite" : "Écriture refusée"
                self.journal = message2 + "\n\n\(encode.utf8.count) octets."
            }
        }
    }
}

// MARK: - État de l'application

@MainActor
final class Modele: ObservableObject {
    @Published var appareils: [Appareil] = [] { didSet { sauvegarder() } }
    @Published var activites: [Activite] = [] { didSet { sauvegarder() } }
    @Published var statut = "Prêt"
    @Published var journal = ""

    @Published var sourceCapture: String?
    private var chargementTermine = false

    static var fichier: URL {
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyFull")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        return dossier.appendingPathComponent("configuration.json")
    }

    init() {
        charger()
        // Si aucune configuration locale n'existe, on importe la dernière
        // configuration capturée lors d'une synchronisation.
        if appareils.isEmpty { importerDerniereCapture() }
    }

    /// Dossier des configurations capturées par l'application de synchronisation.
    static var dossierCaptures: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/configuration")
    }

    static var captures: [URL] {
        let noms = (try? FileManager.default.contentsOfDirectory(
            atPath: dossierCaptures.path)) ?? []
        return noms.filter { $0.hasSuffix(".json") }.sorted()
            .map { dossierCaptures.appendingPathComponent($0) }
    }

    /// Importe la plus récente configuration capturée : appareils, commandes
    /// (avec leurs codes infrarouges) et activités.
    func importerDerniereCapture() {
        guard let url = Self.captures.last else {
            journal = "Aucune configuration capturée. Lancez une synchronisation "
                + "avec l'application Harmony, puis revenez ici."
            return
        }
        importer(url)
    }

    func importer(_ url: URL) {
        guard let donnees = try? Data(contentsOf: url),
              let objet = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any],
              let reponses = objet["responses"] as? [[String: Any]] else {
            journal = "Fichier illisible : \(url.lastPathComponent)"
            return
        }

        // Protocoles : identifiant -> nom lisible
        var protocoles: [Int: String] = [:]
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("ProtocolList"),
                  let ressource = r["resource"] as? [String: Any],
                  let liste = ressource["Protocols"] as? [[String: Any]] else { continue }
            for p in liste {
                if let id = p["Id-"] as? Int, let nom = p["Name"] as? String {
                    protocoles[id] = nom
                }
            }
        }

        var nouveauxAppareils: [Appareil] = []
        var nouvellesActivites: [Activite] = []

        for r in reponses {
            guard let uri = r["uri"] as? String,
                  let ressource = r["resource"] as? [String: Any] else { continue }

            if uri.contains("DeviceList"),
               let liste = ressource["DevicesWithFeatures"] as? [[String: Any]] {
                for dwf in liste {
                    let d = dwf["Device"] as? [String: Any] ?? [:]
                    let brut = dwf["Commands"] as? [[String: Any]] ?? []
                    var commandes: [CommandeIR] = []
                    for c in brut {
                        guard let nom = c["Name"] as? String else { continue }
                        let keyCode = c["KeyCode"] as? String ?? ""
                        let protocole = (c["ProtocolId"] as? Int).flatMap { protocoles[$0] }
                            ?? protocolDepuisKeyCode(keyCode) ?? ""
                        commandes.append(CommandeIR(nom: nom, protocole: protocole,
                                                    keyCode: keyCode))
                    }
                    let appareil = Appareil(
                        fabricant: d["Manufacturer"] as? String ?? "Appareil",
                        modele: d["ModelNumber"] as? String ?? (d["Name"] as? String ?? ""),
                        commandes: commandes)
                    nouveauxAppareils.append(appareil)
                }
            }

            if uri.contains("ActivityList"),
               let liste = ressource["Activities"] as? [[String: Any]] {
                for (i, a) in liste.enumerated() {
                    // La capture contient parfois « ActivityDisplayName: null » :
                    // on construit alors un nom lisible à partir de l'ordre.
                    var nom = (a["ActivityDisplayName"] as? String)
                        ?? (a["Name"] as? String) ?? ""
                    if nom.trimmingCharacters(in: .whitespaces).isEmpty {
                        nom = "Activité \(i + 1)"
                    }
                    nouvellesActivites.append(Activite(nom: nom, etapes: []))
                }
            }
        }

        if nouveauxAppareils.isEmpty {
            journal = "Configuration capturée sans appareil exploitable."
            return
        }
        appareils = nouveauxAppareils
        // Les étapes sont reconstruites avec les commandes d'alimentation.
        activites = nouvellesActivites.map { activite in
            var copie = activite
            copie.etapes = appareils.compactMap { appareil in
                guard let power = appareil.power else { return nil }
                return Activite.Etape(appareilID: appareil.id, commandeID: power.id,
                                      libelle: "Allumer \(appareil.nomAffiche)")
            }
            return copie
        }
        sourceCapture = url.lastPathComponent
        // Contrôle de cohérence : ce que contient réellement le fichier.
        let activitesFichier = reponses.reduce(0) { total, r in
            guard let uri = r["uri"] as? String, uri.contains("ActivityList"),
                  let res = r["resource"] as? [String: Any] else { return total }
            return total + ((res["Activities"] as? [Any])?.count ?? 0)
        }
        journal = "Configuration importée depuis \(url.lastPathComponent) :\n"
            + "\(appareils.count) appareil(s), \(activites.count) activité(s) "
            + "(le fichier en contient \(activitesFichier))."
        if activitesFichier < 2 {
            journal += "\n\n⚠️ Cette capture ne contient qu'une activité. "
                + "Relancez une synchronisation avec l'application Harmony pour "
                + "enregistrer la liste complète, puis « Importer »."
        }
    }

    /// Retrouve le protocole à partir d'un KeyCode « G:Sony 12 Bit:()(0x95)():3 ».
    private func protocolDepuisKeyCode(_ keyCode: String) -> String? {
        let morceaux = keyCode.components(separatedBy: ":")
        guard morceaux.count >= 2 else { return nil }
        return morceaux[1]
    }

    private func charger() {
        defer { chargementTermine = true }
        guard let data = try? Data(contentsOf: Self.fichier),
              let config = try? JSONDecoder().decode(Configuration.self, from: data) else {
            journal = "Nouvelle configuration locale."
            return
        }
        appareils = config.appareils
        activites = config.activites
        journal = "Configuration chargée : \(appareils.count) appareil(s), "
            + "\(activites.count) activité(s)."
    }

    private func sauvegarder() {
        guard chargementTermine else { return }
        let config = Configuration(appareils: appareils, activites: activites)
        guard let data = try? JSONEncoder().encode(config) else { return }
        do {
            try data.write(to: Self.fichier)
        } catch {
            journal = "Échec de l'enregistrement : \(error.localizedDescription)"
        }
    }

    /// Enregistrement explicite, avec retour visible.
    func enregistrer() {
        let config = Configuration(appareils: appareils, activites: activites)
        guard let data = try? JSONEncoder().encode(config) else {
            journal = "Enregistrement impossible : encodage de la configuration."
            return
        }
        do {
            try data.write(to: Self.fichier)
            statut = "Configuration enregistrée · \(appareils.count) appareil(s), "
                + "\(activites.count) activité(s)"
            journal = "Enregistré dans\n\(Self.fichier.path)\n\n"
                + "\(appareils.count) appareil(s), \(activites.count) activité(s)."
        } catch {
            statut = "Échec de l'enregistrement"
            journal = "Échec : \(error.localizedDescription)\n\(Self.fichier.path)"
        }
    }

    /// Enregistrement vers un fichier choisi par l'utilisateur.
    func exporterVers(_ url: URL) {
        let config = Configuration(appareils: appareils, activites: activites)
        guard let data = try? JSONEncoder().encode(config) else { return }
        do {
            try data.write(to: url)
            statut = "Exporté vers \(url.lastPathComponent)"
            journal = "Configuration exportée :\n\(url.path)"
        } catch {
            statut = "Échec de l'export"
            journal = "Échec : \(error.localizedDescription)"
        }
    }

    // MARK: Appareils

    func ajouter(fabricant: String, modele: String, commandes: [CommandeIR]) {
        var appareil = Appareil(fabricant: fabricant, modele: modele, commandes: commandes)
        if appareil.commandes.isEmpty {
            appareil.commandes = [CommandeIR(nom: "Power", protocole: "", keyCode: "")]
        }
        appareils.append(appareil)
        journal = "Appareil ajouté : \(appareil.nomAffiche) "
            + "(\(appareil.commandes.count) commande(s))."
    }

    func supprimer(_ appareil: Appareil) {
        appareils.removeAll { $0.id == appareil.id }
        activites = activites.map { a in
            var copie = a
            copie.etapes.removeAll { $0.appareilID == appareil.id }
            return copie
        }
        journal = "Appareil supprimé : \(appareil.nomAffiche)."
    }

    // MARK: Activités

    func ajouterActivite(nom: String, appareilIDs: [UUID]) {
        let etapes = appareilIDs.compactMap { id -> Activite.Etape? in
            guard let appareil = appareils.first(where: { $0.id == id }),
                  let power = appareil.power else { return nil }
            return Activite.Etape(appareilID: id, commandeID: power.id,
                                  libelle: "Allumer \(appareil.nomAffiche)")
        }
        activites.append(Activite(nom: nom, etapes: etapes))
        journal = "Activité créée : \(nom) (\(etapes.count) étape(s))."
    }

    func supprimerActivite(_ activite: Activite) {
        activites.removeAll { $0.id == activite.id }
        journal = "Activité supprimée : \(activite.nom)."
    }

    /// Lance une activité : chaque étape est traduite en commande infrarouge.
    /// Pour l'instant, la séquence est calculée et journalisée ; l'envoi au
    /// matériel sera branché sur le protocole de la télécommande.
    func lancer(_ activite: Activite) {
        var lignes = ["Activité « \(activite.nom) » :"]
        for etape in activite.etapes {
            guard let appareil = appareils.first(where: { $0.id == etape.appareilID }),
                  let commande = appareil.commandes.first(where: { $0.id == etape.commandeID })
                    ?? appareil.power else { continue }
            lignes.append("  • \(appareil.nomAffiche) → \(commande.nom)  [\(commande.keyCode)]")
        }
        lignes.append("")
        lignes.append("Séquence prête. Envoi matériel : à valider.")
        journal = lignes.joined(separator: "\n")
        statut = "Activité préparée : \(activite.nom)"
    }
}
