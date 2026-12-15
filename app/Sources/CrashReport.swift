import CryptoKit
import Foundation

/// One crash of this app, read from the report macOS writes to
/// ~/Library/Logs/DiagnosticReports. The file itself names the home folder and carries
/// device identifiers, so only the fields below are ever kept or sent.
struct CrashReport: Equatable {
    struct Frame: Equatable {
        let image: String
        let symbol: String?
        /// From the start of the symbol, or of the image when there is no symbol.
        let offset: Int

        var description: String {
            symbol.map { "\(image)  \($0) + \(offset)" } ?? "\(image)  + \(offset)"
        }
    }

    let bundleID: String
    let appVersion: String
    /// Identifies the exact build, for looking up frames that have no symbol.
    let buildUUID: String
    let osVersion: String
    let model: String
    let secondsAfterLaunch: Int?
    let exception: String
    /// Innermost call first.
    let frames: [Frame]
}

// MARK: - Reading

extension CrashReport {
    /// A report is a JSON header on the first line and a JSON body after it. The folder has
    /// every app's reports, so `isWanted` gets to turn one down before the body is read.
    init?(ips data: Data, where isWanted: (_ bundleID: String, _ version: String) -> Bool = { _, _ in true }) {
        guard let newline = data.firstIndex(of: UInt8(ascii: "\n")),
              let header = try? JSONDecoder().decode(Header.self, from: data[..<newline]),
              header.bugType == "309", // a crash, as opposed to a hang or a resource report
              let bundleID = header.bundleID, isWanted(bundleID, header.appVersion ?? "?"),
              let body = try? JSONDecoder().decode(Body.self, from: data[data.index(after: newline)...])
        else { return nil }

        // An uncaught Objective-C exception records where it was thrown separately; the
        // crashed thread then only shows the runtime giving up.
        let crashed = body.faultingThread.flatMap { body.threads.indices.contains($0) ? body.threads[$0].frames : nil }
        self.bundleID = bundleID
        appVersion = header.appVersion ?? "?"
        buildUUID = header.sliceUUID ?? "?"
        osVersion = header.osVersion ?? "?"
        model = body.modelCode ?? "?"
        if let start = body.procLaunch.flatMap(Self.date), let end = body.captureTime.flatMap(Self.date) {
            secondsAfterLaunch = max(0, Int(end.timeIntervalSince(start)))
        } else {
            secondsAfterLaunch = nil
        }
        exception = [body.exception?.type, body.exception?.signal].compactMap { $0 }.joined(separator: " ")
        frames = (body.lastExceptionBacktrace ?? crashed ?? []).map { frame in
            let image = frame.imageIndex.flatMap { body.usedImages.indices.contains($0) ? body.usedImages[$0].name : nil }
            return Frame(
                image: image ?? "?",
                symbol: frame.symbol,
                offset: (frame.symbol == nil ? frame.imageOffset : frame.symbolLocation) ?? 0
            )
        }
    }

    private static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
        return formatter.date(from: text)
    }

    private struct Header: Decodable {
        let bugType: String
        let bundleID, appVersion, sliceUUID, osVersion: String?

        enum CodingKeys: String, CodingKey {
            case bugType = "bug_type", bundleID, appVersion = "app_version"
            case sliceUUID = "slice_uuid", osVersion = "os_version"
        }
    }

    private struct Body: Decodable {
        struct Exception: Decodable { let type, signal: String? }
        struct Thread: Decodable { let frames: [RawFrame] }
        struct RawFrame: Decodable {
            let imageIndex, imageOffset, symbolLocation: Int?
            let symbol: String?
        }
        struct Image: Decodable { let name: String? }

        let modelCode, procLaunch, captureTime: String?
        let exception: Exception?
        let faultingThread: Int?
        let threads: [Thread]
        let lastExceptionBacktrace: [RawFrame]?
        let usedImages: [Image]
    }
}

// MARK: - Grouping

extension CrashReport {
    /// The calls that led to the crash, without the ones that only carry it out.
    private var significantFrames: [Frame] {
        let rest = frames.drop { $0.symbol.map(Self.isPlumbing) ?? false }
        return rest.isEmpty ? frames : Array(rest)
    }

    private static func isPlumbing(_ symbol: String) -> Bool {
        let names: Set<String> = [
            "__pthread_kill", "pthread_kill", "abort", "__abort", "raise", "abort_message",
            "__exceptionPreprocess", "objc_exception_throw", "_objc_terminate()",
            "demangling_terminate_handler()", "std::__terminate(void (*)())", "std::terminate()",
        ]
        // Failed checks go through Swift's, Apple's or Rust's own code first. The last three
        // are how the Rust runtime, std and core show up in mangled names.
        let parts = ["_assertionFailure", "precondition_failure", "___rustc", "_3std", "_4core"]
        return names.contains(symbol) || parts.contains(where: symbol.contains)
    }

    /// The same for two crashes with the same cause. Offsets move with every build and
    /// system update, so they only count where there is no name to go by.
    var fingerprint: String {
        let calls = significantFrames.prefix(5).map { frame in
            "\(frame.image):\(frame.symbol.map(Self.stableName) ?? String(frame.offset))"
        }
        let digest = SHA256.hash(data: Data(([exception] + calls).joined(separator: "\n").utf8))
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Rust names carry a hash of the crate, which changes with the compiler and its version.
    private static func stableName(_ symbol: String) -> String {
        withoutColdSuffix(symbol).replacingOccurrences(of: #"Cs[0-9A-Za-z]+_(?=\d)"#, with: "C", options: .regularExpression)
    }

    /// The compiler moves unlikely branches into "name (.cold.2)".
    private static func withoutColdSuffix(_ symbol: String) -> String {
        symbol.replacingOccurrences(of: #" \(\.cold\.\d+\)$"#, with: "", options: .regularExpression)
    }
}

// MARK: - GitHub

extension CrashReport {
    var issueTitle: String {
        let top = significantFrames.first.map { $0.symbol.map(Self.withoutColdSuffix) ?? $0.image } ?? exception
        return "Crash in \(top.prefix(80)) [\(fingerprint)]"
    }

    func issueBody(maxFrames: Int) -> String {
        let after = secondsAfterLaunch.map { " \($0) s after launch" } ?? ""
        let listed = frames.prefix(maxFrames).enumerated()
            .map { "\($0.offset)  \($0.element.description)" }
            .joined(separator: "\n")
        return """
        **What were you doing when it crashed?**



        ---
        - Strela \(appVersion) (`\(buildUUID)`)
        - \(osVersion), \(model)
        - \(exception)\(after)

        ```
        \(listed)
        ```
        """
    }

    /// The "new issue" page with the report filled in. Nothing is sent until the user
    /// presses the button there, under their own GitHub account.
    var issueURL: URL? {
        // GitHub answers very long addresses with an error, so the innermost calls win.
        for count in stride(from: min(frames.count, 30), through: 0, by: -5) {
            let query = [("title", issueTitle), ("body", issueBody(maxFrames: max(count, 5)))]
                .map { "\($0)=\(Self.encode($1))" }
                .joined(separator: "&")
            let address = "https://github.com/vlados/strela/issues/new?\(query)"
            if address.utf8.count <= 6000 { return URL(string: address) }
        }
        return nil
    }

    /// Symbol names are full of `+`, `&` and `#`, which URLComponents leaves as they are.
    private static func encode(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }
}

// MARK: - Finding

extension CrashReport {
    /// The newest crash of this version of the app that was written after `date`.
    static func latest(
        after date: Date,
        bundleID: String,
        version: String,
        in folder: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports")
    ) -> (report: CrashReport, written: Date)? {
        // Reports that were shared with Apple are moved to a subfolder.
        let folders = [folder, folder.appendingPathComponent("Retired")]
        let files = folders.flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        }
        let recent = files.compactMap { file -> (URL, Date)? in
            guard file.pathExtension == "ips",
                  let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  written > date else { return nil }
            return (file, written)
        }
        for (file, written) in recent.sorted(by: { $0.1 > $1.1 }) {
            // The name starts with the executable's, which other copies of the app share.
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let report = CrashReport(ips: data, where: { $0 == bundleID && $1 == version }) else { continue }
            return (report, written)
        }
        return nil
    }
}
