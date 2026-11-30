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

    /// Lit un fichier de la télécommande et renvoie son contenu brut.
    /// Réutilise la séquence du template `identifyremote` (Open / crédit / Close).
    func readRemoteFile(deviceId: String,
                        path: String,
                        completion: @escaping (Data?) -> Void) {
        var openPacket: [UInt8] = [0xFF, 0x01, 0x03, 0x02, 0x80]
        openPacket += Array(path.utf8)
        openPacket += [0x00, 0x80, 0x52, 0x00]

        performOperation(deviceId: deviceId,
                         requestHex: Self.hexString(openPacket),
                         responsePackets: 1,
                         endPacketHex: "",
                         timeoutMs: 4000) { [weak self] ackHex in
            guard let self else { completion(nil); return }
            let ack = Self.bytes(fromHex: ackHex ?? "")
            guard ack.count >= 11, ack[1] == 0x01, ack[2] != 0xFF else {
                log("lecture \(path): ouverture refusée")
                completion(nil); return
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
                                  timeoutMs: 8000) { payloadHex in
                let payload = Self.bytes(fromHex: payloadHex ?? "")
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
                         timeoutMs: 4000) { [weak self] ackHex in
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
