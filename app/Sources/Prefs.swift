import Foundation

/// User settings, stored in UserDefaults. The same keys are used by @AppStorage
/// in SettingsView.
enum Prefs {
    enum Key {
        static let downloadDir = "downloadDir"
        static let listenPort = "listenPort"
        static let enableDHT = "enableDHT"
        static let enableUPnP = "enableUPnP"
        static let enableLSD = "enableLSD"
        static let enableUTP = "enableUTP"
        static let downLimitKB = "downLimitKB"
        static let upLimitKB = "upLimitKB"
        static let showInspector = "showInspector"
        static let askedDefaultApp = "askedDefaultApp"
        static let offerCrashReports = "offerCrashReports"
        static let lastCrashSeen = "lastCrashSeen"
        static let sendCrashReports = "sendCrashReports"
        static let askedCrashReports = "askedCrashReports"
    }

    static let defaults = UserDefaults.standard
    private static let env = ProcessInfo.processInfo.environment

    static var defaultDownloadDir: String {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
    }

    static func register() {
        defaults.register(defaults: [
            Key.downloadDir: defaultDownloadDir,
            Key.listenPort: 51413,
            Key.enableDHT: true,
            Key.enableUPnP: true,
            Key.enableLSD: true,
            Key.enableUTP: false,
            Key.downLimitKB: 0,
            Key.upLimitKB: 0,
            Key.showInspector: false,
            Key.offerCrashReports: true,
        ])
    }

    /// STRELA_DOWNLOAD_DIR / STRELA_DATA_DIR / STRELA_OFFLINE are development
    /// overrides so a test instance never touches the real library or the network.
    static var downloadDir: String {
        env["STRELA_DOWNLOAD_DIR"] ?? defaults.string(forKey: Key.downloadDir) ?? defaultDownloadDir
    }

    static var dataDir: String {
        if let dir = env["STRELA_DATA_DIR"] { return dir }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Strela").path
    }

    static var offline: Bool { env["STRELA_OFFLINE"] == "1" }

    /// Extra peers to dial for every added torrent (development only).
    static var initialPeers: [String] {
        (env["STRELA_INITIAL_PEERS"] ?? "").split(separator: ",").map(String.init)
    }

    static var downLimitKB: Int { defaults.integer(forKey: Key.downLimitKB) }
    static var upLimitKB: Int { defaults.integer(forKey: Key.upLimitKB) }

    static func engineConfig(port: Int? = nil) -> [String: Any] {
        let online = !offline
        return [
            "download_dir": downloadDir,
            "data_dir": dataDir,
            "listen_port": port ?? defaults.integer(forKey: Key.listenPort),
            "enable_dht": online && defaults.bool(forKey: Key.enableDHT),
            "enable_upnp": online && defaults.bool(forKey: Key.enableUPnP),
            "enable_lsd": online && defaults.bool(forKey: Key.enableLSD),
            "enable_utp": defaults.bool(forKey: Key.enableUTP),
            "enable_trackers": online,
            "download_limit_bps": max(0, downLimitKB) * 1000,
            "upload_limit_bps": max(0, upLimitKB) * 1000,
        ]
    }
}

enum Fmt {
    private static let locale = Locale(identifier: "bg_BG")

    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale))
    }

    static func speed(_ bps: Int64) -> String {
        bps < 1000 ? "\(max(0, bps)) B/s" : bytes(bps) + "/s"
    }

    static func percent(_ fraction: Double) -> String {
        if fraction >= 1 { return "100%" }
        // Round down so an unfinished torrent never reads as 100%.
        return (floor(fraction * 1000) / 1000).formatted(.percent.precision(.fractionLength(1)).locale(locale))
    }

    static func eta(_ seconds: Int64) -> String {
        switch seconds {
        case ..<60: return "\(seconds) сек"
        case ..<3600: return "\(seconds / 60) мин"
        case ..<86400:
            let m = (seconds % 3600) / 60
            return m > 0 ? "\(seconds / 3600) ч \(m) мин" : "\(seconds / 3600) ч"
        default:
            let h = (seconds % 86400) / 3600
            return h > 0 ? "\(seconds / 86400) д \(h) ч" : "\(seconds / 86400) д"
        }
    }

    static func torrents(_ n: Int) -> String { n == 1 ? "1 торент" : "\(n) торента" }
    static func peers(_ n: Int) -> String { n == 1 ? "1 пиър" : "\(n) пиъра" }

    static func ratio(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    static func abbreviatedPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
