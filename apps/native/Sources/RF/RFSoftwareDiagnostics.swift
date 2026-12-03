import Foundation

/// Enregistre des observations du transport USB HID pour le diagnostic logiciel.
///
/// IMPORTANT : ces données sont des rapports USB, pas des captures RF.
/// Cette classe ne communique pas avec la télécommande et n'émet aucune commande.
final class RFSoftwareDiagnostics: @unchecked Sendable {
    enum Direction: String, Codable {
        case input
        case output
    }

    struct Record: Codable {
        let timestamp: Date
        let direction: Direction
        let reportID: Int
        let length: Int
        let bytesHex: String
    }

    private let lock = NSLock()
    private let capacity: Int
    private var records: [Record] = []

    init(capacity: Int = 2_000) {
        self.capacity = max(1, capacity)
    }

    /// À appeler depuis les callbacks HID existants, uniquement si le diagnostic est activé.
    func record(direction: Direction, reportID: Int, bytes: [UInt8]) {
        let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let item = Record(
            timestamp: Date(),
            direction: direction,
            reportID: reportID,
            length: bytes.count,
            bytesHex: hex
        )

        lock.lock()
        records.append(item)
        if records.count > capacity {
            records.removeFirst(records.count - capacity)
        }
        lock.unlock()
    }

    func snapshot() -> [Record] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    /// Exporte les observations vers un fichier JSON choisi par l'appelant.
    /// L'appelant doit demander explicitement le chemin et l'export à l'utilisateur.
    func exportJSON(to url: URL) throws {
        let data = try JSONEncoder.withISO8601Dates.encode(snapshot())
        try data.write(to: url, options: [.atomic])
    }

    func clear() {
        lock.lock()
        records.removeAll(keepingCapacity: true)
        lock.unlock()
    }
}

private extension JSONEncoder {
    static var withISO8601Dates: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
