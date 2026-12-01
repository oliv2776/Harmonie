import SwiftUI
import AppKit

// MARK: - Fenêtre principale

struct VuePrincipale: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @State private var section = 0
    @State private var ajoutAppareil = false
    @State private var ajoutActivite = false
    @State private var synchronisationEnCours = false
    @State private var messageSync = ""

    var corps: some View {
        VStack(spacing: 0) {
            if section == 0 { VueAppareils(modele: modele, telecommande: telecommande, ajout: $ajoutAppareil) }
            else if section == 1 { VueActivites(modele: modele, telecommande: telecommande, ajout: $ajoutActivite) }
            else if section == 2 { VueBoutons(modele: modele) }
            else { VueReglages(modele: modele) }
            Divider()
            BarreStatut(modele: modele, telecommande: telecommande)
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Label("Appareils", systemImage: "hifispeaker.2").tag(0)
                Label("Activités", systemImage: "play.rectangle.on.rectangle").tag(1)
                Label("Boutons", systemImage: "square.grid.3x3").tag(2)
                Label("Réglages", systemImage: "slider.horizontal.3").tag(3)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 250)
        } detail: {
            VStack(spacing: 0) {
                BandeauSynchronisation(modele: modele, telecommande: telecommande)
                Divider()
                corps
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
    @State private var type: TypesActivite = .personnalise

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Créer une activité").font(.title2.bold())
            Text("Choisissez les appareils à allumer, dans l'ordre d'affichage.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Nom (ex. Regarder la TV)", text: $nom)
                .textFieldStyle(.roundedBorder)
            Picker("Icône de l'activité", selection: $type) {
                ForEach(TypesActivite.allCases) { t in
                    Label(t.libelle, systemImage: t.symbole).tag(t)
                }
            }
            .pickerStyle(.menu)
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
                                           type: type.rawValue,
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

// MARK: - Bandeau de synchronisation

/// Bouton de synchronisation principal, toujours visible.
struct BandeauSynchronisation: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @State private var enCours = false
    @State private var resultat = ""
    @State private var jetonSynchro = UUID()

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "av.remote.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(modele.nomTelecommande())
                    .font(.headline)
                HStack(spacing: 6) {
                    Circle().fill(telecommande.presente ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(telecommande.presente ? "Connectée en USB" : "Non détectée")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("· \(modele.appareils.count) appareils · \(modele.activites.count) activités")
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            if !resultat.isEmpty {
                Text(resultat).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Button {
                enCours = true
                resultat = "Synchronisation…"
                let jeton = UUID()
                jetonSynchro = jeton
                // Le verdict vient de la télécommande, pas d'un minuteur.
                modele.ecrireDansLaTelecommande(telecommande) { verdict in
                    guard jetonSynchro == jeton else { return }
                    enCours = false
                    resultat = verdict.resume
                }
                // Garde-fou : si aucun retour n'arrive, on le dit au lieu
                // d'afficher un faux succès.
                DispatchQueue.main.asyncAfter(deadline: .now() + 240) {
                    guard enCours, jetonSynchro == jeton else { return }
                    enCours = false
                    resultat = "Aucune confirmation : état de la télécommande inconnu"
                }
            } label: {
                HStack(spacing: 8) {
                    if enCours { ProgressView().controlSize(.small) }
                    else { Image(systemName: "arrow.triangle.2.circlepath") }
                    Text(enCours ? "Synchronisation…" : "Synchroniser")
                        .font(.body.weight(.semibold))
                }
                .padding(.horizontal, 18).padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(enCours || !telecommande.presente)
            .help("Envoie toute la configuration à la télécommande")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
    }
}

// MARK: - Boutons programmables

struct VueBoutons: View {
    @ObservedObject var modele: Modele
    @State private var filtre = ""

    private var lignes: [(contexte: String, bouton: String, commande: String)] {
        let toutes = modele.lireBoutons()
        guard !filtre.isEmpty else { return toutes }
        return toutes.filter { $0.contexte.localizedCaseInsensitiveContains(filtre)
                            || $0.commande.localizedCaseInsensitiveContains(filtre) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EnTete(titre: "Boutons", icone: "square.grid.3x3",
                   sousTitre: "\(modele.lireBoutons().count) boutons programmés dans la télécommande")
                .padding([.horizontal, .top], 22).padding(.bottom, 10)

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filtrer par appareil ou commande", text: $filtre)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
            .padding(.horizontal, 22)

            List {
                ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                    HStack(spacing: 12) {
                        Image(systemName: "square.fill").font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(l.contexte).frame(width: 190, alignment: .leading)
                        Text(l.bouton).font(.caption.monospaced())
                            .foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
                        Text(l.commande).fontWeight(.medium)
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.inset)
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }
}

// MARK: - Réglages

struct VueReglages: View {
    @ObservedObject var modele: Modele
    @State private var valeurs: [String: String] = [:]
    @State private var charge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EnTete(titre: "Réglages", icone: "slider.horizontal.3",
                   sousTitre: "\(valeurs.count) réglages de la télécommande")
                .padding([.horizontal, .top], 22).padding(.bottom, 10)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                    ForEach(valeurs.sorted(by: { $0.key < $1.key }), id: \.key) { nom, valeur in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(libelle(nom)).font(.subheadline.weight(.semibold))
                            Text(nom).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                            reglage(nom, valeur)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.secondary.opacity(0.15)))
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 16)
            }
        }
        .onAppear {
            if !charge { valeurs = modele.lireReglages(); charge = true }
        }
    }

    @ViewBuilder
    private func reglage(_ nom: String, _ valeur: String) -> some View {
        if nom == "TwelveHourClock" || nom == "IsWiFiEnabled" || nom == "ScreenLockFlag"
            || nom == "EditLock" || nom == "HapticFlag" || nom == "AccelFlag" || nom == "TimeZoneFlag" {
            Toggle("", isOn: Binding(
                get: { valeur == "true" },
                set: { nouveau in
                    valeurs[nom] = nouveau ? "true" : "false"
                    modele.modifierReglage(nom, valeur: nouveau ? "true" : "false")
                }))
                .labelsHidden()
                .toggleStyle(.switch)
        } else {
            TextField("valeur", text: Binding(
                get: { valeur },
                set: { nouveau in
                    valeurs[nom] = nouveau
                    modele.modifierReglage(nom, valeur: nouveau)
                }))
                .textFieldStyle(.roundedBorder)
        }
    }

    private func libelle(_ nom: String) -> String {
        switch nom {
        case "TwelveHourClock": return "Horloge 12 heures"
        case "BackgroundImage": return "Image de fond"
        case "ScreenBrightness": return "Luminosité de l'écran"
        case "ScreenTimeout": return "Délai d'extinction"
        case "IsWiFiEnabled": return "Wi-Fi"
        case "ScreenLockFlag": return "Verrouillage de l'écran"
        case "EditLock": return "Verrouillage de l'édition"
        case "KeyBrightness": return "Luminosité des touches"
        case "HapticFlag": return "Retour haptique"
        case "HapticEffect": return "Effet haptique"
        case "AccelFlag": return "Capteur de mouvement"
        case "TimeZoneFlag": return "Fuseau horaire automatique"
        case "UserImages": return "Images personnelles"
        default: return nom
        }
    }
}
