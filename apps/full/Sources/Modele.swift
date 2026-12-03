import SwiftUI
import AppKit

// MARK: - Modèle

/// Un code infrarouge prêt à être envoyé.
struct CommandeIR: Identifiable, Codable, Hashable {
    var id = UUID()
    var nom: String          // "Power", "VolumeUp"…
    var protocole: String    // "Sony 12 Bit"
    var keyCode: String      // "G:Sony 12 Bit:()(0x95)():3"
    /// Nom dans la configuration d'origine (renseigné au premier renommage) :
    /// sert à retrouver la commande d'origine au moment de l'écriture.
    var nomOrigine: String?
    /// Fichier de capture d'une touche apprise (reste local : le format
    /// d'une commande apprise côté télécommande n'est pas vérifié).
    var apprisFichier: String?
}

/// Un appareil de la configuration locale.
struct Appareil: Identifiable, Codable, Hashable {
    var id = UUID()
    /// Identifiant de l'appareil dans la configuration d'origine (`Id-`).
    /// Il sert à retrouver le même appareil d'une synchronisation à l'autre :
    /// apparier par position décalait tout dès qu'un appareil était supprimé.
    var idOrigine: Int?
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
    var type: Int = 9            // TypesActivite (9 = Apple TV par défaut)
    /// Identifiant de l'activité dans la configuration d'origine (`Id-`).
    var idOrigine: Int?
    /// Identifiant de l'icône officielle choisie (champ `Icon` de Logitech).
    var icone: String?
    /// Image personnalisée (nom de fichier dans `images/`, ex. `activite-1a2b3c4d.png`).
    /// Transmise par `ImageKey` : la télécommande la réclame à l'hôte pendant la
    /// synchronisation, et `Repondeur` la sert depuis le Mac (sans Logitech).
    var imagePerso: String?
    var etapes: [Etape] = []
    /// Appareil qui change les chaînes / règle le volume (rôles de l'activité).
    var roleChainesID: UUID?
    var roleVolumeID: UUID?

    enum CodingKeys: String, CodingKey {
        case id, nom, type, etapes, idOrigine, icone, imagePerso, roleChainesID, roleVolumeID
    }
}

extension Activite {
    /// Relit aussi les anciens fichiers, qui n'ont pas encore de champ « type »
    /// (le décodage synthétisé exige la clé, même avec une valeur par défaut).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        nom = try c.decode(String.self, forKey: .nom)
        type = try c.decodeIfPresent(Int.self, forKey: .type) ?? 9
        etapes = try c.decodeIfPresent([Etape].self, forKey: .etapes) ?? []
        // Sans ces deux champs, un redémarrage de l'application faisait perdre
        // le lien avec la configuration d'origine : à l'écriture suivante, plus
        // aucune activité ne servait de modèle et la liste envoyée était vide.
        idOrigine = try c.decodeIfPresent(Int.self, forKey: .idOrigine)
        icone = try c.decodeIfPresent(String.self, forKey: .icone)
        imagePerso = try c.decodeIfPresent(String.self, forKey: .imagePerso)
        roleChainesID = try c.decodeIfPresent(UUID.self, forKey: .roleChainesID)
        roleVolumeID = try c.decodeIfPresent(UUID.self, forKey: .roleVolumeID)
    }
}

/// Configuration locale complète, enregistrée sur le Mac.
struct Configuration: Codable {
    var appareils: [Appareil] = []
    var activites: [Activite] = []
    var version = 1
    /// Boutons réaffectés : « carte|bouton » -> nom de commande.
    var reaffectations: [String: String]?
}

// MARK: - État de l'application

@MainActor
final class Modele: ObservableObject {
    @Published var appareils: [Appareil] = [] { didSet { sauvegarder(); marquerModifie() } }
    @Published var activites: [Activite] = [] { didSet { sauvegarder(); marquerModifie() } }
    /// Boutons réaffectés : « carte|bouton » -> nom de commande.
    @Published var reaffectations: [String: String] = [:] { didSet { sauvegarder(); marquerModifie() } }
    /// Vrai tant que la configuration locale n'a pas été appliquée à la
    /// télécommande. Mémorisé entre deux lancements.
    @Published var nonSynchronise: Bool = UserDefaults.standard.bool(forKey: "HarmonyFull.nonSynchronise") {
        didSet { UserDefaults.standard.set(nonSynchronise, forKey: "HarmonyFull.nonSynchronise") }
    }
    @Published var statut = "Prêt"
    // Progression de la synchronisation (0 à 1) et étape en cours.
    @Published var progression: Double = 0
    @Published var etapeSync = ""
    @Published var syncEnCours = false
    @Published var journal = ""

    @Published var sourceCapture: String?
    /// Configuration d'origine importée, servant de base valide pour l'écriture.
    private var brute: [String: Any]?
    /// Base structurelle exposée pour la synchronisation.
    var configurationBrute: [String: Any] { brute ?? [:] }

    /// Configuration RÉELLEMENT à envoyer : la base avec toutes les
    /// modifications de l'application déjà appliquées.
    var configurationAEnvoyer: [String: Any] {
        guard let texte = construireConfiguration(),
              let donnees = texte.data(using: .utf8),
              let objet = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any]
        else { return configurationBrute }
        return objet
    }
    private var chargementTermine = false

    static var fichier: URL {
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyFull")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        return dossier.appendingPathComponent("configuration.json")
    }

    init() {
        charger()
        // Base structurelle pour l'écriture : la dernière configuration
        // capturée, même si l'application travaille sur sa propre copie.
        if let url = Self.captures.last,
           let donnees = try? Data(contentsOf: url),
           let objet = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any] {
            brute = objet
            sourceCapture = url.lastPathComponent
        }
        // Si aucune configuration locale n'existe, on importe la dernière
        // configuration capturée lors d'une synchronisation.
        if appareils.isEmpty { importerDerniereCapture() }
        // Les appareils enregistrés avant l'ajout du champ d'identité n'ont pas
        // d'`idOrigine` : on le retrouve en comparant fabricant et modèle à la
        // configuration d'origine, pour ne pas les recréer à chaque envoi.
        reparerIdentites()
        reparerIdentitesActivites()
        forcerSauvegarde()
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
        var rolesBruts: [UUID: (chaines: Int?, volume: Int?)] = [:]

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
                                                    keyCode: keyCode, nomOrigine: nom))
                    }
                    let appareil = Appareil(
                        idOrigine: d["Id-"] as? Int,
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
                    let typeExistant = a["Type"] as? Int ?? 5
                    var nouvelle = Activite(nom: nom, type: typeExistant,
                                            idOrigine: a["Id-"] as? Int, etapes: [])
                    nouvelle.icone = a["Icon"] as? String
                    rolesBruts[nouvelle.id] = (
                        Modele.deviceIdDuRole("ChannelChangingActivityRole", dans: a),
                        Modele.deviceIdDuRole("VolumeActivityRole", dans: a))
                    nouvellesActivites.append(nouvelle)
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
            if let roles = rolesBruts[activite.id] {
                copie.roleChainesID = appareils.first { $0.idOrigine != nil && $0.idOrigine == roles.chaines }?.id
                copie.roleVolumeID = appareils.first { $0.idOrigine != nil && $0.idOrigine == roles.volume }?.id
            }
            copie.etapes = appareils.compactMap { appareil in
                guard let power = appareil.power else { return nil }
                return Activite.Etape(appareilID: appareil.id, commandeID: power.id,
                                      libelle: "Allumer \(appareil.nomAffiche)")
            }
            return copie
        }
        brute = objet
        reaffectations = [:]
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
        reaffectations = config.reaffectations ?? [:]
        journal = "Configuration chargée : \(appareils.count) appareil(s), "
            + "\(activites.count) activité(s)."
    }

    private func marquerModifie() {
        if chargementTermine { nonSynchronise = true }
    }

    private func sauvegarder() {
        guard chargementTermine else { return }
        let config = Configuration(appareils: appareils, activites: activites,
                                   reaffectations: reaffectations)
        guard let data = try? JSONEncoder().encode(config) else { return }
        do {
            try data.write(to: Self.fichier)
        } catch {
            journal = "Échec de l'enregistrement : \(error.localizedDescription)"
        }
    }

    /// Enregistrement explicite, avec retour visible.
    func enregistrer() {
        let config = Configuration(appareils: appareils, activites: activites,
                                   reaffectations: reaffectations)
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
        let config = Configuration(appareils: appareils, activites: activites,
                                   reaffectations: reaffectations)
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

    /// Écrit la configuration sur le disque sans dépendre des observateurs.
    func forcerSauvegarde() {
        let config = Configuration(appareils: appareils, activites: activites,
                                   reaffectations: reaffectations)
        guard let donnees = try? JSONEncoder().encode(config) else { return }
        try? donnees.write(to: Self.fichier)
    }

    /// Rétablit l'identité d'origine des appareils qui n'en ont pas encore,
    /// en comparant fabricant et modèle avec la configuration de référence.
    func reparerIdentites() {
        guard let reponses = brute?["responses"] as? [[String: Any]] else { return }
        var candidats: [(id: Int, fabricant: String, modele: String)] = []
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("DeviceList"),
                  let res = r["resource"] as? [String: Any],
                  let liste = res["DevicesWithFeatures"] as? [[String: Any]] else { continue }
            for dwf in liste {
                let d = dwf["Device"] as? [String: Any] ?? [:]
                guard let id = d["Id-"] as? Int else { continue }
                // Le « modèle » d'origine est souvent dans Name : la capture a
                // Manufacturer = Sony et ModelNumber = null, Name = « Sony TV ».
                let nom = (d["Name"] as? String) ?? ""
                let modele = (d["ModelNumber"] as? String) ?? nom
                candidats.append((id,
                                  (d["Manufacturer"] as? String ?? "").lowercased(),
                                  modele.lowercased()))
            }
        }
        guard !candidats.isEmpty else { return }
        var utilises = Set(appareils.compactMap { $0.idOrigine })
        for i in appareils.indices where appareils[i].idOrigine == nil {
            let notreNom = appareils[i].nomAffiche.lowercased()
            let notreModele = appareils[i].modele.lowercased()
            if let trouve = candidats.first(where: { c in
                !utilises.contains(c.id)
                    && (notreNom == c.modele || notreModele == c.modele
                        || notreNom == "\(c.fabricant) \(c.modele)")
            }) {
                appareils[i].idOrigine = trouve.id
                utilises.insert(trouve.id)
            }
        }
    }

    /// Rétablit l'identité d'origine des activités qui n'en ont pas encore,
    /// en comparant le nom à celui de la configuration de référence.
    func reparerIdentitesActivites() {
        guard let reponses = brute?["responses"] as? [[String: Any]] else {
            log("réparation activités : pas de configuration de référence"); return
        }
        var candidats: [(id: Int, nom: String)] = []
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("ActivityList"),
                  let res = r["resource"] as? [String: Any],
                  let liste = res["Activities"] as? [[String: Any]] else { continue }
            for a in liste {
                guard let id = a["Id-"] as? Int else { continue }
                let nom = (a["Name"] as? String) ?? (a["ActivityDisplayName"] as? String) ?? ""
                candidats.append((id, nom.lowercased()))
            }
        }
        log("réparation activités : \(candidats.count) candidate(s) dans la référence, "
            + "\(activites.count) activité(s) locale(s)")
        guard !candidats.isEmpty else { return }
        var utilises = Set(activites.compactMap { $0.idOrigine })
        for i in activites.indices where activites[i].idOrigine == nil {
            let nom = activites[i].nom.lowercased()
            if let t = candidats.first(where: { $0.nom == nom && !utilises.contains($0.id) }) {
                activites[i].idOrigine = t.id
                utilises.insert(t.id)
                log("identité d'activité rétablie : « \(activites[i].nom) » -> \(t.id)")
            }
        }
    }

    /// **Définit un fond d'écran local.**
    ///
    /// La télécommande ne télécharge pas l'image : elle la réclame à l'hôte
    /// pendant la synchronisation (relevé : `UserImages/100/<fichier>.png`).
    /// On peut donc la servir depuis un fichier du Mac, sans passer par
    /// Logitech : l'image est copiée dans `images/`, son nom est écrit dans le
    /// réglage `BackgroundImage`.
    func definirFondEcran(depuis chemin: String) {
        guard let source = NSImage(contentsOfFile: chemin) else {
            journal = "Image illisible : \(chemin)"; return
        }
        // 240×320, format de l'écran de la télécommande.
        let cible = NSSize(width: 240, height: 320)
        let redimensionnee = NSImage(size: cible)
        redimensionnee.lockFocus()
        NSColor.black.setFill()
        NSRect(origin: .zero, size: cible).fill()
        source.draw(in: NSRect(origin: .zero, size: cible),
                    from: NSRect(origin: .zero, size: source.size),
                    operation: .sourceOver, fraction: 1.0)
        redimensionnee.unlockFocus()

        guard let tiff = redimensionnee.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            journal = "Conversion de l'image impossible."; return
        }
        let nom = "fond-\(UUID().uuidString.prefix(8)).png"
        let dossier = Repondeur.dossierImages
        try? png.write(to: dossier.appendingPathComponent(nom))

        // Vignette 60×80, réclamée elle aussi par la télécommande.
        let petit = NSImage(size: NSSize(width: 60, height: 80))
        petit.lockFocus()
        redimensionnee.draw(in: NSRect(x: 0, y: 0, width: 60, height: 80))
        petit.unlockFocus()
        if let t2 = petit.tiffRepresentation, let b2 = NSBitmapImageRep(data: t2),
           let png2 = b2.representation(using: .png, properties: [:]) {
            let base = (nom as NSString).deletingPathExtension
            try? png2.write(to: dossier.appendingPathComponent("\(base)_small.png"))
        }

        // Fiche lue au moment de construire la configuration.
        let fiche: [String: Any] = ["cle": nom, "origine": chemin,
                                    "date": ISO8601DateFormatter().string(from: Date())]
        if let d = try? JSONSerialization.data(withJSONObject: fiche, options: [.prettyPrinted]) {
            try? d.write(to: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/HarmonyFull/fond-ecran.json"))
        }
        journal = "Fond d'écran local : \(nom) (\(png.count) octets). "
            + "Il sera transmis à la prochaine synchronisation."
    }

    /// Fond d'écran actuellement défini (nom de fichier), ou nil.
    var fondActuel: String? {
        let f = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyFull/fond-ecran.json")
        guard let d = try? Data(contentsOf: f),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let cle = o["cle"] as? String else { return nil }
        return cle
    }

    /// Aperçu du fond courant.
    var fondApercu: NSImage? {
        guard let cle = fondActuel else { return nil }
        return NSImage(contentsOf: Repondeur.dossierImages.appendingPathComponent(cle))
    }

    /// Retire le fond personnalisé : la télécommande revient à son fond d'origine.
    func supprimerFondEcran() {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyFull")
        if let cle = fondActuel {
            try? FileManager.default.removeItem(at: Repondeur.dossierImages.appendingPathComponent(cle))
            let baseNom = (cle as NSString).deletingPathExtension
            try? FileManager.default.removeItem(
                at: Repondeur.dossierImages.appendingPathComponent("\(baseNom)_small.png"))
        }
        try? FileManager.default.removeItem(at: base.appendingPathComponent("fond-ecran.json"))
        journal = "Fond d'écran personnalisé retiré : la télécommande reprendra son fond d'origine "
            + "à la prochaine synchronisation."
    }

    /// Supprime les doublons (même fabricant et même modèle).
    func dedoublonner() {
        var vus = Set<String>()
        appareils = appareils.filter { a in
            let cle = "\(a.fabricant)|\(a.modele)".lowercased()
            return vus.insert(cle).inserted
        }
    }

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

    func ajouterActivite(nom: String, type: Int = 5, icone: String? = nil,
                         appareilIDs: [UUID]) {
        let etapes = appareilIDs.compactMap { id -> Activite.Etape? in
            guard let appareil = appareils.first(where: { $0.id == id }),
                  let power = appareil.power else { return nil }
            return Activite.Etape(appareilID: id, commandeID: power.id,
                                  libelle: "Allumer \(appareil.nomAffiche)")
        }
        activites.append(Activite(nom: nom, type: type, icone: icone, etapes: etapes))
        journal = "Activité créée : \(nom) (\(etapes.count) étape(s))."
    }

    /// Renomme une activité (modification locale, transmise à l'écriture).
    /// Change l'icône officielle d'une activité.
    func definirIcone(_ id: UUID, _ guid: String?) {
        guard let i = activites.firstIndex(where: { $0.id == id }) else { return }
        activites[i].icone = guid
        journal = guid == nil ? "Icône remise par défaut"
                              : "Icône choisie (\(guid!.prefix(8))…)"
    }

    /// Image personnalisée d'une activité : redimensionnée aux formats de la
    /// télécommande (70×70 et vignette 40×40, PNG avec transparence, relevés
    /// dans `appscommon/asset/juniperactivity/` du firmware), puis rangée dans
    /// `images/` où `Repondeur` la servira pendant la synchronisation.
    func definirImagePerso(_ id: UUID, chemin: String) {
        guard let i = activites.firstIndex(where: { $0.id == id }) else { return }
        guard let source = NSImage(contentsOfFile: chemin) else {
            journal = "Image illisible : \(chemin)"; return
        }
        func png(_ cote: CGFloat) -> Data? {
            let cible = NSImage(size: NSSize(width: cote, height: cote))
            cible.lockFocus()
            NSGraphicsContext.current?.imageInterpolation = .high
            // Rogné au centre pour garder des proportions carrées.
            let s = source.size, c = min(s.width, s.height)
            source.draw(in: NSRect(x: 0, y: 0, width: cote, height: cote),
                        from: NSRect(x: (s.width - c) / 2, y: (s.height - c) / 2, width: c, height: c),
                        operation: .copy, fraction: 1)
            cible.unlockFocus()
            guard let tiff = cible.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
            return bitmap.representation(using: .png, properties: [:])
        }
        guard let grande = png(70), let petite = png(40) else {
            journal = "Conversion de l'image impossible."; return
        }
        retirerFichiersImage(activites[i].imagePerso)
        let base = "activite-\(UUID().uuidString.prefix(8).lowercased())"
        let dossier = Repondeur.dossierImages
        try? grande.write(to: dossier.appendingPathComponent("\(base).png"))
        try? petite.write(to: dossier.appendingPathComponent("\(base)_small.png"))
        activites[i].imagePerso = "\(base).png"
        journal = "Image personnalisée : \(base).png (transmise à la prochaine synchronisation)."
    }

    func retirerImagePerso(_ id: UUID) {
        guard let i = activites.firstIndex(where: { $0.id == id }) else { return }
        retirerFichiersImage(activites[i].imagePerso)
        activites[i].imagePerso = nil
        journal = "Image personnalisée retirée."
    }

    private func retirerFichiersImage(_ nom: String?) {
        guard let nom else { return }
        let base = (nom as NSString).deletingPathExtension
        for f in ["\(base).png", "\(base)_small.png"] {
            try? FileManager.default.removeItem(at: Repondeur.dossierImages.appendingPathComponent(f))
        }
    }

    /// Image personnalisée (taille normale) pour l'affichage dans l'application.
    func imagePerso(de activite: Activite) -> NSImage? {
        guard let nom = activite.imagePerso else { return nil }
        return NSImage(contentsOf: Repondeur.dossierImages.appendingPathComponent(nom))
    }

    func renommerActivite(_ index: Int, _ nom: String) {
        guard index >= 0, index < activites.count else { return }
        activites[index].nom = nom
        journal = "Activité renommée : \(nom)"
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

    /// Construit la configuration à écrire : part de la configuration capturée
    /// (structure valide) et applique les modifications faites dans l'application.
    func construireConfiguration() -> String? {
        guard var objet = brute,
              let reponses = objet["responses"] as? [[String: Any]] else { return nil }
        var nouvelles = reponses

        for (i, r) in reponses.enumerated() {
            guard let uri = r["uri"] as? String,
                  var ressource = r["resource"] as? [String: Any] else { continue }

            if uri.contains("DeviceList"),
               var liste = ressource["DevicesWithFeatures"] as? [[String: Any]] {
                // Appariement PAR IDENTITÉ : chaque appareil d'origine est
                // retrouvé par son « Id- », jamais par sa position. Un
                // appariement par position décalait tous les noms dès qu'un
                // appareil était supprimé (deux « Apple TV » sur la
                // télécommande).
                var restants: [[String: Any]] = []
                for dwf in liste {
                    var d = dwf["Device"] as? [String: Any] ?? [:]
                    let identifiant = d["Id-"] as? Int
                    if let identifiant,
                       let nôtre = appareils.first(where: { $0.idOrigine == identifiant }) {
                        d["Name"] = nôtre.nomAffiche
                        d["Manufacturer"] = nôtre.fabricant
                        d["ModelNumber"] = nôtre.modele
                        var copie = dwf
                        copie["Device"] = d
                        copie["Commands"] = Modele.commandesAEcrire(
                            nôtre, originales: dwf["Commands"] as? [[String: Any]] ?? [])
                        restants.append(copie)      // conservé
                    }
                    // Sinon : appareil supprimé dans l'application -> retiré
                }
                liste = restants
                // Les appareils ajoutés dans l'application sont transmis aussi.
                // Appareils ajoutés dans l'application (aucune identité
                // d'origine) : transmis avec un identifiant neuf.
                var prochainId = (liste.compactMap {
                    ($0["Device"] as? [String: Any])?["Id-"] as? Int }.max()
                    ?? (brute?["responses"] as? [[String: Any]])?
                        .compactMap { r in
                            (r["resource"] as? [String: Any])?["DevicesWithFeatures"]
                                as? [[String: Any]] }
                        .flatMap { $0 }
                        .compactMap { ($0["Device"] as? [String: Any])?["Id-"] as? Int }
                        .max() ?? 84028673) + 1
                for appareil in appareils where appareil.idOrigine == nil {
                    liste.append([
                        "Commands": appareil.commandes.map { c in
                            ["Name": c.nom, "KeyCode": c.keyCode, "IsLearned": false]
                        },
                        "Device": ["Name": appareil.nomAffiche,
                                   "Manufacturer": appareil.fabricant,
                                   "ModelNumber": appareil.modele,
                                   "Id-": prochainId],
                        "DeviceFeatures": [],
                    ])
                    prochainId += 1
                }
                ressource["DevicesWithFeatures"] = liste
            }

            if uri.contains("ActivityList"),
               var liste = ressource["Activities"] as? [[String: Any]] {
                // Le nom affiché par la télécommande est le champ « Name » ;
                // « ActivityDisplayName » est nul dans la base d'origine.
                // Appariement PAR IDENTITÉ, comme pour les appareils : une
                // activité supprimée dans l'application disparaît, et les
                // autres ne se décalent pas.
                var restantes: [[String: Any]] = []
                for a0 in liste {
                    var a = a0
                    let identifiant = a["Id-"] as? Int
                    guard let identifiant,
                          let notre = activites.first(where: { $0.idOrigine == identifiant })
                    else { continue }        // supprimée dans l'application
                    a["Name"] = notre.nom
                    let type = TypesActivite(rawValue: notre.type)
                    a["Type"] = notre.type
                    a["SuggestedDisplay"] = type?.code ?? "Custom"
                    // L'ICÔNE est TOUJOURS transmise : c'était l'oubli qui
                    // laissait les icônes d'origine sur la télécommande.
                    a["Icon"] = notre.icone
                        ?? type?.icone
                        ?? "_53469038-7E1C-4241-B9BD-BAE95CC0509C"
                    Modele.appliquerImage(notre, a: &a)
                    appliquerRoles(notre, a: &a, modeles: liste)
                    restantes.append(a)
                }
                liste = restantes
                // Une activité doit être complète (Id-, Roles, Type, dates…).
                // On clone donc une activité valide et on l'adapte : c'est la
                // seule forme que la télécommande accepte.
                if let modele = liste.first {
                    var prochainId = (liste.compactMap { $0["Id-"] as? Int }.max() ?? 54050008) + 1
                    for activite in activites where activite.idOrigine == nil {
                        var clone = modele
                        clone["Id-"] = prochainId
                        prochainId += 1
                        clone["Name"] = activite.nom
                        clone["ActivityDisplayName"] = NSNull()
                        // Le TYPE détermine l'icône affichée par la télécommande.
                        let type = TypesActivite(rawValue: activite.type)
                        clone["Type"] = activite.type
                        clone["SuggestedDisplay"] = type?.code ?? "Custom"
                        // L'icône affichée par la télécommande vient de ce champ.
                        clone["Icon"] = activite.icone
                            ?? type?.icone
                            ?? "_53469038-7E1C-4241-B9BD-BAE95CC0509C"
                        Modele.appliquerImage(activite, a: &clone)
                        appliquerRoles(activite, a: &clone, modeles: liste)
                        let ordre = (liste.compactMap { $0["ActivityOrder"] as? Int }.max() ?? 0) + 1
                        clone["ActivityOrder"] = ordre
                        let maintenant = Int(Date().timeIntervalSince1970 * 1000)
                        clone["DateCreated"] = "/Date(\(maintenant)+0000)/"
                        clone["DateModified"] = "/Date(\(maintenant)+0000)/"
                        clone["IsDefault"] = false
                        liste.append(clone)
                    }
                }
                ressource["Activities"] = liste
            }

            nouvelles[i]["resource"] = ressource
        }

        // Fond d'écran envoyé par l'application en ligne : son nom de fichier
        // est écrit dans le réglage « BackgroundImage » de la télécommande.
        if let dossier = Optional(FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/HarmonyFull")),
           let donnees = try? Data(contentsOf: dossier.appendingPathComponent("fond-ecran.json")),
           let fiche = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any],
           let cle = fiche["cle"] as? String, !cle.isEmpty {
            for (i, r) in nouvelles.enumerated() {
                guard let uri = r["uri"] as? String, uri.contains("/Settings"),
                      var res = r["resource"] as? [String: Any],
                      var reglages = res["Settings"] as? [[String: Any]] else { continue }
                for (k, reglage) in reglages.enumerated() {
                    switch reglage["Name"] as? String {
                    case "BackgroundImage":
                        // La page officielle écrit « Values[0] » ; on aligne
                        // aussi DefaultValue, les deux lectures existant.
                        var modifie = reglage
                        modifie["Values"] = [cle]
                        modifie["DefaultValue"] = cle
                        reglages[k] = modifie
                        journal = "Fond d'écran appliqué : \(cle)"
                    case "UserImages":
                        // La télécommande n'accepte que les images listées ici :
                        // sans cette entrée, le fond est ignoré.
                        var valeurs = (reglage["Values"] as? [String]) ?? []
                        if !valeurs.contains(cle) { valeurs.append(cle) }
                        var modifie = reglage
                        modifie["Values"] = valeurs
                        reglages[k] = modifie
                        journal += " · ajouté à UserImages"
                    default:
                        break
                    }
                }
                res["Settings"] = reglages
                nouvelles[i]["resource"] = res
                log("FOND: BackgroundImage = \(cle)")
            }
        }

        appliquerReaffectations(&nouvelles)

        objet["responses"] = nouvelles
        guard let donnees = try? JSONSerialization.data(withJSONObject: objet,
                                                        options: [.sortedKeys]) else { return nil }
        return String(data: donnees, encoding: .utf8)
    }
}

// MARK: - Envoi vers la télécommande

extension Modele {
    /// Écrit la configuration capturée dans la télécommande, par le protocole.
    ///
    /// Le format attendu par le matériel est la réponse proxy de Logitech :
    /// en-tête `vnd.logitech.proxy/vnd.logitech.response?write&sessionId=…`
    /// puis le corps encodé en URL, précédé de `Content-Length`.
    func ecrireDansLaTelecommande(
        _ telecommande: Telecommande,
        completion: @escaping (ResultatSynchro) -> Void = { _ in }
    ) {
        guard let contenu = construireConfiguration() else {
            journal = "Aucune configuration à écrire : importez d'abord une configuration."
            completion(ResultatSynchro(etat: .echec, rapport: journal))
            return
        }
        _ = contenu
        statut = "Synchronisation en cours…"
        journal = "Synchronisation avec la télécommande…"
        progression = 0
        etapeSync = "Démarrage"
        syncEnCours = true
        telecommande.synchroniserAvecResultat(
            ressources: Repondeur.ressources(de: configurationAEnvoyer),
            progres: { [weak self] etape, fraction in
                guard let self else { return }
                self.etapeSync = etape
                self.progression = fraction
            }) { resultat in
            self.syncEnCours = false
            self.progression = resultat.etat == .appliquee ? 1 : self.progression
            self.etapeSync = resultat.etat == .appliquee ? "Terminé" : "Échec"
            self.statut = resultat.resume
            if resultat.etat == .appliquee { self.nonSynchronise = false }
            self.journal = resultat.rapport + "\n\n\(self.appareils.count) appareil(s), "
                + "\(self.activites.count) activité(s) dans la configuration."
            completion(resultat)
        }
    }
}

// MARK: - Réglages de la télécommande et boutons

extension Modele {

    /// Les réglages modifiables de la télécommande (13 dans la base).
    func lireReglages() -> [String: String] {
        guard let reponses = brute?["responses"] as? [[String: Any]] else { return [:] }
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("/Settings"),
                  let res = r["resource"] as? [String: Any],
                  let liste = res["Settings"] as? [[String: Any]] else { continue }
            var table: [String: String] = [:]
            for s in liste {
                guard let nom = s["Name"] as? String else { continue }
                table[nom] = (s["DefaultValue"] as? String) ?? ""
            }
            // Le fond choisi localement prime sur la valeur de la capture.
            if let fond = fondActuel { table["BackgroundImage"] = fond }
            return table
        }
        return [:]
    }

    func modifierReglage(_ nom: String, valeur: String) {
        guard var reponses = brute?["responses"] as? [[String: Any]] else { return }
        for (i, r) in reponses.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains("/Settings"),
                  var res = r["resource"] as? [String: Any],
                  var liste = res["Settings"] as? [[String: Any]] else { continue }
            for (k, s) in liste.enumerated() where (s["Name"] as? String) == nom {
                var modifie = s
                modifie["DefaultValue"] = valeur
                liste[k] = modifie
            }
            res["Settings"] = liste
            reponses[i]["resource"] = res
        }
        brute?["responses"] = reponses
        journal = "Réglage modifié : \(nom) = \(valeur)"
    }

    /// Boutons programmables : (contexte, bouton, commande).
    func lireBoutons() -> [(contexte: String, bouton: String, commande: String)] {
        guard let reponses = brute?["responses"] as? [[String: Any]] else { return [] }
        var nomsAppareils: [Int: String] = [:]
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("DeviceList"),
                  let res = r["resource"] as? [String: Any],
                  let liste = res["DevicesWithFeatures"] as? [[String: Any]] else { continue }
            for dwf in liste {
                let d = dwf["Device"] as? [String: Any] ?? [:]
                if let id = d["Id-"] as? Int {
                    nomsAppareils[id] = (d["Name"] as? String)
                        ?? "\(d["Manufacturer"] as? String ?? "") \(d["ModelNumber"] as? String ?? "")"
                }
            }
        }
        var resultat: [(String, String, String)] = []
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("MapList"),
                  let res = r["resource"] as? [String: Any],
                  let cartes = res["ButtonMaps"] as? [[String: Any]] else { continue }
            for carte in cartes {
                let contexte = (carte["DeviceId-"] as? Int).flatMap { nomsAppareils[$0] }
                    ?? "Activité"
                guard let boutons = carte["Buttons"] as? [[String: Any]] else { continue }
                for b in boutons {
                    let action = b["ButtonAction"] as? [String: Any] ?? [:]
                    let commande = action["CommandName"] as? String ?? "—"
                    let id = (b["ButtonId"] as? Int).map(String.init) ?? "?"
                    resultat.append((contexte, "Bouton \(id)", commande))
                }
            }
        }
        return resultat
    }

    /// Nom de la télécommande tel qu'enregistré dans ses réglages.
    func nomTelecommande() -> String {
        guard let reponses = brute?["responses"] as? [[String: Any]] else { return "Harmony" }
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("/Settings"),
                  let res = r["resource"] as? [String: Any],
                  let nom = res["RemoteName"] as? String else { continue }
            return nom
        }
        return "Harmony"
    }
}


// MARK: - Modifications depuis l'interface

extension Modele {
    func definirType(_ id: UUID, _ type: Int) {
        guard let i = activites.firstIndex(where: { $0.id == id }) else { return }
        activites[i].type = type
    }

    func deplacerEtapes(_ id: UUID, de source: IndexSet, vers destination: Int) {
        guard let i = activites.firstIndex(where: { $0.id == id }) else { return }
        activites[i].etapes.move(fromOffsets: source, toOffset: destination)
    }

    func modifierAppareil(_ id: UUID, fabricant: String, modele: String) {
        guard let i = appareils.firstIndex(where: { $0.id == id }) else { return }
        appareils[i].fabricant = fabricant
        appareils[i].modele = modele
    }
}

// MARK: - Image personnalisée dans ActivityList

extension Modele {
    /// Base d'URI des images d'activité. La télécommande demande à l'hôte
    /// `BaseImageUri + ImageKey` pendant la synchronisation ; `Repondeur` sert le
    /// fichier depuis `images/` d'après son seul nom, aucun accès réseau n'a donc
    /// lieu. On garde la forme des URI Logitech, déjà acceptée par la
    /// télécommande pour le fond d'écran.
    static let baseImagesActivite = "https://rcbu-prod-ssl-amr.myharmony.com/"

    /// Renseigne `ImageKey` / `BaseImageUri` d'une activité de `ActivityList`.
    /// - image personnalisée : `Activity/<fichier>.png` ;
    /// - icône officielle choisie explicitement : l'image éventuelle est retirée,
    ///   sinon elle masquerait l'icône (`ImageKey` est prioritaire sur `Icon`) ;
    /// - sinon l'activité garde son image d'origine.
    static func appliquerImage(_ activite: Activite, a: inout [String: Any]) {
        if let nom = activite.imagePerso {
            a["ImageKey"] = "Activity/\(nom)"
            a["BaseImageUri"] = baseImagesActivite
        } else if activite.icone != nil || activite.idOrigine == nil {
            a["ImageKey"] = NSNull()
            a["BaseImageUri"] = NSNull()
        }
    }
}


// MARK: - Commandes, rôles et boutons

/// Une touche programmée dans une carte de boutons.
struct ToucheProgrammee: Identifiable {
    var id: String { cle }
    let cle: String            // « carte|bouton » : sert aussi de clé de réaffectation
    let contexte: String
    let bouton: String
    let commande: String       // commande effective (réaffectation comprise)
    let modifiee: Bool
    let appareilID: Int?       // appareil dont on peut choisir les commandes
}

extension Modele {
    // Commandes d'un appareil

    /// Renomme une commande. La commande d'origine est retrouvée par son nom
    /// d'origine au moment de l'écriture.
    func renommerCommande(_ appareilID: UUID, _ commandeID: UUID, _ nom: String) {
        let propre = nom.trimmingCharacters(in: .whitespaces)
        guard !propre.isEmpty,
              let i = appareils.firstIndex(where: { $0.id == appareilID }),
              let k = appareils[i].commandes.firstIndex(where: { $0.id == commandeID }),
              appareils[i].commandes[k].nom != propre,
              !appareils[i].commandes.contains(where: { $0.nom == propre }) else { return }
        if appareils[i].commandes[k].nomOrigine == nil,
           appareils[i].commandes[k].apprisFichier == nil {
            appareils[i].commandes[k].nomOrigine = appareils[i].commandes[k].nom
        }
        appareils[i].commandes[k].nom = propre
    }

    func supprimerCommande(_ appareilID: UUID, _ commandeID: UUID) {
        guard let i = appareils.firstIndex(where: { $0.id == appareilID }) else { return }
        appareils[i].commandes.removeAll { $0.id == commandeID }
    }

    /// Ajoute une commande copiée d'un autre appareil (même code IR).
    func ajouterCommande(_ appareilID: UUID, copieDe commande: CommandeIR, nom: String) {
        let propre = nom.trimmingCharacters(in: .whitespaces)
        guard !propre.isEmpty,
              let i = appareils.firstIndex(where: { $0.id == appareilID }),
              !appareils[i].commandes.contains(where: { $0.nom == propre }) else { return }
        appareils[i].commandes.append(
            CommandeIR(nom: propre, protocole: commande.protocole, keyCode: commande.keyCode))
    }

    /// Commande apprise : conservée sur le Mac, jamais envoyée à la télécommande
    /// (le format d'une commande apprise n'est pas vérifié sur matériel).
    func ajouterCommandeApprise(_ appareilID: UUID, nom: String, fichier: String) {
        guard let i = appareils.firstIndex(where: { $0.id == appareilID }) else { return }
        let propre = nom.trimmingCharacters(in: .whitespaces)
        guard !propre.isEmpty, !appareils[i].commandes.contains(where: { $0.nom == propre }) else { return }
        appareils[i].commandes.append(
            CommandeIR(nom: propre, protocole: "Appris", keyCode: "", apprisFichier: fichier))
    }

    /// Commandes à écrire pour un appareil déjà présent dans la configuration :
    /// les commandes d'origine sont conservées telles quelles (renommées si
    /// besoin), celles supprimées disparaissent, les ajoutées sont créées.
    static func commandesAEcrire(_ appareil: Appareil,
                                 originales: [[String: Any]]) -> [[String: Any]] {
        var resultat: [[String: Any]] = []
        var nomsOrigine = Set<String>()
        for c0 in originales {
            guard let n0 = c0["Name"] as? String else { resultat.append(c0); continue }
            nomsOrigine.insert(n0)
            guard let notre = appareil.commandes.first(where: {
                $0.apprisFichier == nil && ($0.nomOrigine ?? $0.nom) == n0 }) else { continue }
            var c = c0
            c["Name"] = notre.nom
            resultat.append(c)
        }
        for c in appareil.commandes where c.apprisFichier == nil {
            if nomsOrigine.contains(c.nomOrigine ?? c.nom) { continue }
            resultat.append(["Name": c.nom, "KeyCode": c.keyCode, "IsLearned": false])
        }
        return resultat
    }

    // Rôles d'activité

    static func deviceIdDuRole(_ type: String, dans activite: [String: Any]) -> Int? {
        for r in activite["Roles"] as? [[String: Any]] ?? [] {
            if String(describing: r["__type"] ?? "").contains(type) { return r["DeviceId-"] as? Int }
        }
        return nil
    }

    /// Réécrit les rôles chaînes / volume. On ne fabrique jamais un rôle : on
    /// modifie le rôle existant, ou on copie celui d'une autre activité.
    func appliquerRoles(_ activite: Activite, a: inout [String: Any], modeles: [[String: Any]]) {
        let reglages: [(String, UUID?)] = [
            ("ChannelChangingActivityRole", activite.roleChainesID),
            ("VolumeActivityRole", activite.roleVolumeID),
        ]
        for (type, appareilID) in reglages {
            guard let appareilID,
                  let cible = appareils.first(where: { $0.id == appareilID })?.idOrigine else { continue }
            var roles = a["Roles"] as? [[String: Any]] ?? []
            if let k = roles.firstIndex(where: { String(describing: $0["__type"] ?? "").contains(type) }) {
                roles[k]["DeviceId-"] = cible
            } else if let modele = Modele.roleModele(type, parmi: modeles) {
                var copie = modele
                copie["DeviceId-"] = cible
                roles.append(copie)
            } else { continue }
            a["Roles"] = roles
        }
    }

    static func roleModele(_ type: String, parmi activites: [[String: Any]]) -> [String: Any]? {
        for act in activites {
            for r in act["Roles"] as? [[String: Any]] ?? [] {
                if String(describing: r["__type"] ?? "").contains(type) { return r }
            }
        }
        return nil
    }

    func definirRoleChaines(_ id: UUID, _ appareil: UUID?) {
        guard let i = activites.firstIndex(where: { $0.id == id }) else { return }
        activites[i].roleChainesID = appareil
    }

    func definirRoleVolume(_ id: UUID, _ appareil: UUID?) {
        guard let i = activites.firstIndex(where: { $0.id == id }) else { return }
        activites[i].roleVolumeID = appareil
    }

    // Boutons

    /// Touches de toutes les cartes de boutons, réaffectations comprises.
    func lireTouches() -> [ToucheProgrammee] {
        guard let reponses = brute?["responses"] as? [[String: Any]] else { return [] }
        var noms: [Int: String] = [:]
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("DeviceList"),
                  let res = r["resource"] as? [String: Any],
                  let liste = res["DevicesWithFeatures"] as? [[String: Any]] else { continue }
            for dwf in liste {
                let d = dwf["Device"] as? [String: Any] ?? [:]
                if let id = d["Id-"] as? Int {
                    noms[id] = (d["Name"] as? String)
                        ?? "\(d["Manufacturer"] as? String ?? "") \(d["ModelNumber"] as? String ?? "")"
                }
            }
        }
        var touches: [ToucheProgrammee] = []
        var numero = 0
        for r in reponses {
            guard let uri = r["uri"] as? String, uri.contains("MapList"),
                  let res = r["resource"] as? [String: Any],
                  let cartes = res["ButtonMaps"] as? [[String: Any]] else { continue }
            for carte in cartes {
                let idCarte = numero
                numero += 1
                let idAppareil = carte["DeviceId-"] as? Int
                let contexte = idAppareil.flatMap { noms[$0] } ?? "Activité"
                guard let boutons = carte["Buttons"] as? [[String: Any]] else { continue }
                for b in boutons {
                    let action = b["ButtonAction"] as? [String: Any] ?? [:]
                    let origine = action["CommandName"] as? String ?? "—"
                    let bouton = (b["ButtonId"] as? Int).map(String.init) ?? "?"
                    let cle = "\(idCarte)|\(bouton)"
                    let nouvelle = reaffectations[cle]
                    touches.append(ToucheProgrammee(
                        cle: cle, contexte: contexte, bouton: "Bouton \(bouton)",
                        commande: nouvelle ?? origine, modifiee: nouvelle != nil,
                        appareilID: (action["DeviceId-"] as? Int) ?? idAppareil))
                }
            }
        }
        return touches
    }

    /// Commandes proposées pour une touche (celles de l'appareil visé).
    func commandesDisponibles(pourAppareilOrigine id: Int?) -> [String] {
        guard let id, let a = appareils.first(where: { $0.idOrigine == id }) else { return [] }
        return a.commandes.filter { $0.apprisFichier == nil }.map(\.nom)
    }

    func reaffecter(_ cle: String, _ commande: String?) {
        if let commande { reaffectations[cle] = commande } else { reaffectations[cle] = nil }
    }

    func appliquerReaffectations(_ reponses: inout [[String: Any]]) {
        guard !reaffectations.isEmpty else { return }
        var numero = 0
        for (i, r) in reponses.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains("MapList"),
                  var res = r["resource"] as? [String: Any],
                  var cartes = res["ButtonMaps"] as? [[String: Any]] else { continue }
            for (c, carte) in cartes.enumerated() {
                let idCarte = numero
                numero += 1
                guard var boutons = carte["Buttons"] as? [[String: Any]] else { continue }
                for (k, b) in boutons.enumerated() {
                    let bouton = (b["ButtonId"] as? Int).map(String.init) ?? "?"
                    guard let nom = reaffectations["\(idCarte)|\(bouton)"],
                          var action = b["ButtonAction"] as? [String: Any] else { continue }
                    action["CommandName"] = nom
                    var copie = b
                    copie["ButtonAction"] = action
                    boutons[k] = copie
                }
                var carteModifiee = carte
                carteModifiee["Buttons"] = boutons
                cartes[c] = carteModifiee
            }
            res["ButtonMaps"] = cartes
            reponses[i]["resource"] = res
        }
    }
}
