import Foundation

/// Lecture nativement du fichier `/sys/sysinfo` de la télécommande.
///
/// La page Logitech a besoin du numéro de série (`unit.guid`) pour retrouver le
/// compte associé. Quand le parseur JavaScript n'aboutit pas, on lit la donnée
/// directement ici et on l'injecte dans la page.
///
/// La séquence est celle du template `identifyremote` (SKIN102) :
///   Open  : FF 01 03 02 80 "/sys/sysinfo" 00 80 'R' 00
///   Read  : FF 04 00 02 01 <handle> 01 06      (crédit de 6 paquets)
///   Close : FF 07 05 01 <handle>
extension HarmonyHID {

    /// Compteur de séquence tournant pour les lectures/écritures directes.
    private static var compteurSequence: UInt8 = 3


    /// Écrit un texte dans `/sys/hlapi` par le protocole natif, sans passer par
    /// la page web ni par un serveur.
    ///
    /// Séquence (relevée sur l'application officielle) :
    ///   1. ouverture en écriture : FF 01 <seq> 02 80 "/sys/hlapi" 00 80 57 00 04 <taille BE32>
    ///   2. accusé + paquets : FF 03 <seq> 02 01 <handle> 01 <nb paquets>, puis <seq> <len> <données>
    ///   3. fermeture : FF 07 <seq> 01 01 <handle>
    func writeHLAPI(deviceId: String, texte: String, completion: @escaping (Bool) -> Void) {
        let octets = Array(texte.utf8)
        let taille = octets.count
        let nbPaquets = max(1, Int(ceil(Double(taille) / 62.0)))

        var ouverture: [UInt8] = [0xFF, 0x01, 0x00, 0x02, 0x80]
        ouverture += Array("/sys/hlapi".utf8)
        ouverture += [0x00, 0x80, 0x57, 0x00, 0x04,
                      UInt8((taille >> 24) & 0xFF), UInt8((taille >> 16) & 0xFF),
                      UInt8((taille >> 8) & 0xFF), UInt8(taille & 0xFF)]

        // Remise à zéro du compteur de séquence, comme le fait l'application
        // officielle avant chaque cycle : sans elle la télécommande refuse
        // l'ouverture (ff .. ff ..).
        let poignee: [UInt8] = [0xFF, 0xFF, 0x01, 0x01, 0x01, 0x66]
        performOperation(deviceId: deviceId, requestHex: Self.hexString(poignee),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 3000, brut: true) { _ in
        self.performOperation(deviceId: deviceId, requestHex: Self.hexString([0xFF, 0x00, 0x02] as [UInt8]),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 3000, brut: true) { _ in
        self.performOperation(deviceId: deviceId, requestHex: Self.hexString(ouverture),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 5000, brut: true) { [weak self] ackHex in
            guard let self else { completion(false); return }
            let ack = Self.bytes(fromHex: ackHex ?? "")
            log("writeHLAPI: ouverture -> \(ackHex ?? "(vide)")")
            guard ack.count >= 6, ack[2] != 0xFF else {
                log("écriture hlapi: ouverture refusée"); completion(false); return
            }
            let handle = ack[5]
            // Le nombre de paquets annoncé compte l'accusé lui-même
            // (référence : un paquet de données -> … 01 02). Au-delà de 255
            // paquets il est codé sur DEUX octets (référence officielle :
            // 0D AD = 3501 paquets pour l'envoi du firmware).
            let total = nbPaquets + 1
            var trame: [UInt8] = [0xFF, 0x03, 0x02, 0x02, 0x01, handle, 0x01]
            if total > 0xFF {
                trame += [UInt8((total >> 8) & 0xFF), UInt8(total & 0xFF)]
            } else {
                trame.append(UInt8(total & 0xFF))
            }
            trame += [UInt8](repeating: 0, count: 64 - trame.count)
            var reste = octets
            var sequence: UInt8 = 0x03
            var envoyes = 0
            while !reste.isEmpty {
                envoyes += 1
                if envoyes % 500 == 0 {
                    log("writeHLAPI: \(envoyes)/\(nbPaquets) paquets préparés")
                }
                let morceau = Array(reste.prefix(62))
                reste.removeFirst(morceau.count)
                var paquet: [UInt8] = [sequence, UInt8(morceau.count)] + morceau
                paquet += [UInt8](repeating: 0, count: 64 - paquet.count)
                trame += paquet
                sequence = (sequence &+ 1) & 0x3F
            }
            self.performOperation(deviceId: deviceId, requestHex: Self.hexString(trame),
                                  responsePackets: 1, endPacketHex: "", timeoutMs: 90000, brut: true) { reponse in
                let r = Self.bytes(fromHex: reponse ?? "")
                let accepte = r.count >= 3 && r[0] == 0xFF && r[2] != 0xFF
                log("écriture hlapi: \(taille) octets / \(nbPaquets) paquets -> "
                    + (accepte ? "acceptée" : "refusée"))
                let fermeture: [UInt8] = [0xFF, 0x07, 0x04, 0x01, 0x01, handle]
                self.performOperation(deviceId: deviceId, requestHex: Self.hexString(fermeture),
                                      responsePackets: 1, endPacketHex: "", timeoutMs: 5000, brut: true) { _ in
                    completion(accepte)
                }
            }
        }
        }
        }
    }



    /// **Capture infrarouge** : la télécommande apprend un signal d'une autre
    /// télécommande. Séquence de Concordance (`CRemoteMH::LearnIR`).
    ///
    /// `dureeCaptureMs` : temps laissé à l'utilisateur pour appuyer.
    func apprendreIR(deviceId: String, dureeCaptureMs: Int = 8000,
                     completion: @escaping ([[UInt8]]?) -> Void) {
        var ouverture: [UInt8] = [0xFF, 0x01, 0x00, 0x02, 0x80]
        ouverture += Array("/ir/ir_cap".utf8)
        ouverture += [0x00, 0x80, 0x52, 0x00]        // 0x52 = 'R'

        let poignee: [UInt8] = [0xFF, 0xFF, 0x01, 0x01, 0x01, 0x66]
        performOperation(deviceId: deviceId, requestHex: Self.hexString(poignee),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 3000, brut: true) { _ in
        self.performOperation(deviceId: deviceId, requestHex: Self.hexString([0xFF, 0x00, 0x02] as [UInt8]),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 3000, brut: true) { _ in
        self.performOperation(deviceId: deviceId, requestHex: Self.hexString(ouverture),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 5000, brut: true) { ackHex in
            let ack = Self.bytes(fromHex: ackHex ?? "")
            guard ack.count >= 6, ack[2] != 0xFF else {
                log("apprentissage IR: ouverture refusée (\(ackHex ?? ""))")
                completion(nil); return
            }
            let param = ack[5]
            let credit: [UInt8] = [0xFF, 0x04, 0x01, 0x02, 0x01, param, 0x01, 0x00]
            log("apprentissage IR: capture en cours (\(dureeCaptureMs) ms), handle=\(param)")

            self.performOperation(deviceId: deviceId, requestHex: Self.hexString(credit),
                                  responsePackets: 0x33, endPacketHex: "",
                                  timeoutMs: dureeCaptureMs, brut: true) { payloadHex in
                let brut = Self.bytes(fromHex: payloadHex ?? "")
                var paquets: [[UInt8]] = []
                var i = 0
                while i + 64 <= brut.count {
                    let p = Array(brut[i..<(i + 64)]); i += 64
                    if (p[0] & 0xF0) == 0x90 { paquets.append(p) }
                }
                let arret: [UInt8] = [0xFF, 0x06, 0x02, 0x02, 0x01, param, 0x01, 0x06]
                self.performOperation(deviceId: deviceId, requestHex: Self.hexString(arret),
                                      responsePackets: 1, endPacketHex: "",
                                      timeoutMs: 4000, brut: true) { _ in
                    let reset: [UInt8] = [0xFF, 0x07, 0x03, 0x01, 0x01, param]
                    self.performOperation(deviceId: deviceId, requestHex: Self.hexString(reset),
                                          responsePackets: 1, endPacketHex: "",
                                          timeoutMs: 3000, brut: true) { _ in
                        log("apprentissage IR: \(paquets.count) paquet(s) capté(s)")
                        completion(paquets.isEmpty ? nil : paquets)
                    }
                }
            }
        }
        }
        }
    }

    /// Écrit un fichier quelconque de la télécommande (même séquence que
    /// `writeHLAPI`, avec un chemin libre).
    ///
    /// Relevé dans Concordance (`remote_mh.cpp`, arch 17) : l'horloge se règle
    /// en écrivant `/sys/time`, et l'apprentissage IR se fait sur `/ir/ir_cap`.
    func ecrireFichier(deviceId: String, chemin: String, octets: [UInt8],
                       completion: @escaping (Bool) -> Void) {
        let taille = octets.count
        let nbPaquets = max(1, Int(ceil(Double(taille) / 62.0)))
        var ouverture: [UInt8] = [0xFF, 0x01, 0x00, 0x02, 0x80]
        ouverture += Array(chemin.utf8)
        ouverture += [0x00, 0x80, 0x57, 0x00, 0x04,
                      UInt8((taille >> 24) & 0xFF), UInt8((taille >> 16) & 0xFF),
                      UInt8((taille >> 8) & 0xFF), UInt8(taille & 0xFF)]

        let poignee: [UInt8] = [0xFF, 0xFF, 0x01, 0x01, 0x01, 0x66]
        performOperation(deviceId: deviceId, requestHex: Self.hexString(poignee),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 3000, brut: true) { _ in
        self.performOperation(deviceId: deviceId, requestHex: Self.hexString([0xFF, 0x00, 0x02] as [UInt8]),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 3000, brut: true) { _ in
        self.performOperation(deviceId: deviceId, requestHex: Self.hexString(ouverture),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 5000, brut: true) { ackHex in
            let ack = Self.bytes(fromHex: ackHex ?? "")
            guard ack.count >= 6, ack[2] != 0xFF else {
                log("écriture \(chemin): ouverture refusée"); completion(false); return
            }
            let handle = ack[5]
            let total = nbPaquets + 1
            var trame: [UInt8] = [0xFF, 0x03, 0x02, 0x02, 0x01, handle, 0x01]
            if total > 0xFF {
                trame += [UInt8((total >> 8) & 0xFF), UInt8(total & 0xFF)]
            } else {
                trame.append(UInt8(total & 0xFF))
            }
            trame += [UInt8](repeating: 0, count: 64 - trame.count)
            var reste = octets
            var sequence: UInt8 = 0x03
            while !reste.isEmpty {
                let morceau = Array(reste.prefix(62))
                reste.removeFirst(morceau.count)
                var paquet: [UInt8] = [sequence, UInt8(morceau.count)] + morceau
                paquet += [UInt8](repeating: 0, count: 64 - paquet.count)
                trame += paquet
                sequence = (sequence &+ 1) & 0x3F
            }
            self.performOperation(deviceId: deviceId, requestHex: Self.hexString(trame),
                                  responsePackets: 1, endPacketHex: "", timeoutMs: 20000, brut: true) { reponse in
                let r = Self.bytes(fromHex: reponse ?? "")
                let accepte = r.count >= 3 && r[0] == 0xFF && r[2] != 0xFF
                let fermeture: [UInt8] = [0xFF, 0x07, 0x04, 0x01, 0x01, handle]
                self.performOperation(deviceId: deviceId, requestHex: Self.hexString(fermeture),
                                      responsePackets: 1, endPacketHex: "", timeoutMs: 5000, brut: true) { _ in
                    log("écriture \(chemin): \(taille) octets -> \(accepte ? "acceptée" : "refusée")")
                    completion(accepte)
                }
            }
        }
        }
        }
    }

    /// Lit un fichier de la télécommande et renvoie son contenu brut.
    /// Réutilise la séquence du template `identifyremote` (Open / crédit / Close).
    func readRemoteFile(deviceId: String,
                        path: String,
                        completion: @escaping (Data?) -> Void) {
        // La télécommande attend des séquences croissantes d'une opération à
        // l'autre : on réessaie avec la suivante si l'ouverture est refusée.
        // Séquences tournantes : la télécommande en consomme une par opération.
        let debut = Self.compteurSequence
        Self.compteurSequence = (Self.compteurSequence + 1) & 0x07
        let suite = (0..<8).map { UInt8((debut + $0) & 0x07) }
        lireFichier(deviceId: deviceId, path: path, sequences: suite, completion: completion)
    }

    /// Lit `/sys/hlapi` **exactement comme l'application officielle** :
    /// ouverture (seq 1), crédit de 33 825 paquets codé sur TROIS octets,
    /// collecte jusqu'au paquet de fin `fe`, fermeture (seq 7).
    ///
    /// C'est ce dialogue qui ramène les ressources de la télécommande.
    func lireHlapiComplet(deviceId: String, completion: @escaping (String?) -> Void) {
        var open: [UInt8] = [0xFF, 0x01, 0x01, 0x02, 0x80]
        open += Array("/sys/hlapi".utf8)
        open += [0x00, 0x80, 0x52, 0x00]

        performOperation(deviceId: deviceId, requestHex: Self.hexString(open),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 6000, brut: true) { ackHex in
            let ack = Self.bytes(fromHex: ackHex ?? "")
            guard ack.count >= 11, ack[2] != 0xFF else {
                log("lireHlapi: ouverture refusée"); completion(nil); return
            }
            let handle = ack[5]
            let taille = (UInt32(ack[7]) << 24) | (UInt32(ack[8]) << 16)
                       | (UInt32(ack[9]) << 8) | UInt32(ack[10])
            log("lireHlapi: handle=\(handle) taille annoncée=\(taille)")

            // Crédit identique à la référence : count sur trois octets.
            let credit: [UInt8] = [0xFF, 0x04, 0x06, 0x02, 0x01, handle,
                                   0x04, 0x00, 0x84, 0x21]
            self.performOperation(deviceId: deviceId, requestHex: Self.hexString(credit),
                                  responsePackets: 0x33, endPacketHex: "fe",
                                  timeoutMs: 12000, brut: true) { payloadHex in
                let brut = Self.bytes(fromHex: payloadHex ?? "")
                let fermeture: [UInt8] = [0xFF, 0x07, 0x07, 0x01, 0x01, handle]
                self.performOperation(deviceId: deviceId, requestHex: Self.hexString(fermeture),
                                      responsePackets: 1, endPacketHex: "",
                                      timeoutMs: 3000, brut: true) { _ in }

                var donnees = Data()
                var i = 0
                while i + 64 <= brut.count {
                    let p = Array(brut[i..<(i + 64)]); i += 64
                    if p[0] == 0xFF { continue }
                    if p[0] == 0xFE { break }
                    donnees.append(contentsOf: p[2...])
                }
                let texte = String(decoding: donnees, as: UTF8.self)
                log("lireHlapi: \(donnees.count) octets -> \(texte.prefix(240))")
                completion(texte.isEmpty ? nil : texte)
            }
        }
    }

    /// Ouvre un fichier **une seule fois** et enchaîne les lectures par crédits
    /// successifs sur le même handle : c'est ainsi que le dialogue officiel
    /// récolte les demandes de la télécommande pendant une synchronisation.
    func surveiller(deviceId: String, path: String, tours: Int, intervalMs: Int,
                    completion: @escaping ([String]) -> Void) {
        var open: [UInt8] = [0xFF, 0x01, 0x03, 0x02, 0x80]
        open += Array(path.utf8)
        open += [0x00, 0x80, 0x52, 0x00]
        var collecte: [String] = []

        performOperation(deviceId: deviceId, requestHex: Self.hexString(open),
                         responsePackets: 1, endPacketHex: "", timeoutMs: 4000, brut: true) { ackHex in
            let ack = Self.bytes(fromHex: ackHex ?? "")
            guard ack.count >= 11, ack[2] != 0xFF else {
                log("surveiller \(path): ouverture refusée"); completion([]); return
            }
            let handle = ack[5]
            let taille = (UInt32(ack[7]) << 24) | (UInt32(ack[8]) << 16)
                       | (UInt32(ack[9]) << 8) | UInt32(ack[10])
            // On lit au maximum par crédit pour capter tout le tampon.
            let paquets = 0x33
            log("surveiller \(path): handle=\(handle) taille=\(taille)")

            var tour = 0
            func suivant() {
                guard tour < tours else {
                    let fermeture: [UInt8] = [0xFF, 0x07, 0x05, 0x01, handle]
                    self.performOperation(deviceId: deviceId, requestHex: Self.hexString(fermeture),
                                          responsePackets: 1, endPacketHex: "",
                                          timeoutMs: 2000, brut: true) { _ in
                        completion(collecte)
                    }
                    return
                }
                tour += 1
                let credit: [UInt8] = [0xFF, 0x04, 0x00, 0x02, 0x01, handle, 0x01, UInt8(paquets)]
                self.performOperation(deviceId: deviceId, requestHex: Self.hexString(credit),
                                      responsePackets: paquets, endPacketHex: "fe",
                                      timeoutMs: 1500, brut: true) { payloadHex in
                    let brut = Self.bytes(fromHex: payloadHex ?? "")
                    var donnees = Data()
                    var i = 0
                    while i + 64 <= brut.count {
                        let p = Array(brut[i..<(i + 64)]); i += 64
                        if p[0] == 0xFF { continue }
                        if p[0] == 0xFE { break }
                        donnees.append(contentsOf: p[2...])
                    }
                    let texte = String(decoding: donnees, as: UTF8.self)
                    if !texte.isEmpty {
                        collecte.append(texte)
                        // Sauvegarde brute pour analyse hors ligne.
                        let journal = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent("Library/Application Support/HarmonieInde/hlapi-brut.txt")
                        if let f = try? FileHandle(forWritingTo: journal) {
                            f.seekToEndOfFile(); f.write(Data(("\n=== tour \(tour) ===\n" + texte).utf8))
                            try? f.close()
                        } else {
                            try? ("=== tour \(tour) ===\n" + texte).write(to: journal,
                                                                        atomically: true, encoding: .utf8)
                        }
                        log("surveiller[\(tour)]: \(texte.prefix(200))")
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(intervalMs)) {
                        suivant()
                    }
                }
            }
            suivant()
        }
    }

    private func lireFichier(deviceId: String, path: String, sequences: [UInt8],
                             completion: @escaping (Data?) -> Void) {
        guard let seq = sequences.first else {
            log("lecture \(path): toutes les séquences refusées")
            completion(nil); return
        }
        var openPacket: [UInt8] = [0xFF, 0x01, seq, 0x02, 0x80]
        openPacket += Array(path.utf8)
        openPacket += [0x00, 0x80, 0x52, 0x00]

        performOperation(deviceId: deviceId,
                         requestHex: Self.hexString(openPacket),
                         responsePackets: 1,
                         endPacketHex: "",
                         timeoutMs: 4000, brut: true) { [weak self] ackHex in
            guard let self else { completion(nil); return }
            let ack = Self.bytes(fromHex: ackHex ?? "")
            guard ack.count >= 11, ack[1] == 0x01, ack[2] != 0xFF else {
                log("lecture \(path): ouverture refusée (seq \(seq)), nouvelle tentative")
                usleep(250_000)
                self.lireFichier(deviceId: deviceId, path: path,
                                 sequences: Array(sequences.dropFirst()), completion: completion)
                return
            }
            let handle = ack[5]
            let size = (UInt32(ack[7]) << 24) | (UInt32(ack[8]) << 16)
                     | (UInt32(ack[9]) << 8) | UInt32(ack[10])
            let packets = size == 0 ? 1 : min(Int(size / 62) + 2, 0x33)

            let credit: [UInt8] = [0xFF, 0x04, 0x00, 0x02, 0x01, handle, 0x01, UInt8(packets)]
            self.performOperation(deviceId: deviceId,
                                  requestHex: Self.hexString(credit),
                                  responsePackets: packets,
                                  endPacketHex: "fe",
                                  timeoutMs: 8000, brut: true) { payloadHex in
                let payload = Self.bytes(fromHex: payloadHex ?? "")
                log("lecture \(path): payload=\(payload.count) octets "
                    + "début=\(Self.hexString(Array(payload.prefix(16))))")
                let close: [UInt8] = [0xFF, 0x07, 0x05, 0x01, handle]
                self.performOperation(deviceId: deviceId,
                                      requestHex: Self.hexString(close),
                                      responsePackets: 1,
                                      endPacketHex: "",
                                      timeoutMs: 3000) { _ in }

                var data = Data()
                var index = 0
                while index + 64 <= payload.count {
                    let packet = Array(payload[index..<(index + 64)])
                    index += 64
                    if packet[0] == 0xFF { continue }
                    if packet[0] == 0xFE { break }
                    data.append(contentsOf: packet[2...])
                    if size > 0 && data.count >= Int(size) { break }
                }
                if size > 0 && data.count > Int(size) { data = data.prefix(Int(size)) }
                log("lecture \(path): assemblée=\(data.count) octets -> "
                    + String(decoding: data.prefix(90), as: UTF8.self).replacingOccurrences(of: "\n", with: " | "))
                completion(data)
            }
        }
    }

    /// Lance la lecture et renvoie le dictionnaire des propriétés du système.
    func readSystemProperties(deviceId: String, completion: @escaping ([String: String]?) -> Void) {
        var openPacket: [UInt8] = [0xFF, 0x01, 0x03, 0x02, 0x80]
        openPacket += Array("/sys/sysinfo".utf8)
        openPacket += [0x00, 0x80, 0x52, 0x00]

        performOperation(deviceId: deviceId,
                         requestHex: Self.hexString(openPacket),
                         responsePackets: 1,
                         endPacketHex: "",
                         timeoutMs: 4000, brut: true) { [weak self] ackHex in
            guard let self else { completion(nil); return }
            let ack = Self.bytes(fromHex: ackHex ?? "")
            guard ack.count >= 11 else {
                log("identify: pas d'accusé d'ouverture (\(ack.count) octets)")
                completion(nil); return
            }
            let handle = ack[5]
            let size = (UInt32(ack[7]) << 24) | (UInt32(ack[8]) << 16)
                     | (UInt32(ack[9]) << 8) | UInt32(ack[10])
            log("identify: handle=0x\(String(format: "%02x", handle)) taille=\(size)")

            let credit: [UInt8] = [0xFF, 0x04, 0x00, 0x02, 0x01, handle, 0x01, 0x06]
            self.performOperation(deviceId: deviceId,
                                  requestHex: Self.hexString(credit),
                                  responsePackets: 6,
                                  endPacketHex: "fe",
                                  timeoutMs: 6000) { payloadHex in
                let payload = Self.bytes(fromHex: payloadHex ?? "")
                let text = Self.assembleProperties(payload, expectedSize: Int(size))

                // Fermeture du fichier, quel que soit le résultat.
                let close: [UInt8] = [0xFF, 0x07, 0x05, 0x01, handle]
                self.performOperation(deviceId: deviceId,
                                      requestHex: Self.hexString(close),
                                      responsePackets: 1,
                                      endPacketHex: "",
                                      timeoutMs: 3000) { _ in }

                guard !text.isEmpty else {
                    log("identify: contenu vide")
                    completion(nil); return
                }
                var properties: [String: String] = [:]
                for line in text.split(separator: "\n") {
                    let parts = line.split(separator: " ", maxSplits: 1)
                    guard parts.count == 2 else { continue }
                    properties[String(parts[0])] = String(parts[1]).trimmingCharacters(in: .whitespaces)
                }
                log("identify: \(properties.count) propriétés, serial=\(properties["serial_number"] ?? "?")")
                completion(properties)
            }
        }
    }

    /// Recompose le texte à partir des paquets de données.
    /// Format observé : `<seq> <taille> <charge utile>` ; l'accusé commence par FF 04,
    /// le paquet de fin par FE.
    static func assembleProperties(_ payload: [UInt8], expectedSize: Int) -> String {
        guard !payload.isEmpty else { return "" }
        let packetSize = 64
        var data: [UInt8] = []
        var index = 0
        while index + packetSize <= payload.count {
            let packet = Array(payload[index..<(index + packetSize)])
            index += packetSize
            if packet[0] == 0xFF { continue }          // accusé
            if packet[0] == 0xFE { break }             // paquet de fin
            data += packet[2...]                       // après <seq><taille>
            if expectedSize > 0 && data.count >= expectedSize { break }
        }
        if expectedSize > 0 && data.count > expectedSize { data = Array(data.prefix(expectedSize)) }
        return String(decoding: data, as: UTF8.self)
    }

    static func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
