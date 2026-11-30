import SwiftUI
import AppKit

// MARK: - Modèle

/// Un appareil tel qu'affiché dans la liste.
struct Appareil: Identifiable {
    let id = UUID()
    var index: Int
    var nom: String
    var fabricant: String
    var modele: String
    var nbCommandes: Int
}

/// Une activité telle qu'affichée dans la liste.
struct Activite: Identifiable {
    let id = UUID()
    var index: Int
    var nom: String
    var ordre: Int
}

/// Protocole infrarouge disponible dans la configuration.
struct Protocole: Identifiable, Hashable {
    let id: Int
    let nom: String
}

/// État complet de l'application locale.
@MainActor
final class LocalModel: ObservableObject {
    @Published var appareils: [Appareil] = []
    @Published var activites: [Activite] = []
    @Published var protocoles: [Protocole] = []
    @Published var nomConfiguration: String?
    @Published var statut: String = "Recherche de la télécommande…"
    @Published var detectee: Bool = false
    @Published var journal: String = ""
    @Published var sauvegardes: [String] = []
    @Published var configurations: [URL] = []

    private let hid: HarmonyHID
    private var configuration: [String: Any]?
    private var chemin: URL?

    init(hid: HarmonyHID) {
        self.hid = hid
        rafraichirDisque()
        mettreAJourDetection()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.mettreAJourDetection() }
        }
    }

    // MARK: Détection

    func mettreAJourDetection() {
        detectee = hid.firstReadyDeviceId() != nil
        statut = detectee
            ? "Télécommande détectée · mode local, sans serveur"
            : "Aucune télécommande détectée · mode local, sans serveur"
    }

    // MARK: Disque

    func rafraichirDisque() {
        let fm = FileManager.default
        sauvegardes = ((try? fm.contentsOfDirectory(atPath: Self.dossierSauvegardes.path)) ?? []).sorted()
        configurations = Self.fichiersConfiguration
    }

    static var dossierSauvegardes: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/sauvegardes")
    }
    static var dossierConfiguration: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/configuration")
    }
    static var fichiersConfiguration: [URL] {
        let noms = (try? FileManager.default.contentsOfDirectory(
            atPath: dossierConfiguration.path)) ?? []
        return noms.filter { $0.hasSuffix(".json") }.sorted()
            .map { dossierConfiguration.appendingPathComponent($0) }
    }

    // MARK: Télécommande

    func lireEtat() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            journal = "Télécommande non détectée. Branchez-la en USB."
            return
        }
        journal = "Lecture de l'état…"
        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                guard let data, !data.isEmpty else {
                    self.journal = "Aucune réponse de la télécommande.\n"
                        + "Menu Session → Réarmer la télécommande, puis réessayez."
                    return
                }
                self.journal = String(decoding: data, as: UTF8.self)
            }
        }
    }

    func sauvegarder() {
        guard let deviceId = hid.firstReadyDeviceId() else {
            journal = "Télécommande non détectée : sauvegarde impossible."
            return
        }
        let horodatage = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let destination = Self.dossierSauvegardes.appendingPathComponent(horodatage)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        hid.readRemoteFile(deviceId: deviceId, path: "/sys/sysinfo") { data in
            if let data, !data.isEmpty {
                try? data.write(to: destination.appendingPathComponent("sysinfo"))
            }
        }
        journal = "Sauvegarde archivée :\n\(destination.lastPathComponent)"
        rafraichirDisque()
    }

    // MARK: Configuration

    func charger(_ url: URL) {
        guard let data = try? Data(contentsOf: url),
              let objet = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            journal = "Fichier illisible : ce n'est pas une configuration Harmony."
            return
        }
        configuration = objet
        chemin = url
        nomConfiguration = url.lastPathComponent
        extraireListes()
        journal = "Configuration chargée : \(url.lastPathComponent)\n"
            + "\(appareils.count) appareil(s), \(activites.count) activité(s), "
            + "\(protocoles.count) protocole(s)."
    }

    func chargerDerniere() {
        if let derniere = Self.fichiersConfiguration.last { charger(derniere) }
        else { journal = "Aucune configuration capturée pour l'instant." }
    }

    private func extraireListes() {
        appareils = []; activites = []; protocoles = []
        guard let ressources = configuration?["responses"] as? [[String: Any]] else { return }
        for r in ressources {
            guard let uri = r["uri"] as? String,
                  let res = r["resource"] as? [String: Any] else { continue }
            if uri.contains("DeviceList"), let liste = res["DevicesWithFeatures"] as? [[String: Any]] {
                appareils = liste.enumerated().map { i, dwf in
                    let d = dwf["Device"] as? [String: Any] ?? [:]
                    return Appareil(index: i,
                                    nom: (d["Name"] as? String)
                                        ?? ((d["Manufacturer"] as? String ?? "")
                                            + " " + (d["ModelNumber"] as? String ?? ""))
                                            .trimmingCharacters(in: .whitespaces),
                                    fabricant: d["Manufacturer"] as? String ?? "—",
                                    modele: d["ModelNumber"] as? String ?? "—",
                                    nbCommandes: (dwf["Commands"] as? [Any])?.count ?? 0)
                }
            }
            if uri.contains("ActivityList"), let liste = res["Activities"] as? [[String: Any]] {
                activites = liste.enumerated().map { i, a in
                    Activite(index: i,
                             nom: (a["ActivityDisplayName"] as? String) ?? "Activité \(i + 1)",
                             ordre: a["ActivityOrder"] as? Int ?? 0)
                }
            }
            if uri.contains("ProtocolList"), let liste = res["Protocols"] as? [[String: Any]] {
                protocoles = liste.compactMap { p in
                    guard let id = p["Id-"] as? Int, let nom = p["Name"] as? String else { return nil }
                    return Protocole(id: id, nom: nom)
                }
            }
        }
    }

    // MARK: Édition

    func renommerAppareil(_ index: Int, _ nom: String) {
        modifier(cible: "DeviceList", cle: "DevicesWithFeatures", index: index) { dwf in
            var d = dwf["Device"] as? [String: Any] ?? [:]
            d["Name"] = nom
            dwf["Device"] = d
        }
        extraireListes()
    }

    func renommerActivite(_ index: Int, _ nom: String) {
        modifier(cible: "ActivityList", cle: "Activities", index: index) { a in
            a["ActivityDisplayName"] = nom
        }
        extraireListes()
    }

    func supprimerAppareil(_ index: Int) { supprimer(cible: "DeviceList", cle: "DevicesWithFeatures", index: index) }
    func supprimerActivite(_ index: Int) { supprimer(cible: "ActivityList", cle: "Activities", index: index) }

    /// Ajoute un appareil avec une commande d'alimentation construite à partir
    /// d'un protocole présent dans la configuration.
    func ajouterAppareil(fabricant: String, modele: String, protocole: Protocole,
                         codeHex: String, repetitions: Int) {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else {
            journal = "Chargez d'abord une configuration."; return
        }
        let keyCode = "G:\(protocole.nom):()(0x\(codeHex.uppercased()))():\(repetitions)"
        let commande: [String: Any] = [
            "Name": "PowerToggle",
            "KeyCode": keyCode,
            "ProtocolId": protocole.id,
            "Parameters": NSNull(),
            "IsLearned": false,
            "CommandTypeId": "Power",
            "FunctionGroupId": 0,
        ]
        let nouvelAppareil: [String: Any] = [
            "Commands": [commande],
            "Device": [
                "Name": modele.isEmpty ? fabricant : "\(fabricant) \(modele)",
                "Manufacturer": fabricant,
                "ModelNumber": modele,
            ],
            "DeviceFeatures": [],
        ]
        for (i, r) in ressources.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains("DeviceList"),
                  var res = r["resource"] as? [String: Any] else { continue }
            var liste = res["DevicesWithFeatures"] as? [[String: Any]] ?? []
            liste.append(nouvelAppareil)
            res["DevicesWithFeatures"] = liste
            var nouvelle = ressources
            nouvelle[i]["resource"] = res
            configuration?["responses"] = nouvelle
            extraireListes()
            journal = "Appareil ajouté : \(fabricant) \(modele)\nCode : \(keyCode)"
            return
        }
    }

    func ajouterActivite(nom: String) {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else {
            journal = "Chargez d'abord une configuration."; return
        }
        for (i, r) in ressources.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains("ActivityList"),
                  var res = r["resource"] as? [String: Any] else { continue }
            var liste = res["Activities"] as? [[String: Any]] ?? []
            let prochain = (liste.compactMap { $0["ActivityOrder"] as? Int }.max() ?? 0) + 1
            liste.append([
                "ActivityDisplayName": nom,
                "ActivityOrder": prochain,
                "Activities": [],
            ])
            res["Activities"] = liste
            var nouvelle = ressources
            nouvelle[i]["resource"] = res
            configuration?["responses"] = nouvelle
            extraireListes()
            journal = "Activité ajoutée : \(nom)"
            return
        }
    }

    private func modifier(cible: String, cle: String, index: Int,
                          _ modification: (inout [String: Any]) -> Void) {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else { return }
        for (i, r) in ressources.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains(cible),
                  var res = r["resource"] as? [String: Any],
                  var liste = res[cle] as? [[String: Any]], index < liste.count else { continue }
            modification(&liste[index])
            res[cle] = liste
            var nouvelle = ressources
            nouvelle[i]["resource"] = res
            configuration?["responses"] = nouvelle
            return
        }
    }

    private func supprimer(cible: String, cle: String, index: Int) {
        guard let ressources = configuration?["responses"] as? [[String: Any]] else { return }
        for (i, r) in ressources.enumerated() {
            guard let uri = r["uri"] as? String, uri.contains(cible),
                  var res = r["resource"] as? [String: Any],
                  var liste = res[cle] as? [[String: Any]], index < liste.count else { continue }
            liste.remove(at: index)
            res[cle] = liste
            var nouvelle = ressources
            nouvelle[i]["resource"] = res
            configuration?["responses"] = nouvelle
            extraireListes()
            return
        }
    }

    // MARK: Enregistrement / écriture

    func enregistrer(_ url: URL) -> Bool {
        guard let configuration,
              let data = try? JSONSerialization.data(withJSONObject: configuration,
                                                     options: [.prettyPrinted, .sortedKeys]) else {
            journal = "Enregistrement impossible."
            return false
        }
        do {
            try data.write(to: url)
            chemin = url
            nomConfiguration = url.lastPathComponent
            journal = "Configuration enregistrée : \(url.lastPathComponent)"
            rafraichirDisque()
            return true
        } catch {
            journal = "Enregistrement impossible : \(error.localizedDescription)"
            return false
        }
    }

    func ecrireDansLaTelecommande() {
        guard let chemin,
              let deviceId = hid.firstReadyDeviceId(),
              let data = try? Data(contentsOf: chemin),
              let contenu = String(data: data, encoding: .utf8) else {
            journal = "Écriture impossible : configuration ou télécommande indisponible."
            return
        }
        let encode = contenu.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? contenu
        journal = "Écriture en cours (\(encode.utf8.count) octets)…"
        let session = UUID().uuidString
        hid.writeHLAPI(deviceId: deviceId, texte: "Content-Length: \(encode.utf8.count)") { [weak self] ok in
            Task { @MainActor in
                guard let self else { return }
                guard ok else { self.journal = "La télécommande a refusé l'annonce de taille."; return }
                let charge = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId="
                    + session + "&responses=" + encode
                self.hid.writeHLAPI(deviceId: deviceId, texte: charge) { ok2 in
                    Task { @MainActor in
                        self.journal = ok2
                            ? "Écriture transmise (\(charge.utf8.count) octets).\n"
                              + "Vérifiez la télécommande ; en cas de problème, restaurez une sauvegarde."
                            : "Écriture refusée. Réarmez la télécommande puis réessayez."
                    }
                }
            }
        }
    }
}

// MARK: - Interface

struct LocalRootView: View {
    @ObservedObject var model: LocalModel
    @State private var selection = 0
    @State private var appareilEnEdition: Appareil?
    @State private var nouveauNom = ""
    @State private var afficherAjout = false
    @State private var afficherAjoutActivite = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("Télécommande", systemImage: "av.remote").tag(0)
                Label("Appareils", systemImage: "hifispeaker.2").tag(1)
                Label("Activités", systemImage: "play.circle").tag(2)
                Label("Configuration", systemImage: "doc.text").tag(3)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
            .listStyle(.sidebar)
        } detail: {
            VStack(spacing: 0) {
                Group {

                    switch selection {
                    case 0: VueTelecommande(model: model)
                    case 1: VueAppareils(model: model, afficherAjout: $afficherAjout)
                    case 2: VueActivites(model: model, afficherAjout: $afficherAjoutActivite)
                    default: VueConfiguration(model: model)
                    }
                }
                Divider()
                HStack(spacing: 8) {
                    Circle().fill(model.detectee ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    Text(model.statut).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
            }
        }
        .sheet(isPresented: $afficherAjout) {
            AjoutAppareilView(model: model, ouvert: $afficherAjout)
        }
        .sheet(isPresented: $afficherAjoutActivite) {
            AjoutActiviteView(model: model, ouvert: $afficherAjoutActivite)
        }
        .onAppear { model.chargerDerniere() }
    }
}

// MARK: Sections

struct VueTelecommande: View {
    @ObservedObject var model: LocalModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EnTete(titre: "Télécommande", icone: "av.remote",
                       sousTitre: "Détection et état, lus par le protocole USB — sans serveur.")

                HStack(spacing: 12) {
                    Carte(titre: "État", valeur: model.detectee ? "Détectée" : "Absente",
                          symbole: model.detectee ? "checkmark.seal.fill" : "exclamationmark.triangle",
                          couleur: model.detectee ? .green : .orange)
                    Carte(titre: "Sauvegardes", valeur: "\(model.sauvegardes.count)",
                          symbole: "archivebox", couleur: .blue)
                    Carte(titre: "Configurations", valeur: "\(model.configurations.count)",
                          symbole: "doc.on.doc", couleur: .purple)
                }

                HStack(spacing: 10) {
                    Button(action: model.lireEtat) { Label("Lire l'état", systemImage: "eye") }
                        .buttonStyle(.borderedProminent)
                    Button(action: model.sauvegarder) { Label("Sauvegarder", systemImage: "square.and.arrow.down") }
                        .buttonStyle(.bordered)
                }

                if !model.journal.isEmpty {
                    BlocJournal(texte: model.journal)
                }
                if !model.sauvegardes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Dernières sauvegardes").font(.headline)
                        ForEach(model.sauvegardes.suffix(8).reversed(), id: \.self) { nom in
                            Label(nom, systemImage: "archivebox").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }
            .padding(24)
        }
    }
}

struct VueAppareils: View {
    @ObservedObject var model: LocalModel
    @Binding var afficherAjout: Bool
    @State private var selection: Appareil.ID?
    @State private var renommage: Appareil?
    @State private var nouveauNom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EnTete(titre: "Appareils", icone: "hifispeaker.2",
                   sousTitre: "\(model.appareils.count) appareil(s) dans la configuration chargée.")
                .padding([.horizontal, .top], 24).padding(.bottom, 12)

            List(selection: $selection) {
                ForEach(model.appareils) { a in
                    HStack(spacing: 12) {
                        Image(systemName: "hifispeaker").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.nom).font(.body.weight(.medium))
                            Text("\(a.fabricant) · \(a.modele) · \(a.nbCommandes) commandes")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .tag(a.id)
                    .contextMenu {
                        Button("Renommer…") { renommage = a; nouveauNom = a.nom }
                        Button("Supprimer", role: .destructive) { model.supprimerAppareil(a.index) }
                    }
                }
            }
            .listStyle(.inset)

            BarreActions {
                Button { afficherAjout = true } label: { Label("Ajouter un appareil", systemImage: "plus") }
                Button {
                    if let a = model.appareils.first(where: { $0.id == selection }) {
                        renommage = a; nouveauNom = a.nom
                    }
                } label: { Label("Renommer…", systemImage: "pencil") }
                    .disabled(selection == nil)
                Button(role: .destructive) {
                    if let a = model.appareils.first(where: { $0.id == selection }) {
                        model.supprimerAppareil(a.index)
                    }
                } label: { Label("Supprimer", systemImage: "trash") }
                    .disabled(selection == nil)
            }
        }
        .alert("Renommer l'appareil", isPresented: Binding(
            get: { renommage != nil }, set: { if !$0 { renommage = nil } })) {
            TextField("Nom", text: $nouveauNom)
            Button("Renommer") {
                if let a = renommage { model.renommerAppareil(a.index, nouveauNom) }
                renommage = nil
            }
            Button("Annuler", role: .cancel) { renommage = nil }
        }
    }
}

struct VueActivites: View {
    @ObservedObject var model: LocalModel
    @Binding var afficherAjout: Bool
    @State private var selection: Activite.ID?
    @State private var renommage: Activite?
    @State private var nouveauNom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EnTete(titre: "Activités", icone: "play.circle",
                   sousTitre: "\(model.activites.count) activité(s) dans la configuration chargée.")
                .padding([.horizontal, .top], 24).padding(.bottom, 12)

            List(selection: $selection) {
                ForEach(model.activites) { a in
                    HStack(spacing: 12) {
                        Image(systemName: "play.rectangle").foregroundStyle(.secondary)
                        Text(a.nom).font(.body.weight(.medium))
                        Spacer()
                        Text("ordre \(a.ordre)").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .tag(a.id)
                    .contextMenu {
                        Button("Renommer…") { renommage = a; nouveauNom = a.nom }
                        Button("Supprimer", role: .destructive) { model.supprimerActivite(a.index) }
                    }
                }
            }
            .listStyle(.inset)

            BarreActions {
                Button { afficherAjout = true } label: { Label("Créer une activité", systemImage: "plus") }
                Button {
                    if let a = model.activites.first(where: { $0.id == selection }) {
                        renommage = a; nouveauNom = a.nom
                    }
                } label: { Label("Renommer…", systemImage: "pencil") }
                    .disabled(selection == nil)
                Button(role: .destructive) {
                    if let a = model.activites.first(where: { $0.id == selection }) {
                        model.supprimerActivite(a.index)
                    }
                } label: { Label("Supprimer", systemImage: "trash") }
                    .disabled(selection == nil)
            }
        }
        .alert("Renommer l'activité", isPresented: Binding(
            get: { renommage != nil }, set: { if !$0 { renommage = nil } })) {
            TextField("Nom", text: $nouveauNom)
            Button("Renommer") {
                if let a = renommage { model.renommerActivite(a.index, nouveauNom) }
                renommage = nil
            }
            Button("Annuler", role: .cancel) { renommage = nil }
        }
    }
}

struct VueConfiguration: View {
    @ObservedObject var model: LocalModel
    @State private var confirmationEcriture = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                EnTete(titre: "Configuration", icone: "slider.horizontal.3",
                       sousTitre: model.nomConfiguration ?? "Aucune configuration chargée.")

                HStack(spacing: 10) {
                    Button(action: model.chargerDerniere) {
                        Label("Charger la dernière", systemImage: "arrow.down.doc")
                    }.buttonStyle(.borderedProminent)

                    Button(action: { enregistrerSous() }) {
                        Label("Enregistrer sous…", systemImage: "square.and.arrow.down")
                    }.buttonStyle(.bordered)
                        .disabled(model.nomConfiguration == nil)

                    Button { confirmationEcriture = true } label: {
                        Label("Écrire dans la télécommande", systemImage: "arrow.up.circle")
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .disabled(model.nomConfiguration == nil || !model.detectee)
                }

                if !model.configurations.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Configurations capturées").font(.headline)
                        ForEach(model.configurations.reversed(), id: \.self) { url in
                            Button {
                                model.charger(url)
                            } label: {
                                Label(url.lastPathComponent, systemImage: "doc.text")
                                    .font(.caption)
                            }
                            .buttonStyle(.link)
                        }
                    }
                }

                BlocJournal(texte: model.journal)
                Spacer()
            }
            .padding(24)
        }
        .alert("Écrire dans la télécommande ?", isPresented: $confirmationEcriture) {
            Button("Écrire", role: .destructive) { model.ecrireDansLaTelecommande() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("La configuration sera envoyée au matériel, sans serveur Logitech. "
               + "Une configuration inadaptée peut désactiver la télécommande : "
               + "sauvegardez avant.")
        }
    }

    private func enregistrerSous() {
        let panneau = NSSavePanel()
        panneau.nameFieldStringValue = "configuration-modifiee.json"
        panneau.directoryURL = LocalModel.dossierConfiguration
        if panneau.runModal() == .OK, let url = panneau.url {
            _ = model.enregistrer(url)
        }
    }
}

// MARK: Composants

struct EnTete: View {
    let titre: String
    var icone: String = "circle"
    let sousTitre: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: icone)
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text(titre).font(.system(size: 28, weight: .bold, design: .rounded))
            }
            Text(sousTitre).font(.subheadline).foregroundStyle(.secondary)
            Divider().padding(.top, 2)
        }
    }
}

struct Carte: View {
    let titre: String
    let valeur: String
    let symbole: String
    let couleur: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbole).font(.title2).foregroundStyle(couleur)
            Text(valeur).font(.title2.weight(.semibold))
            Text(titre).font(.caption).foregroundStyle(.secondary)
        }
        .frame(minWidth: 150, alignment: .leading)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(couleur.opacity(0.35), lineWidth: 1)
        )
    }
}

struct BlocJournal: View {
    let texte: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Journal de l'application").font(.headline)
            ScrollView {
                Text(texte.isEmpty ? "—" : texte)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 150)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
        }
    }
}

struct BarreActions<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Divider()
        HStack(spacing: 10) { content; Spacer() }
            .padding(.horizontal, 24).padding(.vertical, 10)
    }
}

// MARK: Feuilles

struct AjoutAppareilView: View {
    @ObservedObject var model: LocalModel
    @Binding var ouvert: Bool

    @State private var fabricant = ""
    @State private var modele = ""
    @State private var enRecherche = false
    @State private var modeles: [CodesIR.ModeleTrouve] = []
    @State private var jeux: [CodesIR.AppareilTrouve] = []
    @State private var codes: [CodesIR.CodeTrouve] = []
    @State private var jeuChoisi: CodesIR.AppareilTrouve?
    @State private var selection: CodesIR.ModeleTrouve?
    @State private var etape = 0          // 0 recherche, 1 codes
    @State private var message = ""

    var body: some View {
        VStack(spacing: 0) {
            // En-tête
            HStack(spacing: 12) {
                Image(systemName: "plus.magnifyingglass").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ajouter un appareil").font(.title2.bold())
                    Text("Recherche par constructeur et modèle dans les bases publiques.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            Divider()

            if etape == 0 {
                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        champ("Constructeur", texte: $fabricant)
                        champ("Modèle", texte: $modele)
                        Button { rechercher() } label: {
                            if enRecherche { ProgressView().controlSize(.small) }
                            else { Label("Rechercher", systemImage: "magnifyingglass") }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(enRecherche)
                    }
                    if !message.isEmpty {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    List(modeles, selection: $selection) { m in
                        HStack(spacing: 10) {
                            Image(systemName: "hifispeaker").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.libelle).font(.body)
                                Text("\(m.type) · \(m.marque)").font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .tag(m)
                    }
                    .listStyle(.inset)
                }
                .padding(20)
            } else {
                VStack(spacing: 10) {
                    Text("\(codes.count) commandes converties pour \(fabricant) \(modele)")
                        .font(.subheadline.weight(.medium))
                    List(codes) { c in
                        HStack {
                            Text(c.fonction).font(.body)
                            Spacer()
                            Text(c.keyCode).font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .listStyle(.inset)
                }
                .padding(20)
            }

            Divider()
            HStack {
                if etape == 1 { Button("← Retour") { etape = 0 } }
                Spacer()
                Button("Annuler") { ouvert = false }
                if etape == 0 {
                    Button("Continuer") { chargerCodesDepuisLeModele() }
                        .buttonStyle(.borderedProminent)
                        .disabled(selection == nil)
                } else {
                    Button("Ajouter l'appareil") { ajouter() }
                        .buttonStyle(.borderedProminent)
                        .disabled(codes.isEmpty)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 660, height: 560)
    }

    private func champ(_ titre: String, texte: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titre).font(.caption2).foregroundStyle(.secondary)
            TextField(titre, text: texte).textFieldStyle(.roundedBorder).frame(width: 170)
        }
    }

    private func rechercher() {
        enRecherche = true; message = ""
        CodesIR.chercherModeles(fabricant: fabricant, modele: modele) { trouves in
            enRecherche = false
            modeles = trouves
            message = trouves.isEmpty
                ? "Aucun modèle trouvé (8 901 fichiers consultés). Essayez un nom partiel."
                : "\(trouves.count) modèle(s) trouvé(s)."
        }
    }

    /// Cherche un jeu de codes convertibles pour ce constructeur et cette catégorie.
    private func chargerCodesDepuisLeModele() {
        guard let m = selection else { return }
        enRecherche = true
        CodesIR.chercher(fabricant: m.marque) { jeux in
            // Privilégie un jeu du même type d'appareil.
            let type = m.type.lowercased()
            let candidats = jeux.filter { type.contains("tv") ? $0.type.lowercased().contains("tv") : true }
            guard let jeu = candidats.first ?? jeux.first else {
                enRecherche = false
                message = "Aucun jeu de codes convertible pour cette marque."
                return
            }
            jeuChoisi = jeu
            CodesIR.codes(pour: jeu) { trouves in
                enRecherche = false
                codes = trouves
                if trouves.isEmpty {
                    message = "Le protocole de ce jeu n'est pas encore pris en charge."
                } else {
                    etape = 1
                }
            }
        }
    }

    private func ajouter() {
        let ordre = ["power toggle", "key power", "power", "standby"]
        var choisi: CodesIR.CodeTrouve?
        for motif in ordre {
            if let c = codes.first(where: { $0.fonction.lowercased().contains(motif) }) {
                choisi = c; break
            }
        }
        guard let code = choisi ?? codes.first else { return }
        let protocole = model.protocoles.first { $0.nom == code.harmony }
            ?? Protocole(id: 1, nom: code.harmony)
        let hex = code.keyCode.components(separatedBy: "0x").last?
            .components(separatedBy: ")").first ?? "0"
        model.ajouterAppareil(fabricant: fabricant, modele: modele,
                              protocole: protocole, codeHex: hex, repetitions: 3)
        model.journal = "Appareil ajouté : \(fabricant) \(modele)\n"
            + "Commande : \(code.fonction) → \(code.keyCode)"
        ouvert = false
    }
}

struct AjoutActiviteView: View {
    @ObservedObject var model: LocalModel
    @Binding var ouvert: Bool
    @State private var nom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Créer une activité").font(.title2.weight(.semibold))
            TextField("Nom de l'activité", text: $nom)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Annuler") { ouvert = false }
                Button("Créer") { model.ajouterActivite(nom: nom); ouvert = false }
                    .buttonStyle(.borderedProminent)
                    .disabled(nom.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

// MARK: - Fenêtre native

/// Héberge l'interface SwiftUI dans une fenêtre AppKit.
@MainActor
final class LocalApp: NSObject, NSWindowDelegate {
    private let hid: HarmonyHID
    private var window: NSWindow?
    private var model: LocalModel?

    init(hid: HarmonyHID) { self.hid = hid; super.init() }

    func show() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let modele = LocalModel(hid: hid)
        model = modele

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Harmony local"
        w.center()
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.titlebarAppearsTransparent = false
        w.contentView = NSHostingView(rootView: LocalRootView(model: modele))
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}
