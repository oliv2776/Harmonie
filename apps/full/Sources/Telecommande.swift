import Foundation

/// Verdict d'une synchronisation. L'interface ne doit afficher « appliquée »
/// que si la télécommande a réellement confirmé la fin (`proxy://Finished`)
/// et que toutes les ressources demandées ont été transmises sans refus.
struct ResultatSynchro {
    enum Etat { case appliquee, partielle, echec }
    var etat: Etat
    var rapport: String
    /// Ressources transmises intégralement (morceaux tous acceptés).
    var servies: [String] = []
    /// Ressources dont au moins un morceau a été refusé.
    var incompletes: [String] = []
    /// Ressources demandées que la configuration locale ne contient pas.
    var absentes: [String] = []

    var resume: String {
        switch etat {
        case .appliquee:
            // Après une synchronisation réussie, la télécommande REDÉMARRE
            // pour appliquer la configuration (observé : disparition du bus
            // USB une douzaine de secondes plus tard). Ce n'est ni un échec ni
            // une boucle : il faut le dire clairement.
            return "Configuration appliquée — la télécommande redémarre"
        case .partielle:
            if !incompletes.isEmpty {
                return "Incomplète : \(incompletes.count) ressource(s) refusée(s)"
            }
            return "Non confirmée par la télécommande"
        case .echec:
            return "Échec : la télécommande n'a rien demandé"
        }
    }
}

/// Accès à la télécommande branchée en USB, **sans page web ni serveur**.
///
/// Sert à écrire la configuration locale dans le matériel, par le protocole
/// enregistré dans PROTOCOL.md.
@MainActor
final class Telecommande: ObservableObject {
    @Published var presente = false
    @Published var identifiant: String?
    @Published var etat = "Recherche de la télécommande…"

    private let hid = HarmonyHID()

    init() {
        rafraichir()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rafraichir() }
        }
    }

    func rafraichir() {
        let id = hid.firstReadyDeviceId()
        identifiant = id
        presente = id != nil
        etat = presente
            ? "Télécommande détectée (\(id ?? ""))"
            : "Aucune télécommande détectée · branchez-la en USB"
    }

    /// Envoie une configuration complète à la télécommande :
    ///   1. annonce de la taille (`Content-Length`)
    ///   2. en-tête proxy + corps encodé en URL (respiration par paquets)
    /// Retourne le détail de chaque étape.
    func ecrireConfiguration(_ contenu: String, completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion("Télécommande absente."); return
        }
        let encode = contenu.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? contenu
        let session = UUID().uuidString
        var rapport: [String] = []

        hid.writeHLAPI(deviceId: id, texte: "Content-Length: \(encode.utf8.count)") { ok1 in
            rapport.append("Content-Length: \(encode.utf8.count) → \(ok1 ? "accepté" : "refusé")")
            guard ok1 else {
                Task { @MainActor in completion(rapport.joined(separator: "\n")) }
                return
            }
            // L'application officielle écrit par morceaux de ~31 Ko : la
            // télécommande refuse un envoi massif en une seule fois.
            let entete = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId="
                + session + "&responses="
            let tailleMorceau = 4_000   // limite mesurée sur le matériel
            var position = 0
            var numero = 0
            var acceptes = 0
            var refuses = 0

            func morceauSuivant() {
                guard position < encode.utf8.count else {
                    rapport.append("terminé : \(acceptes) morceau(x) accepté(s), "
                                 + "\(refuses) refusé(s) sur \(numero)")
                    Task { @MainActor in completion(rapport.joined(separator: "\n")) }
                    return
                }
                let debut = encode.index(encode.startIndex, offsetBy: position)
                let fin = encode.index(debut, offsetBy: min(tailleMorceau,
                                        encode.count - position))
                let morceau = String(encode[debut..<fin])
                position += morceau.utf8.count
                numero += 1
                let texte = (numero == 1 ? entete : "") + morceau
                self.hid.writeHLAPI(deviceId: id, texte: texte) { ok in
                    if ok { acceptes += 1 } else { refuses += 1 }
                    log("morceau \(numero): \(morceau.utf8.count) octets → \(ok ? "accepté" : "refusé")")
                    usleep(200_000)
                    morceauSuivant()
                }
            }
            morceauSuivant()
        }
    }

    /// Écrit un texte en morceaux de 4 000 octets (limite mesurée sur le
    /// matériel), en respectant l'ordre.
    nonisolated func ecrireMorcele(_ texte: String, completion: @escaping (Bool) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion(false); return }
        let taille = 4_000
        var position = 0
        var toutAccepte = true
        var morceaux = 0

        func suivant() {
            guard position < texte.utf8.count else {
                log("morcelé: \(morceaux) morceau(x), accepté=\(toutAccepte)")
                completion(toutAccepte); return
            }
            let debut = texte.index(texte.startIndex, offsetBy: position)
            let fin = texte.index(debut, offsetBy: min(taille, texte.count - position))
            let morceau = String(texte[debut..<fin])
            position += morceau.utf8.count
            morceaux += 1
            hid.writeHLAPI(deviceId: id, texte: morceau) { ok in
                guard ok else {
                    // On ARRÊTE au premier refus : continuer à écrire sur une
                    // télécommande muette l'a bloquée plusieurs fois.
                    log("morcelé: refus au morceau \(morceaux) — envoi interrompu")
                    completion(false); return
                }
                usleep(150_000)
                suivant()
            }
        }
        suivant()
    }

    /// Écriture brute (mesure de capacité).
    func ecrireBrut(_ texte: String, completion: @escaping (Bool) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion(false); return }
        hid.writeHLAPI(deviceId: id, texte: texte, completion: completion)
    }

    /// Réarme la télécommande par une réénumération USB : équivaut à la
    /// débrancher et la rebrancher. Utile quand elle cesse de répondre.
    func rearmer(completion: @escaping (String) -> Void) {
        hid.reArmDevice()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.rafraichir()
            completion(self.presente
                       ? "Télécommande réarmée : elle répond de nouveau."
                       : "Réarmement effectué, mais elle reste silencieuse. "
                         + "Débranchez-la puis rebranchez-la.")
        }
    }

    /// Lit `/sys/sysinfo` par le protocole natif.
    func lireEtat(completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion("Télécommande absente."); return
        }
        // Une tentative de lecture peut echouer juste apres l'enumeration :
        // on laisse a la telecommande le temps de s'initialiser.
        usleep(1_500_000)
        let chemins = ["/cfg/usercfg", "/sys/time", "/cfg/config", "/cfg/usercfg.bin"]
        var index = 0
        func suivant() {
            guard index < chemins.count else {
                Task { @MainActor in completion("Tous les chemins testés.") }
                return
            }
            let chemin = chemins[index]; index += 1
            self.hid.readRemoteFile(deviceId: id, path: chemin) { data in
                if let data, !data.isEmpty {
                    log("SONDE \(chemin): \(data.count) octets")
                    Task { @MainActor in completion("SONDE \(chemin): \(data.count) octets") }
                } else {
                    usleep(200_000); suivant()
                }
            }
        }
        suivant()
        hid.readRemoteFile(deviceId: id, path: "/sys/sysinfo") { data in
            let sysinfo = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            usleep(700_000)   // laisse la télécommande terminer la fermeture précédente
            self.hid.readRemoteFile(deviceId: id, path: "/sys/hlapi") { hlapi in
                let second = hlapi.map { String(decoding: $0, as: UTF8.self) } ?? ""
                Task { @MainActor in
                    var texte = sysinfo.isEmpty ? "Lecture vide." : sysinfo
                    texte += "\n\n--- /sys/hlapi (" + "\(hlapi?.count ?? 0)" + " octets) ---\n"
                    texte += second.isEmpty ? "(vide)" : second
                    completion(texte)
                }
            }
        }
    }

    /// Demande une ressource à la télécommande par le dialogue proxy :
    /// on écrit une requête dans /sys/hlapi, puis on lit sa réponse.
    func lireRessource(_ uri: String, completion: @escaping (String?) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion(nil); return }
        let session = UUID().uuidString
        let requete = "vnd.logitech.proxy/vnd.logitech.request?read&sessionId=\(session)&uri=\(uri)"
        hid.writeHLAPI(deviceId: id, texte: requete) { ok in
            log("proxy \(uri): requête \(ok ? "acceptée" : "refusée")")
            usleep(900_000)
            self.hid.readRemoteFile(deviceId: id, path: "/sys/hlapi") { data in
                guard let data, !data.isEmpty else {
                    log("proxy \(uri): réponse vide"); completion(nil); return
                }
                let texte = String(decoding: data, as: UTF8.self)
                log("proxy \(uri): réponse \(data.count) octets -> \(texte.prefix(160))")
                completion(texte)
            }
        }
    }

    /// Collecte les demandes de la télécommande : déclenche la synchronisation,
    /// puis interroge `/sys/hlapi` comme l'application officielle
    /// (`request?read`) et rassemble ce que la télécommande émet.
    func collecterDemandes(tours: Int, completion: @escaping ([String]) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion([]); return }
        var collecte: [String] = []
        var tour = 0

        func suivant() {
            guard tour < tours else {
                Task { @MainActor in completion(collecte) }
                return
            }
            tour += 1
            let session = UUID().uuidString
            let requete = "vnd.logitech.proxy/vnd.logitech.request?read&sessionId=\(session)"
            self.hid.writeHLAPI(deviceId: id, texte: requete) { _ in
                usleep(400_000)
                self.hid.lireHlapiComplet(deviceId: id) { reponse in
                    if let reponse, !reponse.isEmpty {
                        collecte.append(reponse)
                        log("demandes[\(tour)]: \(reponse.prefix(220))")
                        // Sauvegarde pour analyse.
                        let dossier = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent("Library/Application Support/HarmonyFull")
                        try? FileManager.default.createDirectory(at: dossier,
                                                                 withIntermediateDirectories: true)
                        let f = dossier.appendingPathComponent("demandes.txt")
                        if let h = try? FileHandle(forWritingTo: f) {
                            h.seekToEndOfFile(); h.write(Data((reponse + "\n---\n").utf8)); try? h.close()
                        } else {
                            try? (reponse + "\n---\n").write(to: f, atomically: true, encoding: .utf8)
                        }
                    }
                    suivant()
                }
            }
        }
        // Déclenche la synchronisation avant d'écouter.
        hid.writeHLAPI(deviceId: id, texte: "vnd.logitech.setup/vnd.logitech.sync") { ok in
            log("collecte: sync \(ok ? "acceptée" : "refusée")")
            usleep(900_000)
            suivant()
        }
    }

    /// **Synchronisation complète, sans serveur** : déclenche la synchro, lit
    /// les demandes de la télécommande et y répond avec les ressources locales.
    nonisolated func synchroniser(ressources: [String: Any],
                      completion: @escaping (String) -> Void) {
        synchroniserAvecResultat(ressources: ressources) { completion($0.rapport) }
    }

    /// Même synchronisation, avec un verdict structuré (voir `ResultatSynchro`).
    nonisolated func synchroniserAvecResultat(ressources: [String: Any],
                      progres: ((String, Double) -> Void)? = nil,
                      completion: @escaping (ResultatSynchro) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion(ResultatSynchro(etat: .echec, rapport: "Télécommande absente.")); return
        }
        var journal: [String] = []
        func noter(_ ligne: String) { journal.append(ligne); log("SYNC " + ligne) }
        // Progression : 0 au départ, puis un pas par ressource servie.
        var servisPourcent = 0.0
        var toursMuets = 0
        /// La télécommande a émis son POST « proxy://Finished » : la session
        /// doit être close par la RÉPONSE à ce POST (c'est ce qui faisait
        /// redémarrer la télécommande quand ça fonctionnait).
        var finishedVu = false
        // Une ressource refusée deux fois est abandonnée : insister faisait
        // « tourner en boucle » la synchronisation.
        var tentatives: [String: Int] = [:]
        func annoncer(_ texte: String, _ fraction: Double) {
            servisPourcent = fraction
            Task { @MainActor in progres?(texte, fraction) }
        }
        var tour = 0
        // Tours consécutifs sans rien à servir : c'est ce compteur, et non le nombre total de
        // tours, qui borne l'attente. Une synchronisation avec beaucoup d'images (une centaine
        // de requêtes) dépassait l'ancienne limite fixe de 14 tours alors qu'elle progressait.
        var toursSansProgres = 0
        var servies: [String] = []
        var incompletes: [String] = []
        var absentes: [String] = []
        var clotureAcceptee = true

        /// Verdict final, d'après ce qui s'est réellement passé : jamais
        /// « appliquée » sans fin confirmée par la télécommande.
        func terminer(finRecue: Bool) {
            let etat: ResultatSynchro.Etat
            if finRecue && incompletes.isEmpty && clotureAcceptee {
                etat = .appliquee
            } else if !finRecue && servies.isEmpty && incompletes.isEmpty {
                etat = .echec
            } else {
                etat = .partielle
            }
            noter("verdict : \(etat) — servies \(servies.count), incomplètes \(incompletes.count), "
                + "absentes \(absentes.count), fin confirmée \(finRecue)")
            let resultat = ResultatSynchro(etat: etat, rapport: journal.joined(separator: "\n"),
                                           servies: servies, incompletes: incompletes,
                                           absentes: absentes)
            Task { @MainActor in completion(resultat) }
        }

        func boucle() {
            guard tour < 400, toursSansProgres < 12 else {
                noter("délai dépassé après \(tour) tours (\(toursSansProgres) sans progrès) : "
                      + "fin non signalée par la télécommande")
                terminer(finRecue: false)
                return
            }
            tour += 1
            toursSansProgres += 1
            let session = UUID().uuidString
            self.hid.writeHLAPI(deviceId: id,
                                texte: "vnd.logitech.proxy/vnd.logitech.request?read&sessionId=\(session)") { _ in
                usleep(350_000)
                self.hid.lireHlapiComplet(deviceId: id) { reponse in
                    guard let reponse else {
                        noter("tour \(tour): pas de réponse")
                        // Silence répété : la télécommande ne répond plus. On
                        // le dit tout de suite au lieu d'attendre la fin de la
                        // boucle (jusqu'à 14 tours).
                        toursMuets += 1
                        if toursMuets >= 2 {
                            noter("la télécommande ne répond plus — débranchez-la "
                                  + "puis rebranchez-la avant de réessayer")
                            Task { @MainActor in
                                progres?("Télécommande muette", 0)
                                completion(ResultatSynchro(
                                    etat: .echec,
                                    rapport: "La télécommande ne répond plus.\n"
                                        + "Débranchez-la, attendez 5 secondes, "
                                        + "rebranchez-la, puis réessayez."))
                            }
                            return
                        }
                        boucle(); return
                    }
                    toursMuets = 0
                    let demandes = Repondeur.demandes(dans: reponse)
                    if demandes.isEmpty {
                        noter("tour \(tour): aucune demande")
                        boucle(); return
                    }
                    noter("tour \(tour): \(demandes.count) demande(s)")
                    annoncer("Tour \(tour) : \(demandes.count) demande(s)", 0.05)
                    var aServir: [Repondeur.Demande] = []
                    var clore = false
                    for d in demandes {
                        if d.uri.contains("Finished") { clore = true; finishedVu = true; continue }
                        let n = (tentatives[d.uri] ?? 0) + 1
                        tentatives[d.uri] = n
                        if n > 2 {
                            noter("  · \(d.uri) : abandonnée après \(n - 1) tentatives")
                            // Une ressource abandonnée n'a PAS été reçue : la
                            // synchronisation ne peut pas être dite « appliquée ».
                            if !incompletes.contains(d.uri) { incompletes.append(d.uri) }
                            continue
                        }
                        aServir.append(d)
                    }
                    // Le tampon peut être tronqué au point de perdre l'URI :
                    // sa simple présence suffit à déclencher la clôture.
                    if reponse.contains("Finished") && !demandes.isEmpty { clore = true }
                    if !aServir.isEmpty { toursSansProgres = 0 }
                    // La télécommande émet un POST « proxy://Finished » : l'hôte
                    // doit y RÉPONDRE pour clore la session. Sans cette réponse
                    // elle reste sur l'écran « synchronisation en cours ».
                    // Clôture : répond au POST « proxy://Finished ». Elle n'a lieu qu'APRÈS avoir servi
                    // les ressources demandées dans le même tour : la télécommande peut émettre Finished
                    // avec d'autres demandes (images…) ; clore tout de suite les laissait sans réponse.
                    func cloturer() {
                        // Forme attendue pour clore la session proxy : une
                        // reponse standard portant sur l'URI « proxy://Finished ».
                        let variante = ProcessInfo.processInfo.environment["HARMONY_FIN"] ?? "enveloppe"
                        let corps: String
                        switch variante {
                        case "vide":      corps = "{\"responses\":[]}"
                        case "objet":     corps = "{}"
                        case "resultat":  corps = "{\"result\":null,\"errorCode\":200}"
                        default:
                            corps = "{\"responses\":[{\"statusCode\":\"200\",\"uri\":\"proxy://Finished\",\"resource\":null}]}"
                        }
                        let encode = corps.addingPercentEncoding(
                            withAllowedCharacters: .alphanumerics) ?? corps
                        let charge = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId="
                            + session + "&responses=" + encode
                        self.hid.writeHLAPI(deviceId: id, texte: charge) { ok in
                            noter("réponse à proxy://Finished → \(ok ? "acceptée" : "refusée")")
                            clotureAcceptee = ok
                            usleep(500_000)
                            self.hid.lireHlapiComplet(deviceId: id) { fin in
                                if let fin { noter("clôture : \(fin.prefix(120))") }
                                terminer(finRecue: true)
                            }
                        }
                    }
                    if clore && aServir.isEmpty { cloturer(); return }
                    if aServir.isEmpty {
                        if finishedVu {
                            // Clôture CORRECTE (celle qui fonctionnait) :
                            // répondre au POST proxy://Finished. On réutilise
                            // le chemin de `clore` ci-dessous.
                            noter("plus rien à servir, Finished déjà signalé → clôture")
                            clore = true
                        } else {
                            noter("toutes les ressources servies (Finished)")
                        // Clôture : l'application officielle envoie cette commande
                        // pour que la télécommande applique et sorte du mode
                        // synchronisation. Sans elle, il faut un redémarrage
                        // manuel pour retrouver l'écran normal.
                        self.hid.writeHLAPI(
                            deviceId: id,
                            texte: "vnd.logitech.setup/vnd.logitech.syncRemoteChanges") { ok in
                            noter("clôture syncRemoteChanges → \(ok ? "acceptée" : "refusée")")
                            usleep(800_000)
                            self.hid.lireHlapiComplet(deviceId: id) { fin in
                                if let fin { noter("réponse de clôture : \(fin.prefix(120))") }
                                terminer(finRecue: true)
                            }
                        }
                        return
                        }
                    }
                    var index = 0
                    func servir() {
                        guard index < aServir.count else {
                            usleep(250_000)
                            if clore { cloturer() } else { boucle() }
                            return
                        }
                        let demande = aServir[index]; index += 1
                        // URI d'image (http/https) : la télécommande ne va pas
                        // la chercher sur le CDN, elle nous la réclame.
                        if demande.uri.hasPrefix("http"), !demande.uri.hasSuffix(".json") {
                            Repondeur.ressourceBinaire(pour: demande) { corpsImage in
                                guard let corpsImage else {
                                    noter("  · \(demande.uri) : image indisponible")
                                    absentes.append(demande.uri)
                                    servir(); return
                                }
                                let encodeImage = corpsImage.addingPercentEncoding(
                                    withAllowedCharacters: .alphanumerics) ?? corpsImage
                                let charge = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId="
                                    + session + "&responses=" + encodeImage
                                // Comme pour les ressources JSON : annoncer la taille
                                // AVANT le corps. Sans elle, la télécommande ne lit que
                                // le premier morceau ; toute image de plus de 4 000
                                // octets encodés était tronquée, redemandée en boucle
                                // puis abandonnée, et la synchronisation jamais close.
                                self.hid.writeHLAPI(deviceId: id,
                                                    texte: "Content-Length: \(encodeImage.utf8.count)") { _ in
                                    usleep(250_000)
                                    self.ecrireMorcele(charge, completion: { ok in
                                        noter("  · \(demande.uri) → image \(ok ? "servie" : "refusée") "
                                              + "(\(encodeImage.utf8.count) car.)")
                                        if ok { incompletes.removeAll { $0 == demande.uri } }
                                        usleep(200_000)
                                        servir()
                                    })
                                }
                            }
                            return
                        }
                        // Etag tiré du contenu (Repondeur.etagContenu), le même que dans le lot
                        // exporté pour le hub : après une synchro USB, la télécommande détient
                        // les etags que le hub annoncera, et ne retélécharge par radio que ce
                        // qui a changé depuis.
                        let cleRessource = demande.uri.replacingOccurrences(of: "harmony://", with: "")
                        let nouvelEtag = ressources[cleRessource].flatMap { Repondeur.etagContenu($0) }
                            ?? UUID().uuidString.lowercased()
                        guard let corps = Repondeur.reponse(pour: demande, ressources: ressources,
                                                            etag: nouvelEtag) else {
                            noter("  · \(demande.uri) : ressource absente")
                            absentes.append(demande.uri)
                            servir(); return
                        }
                        let encode = corps.addingPercentEncoding(
                            withAllowedCharacters: .alphanumerics) ?? corps
                        // L'application officielle annonce la taille AVANT le corps,
                        // puis transmet par morceaux. Le sessionId de la demande est
                        // réutilisé.
                        self.hid.writeHLAPI(deviceId: id,
                                            texte: "Content-Length: \(encode.utf8.count)") { _ in
                            usleep(250_000)
                            let charge = "vnd.logitech.proxy/vnd.logitech.response?write&sessionId="
                                + session + "&responses=" + encode
                            self.ecrireMorcele(charge) { ok in
                                annoncer("\(demande.uri.replacingOccurrences(of: "harmony://", with: ""))",
                                         min(0.95, 0.1 + Double(servies.count) / 8.0))
                                noter("  · \(demande.uri) → \(ok ? "servie" : "partielle") "
                                             + "(\(encode.count) car., \(charge.utf8.count) o.)")
                                // L'etag n'est mémorisé que si TOUS les morceaux ont été
                                // acceptés : sinon la vérification affirmerait que la
                                // télécommande détient une version qu'elle n'a pas reçue
                                // en entier. On oublie l'ancien : son état est inconnu.
                                let cle = demande.uri.replacingOccurrences(
                                    of: "harmony://", with: "")
                                var etags = Repondeur.etagsServis()
                                if ok {
                                    servies.append(demande.uri)
                                    // Redemandée puis servie en entier : plus incomplète.
                                    incompletes.removeAll { $0 == demande.uri }
                                    etags[cle] = nouvelEtag
                                } else {
                                    incompletes.append(demande.uri)
                                    etags.removeValue(forKey: cle)
                                }
                                Repondeur.enregistrer(etags: etags)
                                usleep(400_000)
                                servir()
                            }
                        }
                    }
                    servir()
                }
            }
        }

        hid.writeHLAPI(deviceId: id, texte: "vnd.logitech.setup/vnd.logitech.sync") { ok in
            noter("synchronisation \(ok ? "acceptée" : "refusée")")
            usleep(900_000)
            boucle()
        }
    }

    /// **Vérifie ce que la télécommande détient réellement** : elle renvoie
    /// l'`etag` de la version qu'elle a appliquée. En le comparant à ceux que
    /// nous avons servis, on sait si notre configuration a été prise en compte.
    func verifierEtats(completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion("Télécommande absente."); return }
        let session = UUID().uuidString
        hid.writeHLAPI(deviceId: id,
                       texte: "vnd.logitech.proxy/vnd.logitech.request?read&sessionId=\(session)") { _ in
            sleep(1)
            self.hid.lireHlapiComplet(deviceId: id) { reponse in
                guard let reponse else {
                    Task { @MainActor in completion("Aucune réponse de la télécommande.") }
                    return
                }
                let demandes = Repondeur.demandes(dans: reponse)
                let (coherents, differents) = Repondeur.comparer(demandes: demandes)
                let terminee = demandes.contains { $0.uri.contains("Finished") }
                var texte = "Télécommande : \(demandes.count) ressource(s) interrogée(s)\n"
                texte += "Cohérentes avec notre envoi : \(coherents)\n"
                if terminee && differents.isEmpty {
                    texte += "\n✅ Synchronisation terminée : la télécommande a "
                        + "accepté la configuration."
                } else if differents.isEmpty {
                    texte += "\n✅ La télécommande détient bien la configuration servie."
                } else {
                    texte += "\nDifférences :\n"
                    for d in differents { texte += "  • \(d)\n" }
                }
                log("VERIF: \(texte.replacingOccurrences(of: "\n", with: " | "))")
                Task { @MainActor in completion(texte) }
            }
        }
    }

    /// Lit /sys/hlapi avec la séquence exacte de l'application officielle.
    func lireHlapiOfficiel(completion: @escaping (String?) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion(nil); return }
        hid.lireHlapiComplet(deviceId: id, completion: completion)
    }

    /// Déclenche la synchronisation puis surveille le tampon d'échanges de la
    /// télécommande pour récolter ses demandes.
    func surveillerPendantSync(completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion("Télécommande absente."); return }
        hid.writeHLAPI(deviceId: id, texte: "vnd.logitech.setup/vnd.logitech.sync") { ok in
            log("sync: commande \(ok ? "acceptée" : "refusée")")
            sleep(1)
            self.hid.surveiller(deviceId: id, path: "/sys/hlapi", tours: 12, intervalMs: 500) { textes in
                Task { @MainActor in
                    completion(textes.isEmpty ? "Aucune demande captée."
                                              : textes.joined(separator: " ⏎ "))
                }
            }
        }
    }

    /// Envoie la commande de synchronisation et lit ce que la télécommande demande.
    func synchroniser(completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else { completion("Télécommande absente."); return }
        hid.writeHLAPI(deviceId: id, texte: "vnd.logitech.setup/vnd.logitech.sync") { ok in
            log("sync: commande \(ok ? "acceptée" : "refusée")")
            usleep(1_200_000)
            usleep(1_000_000)
            // Écoute des demandes de la télécommande pendant la synchronisation.
            var collecte: [String] = []
            var tour = 0
            func ecouter() {
                guard tour < 10 else {
                    Task { @MainActor in completion(collecte.joined(separator: "\n")) }
                    return
                }
                tour += 1
                self.hid.readRemoteFile(deviceId: id, path: "/sys/hlapi") { data in
                    let texte = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                    if !texte.isEmpty {
                        log("sync[\(tour)]: \(texte.prefix(240))")
                        collecte.append("[\(tour)] \(texte.prefix(240))")
                    }
                    usleep(700_000)
                    ecouter()
                }
            }
            ecouter()
        }
    }

    /// **Apprend une touche d'une autre télécommande.**
    /// L'utilisateur a quelques secondes pour appuyer, la capture est ensuite
    /// enregistrée dans l'application.
    func apprendreTouche(nom: String, fichier: ((String) -> Void)? = nil,
                         completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion("Télécommande absente."); return
        }
        hid.apprendreIR(deviceId: id, dureeCaptureMs: 8000) { paquets in
            guard let paquets,
                  let capture = ApprentissageIR.interpreter(paquets: paquets, source: nom) else {
                Task { @MainActor in
                    completion("Aucun signal capté. Approchez la télécommande source "
                             + "et appuyez pendant la capture.")
                }
                return
            }
            let url = ApprentissageIR.enregistrer(capture, nom: nom)
            Task { @MainActor in
                var texte = "Signal capté : \(capture.durees.count) durées, "
                texte += "fréquence \(capture.frequence) Hz"
                if let url { texte += "\nEnregistré : \(url.lastPathComponent)" }
                if let url { fichier?(url.lastPathComponent) }
                completion(texte)
            }
        }
    }

    /// **Règle l'horloge de la télécommande.**
    ///
    /// Format relevé dans Concordance (`remote_mh.cpp`, arch 17) :
    ///   0-1 année (BE16) · 2 mois · 3 jour · 4 heure · 5 minute
    ///   6 seconde · 7 jour de semaine · 8-15 zéros · 16+ fuseau POSIX
    ///
    /// Le logiciel officiel écrivait un fuseau américain en dur
    /// (`EST5EDT,M3.2.0,M11.1.0`) — d'où l'heure fausse. On écrit le fuseau
    /// français (`CET-1CEST,M3.5.0,M10.5.0/3`).
    func reglerHorlogeLosAngeles(_ ignore: String = "", completion: @escaping (String) -> Void) {
        reglerHorloge(completion: completion)
    }

    func reglerHorloge(fuseau: String = "CET-1CEST,M3.5.0,M10.5.0/3",
                       completion: @escaping (String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion("Télécommande absente."); return
        }
        var calendrier = Calendar(identifier: .gregorian)
        calendrier.timeZone = TimeZone(identifier: "Europe/Paris") ?? .current
        let maintenant = Date()
        let c = calendrier.dateComponents([.year, .month, .day, .hour, .minute,
                                           .second, .weekday], from: maintenant)
        let annee = c.year ?? 2026
        // Concordance écrit le jour de la semaine à partir de 0 (dimanche).
        let jourSemaine = max(0, (c.weekday ?? 1) - 1)

        var tsv: [UInt8] = [
            UInt8((annee >> 8) & 0xFF), UInt8(annee & 0xFF),
            UInt8(c.month ?? 1), UInt8(c.day ?? 1),
            UInt8(c.hour ?? 0), UInt8(c.minute ?? 0), UInt8(c.second ?? 0),
            UInt8(jourSemaine),
        ]
        tsv += [UInt8](repeating: 0, count: 8)
        tsv += Array(fuseau.utf8)

        let lisible = String(format: "%02d/%02d/%04d %02d:%02d:%02d",
                             c.day ?? 0, c.month ?? 0, annee,
                             c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        log("horloge: écriture de \(tsv.count) octets (fuseau \(fuseau)) pour \(lisible)")
        hid.ecrireFichier(deviceId: id, chemin: "/sys/time", octets: tsv) { ok in
            Task { @MainActor in
                completion(ok ? "Horloge réglée sur \(lisible) (\"fuseau\" : \(fuseau))"
                              : "La télécommande a refusé le réglage de l'horloge.")
            }
        }
    }

    /// Écrit un texte dans la télécommande et rend le résultat.
    func ecrire(_ texte: String, completion: @escaping (Bool, String) -> Void) {
        guard let id = hid.firstReadyDeviceId() else {
            completion(false, "Aucune télécommande détectée.")
            return
        }
        hid.writeHLAPI(deviceId: id, texte: texte) { ok in
            Task { @MainActor in
                completion(ok, ok ? "Écriture acceptée par la télécommande."
                                  : "La télécommande a refusé l'écriture.")
            }
        }
    }
}
