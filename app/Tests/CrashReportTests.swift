import Foundation

// Plain checks without a test framework, because the app has no Xcode project to host one.
// Run with app/Tests/run.sh.

var failures = 0

func check(_ what: String, _ passed: Bool) {
    print(passed ? "ok    \(what)" : "FAIL  \(what)")
    if !passed { failures += 1 }
}

/// A crash report cut down to what matters, with the private fields a real one has.
func ips(
    version: String = "0.1.1", bundleID: String = "local.strela.app", bugType: String = "309",
    frames: [(image: Int, symbol: String?, offset: Int)], thrown: [(image: Int, symbol: String?, offset: Int)]? = nil
) -> Data {
    func list(_ frames: [(image: Int, symbol: String?, offset: Int)]) -> [[String: Any]] {
        frames.map { frame in
            var raw: [String: Any] = ["imageIndex": frame.image, "imageOffset": 4096 + frame.offset]
            if let symbol = frame.symbol { raw["symbol"] = symbol; raw["symbolLocation"] = frame.offset }
            return raw
        }
    }
    let header: [String: Any] = [
        "bug_type": bugType, "bundleID": bundleID, "app_version": version,
        "slice_uuid": "00000000-aaaa", "os_version": "macOS 26.7.3 (25G342)",
    ]
    var body: [String: Any] = [
        "modelCode": "Mac16,5", "procLaunch": "2026-12-15 22:38:14.2629 +0200", "captureTime": "2026-12-15 22:38:16.1557 +0200",
        "procPath": "/Users/secretname/Applications/Strela.app", "crashReporterKey": "SECRET-KEY",
        "storeInfo": ["deviceIdentifierForVendor": "SECRET-DEVICE"],
        "asi": ["libsystem_c.dylib": ["could not open /Users/secretname/secret-movie.mkv"]],
        "exception": ["type": "EXC_CRASH", "signal": "SIGABRT"],
        "faultingThread": 1, "threads": [["frames": []], ["frames": list(frames)]],
        "usedImages": [["name": "libsystem_c.dylib"], ["name": "RenderBox"], ["name": "Strela"]],
    ]
    if let thrown { body["lastExceptionBacktrace"] = list(thrown) }
    var data = try! JSONSerialization.data(withJSONObject: header)
    data.append(UInt8(ascii: "\n"))
    data.append(try! JSONSerialization.data(withJSONObject: body))
    return data
}

let load = "RB::(anonymous namespace)::load_library(NSBundle*, id<MTLDevice>)"
let drawing = ips(frames: [(0, "abort", 148), (1, "RB::precondition_failure(char const*, ...)", 192), (1, load + " (.cold.2)", 40), (1, "RB::Device::preload_resources()", 68)])

@main
struct CrashReportTests {
    static func main() throws {
        let report = CrashReport(ips: drawing)!

        check("reads the versions", report.appVersion == "0.1.1" && report.osVersion == "macOS 26.7.3 (25G342)")
        check("reads the time since launch", report.secondsAfterLaunch == 1)
        check("names the first call that is not about aborting", report.issueTitle.hasPrefix("Crash in \(load) ["))
        check("ignores hangs and other reports", CrashReport(ips: ips(bugType: "288", frames: [(0, "abort", 1)])) == nil)
        check("survives garbage", CrashReport(ips: Data("not json\nat all".utf8)) == nil && CrashReport(ips: Data()) == nil)

        let moved = CrashReport(ips: ips(frames: [(0, "abort", 150), (1, "RB::precondition_failure(char const*, ...)", 7), (1, load + " (.cold.1)", 9), (1, "RB::Device::preload_resources()", 12)]))!
        check("the same cause in another build has the same fingerprint", moved.fingerprint == report.fingerprint)
        let other = CrashReport(ips: ips(frames: [(0, "abort", 148), (2, "Store.refresh()", 40)]))!
        check("another cause has another fingerprint", other.fingerprint != report.fingerprint)

        func rust(_ hash: String, _ function: String) -> CrashReport {
            CrashReport(ips: ips(frames: [
                (0, "abort", 148), (2, "_RNvCs\(hash)_7___rustc10rust_panic", 16),
                (2, "_RNvNtCs\(hash)_4core9panicking9panic_fmt", 40), (2, "_RNvCs\(hash)_11strela_core\(function)", 8),
            ]))!
        }
        check("rust panics are told apart by where they happen", rust("5fGHjz", "3add").fingerprint != rust("5fGHjz", "5pause").fingerprint)
        check("a new rust compiler does not split a group", rust("5fGHjz", "3add").fingerprint == rust("9aBcDe", "3add").fingerprint)

        let thrown = CrashReport(ips: ips(frames: [(0, "abort", 1)], thrown: [(0, "objc_exception_throw", 1), (2, "Store.start()", 2)]))!
        check("uses the place an exception was thrown from", thrown.issueTitle.hasPrefix("Crash in Store.start() ["))

        let address = report.issueURL!.absoluteString
        let text = address.removingPercentEncoding!
        check("leaves out paths, names and device ids", !text.lowercased().contains("secret") && !text.contains("/Users/"))
        check("keeps + and & inside the text", !address.contains("+") && address.filter { $0 == "&" }.count == 1)
        let deep = CrashReport(ips: ips(frames: (0..<200).map { (2, "Very.long<\(String(repeating: "name", count: 40))>.number\($0)()", $0) }))!
        check("long stacks still fit in an address", deep.issueURL.map { $0.absoluteString.utf8.count <= 6000 } ?? false)
        check("and keep the innermost call", deep.issueURL?.absoluteString.contains("number0") ?? false)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("strela-crash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func find(after date: Date = .distantPast) -> (report: CrashReport, written: Date)? {
            CrashReport.latest(after: date, bundleID: "local.strela.app", version: "0.1.1", in: folder)
        }
        try ips(version: "0.1.0", frames: [(0, "abort", 1)]).write(to: folder.appendingPathComponent("Strela-1.ips"))
        try ips(bundleID: "local.strela.shots", frames: [(0, "abort", 1)]).write(to: folder.appendingPathComponent("Strela-2.ips"))
        check("skips older versions and other copies of the app", find() == nil)
        try drawing.write(to: folder.appendingPathComponent("Strela-3.ips"))
        let found = find()
        check("finds a crash of this version", found?.report == report)
        check("offers it once", found.map { find(after: $0.written) == nil } ?? false)

        exit(failures == 0 ? 0 : 1)
    }
}
