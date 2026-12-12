import AppKit
import UniformTypeIdentifiers

/// Which app the system opens .torrent files and magnet: links with, and making Strela that app.
/// Info.plist only declares that Strela *can* open them; the default is a per-user choice.
enum DefaultApp {
    enum Kind: CaseIterable {
        case torrentFiles
        case magnetLinks
    }

    private static let magnetProbe = URL(string: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000")!
    private static var torrentType: UTType? { UTType("org.bittorrent.torrent") }

    /// The app currently chosen for `kind`, or nil when none is registered.
    static func handler(for kind: Kind) -> URL? {
        switch kind {
        case .torrentFiles: return torrentType.flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
        case .magnetLinks: return NSWorkspace.shared.urlForApplication(toOpen: magnetProbe)
        }
    }

    /// Compared by bundle identifier, so a copy of Strela in another folder still counts.
    static func isStrela(_ kind: Kind) -> Bool {
        guard let url = handler(for: kind), let id = Bundle.main.bundleIdentifier else { return false }
        return Bundle(url: url)?.bundleIdentifier == id
    }

    static var isStrelaEverywhere: Bool { Kind.allCases.allSatisfy(isStrela) }

    static func handlerName(for kind: Kind) -> String? {
        guard let url = handler(for: kind) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// macOS may ask the user to confirm the change; this returns once they have answered.
    static func claim() async throws {
        let app = Bundle.main.bundleURL
        if let type = torrentType, !isStrela(.torrentFiles) {
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
        }
        if !isStrela(.magnetLinks) {
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "magnet")
        }
    }
}
