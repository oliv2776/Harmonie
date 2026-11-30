import Foundation
import IOKit
import IOKit.hid

/// Accès direct IOKit HID aux télécommandes Harmony (remplace UsbDeviceFramework).
final class HarmonyHID {

    struct Device {
        let deviceId: String
        let device: IOHIDDevice
        var inputReportLength: Int
        var outputReportLength: Int
        var vendorId: Int
        var productId: Int
        var bcdVersion: Int
        var serial: String
    }

    /// Paquets déjà reçus de la télécommande mais pas encore consommés par la page.
    /// Indispensable : le matériel émet des rafales que le JS relit par petits lots.
    private var rxBuffer: [String: [UInt8]] = [:]
    /// Périphériques ayant terminé la poignée de main de démarrage.
    private var ready: Set<String> = []
    /// Dernière réception par périphérique : sert au rendu « fin de rafale ».
    private var lastRx: [String: Date] = [:]
    /// Périphériques pour lesquels une réponse est attendue. Les rapports reçus
    /// hors requête (battements de cœur ff ff 81…) sont ignorés : sinon ils sont
    /// servis comme réponse à la commande suivante et désynchronisent la session.
    private var expecting: Set<String> = []
    private var discarded = 0
    /// Tentatives de poignée de main par périphérique.
    private var attempts: [String: Int] = [:]
    /// Échecs d'écriture consécutifs, pour déclencher une remise à zéro des pipes.
    private var writeFailures = 0
    private var emptyResponses = 0
    /// Dernier numéro de séquence émis par l'ouverture, pour renuméroter
    /// les trames d'écriture de façon continue (voir ci-dessous).
    private var lastOpenSeq: UInt8 = 0
    /// Handle du dernier fichier ouvert, tel qu'annoncé par la télécommande
    /// (octet 5 de la réponse d'ouverture). La page utilise une valeur périmée :
    /// on corrige le champ sur les trames sortantes.
    private var lastHandle: UInt8 = 0
    /// Taille annoncée par la dernière ouverture en écriture (octets 7..10, BE).
    private var declaredWriteSize = 0
    /// Compteur de séquence continu, incrémenté à chaque paquet émis.
    /// `libconcord` procède ainsi : la télécommande attend une suite continue.
    private var seqCounter: UInt8 = 0
    /// Vrai dès qu'un périphérique a déjà été vu : sert à distinguer un
    /// rattachement (la page doit basculer sur son écran de reconnexion et
    /// s'abonner à l'événement) du tout premier attachement.
    private var hasSeenDevice = false
    /// Quand vrai, la liste des périphériques est annoncée vide : sert à simuler
    /// un débranchement bref pour que la page émette ses événements unité.
    private var suppressDevices = false
    private var lastReset = Date.distantPast
    private var lastUSBReset = Date.distantPast
    /// La télécommande conserve un compteur de séquence entre les sessions.
    /// Repartir d'un état propre exige une réénumération au premier attachement.
    private var didInitialReset = false

    private var manager: IOHIDManager!
    private var devicesByPtr: [UnsafeMutableRawPointer: Device] = [:]
    private var allowed: [(Int, Int)] = []
    private var nextId = 0

    /// Appelé sur le thread principal à chaque arrivée/départ de périphérique.
    var onDevicesChanged: ((String) -> Void)?
    /// Appelé une fois la poignée de main terminée : la page peut alors piloter.
    var onDeviceReady: (() -> Void)?

    init() {
        // Remise à zéro de la télécommande AVANT toute initialisation de la
        // page : la télécommande conserve un compteur de séquence entre les
        // sessions, et sans réénumération elle refuse la session suivante
        // (réponse ff04ff… au lieu de l'acquittement ff0484…).
        let rc = harmony_usb_re_enumerate(0x046D, 0xC12B)
        log("réénumération initiale -> \(rc) \(rc == 0 ? "(OK)" : "(indisponible)")")
        if rc == 0 {
            // Laisse le temps au périphérique de se réattacher proprement.
            Thread.sleep(forTimeInterval: 1.2)
        }

        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x046D] as CFDictionary)

        let ctx = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<HarmonyHID>.fromOpaque(context).takeUnretainedValue().deviceAdded(device)
        }, ctx)

        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<HarmonyHID>.fromOpaque(context).takeUnretainedValue().deviceRemoved(device)
        }, ctx)

        // `sender` est le IOHIDDevice émetteur : c'est notre identité de périphérique.
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, sender, _, reportID, report, reportLength in
            guard let context else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: reportLength))
            let ptr: UnsafeMutableRawPointer? = sender
            Unmanaged<HarmonyHID>.fromOpaque(context).takeUnretainedValue()
                .inputReport(sender: ptr, reportId: Int(reportID), bytes: bytes)
        }, ctx)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let kr = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        log("HID: gestionnaire démarré (vendor 046D, open=0x\(String(kr, radix: 16)))")
    }

    /// Écrit un rapport de sortie, avec une reprise unique après fermeture /
    /// réouverture : une télécommande laissée dans un état intermédiaire par
    /// une session interrompue accepte souvent l'écriture au second essai.
    @discardableResult
    private func writeReport(_ dev: Device, _ report: [UInt8]) -> IOReturn {
        // Une écriture peut échouer momentanément (0xE00002D6) quand la
        // télécommande est occupée. On reprend quelques fois avant d'abandonner :
        // abandonner au premier échec laissait la requête à moitié envoyée et
        // désynchronisait la page et le matériel.
        var kr = kIOReturnError
        for attempt in 0..<4 {
            kr = report.withUnsafeBufferPointer { buf in
                IOHIDDeviceSetReport(dev.device, kIOHIDReportTypeOutput, 0, buf.baseAddress!, buf.count)
            }
            if kr == kIOReturnSuccess {
                writeFailures = 0
                if attempt > 0 { log("écriture acceptée après \(attempt + 1) essais") }
                return kr
            }
            if attempt < 3 { usleep(20_000) }
        }

        writeFailures += 1
        // Volontairement, on ne referme plus le gestionnaire ici : pendant une
        // synchronisation, la télécommande redémarre et un silence est NORMAL.
        // Réouvrir le gestionnaire à ce moment coupe la reprise de la page.
        // Le réarmement reste disponible explicitement (menu Session).
        log("écriture refusée après 4 essais (0x\(String(kr, radix: 16)))")
        return kr
    }

    /// Ferme proprement : indispensable pour ne pas laisser la télécommande
    /// avec un transfert en cours (elle se figerait et refuserait d'écrire).
    func shutdown() {
        for (_, dev) in devicesByPtr {
            IOHIDDeviceClose(dev.device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        devicesByPtr.removeAll()
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    // MARK: Arrivées / départs

    private func deviceAdded(_ device: IOHIDDevice) {
        let ptr = UnsafeMutableRawPointer(Unmanaged.passUnretained(device).toOpaque())
        if devicesByPtr[ptr] != nil { return }

        func intProp(_ key: String) -> Int {
            (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
        }
        let vid = intProp(kIOHIDVendorIDKey as String)
        let pid = intProp(kIOHIDProductIDKey as String)
        let inLen = intProp(kIOHIDMaxInputReportSizeKey as String)
        let outLen = intProp(kIOHIDMaxOutputReportSizeKey as String)
        let bcd = intProp(kIOHIDVersionNumberKey as String)
        let serial = (IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String) ?? ""
        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? ""

        // L'application officielle publie un identifiant NUMÉRIQUE
        // (`device_id=17891328`). Un identifiant textuel (« dev0 ») n'est pas
        // converti correctement par la page, qui ne crée alors pas son unité.
        let id = String(0x1100000 + nextId * 0x1000)
        nextId += 1
        devicesByPtr[ptr] = Device(deviceId: id, device: device,
                                   inputReportLength: inLen, outputReportLength: outLen,
                                   vendorId: vid, productId: pid, bcdVersion: bcd, serial: serial)
        log("HID + \(id) « \(product) » vid=0x\(String(vid, radix: 16)) pid=0x\(String(pid, radix: 16)) in=\(inLen) out=\(outLen) bcd=\(bcd) sn=\(serial)")
        // La télécommande redémarre après certaines écritures : son compteur de
        // séquence repart de zéro. On aligne le nôtre, sinon les commandes
        // suivantes sont refusées (ff 07 ff).
        seqCounter = 0
        lastHandle = 0
        lastOpenSeq = 0

        // Ouverture explicite : indispensable pour écrire des rapports de sortie.
        // On tente la saisie exclusive (comme le logiciel officiel), puis en
        // accès partagé si un autre processus détient déjà le périphérique.
        var opened = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if opened != kIOReturnSuccess {
            let seized = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
            log("open \(id): partagé=0x\(String(opened, radix: 16)) saisie=0x\(String(seized, radix: 16))")
            opened = seized
        } else {
            log("open \(id): accès partagé accordé")
        }
        guard opened == kIOReturnSuccess else {
            log("open \(id): ÉCHEC, périphérique inutilisable")
            return
        }

        // La page ne sonde la liste des périphériques que toutes les 10 s. Si la
        // télécommande revient plus vite, elle ne voit JAMAIS la déconnexion :
        // elle reste dans le flux de synchro, échoue, affiche son écran de
        // reconnexion, mais l'événement « unité initialisée » est déjà passé.
        // On la laisse donc absente plus longtemps qu'un cycle de sondage.
        let isReattach = hasSeenDevice
        hasSeenDevice = true
        let delayBeforeExposure: Double = 0.25
        if isReattach {
            log("rattachement \(id)")
        }

        // Drainage : on absorbe ce qui traîne dans les tampons (reliquats d'une
        // session précédente interrompue) avant d'émettre la poignée de main.
        DispatchQueue.main.asyncAfter(deadline: .now() + delayBeforeExposure) { [weak self] in
            guard let self else { return }
            let stale = self.rxBuffer[id]?.count ?? 0
            self.rxBuffer[id] = []
            if stale > 0 { log("drainage \(id): \(stale)o de reliquats absorbés") }
            self.startHandshake(id)
        }
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        let ptr = UnsafeMutableRawPointer(Unmanaged.passUnretained(device).toOpaque())
        if let dev = devicesByPtr.removeValue(forKey: ptr) {
            log("HID - \(dev.deviceId) débranché")
            onDevicesChanged?(devicesByPtr.isEmpty ? "aucune télécommande" : "\(devicesByPtr.count) périphérique(s)")
            rxBuffer.removeValue(forKey: dev.deviceId)
            ready.remove(dev.deviceId)
            attempts.removeValue(forKey: dev.deviceId)
        }
    }

    // MARK: Poignée de main de démarrage

    /// Le logiciel officiel (et libconcord) établit la liaison ainsi :
    /// le paquet FF 00 00 01 01 est envoyé **cinq fois**, puis la séquence
    /// de commandes est prise en charge par la page. Les accusés renvoyés
    /// par la télécommande doivent être absorbés avant la première lecture
    /// utile, sinon le JS lit un accusé à la place de la réponse attendue.
    /// Le protocole est piloté **entièrement par la page** : elle envoie
    /// elle-même la séquence de liaison (FF 00 00 01 01 ×5, commande « Ping » du
    /// template identifyremote) et gère les numéros de séquence.
    ///
    /// Envoyer aussi cette séquence côté natif avançait le compteur de séquence
    /// de la télécommande sans que la page le sache : la commande suivante était
    /// refusée (ff .. ff ..) et la télécommande cessait de répondre.
    private func startHandshake(_ deviceId: String) {
        guard let dev = deviceById(deviceId) else { return }
        _ = dev
        // On laisse simplement retomber d'éventuels reliquats, puis on déclare
        // le périphérique disponible pour la page.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            let stale = self.rxBuffer[deviceId]?.count ?? 0
            self.rxBuffer[deviceId] = []
            if stale > 0 { log("drainage \(deviceId): \(stale)o de reliquats") }
            log("liaison \(deviceId): prêt (protocole piloté par la page)")

            if UserDefaults.standard.string(forKey: "deviceSerial") == nil {
                log("lecture du numéro de série…")
                self.readSystemProperties(deviceId: deviceId) { properties in
                    if let serial = properties?["serial_number"], !serial.isEmpty {
                        UserDefaults.standard.set(serial, forKey: "deviceSerial")
                        log("numéro de série mémorisé: \(serial)")
                    }
                    self.markReady(deviceId)
                }
                return
            }
            self.markReady(deviceId)
        }
    }

    /// Identifiant du premier périphérique disponible (pour les actions locales).
    func firstReadyDeviceId() -> String? {
        ready.first
    }

    private func markReady(_ deviceId: String) {
        ready.insert(deviceId)
        onDevicesChanged?("\(devicesByPtr.count) périphérique(s)")
        onDeviceReady?()
    }

    /// Réarmement explicite, déclenché par l'utilisateur (menu Session).
    func reArmDevice() {
        forceReEnumerate(ignoreCooldown: true)
    }

    /// Force la réénumération du périphérique (débranchement logiciel).
    private func forceReEnumerate(ignoreCooldown: Bool = false) {
        guard ignoreCooldown || Date().timeIntervalSince(lastUSBReset) > 8 else { return }
        lastUSBReset = Date()
        let rc = harmony_usb_re_enumerate(0x046D, 0xC12B)
        log("réénumération USB forcée -> \(rc) \(rc == 0 ? "(OK)" : "(échec)")")
    }

    // MARK: Liste pour le JS

    func addUsbDevice(vendorId: Int, productId: Int) {
        if !allowed.contains(where: { $0.0 == vendorId && $0.1 == productId }) {
            allowed.append((vendorId, productId))
            log("HID: modèle autorisé vid=\(vendorId) pid=\(productId)")
        }
    }

    /// Format attendu par la page : `clé=valeur;;…`, périphériques séparés par `||`.
    /// Simule un débranchement/rebranchement logique : la liste est annoncée
    /// vide un court instant, ce qui force la page à émettre « unité déconnectée »
    /// puis « unité détectée » à la publication suivante.
    func nudgeReconnect() {
        guard !suppressDevices else { return }
        suppressDevices = true
        // La page ne sonde la liste des périphériques que toutes les 10 s :
        // une absence plus courte passerait inaperçue et ne déclencherait
        // aucun événement. On la masque donc plus longtemps qu'un cycle.
        log("simulation d'un débranchement de 13 s pour relancer la page")
        DispatchQueue.main.asyncAfter(deadline: .now() + 13.0) { [weak self] in
            self?.suppressDevices = false
        }
    }

    /// Jeton numérique stable dérivé du numéro de série (même forme que l'app
    /// officielle : 14 à 15 chiffres).
    static func numericToken(for serial: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325     // FNV-1a
        for byte in serial.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(140_000_000_000_000 + hash % 9_999_999_999_999)
    }

    func devicesInfoString() -> String {
        if suppressDevices { return "" }
        let list = devicesByPtr.values.filter { dev in
            ready.contains(dev.deviceId) &&
            (allowed.isEmpty || allowed.contains { $0.0 == dev.vendorId && $0.1 == dev.productId })
        }
        // La page officielle reçoit un jeton NUMÉRIQUE (relevé sur l'app Logitech :
        // `token=140480494167808`). Un jeton vide ou textuel empêche la création
        // de son « unité » : elle reste sur « connectez votre télécommande ».
        return list.map { dev in
            "device_id=\(dev.deviceId)" +
            ";;token=\(Self.numericToken(for: dev.serial))" +
            ";;vendor_id=\(dev.vendorId)" +
            ";;product_id=\(dev.productId)" +
            ";;input_report_length=\(dev.inputReportLength)" +
            ";;output_report_length=\(dev.outputReportLength)" +
            ";;bcd_version_number=\(dev.bcdVersion)"
        }.joined(separator: "||")
    }

    // MARK: Écriture / lecture

    func performOperation(deviceId: String, requestHex requestHexIn: String, responsePackets: Int,
                          endPacketHex: String, timeoutMs: Int,
                          completion: @escaping (String?) -> Void) {
        var requestHex = requestHexIn
        guard let dev = deviceById(deviceId) else {
            log("EXEC \(deviceId): périphérique inconnu")
            completion(""); return
        }
        var request = Self.bytes(fromHex: requestHex)
        let outLen = max(dev.outputReportLength, 1)
        let inLen = max(dev.inputReportLength, 1)

        if !request.isEmpty {
            // La page avance son compteur de séquence d'un cran de trop sur
            // les trames d'écriture : la télécommande refuse alors la commande
            // (ff 03 ff). On renumérote l'accusé d'écriture et ses paquets de
            // données à la suite de l'ouverture (expérience : seq = open+1 est
            // acceptée, seq = open+2 est refusée).
            if request.count > 2 && request[0] == 0xFF && request[1] == 0x01 {
                lastOpenSeq = request[2]        // ouverture : mémorise la séquence
            }
            // Poignée de main (`FF FF … 66`) : la télécommande remet son compteur
            // de séquence à zéro. Si on continue à incrémenter le nôtre, on lui
            // envoie des numéros qu'elle n'attend plus : elle refuse, puis se
            // fige (écritures 0xE00002D6 en boucle).
            // Ouverture en écriture : la taille à écrire est portée par la
            // REQUÊTE (`57 00 04 <taille BE32>`), pas par la réponse — celle-ci
            // donne la taille DÉJÀ présente sur la télécommande.
            if let size = Self.writeSizeInOpen(request) {
                declaredWriteSize = size
            }
            if request.count > 2 && request[0] == 0xFF && request[1] == 0xFF {
                log("poignée de main détectée : compteur de séquence remis à zéro")
                seqCounter = 0
                lastHandle = 0
            }
            // Le handle doit être celui que la télécommande a réellement attribué
            // dans sa réponse d'ouverture (octet 5). La page en utilise parfois un
            // périmé (0), ce qui fait refuser l'accusé d'écriture (`ff 03 ff`).
            // Fermeture : l'application officielle envoie SIX octets
            //   FF 07 <seq> 01 01 <handle>
            // alors que la page en produit cinq
            //   FF 07 <seq> 01 <handle>
            // Le handle est donc en position 5 et non 4 : sans cet octet
            // supplémentaire, la télécommande refuse la fermeture (ff 07 ff).
            if request.count > 5 && request[0] == 0xFF && request[1] == 0x07 && request[5] == 0x00 {
                let handle = request[4]
                var expanded = request
                expanded[4] = 0x01
                expanded[5] = handle
                request = expanded
                log("fermeture complétée: octet 01 ajouté, handle=\(handle)")
            }
            let patched = Self.patchHandle(request, handle: lastHandle)
            if patched.changed {
                log("handle aligné sur la télécommande: \(lastHandle) (page: \(patched.previous))")
                request = patched.data
                requestHex = Self.hexString(request)
            }
            // Le template `saveconfigchanged` termine toute écriture par un paquet
            // de fin `0x7E`. La page omet ce paquet : la télécommande attend sa
            // réception et refuse ensuite la fermeture (`ff 07 ff`).
            // Le paquet de fin n'est ajouté QUE si la trame contient déjà toutes
            // les données annoncées à l'ouverture : l'insérer au milieu d'un
            // transfert incomplet fait croire à la télécommande que l'écriture
            // est terminée et la fige (écritures 0xE00002D6 ensuite).
            // La trace de l'application officielle est sans ambiguïté : après
            // l'accusé d'écriture et ses paquets de données, elle ferme
            // directement le fichier. Aucun paquet de fin n'est envoyé.
            // Le paquet `FE 00 7E` que nous ajoutions n'était pas attendu par
            // la télécommande et la faisait se figer (écritures 0xE00002D6).
            // NE PAS renuméroter : la trace de l'application officielle montre
            // que la page gère elle-même des séquences par opération
            // (ouverture écriture = 0, accusé = 2, fermeture = 5 ; ouverture
            // lecture = 1, crédit = 6…) qui repartent de zéro à chaque cycle.
            // Notre compteur continu produisait des numéros que la télécommande
            // n'attendait pas — c'était la cause des refus en série.
            _ = seqCounter
            log("EXEC \(deviceId) req=\(request.count)o -> \(requestHex.prefix(44)) att=\(responsePackets) timeout=\(timeoutMs)")
            // Trace native des trames d'écriture : permet de comparer octet par
            // octet avec la référence de l'application officielle (aucune
            // injection JavaScript, donc sans risque pour la page).
            if request.count >= 64 && request[0] == 0xFF && request[1] == 0x03 {
                log("TRAME W1 \(Self.hexString(Array(request.prefix(64))))")
                if request.count >= 128 {
                    log("TRAME W2 \(Self.hexString(Array(request[64..<min(request.count,128)])))")
                }
            }
            if request.count >= 64 && request[0] == 0xFF && request[1] == 0x01 {
                log("TRAME OUV \(Self.hexString(Array(request.prefix(64))))")
            }
            if responsePackets > 0 {
                // Purge des reliquats : un paquet resté en tampon de la requête
                // précédente serait servi comme réponse à celle-ci, décalant tout
                // le dialogue (c'est ce qui produisait des écritures invalides
                // refusées par la télécommande : ff .. ff ..).
                let stale = rxBuffer[deviceId]?.count ?? 0
                if stale > 0 {
                    rxBuffer[deviceId] = []
                    log("EXEC \(deviceId): \(stale)o de reliquats purgés avant envoi")
                }
                expecting.insert(deviceId)
            }
            capturerConfiguration(request)
            var offset = 0
            while offset < request.count {
                let end = min(offset + outLen, request.count)
                var report = Array(request[offset..<end])
                if report.count < outLen { report += Array(repeating: 0, count: outLen - report.count) }
                let kr = writeReport(dev, report)
                if kr != kIOReturnSuccess {
                    log("EXEC: écriture échouée (0x\(String(kr, radix: 16)))")
                    expecting.remove(deviceId)
                    completion(""); return
                }
                offset = end
            }
        }

        // Requête vide = interrogation du flux. La page en enchaîne DEUX après
        // chaque commande, avec le même numberOfResponsePackets : c'est ainsi
        // qu'elle récolte les données. Elle doit donc ATTENDRE les paquets —
        // rendre immédiatement un tampon vide faisait échouer la page (E2002).
        if request.isEmpty {
            expecting.insert(deviceId)
            let packets = max(responsePackets, 1)
            // Une interrogation ne doit pas bloquer longtemps : la page en
            // enchaîne deux et revient. Attendre le délai complet (jusqu'à 30 s)
            // rendait l'affichage poussif. On patiente au plus 600 ms, et le
            // délai se prolonge automatiquement si des octets arrivent encore
            // (lectures de plusieurs mégaoctets).
            let attente = min(Double(max(timeoutMs, 50)) / 1000.0, 0.6)
            let deadline = Date().addingTimeInterval(attente)
            waitForBytes(deviceId: deviceId, needed: packets * inLen,
                         endPacket: Self.bytes(fromHex: endPacketHex),
                         deadline: deadline, isRetry: false,
                         skipAckPacket: false, skipSize: inLen,
                         completion: completion)
            return
        }

        // Aucun paquet attendu : commande en écriture seule, on rend la main aussitôt.
        if responsePackets <= 0 {
            let pendingBytes = rxBuffer[deviceId]?.count ?? 0
            log("EXEC \(deviceId) envoi seul (\(request.count)o), tampon=\(pendingBytes)o")
            completion("")
            return
        }

        // Une requête FF 04 … est un crédit de flux : la télécommande répond
        // d'abord par un paquet d'accusé, PUIS par les paquets de données.
        // Compter l'accusé comme une donnée décale tout le contenu du fichier
        // (c'est ce qui faisait perdre le numéro de série de la télécommande).
        // Le template `identifyremote` vérifie que le paquet d'index 0 vaut
        // bien FF 04 : c'est l'accusé. Il doit donc être transmis à la page.
        // Comportement de référence (Harmony Desktop) : une COMMANDE ne bloque
        // pas. Elle rend immédiatement ce qui est déjà disponible (l'accusé),
        // puis la page récolte les données par deux interrogations successives
        // portant le même numberOfResponsePackets.
        if !request.isEmpty {
            // Une commande rend une chaîne VIDE et ne consomme aucun paquet :
            // ce sont les interrogations qui suivent qui récoltent la réponse
            // (trace de l'officielle : COMMANDE puis DEUX QUERY de même att).
            finishCommand(deviceId: deviceId, out: "", completion: completion)
            return
        }

        let isFlowCredit = request.count >= 2 && request[0] == 0xFF && request[1] == 0x04
        let packetsToRead = responsePackets
        let needed = packetsToRead * inLen
        let endPacket = Self.bytes(fromHex: endPacketHex)
        let deadline = Date().addingTimeInterval(Double(max(timeoutMs, 50)) / 1000.0)
        if isFlowCredit {
            log("EXEC \(deviceId): crédit de flux → \(packetsToRead) paquets lus (1 accusé + \(responsePackets) données)")
        }

        waitForBytes(deviceId: deviceId, needed: needed, endPacket: endPacket,
                     deadline: deadline, isRetry: false,
                     skipAckPacket: false, skipSize: inLen,
                     completion: completion)
    }

    /// Dernière taille de tampon observée, pour prolonger le délai tant que le
    /// matériel continue d'envoyer (lectures de plusieurs mégaoctets).
    private var lastProgressSize: [String: Int] = [:]
    /// Attentes en cours, réveillées dès qu'un paquet arrive pour ce périphérique.
    /// Remplace le sondage toutes les 5 ms (200 réveils par seconde).
    private var wakeups: [String: () -> Void] = [:]
    // MARK: Capture de la configuration (pour une restauration hors-ligne)
    /// Tampon d'une réponse proxy en cours de réception.
    private var captureEnCours = false
    private var captureAttendu = 0
    private var captureDonnees = ""

    /// Capture la configuration JSON que la page écrit dans la télécommande, afin
    /// de pouvoir la restaurer plus tard SANS aucun serveur Logitech.
    ///
    /// Une réponse proxy se présente ainsi :
    ///   … response?write&sessionId=…&responses=<json>   (le début, dans le 1er paquet)
    ///   Content-Length: <n>                             (annonce)
    ///   … morceaux de 31 000 octets encodés en URL …
    private func capturerConfiguration(_ request: [UInt8]) {
        guard request.count >= 128, request[0] == 0xFF, request[1] == 0x03 else { return }
        for index in stride(from: 64, to: request.count, by: 64) {
            let p = Array(request[index..<min(index + 64, request.count)])
            guard p.count > 2 else { continue }
            let longueur = Int(p[1])
            guard longueur > 0, 2 + longueur <= p.count else { continue }
            let texte = String(decoding: p[2..<(2 + longueur)], as: UTF8.self)

            if texte.hasPrefix("Content-Length:") {
                let chiffres = texte.filter { $0.isNumber }
                captureAttendu = Int(chiffres) ?? 0
                captureDonnees = ""
                captureEnCours = captureAttendu > 0
                log("configuration : réception annoncée de \(captureAttendu) octets")
                continue
            }
            if let plage = texte.range(of: "&responses=") {
                captureDonnees += String(texte[plage.upperBound...])
                captureEnCours = true
                continue
            }
            if captureEnCours {
                captureDonnees += texte
                if captureDonnees.count >= captureAttendu, captureAttendu > 0 {
                    enregistrerConfiguration()
                }
            }
        }
    }

    private func enregistrerConfiguration() {
        captureEnCours = false
        let brut = captureDonnees
        captureDonnees = ""
        guard let decode = brut.removingPercentEncoding, decode.count > 1000 else {
            log("configuration : décodage impossible (\(brut.count) octets)")
            return
        }
        let dossier = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HarmonyNative/configuration")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let horodatage = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let fichier = dossier.appendingPathComponent("configuration-\(horodatage).json")
        try? decode.write(to: fichier, atomically: true, encoding: .utf8)
        log("configuration enregistrée : \(decode.count) octets -> \(fichier.lastPathComponent)")
    }

    /// Attend au plus `seconds` qu'un premier paquet arrive, puis rend le tampon.
    private func waitForFirstPacket(deviceId: String, seconds: Double, deadline: Date,
                                    completion: @escaping (String?) -> Void) {
        let limite = Date().addingTimeInterval(seconds)
        func verifier() {
            let buffered = rxBuffer[deviceId] ?? []
            if !buffered.isEmpty || Date() >= limite {
                rxBuffer[deviceId] = []
                let hex = buffered.map { String(format: "%02x", $0) }.joined()
                completion(hex)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(5)) { verifier() }
        }
        verifier()
    }

    /// Termine une commande : le résultat est rendu à la page, qui interrogera
    /// ensuite le flux avec le même nombre de paquets.
    private func finishCommand(deviceId: String, out: String,
                               completion: @escaping (String?) -> Void) {
        // On NE retire PAS `expecting` : la réponse de la télécommande arrive
        // après le retour de la commande et doit être conservée pour les
        // interrogations qui suivent (inputReport ignore les rapports sinon).
        if out.isEmpty {
            log("EXEC \(deviceId): commande acceptée, pas de paquet immédiat")
        } else {
            log("EXEC \(deviceId): commande -> \(out.count / 2)o immédiats")
        }
        completion(out)
    }

    private func waitForBytes(deviceId: String, needed: Int, endPacket: [UInt8],
                              deadline: Date, isRetry: Bool,
                              skipAckPacket: Bool = false, skipSize: Int = 0,
                              completion: @escaping (String?) -> Void) {
        let buffered = rxBuffer[deviceId] ?? []
        let enough = buffered.count >= needed
        // Le paquet de fin est un paquet de 64 octets dont le PREMIER octet vaut
        // 0xFE (`fe 00 00 …`). C'est le signal d'arrêt du flux : la page annonce
        // souvent bien plus de paquets que le fichier n'en contient (50 contre 7),
        // et sans cette détection on attendait le délai complet — d'où l'erreur
        // E2002 côté page.
        var sawEnd = false
        var index = 0
        while index + 64 <= buffered.count {
            // Deux formes de paquet de fin :
            //   fe 00 …            (terminateur de flux de données)
            //   ff 04 fe …         (crédit sans données : le marqueur 0xFE
            //                       est en position 2)
            if buffered[index] == 0xFE
                || (buffered[index] == 0xFF && buffered[index + 2] == 0xFE) {
                sawEnd = true; break
            }
            index += 64
        }
        // On attend le nombre de paquets demandé : c'est la sémantique du
        // protocole. Une coupure prématurée laisse la trame incomplète et la
        // télécommande refuse ensuite les écritures.
        // Une lecture de 33 825 paquets (2 Mo) dure plus que le délai annoncé
        // par la page. Tant que des octets arrivent, on prolonge : couper en
        // plein transfert laissait la trame incomplète.
        var effectiveDeadline = deadline
        let previous = lastProgressSize[deviceId] ?? 0
        if buffered.count > previous {
            lastProgressSize[deviceId] = buffered.count
            if Date() >= deadline { effectiveDeadline = Date().addingTimeInterval(10) }
        }
        if enough || sawEnd || Date() >= effectiveDeadline {
            let take = min(buffered.count, needed)
            var out = Array(buffered.prefix(take))
            // Le paquet de fin (premier octet 0xFE) est TRANSMIS : c'est le
            // terminateur attendu par l'interpréteur de la page. L'accusé aussi
            // (paquet d'index 0 : la page y lit la taille du fichier).
            if skipAckPacket && out.count > skipSize {
                out = Array(out.dropFirst(skipSize))
            }
            rxBuffer[deviceId] = Array(buffered.dropFirst(take))
            lastProgressSize[deviceId] = 0
            expecting.remove(deviceId)
            let hex = out.map { String(format: "%02x", $0) }.joined()
            if out.isEmpty {
                emptyResponses += 1
                // Un silence n'est pas une panne : pendant une synchro, la
                // télécommande redémarre et ne répond plus pendant quelques
                // secondes. On se contente de le noter ; le réarmement est
                // désormais explicite (menu Session → Réarmer la télécommande).
                log("EXEC \(deviceId): rien reçu (\(emptyResponses) d'affilée, silence toléré)")
            } else {
                emptyResponses = 0
                if out.count >= 6 && out[0] == 0xFF && out[1] == 0x01 {
                    lastHandle = out[5]
                }
                // Refus (octet 2 = 0xFF) sur une fermeture : la télécommande se
                // fige ensuite et ne répond plus. Sans récupération, la page
                // attend une réponse qui n'arrivera jamais : c'est le gel.
                // Attention : `ff 03 ff` est l'accusé de la commande de
                // RÉINITIALISATION DE SÉQUENCE (la page envoie une séquence
                // 0xFF invalide). Ce n'est pas une panne : réénumérer ici
                // tuait la session à chaque tentative de synchronisation.
                let estReinitSequence = out.count >= 2 && out[1] == 0x03
                if out.count >= 3 && out[0] == 0xFF && out[2] == 0xFF && !estReinitSequence {
                    log("refus de commande (\(out.prefix(4).map { String(format: "%02x", $0) }.joined())) → télécommande figée, réinitialisation programmée")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        self?.reArmDevice()
                    }
                }

                log("EXEC \(deviceId): \(out.count)o -> \(hex.prefix(48))")
                if out.count > 64 {
                    let texte = String(decoding: out.filter { $0 >= 32 && $0 < 127 }, as: UTF8.self)
                    log("CONTENU \(out.count)o : \(texte.prefix(700))")
                }
                if out.count >= 64 {
                    let dernier = Array(out.suffix(64))
                    log("DERNIER PAQUET \(Self.hexString(Array(dernier.prefix(16)))) … \(Self.hexString(Array(dernier.suffix(8))))")
                }
            }
            completion(hex)
            return
        }

        // On s'inscrit pour être réveillé à l'arrivée du prochain paquet, avec
        // un filet de sécurité à l'échéance du délai.
        wakeups[deviceId] = { [weak self] in
            guard let self else { completion(nil); return }
            self.waitForBytes(deviceId: deviceId, needed: needed, endPacket: endPacket,
                              deadline: deadline, isRetry: true,
                              skipAckPacket: skipAckPacket, skipSize: skipSize,
                              completion: completion)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(50, Int(deadline.timeIntervalSinceNow * 1000)))) { [weak self] in
            guard let self, self.wakeups[deviceId] != nil else { return }
            self.wakeups[deviceId] = nil
            self.waitForBytes(deviceId: deviceId, needed: needed, endPacket: endPacket,
                              deadline: deadline, isRetry: true,
                              skipAckPacket: skipAckPacket, skipSize: skipSize,
                              completion: completion)
        }
    }

    func cancel(deviceId: String) {
        let pending = rxBuffer[deviceId]?.count ?? 0
        log("EXEC \(deviceId): annulation (\(pending)o en tampon)")
        rxBuffer[deviceId] = []
    }

    private func inputReport(sender: UnsafeMutableRawPointer?, reportId: Int, bytes: [UInt8]) {
        guard let sender, let dev = devicesByPtr[sender] else { return }
        guard expecting.contains(dev.deviceId) else {
            discarded += 1
            if discarded % 20 == 1 {
                log("rapport non sollicité ignoré (\(bytes.count)o, total \(discarded))")
            }
            return
        }
        if (rxBuffer[dev.deviceId]?.isEmpty ?? true) && !bytes.isEmpty {
            log("RX \(dev.deviceId) reportId=\(reportId) len=\(bytes.count) -> \(bytes.prefix(24).map { String(format: "%02x", $0) }.joined())")
        }
        let payload = reportId != 0 ? Array(bytes.dropFirst()) : bytes
        var buf = rxBuffer[dev.deviceId] ?? []
        buf += payload
        if buf.count > 65536 { buf = Array(buf.suffix(65536)) }
        rxBuffer[dev.deviceId] = buf
        // Réveille immédiatement la lecture en attente : plus de sondage.
        if let reveil = wakeups[dev.deviceId] {
            wakeups[dev.deviceId] = nil
            DispatchQueue.main.async { reveil() }
        }
        lastRx[dev.deviceId] = Date()
    }

    /// Renumérote une trame d'écriture (`FF 03 …`) pour que sa séquence suive
    /// immédiatement celle de l'ouverture. La page l'avance d'un cran de trop,
    /// ce que la télécommande refuse (`ff 03 ff`).
    /// Extrait la taille à écrire d'une requête d'ouverture
    /// (`… 57 00 04 <taille BE32>`), ou nil si ce n'est pas une écriture.
    static func writeSizeInOpen(_ raw: [UInt8]) -> Int? {
        guard raw.count > 8, raw[0] == 0xFF, raw[1] == 0x01 else { return nil }
        var index = 4
        while index + 8 < raw.count {
            if raw[index] == 0x57, raw[index + 1] == 0x00, raw[index + 2] == 0x04 {
                return Int(UInt32(raw[index + 3]) << 24 | UInt32(raw[index + 4]) << 16
                           | UInt32(raw[index + 5]) << 8 | UInt32(raw[index + 6]))
            }
            index += 1
        }
        return nil
    }

    /// Remplace le handle d'une trame sortante par celui annoncé par la
    /// télécommande : octet 5 pour les crédits (`FF 04`) et accusés d'écriture
    /// (`FF 03`), octet 4 pour les fermetures (`FF 07`).
    static func patchHandle(_ raw: [UInt8], handle: UInt8) -> (data: [UInt8], changed: Bool, previous: UInt8) {
        guard raw.count > 5, raw[0] == 0xFF else { return (raw, false, 0) }
        var out = raw
        switch raw[1] {
        case 0x04, 0x03:
            let previous = out[5]
            guard previous != handle else { return (raw, false, previous) }
            out[5] = handle
            return (out, true, previous)
        case 0x07:
            // Format officiel : FF 07 <seq> 01 01 <handle> → handle en position 5.
            let index = raw.count > 5 && out[4] == 0x01 ? 5 : 4
            let previous = out[index]
            guard previous != handle else { return (raw, false, previous) }
            out[index] = handle
            return (out, true, previous)
        default:
            return (raw, false, 0)
        }
    }

    /// Ajoute le paquet de fin `0x7E` manquant à une trame d'écriture (`FF 03`).
    static func appendDonePacket(_ raw: [UInt8], counter: UInt8,
                                 declaredSize: Int) -> (data: [UInt8], added: Bool, sequence: UInt8) {
        guard raw.count >= 128, raw[0] == 0xFF, raw[1] == 0x03 else { return (raw, false, 0) }
        // Paquets de données présents après le paquet de commande.
        let dataPackets = max(raw.count / 64 - 1, 0)
        let carried = dataPackets * 62
        guard declaredSize <= 0 || carried >= declaredSize else {
            log("paquet de fin NON ajouté : \(carried)/\(declaredSize) octets seulement — transfert incomplet")
            return (raw, false, 0)
        }
        // Déjà terminée par un paquet de fin ?
        var index = 64
        while index < raw.count {
            if raw[index] == 0xFE || (index + 2 < raw.count && raw[index + 2] == 0x7E) {
                return (raw, false, 0)
            }
            index += 64
        }
        // Le paquet de fin porte le marqueur 0xFE (sequence.done=254 dans le
        // code de la page) : il ne consomme donc PAS de numéro de séquence.
        let lastPacketIndex = ((raw.count - 1) / 64) * 64
        let sequence = raw[lastPacketIndex]
        var packet = [UInt8](repeating: 0, count: 64)
        packet[0] = 0xFE
        packet[1] = 0x00
        packet[2] = 0x7E
        return (raw + packet, true, sequence)
    }

    /// Renumérote tous les paquets d'une trame avec un compteur continu.
    /// Les commandes (premier octet 0xFF) portent leur séquence à l'octet 2 ;
    /// les paquets de données la portent au premier octet.
    static func renumberPackets(_ raw: [UInt8], counter: inout UInt8) -> (data: [UInt8], changed: Bool) {
        guard raw.count >= 5, raw[0] == 0xFF else { return (raw, false) }
        let command = raw[1]
        // Attention : la trame de liaison `FF 00 02` (3 octets utiles) ne porte
        // pas de séquence — seul un ping (`FF 00 <seq> 01 01`) en porte une.
        let isPing = (command == 0x00 && raw.count > 3 && raw[3] == 0x01)
        let carriesSequence = isPing || command == 0x01 || command == 0x03
                               || command == 0x04 || command == 0x07
        guard carriesSequence else { return (raw, false) }

        var out = raw
        out[2] = counter
        // Trace de l'application officielle :
        //   ouverture 0 → accusé 2 → données 3 → fermeture 4
        // Seule l'OUVERTURE saute un numéro ; l'accusé est suivi immédiatement
        // par son paquet de données, puis vient la fermeture.
        let pas: UInt8 = (command == 0x01) ? 2 : 1
        counter = (counter &+ pas) & 0x3F

        var index = 64
        while index < out.count {
            if out[index] == 0xFE { break }
            out[index] = counter
            counter = counter &+ 1
            if counter > 0x3F { counter = 0 }
            index += 64
        }
        return (out, true)
    }

    private func deviceById(_ id: String) -> Device? {
        devicesByPtr.values.first { $0.deviceId == id }
    }

    static func bytes(fromHex hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            if let b = UInt8(hex[i..<j], radix: 16) { out.append(b) }
            i = j
        }
        return out
    }
}
