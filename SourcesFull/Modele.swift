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

// MARK: - État de l'application

@MainActor
final class Modele: ObservableObject {
    @Published var appareils: [Appareil] = [] { didSet { sauvegarder() } }
    @Published var activites: [Activite] = [] { didSet { sauvegarder() } }
    @Published var statut = "Prêt"
    @Published var journal = ""

    private var chargementTermine = false

    static var fichier: URL {
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyFull")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        return dossier.appendingPathComponent("configuration.json")
    }

    init() { charger() }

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
        try? data.write(to: Self.fichier)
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
