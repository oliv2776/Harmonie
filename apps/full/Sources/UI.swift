import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Fenêtre principale

/// Couleurs et symboles communs de l'interface.
enum Theme {
    static let accent = Color(red: 0.059, green: 0.463, blue: 0.431)
    static let avertissement = Color(red: 0.706, green: 0.325, blue: 0.035)
}

struct VuePrincipale: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @State private var section = 1
    @State private var ajoutAppareil = false
    @State private var ajoutArchive = false
    @State private var ajoutActivite = false

    private let titres = ["Appareils", "Activités", "Boutons", "Réglages"]

    var body: some View {
        VStack(spacing: 0) {
            BarreHaute(modele: modele, telecommande: telecommande, rubrique: titres[section])
            Divider()
            HStack(spacing: 0) {
                RailSections(section: $section)
                Divider()
                VStack(spacing: 0) {
                    contenu.frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    BarreStatut(modele: modele, telecommande: telecommande)
                }
            }
        }
        .tint(Theme.accent)
        .sheet(isPresented: $ajoutArchive) {
            FeuilleArchive(modele: modele, ouvert: $ajoutArchive)
        }
        .sheet(isPresented: $ajoutAppareil) {
            FeuilleAjoutAppareil(modele: modele, ouvert: $ajoutAppareil)
        }
        .sheet(isPresented: $ajoutActivite) {
            FeuilleAjoutActivite(modele: modele, ouvert: $ajoutActivite)
        }
    }

    @ViewBuilder private var contenu: some View {
        switch section {
        case 0: VueAppareils(modele: modele, telecommande: telecommande, ajout: $ajoutAppareil)
        case 1: VueActivites(modele: modele, telecommande: telecommande, ajout: $ajoutActivite)
        case 2: VueBoutons(modele: modele)
        default: VueReglages(modele: modele)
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


// MARK: - Navigation et synchronisation

/// Onglets verticaux à gauche, comme dans l'application officielle.
struct RailSections: View {
    @Binding var section: Int
    private let rubriques: [(nom: String, symbole: String)] = [
        ("Appareils", "tv"), ("Activités", "play.rectangle.on.rectangle"),
        ("Boutons", "square.grid.3x3"), ("Réglages", "slider.horizontal.3")]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(0..<rubriques.count, id: \.self) { i in
                let actif = section == i
                Button { section = i } label: {
                    VStack(spacing: 6) {
                        Image(systemName: rubriques[i].symbole).font(.system(size: 20))
                        Text(rubriques[i].nom).font(.caption.weight(.semibold))
                    }
                    .frame(width: 80).padding(.vertical, 10)
                    .foregroundStyle(actif ? Theme.accent : Color.secondary)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(actif ? Theme.accent.opacity(0.14) : Color.clear))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.vertical, 14).padding(.horizontal, 8)
        .frame(width: 96)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Barre du haut : où l'on est, état de la télécommande, bouton Synchroniser.
/// Le verdict affiché vient de la télécommande (voir `ResultatSynchro`).
struct BarreHaute: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    let rubrique: String
    @State private var enCours = false
    @State private var resultat = ""
    @State private var jeton = UUID()

    var body: some View {
        HStack(spacing: 12) {
            Text(modele.nomTelecommande()).fontWeight(.semibold)
            Text("›").foregroundStyle(.tertiary)
            Text(rubrique).foregroundStyle(.secondary)
            Circle().fill(telecommande.presente ? Color.green : Color.orange)
                .frame(width: 8, height: 8).padding(.leading, 6)
            Text(telecommande.presente ? "Connectée en USB" : "Non détectée")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if !resultat.isEmpty {
                Text(resultat).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if modele.nonSynchronise && !enCours {
                HStack(spacing: 6) {
                    Circle().fill(Theme.avertissement).frame(width: 7, height: 7)
                    Text("Modifications non synchronisées").font(.caption)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundStyle(Theme.avertissement)
                .background(Capsule().fill(Theme.avertissement.opacity(0.12)))
            }
            Menu {
                Button("Choisir un fond d'écran…") { choisirFond() }
                Divider()
                Button("Réarmer la télécommande (USB)") {
                    resultat = "Réarmement…"
                    telecommande.rearmer { rapport in
                        resultat = rapport
                        modele.journal = rapport
                    }
                }
                Divider()
                Button("Apprendre une touche (télécommande source)") {
                    resultat = "Capture en cours… appuyez sur la touche"
                    modele.journal = "Apprentissage : pointez la télécommande source "
                        + "vers la Harmony et appuyez sur la touche."
                    telecommande.apprendreTouche(nom: "touche") { rapport in
                        resultat = rapport
                        modele.journal = rapport
                    }
                }
                Button("Régler l'horloge de la télécommande") {
                    resultat = "Réglage de l'horloge…"
                    telecommande.reglerHorloge { rapport in
                        resultat = rapport
                        modele.journal = rapport
                    }
                }
                Divider()
                Button("Enregistrer") { modele.enregistrer() }
                Button("Importer la dernière configuration capturée") {
                    modele.importerDerniereCapture()
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Horloge, enregistrement, import")
            if modele.syncEnCours {
                VStack(alignment: .trailing, spacing: 3) {
                    ProgressView(value: modele.progression) { }
                        .progressViewStyle(.linear)
                        .frame(width: 170)
                    Text("\(Int(modele.progression * 100)) % · \(modele.etapeSync)")
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).frame(width: 170, alignment: .trailing)
                }
            }
            Button { lancer() } label: {
                HStack(spacing: 8) {
                    if enCours { ProgressView().controlSize(.small) }
                    else { Image(systemName: "arrow.triangle.2.circlepath") }
                    Text(enCours ? "Synchronisation…" : "Synchroniser").fontWeight(.semibold)
                }
                .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(enCours || !telecommande.presente)
        }
        .padding(.horizontal, 20).frame(height: 60)
        .background(.bar)
    }

    /// Sélection d'une image de fond : elle est copiée localement puis
    /// transmise à la télécommande à la prochaine synchronisation, sans
    /// passer par les serveurs Logitech.
    private func choisirFond() {
        let panneau = NSOpenPanel()
        panneau.allowedContentTypes = [.png, .jpeg, .image]
        panneau.canChooseFiles = true
        panneau.allowsMultipleSelection = false
        panneau.message = "Choisissez l'image de fond (elle sera adaptée à l'écran 240×320)"
        guard panneau.runModal() == .OK, let url = panneau.url else { return }
        modele.definirFondEcran(depuis: url.path)
        resultat = "Fond d'écran préparé"
    }

    private func lancer() {
        enCours = true
        resultat = ""
        let mien = UUID()
        jeton = mien
        modele.ecrireDansLaTelecommande(telecommande) { verdict in
            guard jeton == mien else { return }
            enCours = false
            resultat = verdict.resume
        }
        // Garde-fou : sans retour, on le dit au lieu d'afficher un faux succès.
        DispatchQueue.main.asyncAfter(deadline: .now() + 240) {
            guard enCours, jeton == mien else { return }
            enCours = false
            resultat = "Aucune confirmation : état de la télécommande inconnu"
        }
    }
}

// MARK: - Liste latérale et détail

struct ListeLaterale<Contenu: View>: View {
    let titre: String
    let desactive: Bool
    let action: () -> Void
    let contenu: Contenu

    init(titre: String, desactive: Bool = false, action: @escaping () -> Void,
         @ViewBuilder contenu: () -> Contenu) {
        self.titre = titre
        self.desactive = desactive
        self.action = action
        self.contenu = contenu()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(titre).font(.title3.weight(.bold))
                Spacer()
                Button(action: action) { Label("Ajouter", systemImage: "plus") }
                    .disabled(desactive)
            }
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 4) { contenu }.padding(.horizontal, 10)
            }
        }
        .frame(width: 320)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

struct LigneListe: View {
    let symbole: String
    var image: NSImage? = nil
    let titre: String
    let sousTitre: String
    let selectionne: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().interpolation(.high)
                            .frame(width: 30, height: 30)
                    } else {
                        Image(systemName: symbole).font(.system(size: 17))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 9)
                    .fill(image == nil ? Theme.accent.opacity(0.14)
                                       : Color.white.opacity(0.92)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(titre).font(.headline).lineLimit(1)
                    Text(sousTitre).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selectionne ? Color(nsColor: .controlBackgroundColor) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selectionne ? Theme.accent : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Pied de détail : action destructive à gauche, état d'enregistrement à droite.
struct PiedDetail: View {
    let titreSuppression: String
    let supprimer: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Divider()
            HStack {
                Button(role: .destructive, action: supprimer) { Text(titreSuppression) }
                    .buttonStyle(.borderless)
                Spacer()
                Text("Enregistré localement").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Appareils

private func symboleAppareil(_ appareil: Appareil) -> String {
    let texte = "\(appareil.fabricant) \(appareil.modele)".lowercased()
    if texte.contains("tv") || texte.contains("bravia") { return "tv" }
    if texte.contains("receiver") || texte.contains("ampli") { return "hifispeaker" }
    if texte.contains("apple") { return "appletv" }
    return "hifispeaker.2"
}

struct VueAppareils: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @Binding var ajout: Bool
    @State private var ajoutArchive = false
    @State private var selection: Appareil.ID?

    private var courant: Appareil? {
        modele.appareils.first { $0.id == selection } ?? modele.appareils.first
    }

    var body: some View {
        HStack(spacing: 0) {
            ListeLaterale(titre: "Appareils", action: { ajout = true }) {
                ForEach(modele.appareils) { appareil in
                    LigneListe(symbole: symboleAppareil(appareil),
                               titre: appareil.nomAffiche,
                               sousTitre: appareil.commandes.first?.protocole.isEmpty == false
                                   ? appareil.commandes[0].protocole : "codes locaux",
                               selectionne: appareil.id == courant?.id,
                               action: { selection = appareil.id })
                }
            }
            Divider()
            if let appareil = courant {
                DetailAppareil(modele: modele, telecommande: telecommande, appareil: appareil).id(appareil.id)
            } else {
                Vide(icone: "plus.app", titre: "Aucun appareil",
                     texte: "Ajoutez un appareil : choisissez le fabricant, le type puis le modèle.")
            }
        }
    }
}

struct DetailAppareil: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    let appareil: Appareil
    @State private var nomAppris = ""
    @State private var rapportApprentissage = ""
    @State private var apprentissageEnCours = false

    /// Appareil à jour (la copie reçue peut dater d'avant une modification).
    private var courant: Appareil {
        modele.appareils.first { $0.id == appareil.id } ?? appareil
    }
    @State private var fabricant: String
    @State private var nomModele: String
    @State private var confirmer = false

    init(modele: Modele, telecommande: Telecommande, appareil: Appareil) {
        self.modele = modele
        self.telecommande = telecommande
        self.appareil = appareil
        _fabricant = State(initialValue: appareil.fabricant)
        _nomModele = State(initialValue: appareil.modele)
    }

    private func apprendre() {
        let nom = nomAppris.trimmingCharacters(in: .whitespaces)
        apprentissageEnCours = true
        rapportApprentissage = ""
        let identifiant = appareil.id
        telecommande.apprendreTouche(nom: nom, fichier: { fichier in
            modele.ajouterCommandeApprise(identifiant, nom: nom, fichier: fichier)
        }) { rapport in
            apprentissageEnCours = false
            rapportApprentissage = rapport
            if rapport.hasPrefix("Signal capté") { nomAppris = "" }
        }
    }

    private var modifie: Bool {
        fabricant != appareil.fabricant || nomModele != appareil.modele
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(appareil.nomAffiche)
                .font(.system(size: 26, weight: .bold, design: .rounded))
            HStack(alignment: .bottom, spacing: 16) {
                Champ(texte: $fabricant, titre: "Constructeur", exemple: "Sony")
                Champ(texte: $nomModele, titre: "Modèle", exemple: "KD-65XG8505")
                if modifie {
                    Button("Appliquer") {
                        modele.modifierAppareil(appareil.id, fabricant: fabricant, modele: nomModele)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Commandes (\(courant.commandes.count))").font(.headline)
                    Spacer()
                    Menu("Ajouter une commande") {
                        ForEach(modele.appareils.filter { $0.id != appareil.id }) { autre in
                            Menu(autre.nomAffiche) {
                                ForEach(autre.commandes.filter { $0.apprisFichier == nil }.prefix(60)) { c in
                                    Button(c.nom) {
                                        modele.ajouterCommande(appareil.id, copieDe: c, nom: c.nom)
                                    }
                                }
                            }
                        }
                    }
                    .fixedSize()
                }
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(courant.commandes) { commande in
                            LigneCommande(commande: commande,
                                          renommer: { modele.renommerCommande(appareil.id, commande.id, $0) },
                                          supprimer: { modele.supprimerCommande(appareil.id, commande.id) })
                        }
                    }
                }
                .frame(maxHeight: 280)
                Text("Renommer ou supprimer est transmis à la prochaine synchronisation. "
                     + "Une commande ajoutée reprend le code infrarouge de l'appareil d'origine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Apprendre une touche").font(.headline)
                HStack {
                    TextField("Nom de la commande (ex. Netflix)", text: $nomAppris)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                    Button(apprentissageEnCours ? "Capture… (8 s)" : "Apprendre") {
                        apprendre()
                    }
                    .disabled(nomAppris.trimmingCharacters(in: .whitespaces).isEmpty
                              || apprentissageEnCours || !telecommande.presente)
                }
                Text(rapportApprentissage.isEmpty
                     ? "Pointez la télécommande d'origine vers la Harmony et appuyez sur la touche pendant la capture. "
                       + "La capture est gardée sur le Mac ; elle n'est pas encore envoyée à la télécommande "
                       + "(format non vérifié sur matériel)."
                     : rapportApprentissage)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            PiedDetail(titreSuppression: "Supprimer cet appareil") { confirmer = true }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog("Supprimer \(appareil.nomAffiche) ?", isPresented: $confirmer) {
            Button("Supprimer", role: .destructive) { modele.supprimer(appareil) }
        }
    }
}

// MARK: - Activités

struct VueActivites: View {
    @ObservedObject var modele: Modele
    @ObservedObject var telecommande: Telecommande
    @Binding var ajout: Bool
    @State private var selection: Activite.ID?

    private var courante: Activite? {
        modele.activites.first { $0.id == selection } ?? modele.activites.first
    }

    var body: some View {
        HStack(spacing: 0) {
            ListeLaterale(titre: "Activités", desactive: modele.appareils.isEmpty,
                          action: { ajout = true }) {
                ForEach(modele.activites) { activite in
                    LigneListe(symbole: TypesActivite(rawValue: activite.type)?.symbole ?? "play.circle",
                               image: modele.imagePerso(de: activite)
                                        ?? IconesActivite.icone(pour: activite.icone
                                        ?? TypesActivite(rawValue: activite.type)?.icone)?.image,
                               titre: activite.nom,
                               sousTitre: "\(activite.etapes.count) appareil(s)",
                               selectionne: activite.id == courante?.id,
                               action: { selection = activite.id })
                }
            }
            Divider()
            if let activite = courante {
                DetailActivite(modele: modele, activite: activite).id(activite.id)
            } else {
                Vide(icone: "play.circle", titre: "Aucune activité",
                     texte: "Une activité allume les appareils nécessaires dans le bon ordre.")
            }
        }
    }
}

struct DetailActivite: View {
    @ObservedObject var modele: Modele
    let activite: Activite
    @State private var nom: String
    @State private var confirmer = false

    init(modele: Modele, activite: Activite) {
        self.modele = modele
        self.activite = activite
        _nom = State(initialValue: activite.nom)
    }

    private func selecteurRole(_ titre: String, actuel: UUID?,
                               choisir: @escaping (UUID?) -> Void) -> some View {
        HStack {
            Text(titre).frame(width: 150, alignment: .leading)
            Picker("", selection: Binding(get: { actuel }, set: { choisir($0) })) {
                Text("Inchangé").tag(UUID?.none)
                ForEach(modele.appareils.filter { $0.idOrigine != nil }) { a in
                    Text(a.nomAffiche).tag(UUID?.some(a.id))
                }
            }
            .labelsHidden().frame(maxWidth: 300)
        }
    }

    private func appliquerNom() {
        guard !nom.isEmpty, nom != activite.nom,
              let index = modele.activites.firstIndex(where: { $0.id == activite.id }) else { return }
        modele.renommerActivite(index, nom)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nom de l'activité").font(.headline)
                    HStack {
                        TextField("Regarder la TV", text: $nom)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 380)
                            .onSubmit { appliquerNom() }
                        if nom != activite.nom && !nom.isEmpty {
                            Button("Appliquer") { appliquerNom() }.buttonStyle(.borderedProminent)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    SelecteurIcone(choix: Binding(
                        get: { activite.icone
                               ?? TypesActivite(rawValue: activite.type)?.icone },
                        set: { modele.definirIcone(activite.id, $0) }))
                    Text("L'icône est le type d'activité de la télécommande : "
                         + (TypesActivite(rawValue: activite.type)?.libelle ?? "type inconnu")
                         + ". Elle est transmise à la prochaine synchronisation.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Image personnalisée").font(.headline)
                    HStack(spacing: 14) {
                        if let image = modele.imagePerso(de: activite) {
                            Image(nsImage: image).resizable().interpolation(.high)
                                .frame(width: 70, height: 70)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        Button(activite.imagePerso == nil ? "Choisir une image…" : "Changer l'image…") {
                            let panneau = NSOpenPanel()
                            panneau.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif]
                            panneau.allowsMultipleSelection = false
                            if panneau.runModal() == .OK, let url = panneau.url {
                                modele.definirImagePerso(activite.id, chemin: url.path)
                            }
                        }
                        if activite.imagePerso != nil {
                            Button("Retirer", role: .destructive) { modele.retirerImagePerso(activite.id) }
                        }
                    }
                    Text("Remplace l'icône sur la télécommande (70×70, recadrée au centre). "
                         + "L'image est servie par ce Mac pendant la synchronisation, sans Logitech.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Rôles des appareils").font(.headline)
                    selecteurRole("Change les chaînes",
                                  actuel: modele.activites.first { $0.id == activite.id }?.roleChainesID,
                                  choisir: { modele.definirRoleChaines(activite.id, $0) })
                    selecteurRole("Règle le volume",
                                  actuel: modele.activites.first { $0.id == activite.id }?.roleVolumeID,
                                  choisir: { modele.definirRoleVolume(activite.id, $0) })
                    Text("Transmis à la prochaine synchronisation. Seuls les appareils déjà "
                         + "présents dans la télécommande peuvent tenir un rôle.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Ordre d'allumage").font(.headline)
                    if activite.etapes.isEmpty {
                        Text("Aucun appareil dans cette activité.").foregroundStyle(.secondary)
                    } else {
                        List {
                            ForEach(Array(activite.etapes.enumerated()), id: \.element.id) { index, etape in
                                HStack(spacing: 10) {
                                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                                    Text("\(index + 1)").font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary).frame(width: 16)
                                    Text(etape.libelle)
                                    Spacer()
                                }
                                .padding(.vertical, 6)
                            }
                            .onMove { source, destination in
                                modele.deplacerEtapes(activite.id, de: source, vers: destination)
                            }
                        }
                        .listStyle(.inset)
                        .scrollDisabled(true)
                        .frame(height: CGFloat(activite.etapes.count) * 38 + 16)
                    }
                    Text("Glissez les lignes pour changer l'ordre. Il est enregistré dans "
                         + "l'application, pas encore transmis à la télécommande.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                HStack {
                    Button { modele.lancer(activite) } label: {
                        Label("Lancer", systemImage: "play.fill")
                    }
                    .buttonStyle(.bordered)
                    Text("Calcule et journalise la séquence ; n'envoie rien au matériel.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                PiedDetail(titreSuppression: "Supprimer l'activité") { confirmer = true }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .confirmationDialog("Supprimer « \(activite.nom) » ?", isPresented: $confirmer) {
            Button("Supprimer", role: .destructive) { modele.supprimerActivite(activite) }
        }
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

/// Une colonne de choix (fabricant, type…) avec recherche facultative.
struct ColonneChoix: View {
    let titre: String
    let elements: [String]
    let selection: String?
    let recherche: Binding<String>?
    let libelle: (String) -> String
    let choisir: (String) -> Void

    init(titre: String, elements: [String], selection: String?,
         recherche: Binding<String>? = nil,
         libelle: @escaping (String) -> String = { $0 },
         choisir: @escaping (String) -> Void) {
        self.titre = titre
        self.elements = elements
        self.selection = selection
        self.recherche = recherche
        self.libelle = libelle
        self.choisir = choisir
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titre.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            if let recherche {
                TextField("Rechercher", text: recherche).textFieldStyle(.roundedBorder)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(elements, id: \.self) { element in
                        let choisi = selection == element
                        Button { choisir(element) } label: {
                            Text(libelle(element))
                                .fontWeight(choisi ? .semibold : .regular)
                                .foregroundStyle(choisi ? Theme.accent : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(choisi ? Theme.accent.opacity(0.14) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Ajout en trois listes : fabricant, type de matériel, modèle.
///
/// Fabricants et types viennent de la base irdb (fabricant / type / jeu de
/// codes). Les noms de modèles viennent de Flipper-IRDB et servent à nommer
/// l'appareil ; les codes eux-mêmes sont ceux du jeu irdb choisi en bas.
struct FeuilleAjoutAppareil: View {
    @ObservedObject var modele: Modele
    @Binding var ouvert: Bool

    @State private var index: [RechercheIR.Jeu] = []
    @State private var modelesFlipper: [RechercheIR.Modele] = []
    @State private var chargement = true
    @State private var fabricant: String?
    @State private var type: String?
    @State private var modeleChoisi: String?
    @State private var jeuChoisi: RechercheIR.Jeu?
    @State private var rechercheFabricant = ""
    @State private var rechercheModele = ""
    @State private var modeleLibre = ""
    @State private var enCours = false
    @State private var message = ""

    // MARK: Données dérivées

    private var fabricants: [String] {
        let tries = Set(index.map(\.fabricant))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        guard !rechercheFabricant.isEmpty else { return tries }
        return tries.filter { $0.localizedCaseInsensitiveContains(rechercheFabricant) }
    }

    private var types: [String] {
        guard let fabricant else { return [] }
        return Set(index.filter { $0.fabricant == fabricant }.map(\.type)).sorted()
    }

    private var jeux: [RechercheIR.Jeu] {
        guard let fabricant, let type else { return [] }
        return index.filter { $0.fabricant == fabricant && $0.type == type }
    }

    private static func normaliser(_ texte: String) -> String {
        texte.lowercased().replacingOccurrences(of: "_", with: " ")
    }

    private var modeles: [RechercheIR.Modele] {
        guard let fabricant else { return [] }
        let marque = Self.normaliser(fabricant)
        var liste = modelesFlipper.filter { m in
            let parties = m.chemin.split(separator: "/")
            return parties.count >= 3 && Self.normaliser(String(parties[1])) == marque
        }
        if let type, let mot = Self.motCategorie(type) {
            let filtre = liste.filter { Self.normaliser($0.categorie).contains(mot) }
            if !filtre.isEmpty { liste = filtre }
        }
        guard !rechercheModele.isEmpty else { return liste }
        return liste.filter { $0.libelle.localizedCaseInsensitiveContains(rechercheModele) }
    }

    /// Mot-clé de la catégorie Flipper-IRDB correspondant à un type irdb.
    private static func motCategorie(_ type: String) -> String? {
        let t = type.lowercased()
        if t.contains("tv") { return "tv" }
        if t.contains("receiver") || t.contains("amp") { return "receiver" }
        return nil
    }

    static func libelleType(_ type: String) -> String {
        let t = type.lowercased()
        if t.contains("tv") { return "Téléviseur" }
        if t.contains("receiver") || t.contains("amp") { return "Amplificateur" }
        if t.contains("blu") { return "Lecteur Blu-ray" }
        if t.contains("dvd") { return "Lecteur DVD" }
        if t.contains("cable") { return "Décodeur câble" }
        if t.contains("sat") { return "Décodeur satellite" }
        return type.replacingOccurrences(of: "_", with: " ")
    }

    // MARK: Vue

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Ajouter un appareil").font(.title2.bold())
                Spacer()
                if chargement {
                    ProgressView().controlSize(.small)
                    Text("Chargement des bases…").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            Divider()

            HStack(alignment: .top, spacing: 16) {
                ColonneChoix(titre: "Fabricant", elements: fabricants, selection: fabricant,
                             recherche: $rechercheFabricant,
                             choisir: { choisirFabricant($0) })
                Divider()
                ColonneChoix(titre: "Type de matériel", elements: types, selection: type,
                             libelle: { Self.libelleType($0) },
                             choisir: { choisirType($0) })
                Divider()
                colonneModele
            }
            .padding(20)
            .frame(maxHeight: .infinity)

            Divider()
            pied
        }
        .frame(width: 900, height: 620)
        .onAppear { charger() }
    }

    private var colonneModele: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("MODÈLE").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            TextField("Rechercher", text: $rechercheModele).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(modeles) { m in
                        let choisi = modeleChoisi == m.libelle
                        Button { modeleChoisi = m.libelle; modeleLibre = "" } label: {
                            Text(m.libelle)
                                .fontWeight(choisi ? .semibold : .regular)
                                .foregroundStyle(choisi ? Theme.accent : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(choisi ? Theme.accent.opacity(0.14) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            TextField("Autre modèle…", text: $modeleLibre)
                .textFieldStyle(.roundedBorder)
                .onChange(of: modeleLibre) { _, nouveau in
                    if !nouveau.isEmpty { modeleChoisi = nil }
                }
        }
        .frame(maxWidth: .infinity)
    }

    private var pied: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(resume).font(.callout.weight(.semibold))
                Text(message.isEmpty
                     ? "Les codes sont convertis au format Harmony à l'ajout."
                     : message)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if jeux.count > 1 {
                Picker("Jeu de codes", selection: $jeuChoisi) {
                    ForEach(jeux) { j in Text("Jeu \(j.jeu)").tag(Optional(j)) }
                }
                .frame(width: 220)
            }
            Button("Annuler") { ouvert = false }
            Button("Ajouter l'appareil") { ajouter() }
                .buttonStyle(.borderedProminent)
                .disabled(fabricant == nil || jeuChoisi == nil || enCours)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var resume: String {
        guard let fabricant else { return "Choisissez un fabricant" }
        guard let type else { return fabricant }
        let nom = !modeleLibre.isEmpty ? modeleLibre : (modeleChoisi ?? "")
        return [fabricant, Self.libelleType(type), nom].filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    // MARK: Actions

    private func charger() {
        RechercheIR.tousLesJeux { liste in
            index = liste
            chargement = false
            if liste.isEmpty {
                message = "Impossible de charger la base de codes : vérifiez la connexion."
            }
        }
        RechercheIR.tousLesModeles { liste in modelesFlipper = liste }
    }

    private func choisirFabricant(_ f: String) {
        fabricant = f
        type = nil
        modeleChoisi = nil
        jeuChoisi = nil
        rechercheModele = ""
        modeleLibre = ""
        message = ""
        let disponibles = types
        if disponibles.count == 1 { choisirType(disponibles[0]) }
    }

    private func choisirType(_ t: String) {
        type = t
        modeleChoisi = nil
        message = ""
        jeuChoisi = jeux.first
    }

    private func ajouter() {
        guard let fabricant, let jeu = jeuChoisi else { return }
        enCours = true
        message = "Conversion des codes…"
        RechercheIR.chargerCodes(jeu) { commandes in
            enCours = false
            guard !commandes.isEmpty else {
                message = "Ce jeu de codes utilise un protocole non pris en charge : essayez un autre jeu."
                return
            }
            let nom = !modeleLibre.isEmpty ? modeleLibre
                : (modeleChoisi ?? Self.libelleType(jeu.type))
            modele.ajouter(fabricant: fabricant, modele: nom, commandes: commandes)
            ouvert = false
        }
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

// MARK: - Boutons programmables

struct VueBoutons: View {
    @ObservedObject var modele: Modele
    @State private var filtre = ""

    private var lignes: [ToucheProgrammee] {
        let toutes = modele.lireTouches()
        guard !filtre.isEmpty else { return toutes }
        return toutes.filter { $0.contexte.localizedCaseInsensitiveContains(filtre)
                            || $0.commande.localizedCaseInsensitiveContains(filtre) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EnTete(titre: "Boutons", icone: "square.grid.3x3",
                   sousTitre: "\(modele.lireTouches().count) boutons, \(modele.reaffectations.count) réaffecté(s)")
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
                ForEach(lignes) { l in
                    LigneTouche(modele: modele, touche: l)
                }
            }
            .listStyle(.inset)
            .padding(.horizontal, 12).padding(.vertical, 6)

            Text("Une touche ne peut prendre qu'une commande de l'appareil qu'elle pilote. "
                 + "La réaffectation est transmise à la prochaine synchronisation ; "
                 + "elle n'a pas encore été vérifiée sur le matériel.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 22).padding(.bottom, 10)
        }
    }
}

struct LigneTouche: View {
    @ObservedObject var modele: Modele
    let touche: ToucheProgrammee

    var body: some View {
        let choix = modele.commandesDisponibles(pourAppareilOrigine: touche.appareilID)
        HStack(spacing: 12) {
            Image(systemName: touche.modifiee ? "pencil.circle.fill" : "square.fill").font(.caption2)
                .foregroundStyle(touche.modifiee ? Color.accentColor : Color.secondary)
            Text(touche.contexte).frame(width: 190, alignment: .leading)
            Text(touche.bouton).font(.caption.monospaced())
                .foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            if choix.isEmpty {
                Text(touche.commande).fontWeight(.medium)
            } else {
                Picker("", selection: Binding(
                    get: { touche.commande },
                    set: { modele.reaffecter(touche.cle, $0) })) {
                    if !choix.contains(touche.commande) { Text(touche.commande).tag(touche.commande) }
                    ForEach(choix, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(maxWidth: 240)
            }
            if touche.modifiee {
                Button("Rétablir") { modele.reaffecter(touche.cle, nil) }.buttonStyle(.borderless)
            }
            Spacer()
        }
        .padding(.vertical, 2)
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
                CarteFondEcran(modele: modele)
                    .padding(.horizontal, 22).padding(.bottom, 12)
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

// MARK: - Ajout depuis l'archive Logitech

/// Recherche dans l'archive IR de Logitech : 278 220 appareils et leurs
/// **keycodes Harmony natifs**, sans conversion.
struct FeuilleArchive: View {
    @ObservedObject var modele: Modele
    @Binding var ouvert: Bool

    @State private var fabricant = ""
    @State private var suggestions: [String] = []
    @State private var modeleRech = ""
    @State private var modeles: [(modele: String, fichier: String)] = []
    @State private var choix: (modele: String, fichier: String)?
    @State private var fiche: ArchiveIR.FicheAppareil?
    @State private var enCours = false
    @State private var message = "Saisissez un constructeur (ex. Sony), puis un modèle."

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "archivebox.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ajouter depuis l'archive Logitech").font(.title2.bold())
                    Text("278 220 appareils · keycodes Harmony d'origine")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            Divider()

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Constructeur").font(.caption2).foregroundStyle(.secondary)
                        TextField("Sony", text: $fabricant)
                            .textFieldStyle(.roundedBorder).frame(width: 160)
                            .onSubmit { chercherFabricant() }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Modèle").font(.caption2).foregroundStyle(.secondary)
                        TextField("KD-55XG", text: $modeleRech)
                            .textFieldStyle(.roundedBorder).frame(width: 200)
                            .onSubmit { chercherModeles() }
                    }
                    Button { chercherFabricant() } label: {
                        Label("Constructeur", systemImage: "magnifyingglass")
                    }.buttonStyle(.bordered)
                    Button { chercherModeles() } label: {
                        Label("Modèles", systemImage: "list.bullet")
                    }.buttonStyle(.borderedProminent)
                        .disabled(fabricant.isEmpty)
                }
                if !suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestions.prefix(14), id: \.self) { s in
                                Button(s) {
                                    fabricant = s; suggestions = []; chercherModeles()
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                }
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)

            if let fiche {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(fiche.fabricant) \(fiche.modele)")
                        .font(.headline)
                    Text("\(fiche.commandes.count) commandes · type \(fiche.typeAppareil)"
                         + (fiche.entrees.isEmpty ? ""
                            : " · \(fiche.entrees.count) entrées : "
                              + fiche.entrees.map(\.nom).joined(separator: ", ")))
                        .font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 6)],
                                  spacing: 6) {
                            ForEach(fiche.commandes.prefix(60)) { c in
                                Text(c.nom).font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(3)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
                            }
                        }
                    }
                    .frame(height: 130)
                }
                .padding(.horizontal, 20)
            } else if !modeles.isEmpty {
                List {
                    ForEach(Array(modeles.enumerated()), id: \.offset) { _, m in
                        Button {
                            choix = m
                            chargerAppareil(m)
                        } label: {
                            HStack {
                                Image(systemName: choix?.modele == m.modele
                                      ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(.tint)
                                Text(m.modele)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }

            Divider()
            HStack {
                if enCours { ProgressView().controlSize(.small) }
                Spacer()
                Button("Annuler") { ouvert = false }
                Button("Ajouter l'appareil") { ajouter() }
                    .buttonStyle(.borderedProminent)
                    .disabled(fiche == nil || (fiche?.commandes.isEmpty ?? true))
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 720, height: 620)
    }

    private func chercherFabricant() {
        guard !fabricant.isEmpty else { return }
        ArchiveIR.chercherFabricants(contenant: fabricant) { liste in
            suggestions = liste
            message = liste.isEmpty ? "Constructeur inconnu de l'archive."
                                    : "\(liste.count) constructeur(s) commençant par « \(fabricant) »."
        }
    }

    private func chercherModeles() {
        guard !fabricant.isEmpty else { return }
        enCours = true; message = "Recherche des modèles…"; suggestions = []
        ArchiveIR.chercherModeles(fabricant: fabricant, modele: modeleRech,
                                  typeSouhaite: nil) { liste in
            enCours = false
            modeles = liste; fiche = nil; choix = nil
            message = liste.isEmpty
                ? "Aucun modèle trouvé. Vérifiez le constructeur, ou essayez moins de caractères."
                : "\(liste.count) modèle(s) trouvé(s) — choisissez-en un."
        }
    }

    private func chargerAppareil(_ m: (modele: String, fichier: String)) {
        enCours = true
        ArchiveIR.charger(fabricant: fabricant, fichier: m.fichier) { resultat in
            enCours = false
            fiche = resultat
            guard let resultat else { message = "Fichier illisible."; return }
            message = "\(resultat.modele) : \(resultat.commandes.count) commandes prêtes à envoyer."
        }
    }

    private func ajouter() {
        guard let fiche else { return }
        let commandes = fiche.commandes.map {
            CommandeIR(nom: $0.nom, protocole: $0.protocole, keyCode: $0.keycode)
        }
        modele.ajouter(fabricant: fiche.fabricant, modele: fiche.modele, commandes: commandes)
        ouvert = false
    }
}

// MARK: - Sélecteur d'icônes officielles

/// Grille des **113 icônes officielles** de Logitech.
struct SelecteurIcone: View {
    @Binding var choix: String?
    @State private var filtre = ""

    private var liste: [IconesActivite.Icone] {
        IconesActivite.toutes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Icône de l'activité").font(.subheadline.weight(.semibold))
                Text("\(IconesActivite.toutes.count) icônes officielles")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 8)], spacing: 8) {
                    ForEach(liste) { icone in
                        Button {
                            choix = icone.guid
                        } label: {
                            Group {
                                if let image = icone.image {
                                    Image(nsImage: image).resizable().interpolation(.high)
                                } else {
                                    Image(systemName: "questionmark.square.dashed")
                                }
                            }
                            .frame(width: 46, height: 46)
                            .padding(3)
                            .background(RoundedRectangle(cornerRadius: 8)
                                .fill(Color.white.opacity(0.92)))   // les icônes sont claires
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(choix?.lowercased() == icone.guid.lowercased()
                                              ? Color.accentColor : Color.secondary.opacity(0.15),
                                              lineWidth: choix?.lowercased() == icone.guid.lowercased()
                                              ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(icone.guid)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(height: 260)
        }
    }
}

// MARK: - Fond d'écran

/// Carte de gestion du fond d'écran, dans la section Réglages.
struct CarteFondEcran: View {
    @ObservedObject var modele: Modele

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled").foregroundStyle(.tint)
                Text("Fond d'écran").font(.headline)
                Spacer()
            }

            if let apercu = modele.fondApercu {
                HStack(spacing: 14) {
                    Image(nsImage: apercu)
                        .resizable().interpolation(.high)
                        .frame(width: 72, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.secondary.opacity(0.3)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(modele.fondActuel ?? "").font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text("Sera transmis à la prochaine synchronisation.")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
            } else {
                Text("Aucun fond personnalisé : la télécommande garde son fond d'origine.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Choisir une image…") { choisir() }
                    .buttonStyle(.borderedProminent)
                if modele.fondActuel != nil {
                    Button("Retirer", role: .destructive) { modele.supprimerFondEcran() }
                        .buttonStyle(.bordered)
                }
                Spacer()
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.secondary.opacity(0.15)))
    }

    private func choisir() {
        let panneau = NSOpenPanel()
        panneau.allowedContentTypes = [.png, .jpeg, .image]
        panneau.canChooseFiles = true
        panneau.allowsMultipleSelection = false
        panneau.message = "Choisissez l'image de fond (adaptée automatiquement à 240×320)"
        guard panneau.runModal() == .OK, let url = panneau.url else { return }
        modele.definirFondEcran(depuis: url.path)
    }
}


/// Une commande d'appareil : nom modifiable, suppression.
struct LigneCommande: View {
    let commande: CommandeIR
    let renommer: (String) -> Void
    let supprimer: () -> Void
    @State private var nom: String

    init(commande: CommandeIR, renommer: @escaping (String) -> Void,
         supprimer: @escaping () -> Void) {
        self.commande = commande
        self.renommer = renommer
        self.supprimer = supprimer
        _nom = State(initialValue: commande.nom)
    }

    var body: some View {
        HStack(spacing: 10) {
            TextField("Nom", text: $nom)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                .onSubmit { renommer(nom) }
            if nom != commande.nom {
                Button("Appliquer") { renommer(nom) }
            }
            Text(commande.apprisFichier == nil ? commande.protocole : "Appris (local)")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(role: .destructive) { supprimer() } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        }
    }
}
