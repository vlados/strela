import Foundation

/// Thin Swift wrapper over the three C functions exported by the Rust core.
/// Every call is "JSON command in, JSON envelope out" and blocks, so it always
/// runs on a background queue.
enum Engine {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct Envelope<T: Decodable>: Decodable {
        let ok: Bool
        let data: T?
        let error: String?
    }

    struct Empty: Decodable {}

    private static let queue = DispatchQueue(label: "strela.engine", qos: .userInitiated, attributes: .concurrent)

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private static func decode<T: Decodable>(_ raw: UnsafeMutablePointer<CChar>?, as type: T.Type) throws -> T? {
        guard let raw else { throw Failure(message: "Ядрото не върна отговор") }
        defer { strela_free(raw) }
        let data = Data(bytes: raw, count: strlen(raw))
        let envelope = try decoder.decode(Envelope<T>.self, from: data)
        guard envelope.ok else { throw Failure(message: envelope.error ?? "Неизвестна грешка") }
        return envelope.data
    }

    private static func json(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object)
        return String(decoding: data, as: UTF8.self)
    }

    /// Boots the session. Blocking; call once.
    static func startBlocking(config: [String: Any]) throws {
        let request = try json(config)
        _ = try decode(strela_start(request), as: Empty.self)
    }

    /// Synchronous variant, used only while the app is quitting.
    static func callBlocking(_ command: [String: Any]) {
        guard let request = try? json(command) else { return }
        strela_free(strela_call(request))
    }

    static func call<T: Decodable>(_ command: [String: Any], as type: T.Type) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let request = try json(command)
                    guard let value = try decode(strela_call(request), as: T.self) else {
                        throw Failure(message: "Празен отговор от ядрото")
                    }
                    continuation.resume(returning: value)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// For commands whose result is `null`.
    static func run(_ command: [String: Any]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let request = try json(command)
                    _ = try decode(strela_call(request), as: Empty.self)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

// MARK: - Models (mirror the DTOs in crates/core/src/engine.rs)

struct Torrent: Decodable, Identifiable, Equatable {
    let id: Int
    let infoHash: String
    let name: String?
    let outputFolder: String
    let state: String
    let error: String?
    let progressBytes: Int64
    let totalBytes: Int64
    let uploadedBytes: Int64
    let finished: Bool
    let downBps: Int64
    let upBps: Int64
    let etaSecs: Int64?
    let peersLive: Int
    let peersConnecting: Int
    let peersSeen: Int

    var displayName: String { name ?? infoHash }

    var fraction: Double {
        totalBytes > 0 ? min(1, Double(progressBytes) / Double(totalBytes)) : 0
    }

    var ratio: Double {
        totalBytes > 0 ? Double(uploadedBytes) / Double(totalBytes) : 0
    }

    var status: TorrentStatus {
        switch state {
        case "error": return .error
        case "initializing": return .checking
        case "paused": return finished ? .completed : .paused
        default: return finished ? .seeding : .downloading
        }
    }

    var magnetLink: String {
        var link = "magnet:?xt=urn:btih:\(infoHash)"
        if let name, let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            link += "&dn=\(encoded)"
        }
        return link
    }
}

enum TorrentStatus {
    case checking, downloading, seeding, paused, completed, error

    var label: String {
        switch self {
        case .checking: return "Проверка"
        case .downloading: return "Изтегляне"
        case .seeding: return "Споделяне"
        case .paused: return "На пауза"
        case .completed: return "Завършен"
        case .error: return "Грешка"
        }
    }

    var symbol: String {
        switch self {
        case .checking: return "hourglass.circle.fill"
        case .downloading: return "arrow.down.circle.fill"
        case .seeding: return "arrow.up.circle.fill"
        case .paused: return "pause.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }
}

struct SessionStats: Decodable, Equatable {
    let downBps: Int64
    let upBps: Int64
    let fetchedBytes: Int64
    let uploadedBytes: Int64
    let peersLive: Int
    let uptimeSecs: Int64
    let dhtNodes: Int?
    let listenPort: Int?
    let downloadLimitBps: Int64
    let uploadLimitBps: Int64
}

struct Snapshot: Decodable {
    let torrents: [Torrent]
    let session: SessionStats
}

struct TorrentFile: Decodable, Equatable {
    let name: String
    let length: Int64
    let included: Bool
}

struct TorrentDetails: Decodable, Equatable {
    let id: Int?
    let files: [TorrentFile]?
    let fileProgress: [Int64]?
    let totalPieces: Int?
}

struct Peer: Decodable, Identifiable, Equatable {
    let addr: String
    let client: String?
    let kind: String?
    let state: String
    let fetchedBytes: Int64
    let uploadedBytes: Int64
    var id: String { addr }
}

struct CreatedTorrent: Decodable {
    let id: Int
    let infoHash: String
    let magnet: String
}

struct AddedTorrent: Decodable {
    let id: Int?
}
