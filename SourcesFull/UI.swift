import SwiftUI
import AppKit

// MARK: - Fenêtre principale

struct VuePrincipale: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @State private var section = 0
    @State private var ajoutAppareil = false
    @State private var ajoutActivite = false

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Label("Appareils", systemImage: "hifispeaker.2").tag(0)
                Label("Activités", systemImage: "play.rectangle.on.rectangle").tag(1)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 250)
        } detail: {
            VStack(spacing: 0) {
                if section == 0 {
                    VueAppareils(modele: modele, telecommande: telecommande, ajout: $ajoutAppareil)
                } else {
                    VueActivites(modele: modele, telecommande: telecommande, ajout: $ajoutActivite)
                }
                Divider()
                BarreStatut(modele: modele, telecommande: telecommande)
            }
        }
        .sheet(isPresented: $ajoutAppareil) {
            FeuilleAjoutAppareil(modele: modele, ouvert: $ajoutAppareil)
        }
        .sheet(isPresented: $ajoutActivite) {
            FeuilleAjoutActivite(modele: modele, ouvert: $ajoutActivite)
        }
    }
}

struct BarreStatut: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(telecommande.presente ? Color.green : Color.secondary)
                .frame(width: 8, height: 8)
            Text(modele.statut).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(telecommande.etat).font(.caption2).foregroundStyle(.tertiary)
            Text("local · sans serveur").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(.bar)
    }
}

// MARK: - Appareils

struct VueAppareils: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @Binding var ajout: Bool
    @State private var selection: Appareil.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EnTete(titre: "Appareils", icone: "hifispeaker.2",
                   sousTitre: "\(modele.appareils.count) appareil(s) configuré(s) localement")
                .padding([.horizontal, .top], 24).padding(.bottom, 14)

            if modele.appareils.isEmpty {
                Vide(icone: "plus.app", titre: "Aucun appareil",
                     texte: "Ajoutez un appareil : la recherche trouve les codes infrarouges "
                          + "dans les bases publiques et les convertit automatiquement.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)],
                              spacing: 14) {
                        ForEach(modele.appareils) { appareil in
                            CarteAppareil(appareil: appareil,
                                          selectionne: selection == appareil.id)
                                .onTapGesture { selection = appareil.id }
                                .contextMenu {
                                    Button("Supprimer", role: .destructive) {
                                        modele.supprimer(appareil)
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                }
            }

            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 10) {
                Button { ajout = true } label: {
                    Label("Ajouter un appareil", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                Button(role: .destructive) {
                    if let id = selection,
                       let appareil = modele.appareils.first(where: { $0.id == id }) {
                        modele.supprimer(appareil)
                        selection = nil
                    }
                } label: { Label("Supprimer", systemImage: "trash") }
                .disabled(selection == nil)
                Spacer()
                Button { modele.importerDerniereCapture() } label: {
                    Label("Importer", systemImage: "arrow.down.doc")
                }
                .buttonStyle(.bordered)
                .help("Relit la dernière configuration capturée lors d'une synchronisation")
                Button { modele.enregistrer() } label: {
                    Label("Enregistrer", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .help("Enregistre la configuration locale (⌘S)")
                Button { modele.ecrireDansLaTelecommande(telecommande) } label: {
                    Label("Écrire dans la télécommande", systemImage: "arrow.up.circle")
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .disabled(!telecommande.presente)
                .help("Envoie la configuration capturée au matériel, sans serveur")
            }
            .padding(.horizontal, 24).padding(.vertical, 10)
        }
    }
}

struct CarteAppareil: View {
    let appareil: Appareil
    let selectionne: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icone)
                    .font(.title2)
                    .foregroundStyle(.tint)
                Spacer()
                Text("\(appareil.commandes.count)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(.quaternary))
            }
            Text(appareil.nomAffiche)
                .font(.headline).lineLimit(2)
            Text(appareil.commandes.first?.protocole.isEmpty == false
                 ? appareil.commandes[0].protocole : "codes locaux")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(selectionne ? Color.accentColor : Color.secondary.opacity(0.15),
                          lineWidth: selectionne ? 2 : 1))
    }

    private var icone: String {
        let texte = "\(appareil.fabricant) \(appareil.modele)".lowercased()
        if texte.contains("tv") || texte.contains("bravia") { return "tv" }
        if texte.contains("receiver") || texte.contains("ampli") { return "hifispeaker" }
        if texte.contains("apple") { return "appletv" }
        return "hifispeaker.2"
    }
}

// MARK: - Activités

struct VueActivites: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @Binding var ajout: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EnTete(titre: "Activités", icone: "play.rectangle.on.rectangle",
                   sousTitre: modele.sourceCapture == nil
                       ? "\(modele.activites.count) activité(s)"
                       : "\(modele.activites.count) activité(s) · source : \(modele.sourceCapture ?? "")")
                .padding([.horizontal, .top], 24).padding(.bottom, 14)

            if modele.activites.isEmpty {
                Vide(icone: "play.circle", titre: "Aucune activité",
                     texte: "Une activité allume les appareils nécessaires dans le bon ordre.")
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(modele.activites) { activite in
                            CarteActivite(modele: modele, activite: activite)
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }

            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 10) {
                Button { ajout = true } label: {
                    Label("Créer une activité", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(modele.appareils.isEmpty)
                Spacer()
            }
            .padding(.horizontal, 24).padding(.vertical, 10)
        }
    }
}

struct CarteActivite: View {
    @ObservedObject var modele: Modele
    let activite: Activite

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "play.fill")
                .font(.title3)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(activite.nom).font(.headline)
                Text(activite.etapes.map(\.libelle).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Lancer") { modele.lancer(activite) }
                .buttonStyle(.bordered)
            Button(role: .destructive) { modele.supprimerActivite(activite) } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.secondary.opacity(0.15)))
    }
}

// MARK: - Éléments d'interface

struct EnTete: View {
    let titre: String
    var icone: String = "circle"
    let sousTitre: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: icone).font(.title2).foregroundStyle(.tint)
                Text(titre).font(.system(size: 27, weight: .bold, design: .rounded))
            }
            Text(sousTitre).font(.subheadline).foregroundStyle(.secondary)
            Divider().padding(.top, 2)
        }
    }
}

struct Vide: View {
    let icone: String
    let titre: String
    let texte: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icone).font(.system(size: 44)).foregroundStyle(.tertiary)
            Text(titre).font(.title3.weight(.semibold))
            Text(texte).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

// MARK: - Ajout d'appareil

struct FeuilleAjoutAppareil: View {
    @ObservedObject var modele: Modele
    @Binding var ouvert: Bool

    @State private var fabricant = ""
    @State private var modeleTexte = ""
    @State private var modeles: [RechercheIR.Modele] = []
    @State private var jeux: [RechercheIR.Jeu] = []
    @State private var commandes: [CommandeIR] = []
    @State private var enRecherche = false
    @State private var message = "Saisissez un constructeur et un modèle, puis lancez la recherche."

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "wand.and.stars").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ajouter un appareil").font(.title2.bold())
                    Text("Recherche dans les bases libres, conversion automatique des codes.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            Divider()

            HStack(spacing: 12) {
                Champ(texte: $fabricant, titre: "Constructeur", exemple: "Sony")
                Champ(texte: $modeleTexte, titre: "Modèle", exemple: "KD-65XG8505")
                Button { rechercher() } label: {
                    if enRecherche { ProgressView().controlSize(.small) }
                    else { Label("Rechercher", systemImage: "magnifyingglass") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(enRecherche)
            }
            .padding(20)

            Text(message).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)

            List {
                if !modeles.isEmpty {
                    Section("Modèles trouvés") {
                        ForEach(modeles) { m in
                            HStack {
                                Image(systemName: "shippingbox").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.libelle)
                                    Text(m.categorie).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Charger") { chargerCodes() }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if !commandes.isEmpty {
                    Section("\(commandes.count) codes convertis") {
                        ForEach(Array(commandes.prefix(12))) { c in
                            HStack {
                                Text(c.nom)
                                Spacer()
                                Text(c.keyCode).font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)

            Divider()
            HStack {
                Spacer()
                Button("Annuler") { ouvert = false }
                Button("Ajouter l'appareil") { ajouter() }
                    .buttonStyle(.borderedProminent)
                    .disabled(commandes.isEmpty)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 680, height: 600)
    }

    private func rechercher() {
        enRecherche = true; message = "Recherche…"
        RechercheIR.chercherModeles(fabricant: fabricant, modele: modeleTexte) { trouves in
            modeles = trouves
            RechercheIR.chercherJeux(fabricant: fabricant) { liste in
                jeux = liste
                enRecherche = false
                message = trouves.isEmpty && liste.isEmpty
                    ? "Rien trouvé. Essayez un nom partiel (ex. « bravia »)."
                    : "\(trouves.count) modèle(s) et \(liste.count) jeu(x) de codes trouvés."
                    + " Choisissez « Charger » pour convertir les codes."
            }
        }
    }

    private func chargerCodes() {
        guard let jeu = jeux.first else { message = "Aucun jeu convertible."; return }
        enRecherche = true
        RechercheIR.chargerCodes(jeu) { converties in
            enRecherche = false
            commandes = converties
            message = converties.isEmpty
                ? "Ce jeu utilise un protocole non pris en charge."
                : "\(converties.count) commandes converties."
        }
    }

    private func ajouter() {
        modele.ajouter(fabricant: fabricant.isEmpty ? "Appareil" : fabricant,
                       modele: modeleTexte,
                       commandes: commandes)
        ouvert = false
    }
}

struct Champ: View {
    @Binding var texte: String
    let titre: String
    let exemple: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(titre).font(.caption2).foregroundStyle(.secondary)
            TextField(exemple, text: $texte)
                .textFieldStyle(.roundedBorder)
                .frame(width: 190)
        }
    }
}

// MARK: - Création d'activité

struct FeuilleAjoutActivite: View {
    @ObservedObject var modele: Modele
    @Binding var ouvert: Bool
    @State private var nom = ""
    @State private var choisis: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Créer une activité").font(.title2.bold())
            Text("Choisissez les appareils à allumer, dans l'ordre d'affichage.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Nom (ex. Regarder la TV)", text: $nom)
                .textFieldStyle(.roundedBorder)
            List {
                ForEach(modele.appareils) { appareil in
                    Toggle(isOn: Binding(
                        get: { choisis.contains(appareil.id) },
                        set: { on in
                            if on { choisis.insert(appareil.id) } else { choisis.remove(appareil.id) }
                        })) {
                        Text(appareil.nomAffiche)
                    }
                }
            }
            .listStyle(.inset)
            HStack {
                Spacer()
                Button("Annuler") { ouvert = false }
                Button("Créer") {
                    modele.ajouterActivite(nom: nom.isEmpty ? "Activité" : nom,
                                           appareilIDs: Array(choisis))
                    ouvert = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(choisis.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460, height: 460)
    }
}
