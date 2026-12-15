import Foundation
#if canImport(Sentry)
import Sentry
#endif

/// Sends crash reports to Sentry, only after the user has agreed and only in builds
/// made with a Sentry address (see build.sh). Everywhere else this does nothing.
@MainActor
enum CrashSender {
    /// False in a build from a plain checkout, which has neither the SDK nor an address.
    static var isAvailable: Bool { dsn != nil }

    static var isAllowed: Bool {
        isAvailable && Prefs.defaults.bool(forKey: Prefs.Key.sendCrashReports)
    }

    /// Records the answer and applies it right away.
    static func setAllowed(_ allowed: Bool) {
        Prefs.defaults.set(allowed, forKey: Prefs.Key.sendCrashReports)
        Prefs.defaults.set(true, forKey: Prefs.Key.askedCrashReports)
        allowed ? startIfAllowed() : stop()
    }

    private static var dsn: String? {
        #if canImport(Sentry)
        guard let dsn = Bundle.main.infoDictionary?["SentryDSN"] as? String, !dsn.isEmpty else { return nil }
        return dsn
        #else
        return nil
        #endif
    }

    /// Runs as early as possible: a crash before this point is not caught.
    /// A report is written during the crash and sent at the next launch.
    static func startIfAllowed() {
        #if canImport(Sentry)
        guard isAllowed, !Prefs.offline, !SentrySDK.isEnabled else { return }
        SentrySDK.start { options in
            options.dsn = dsn
            options.environment = Bundle.main.bundleIdentifier == "local.strela.app" ? "production" : "development"
            options.sendDefaultPii = false
            // The default folder is shared with every other app that uses the SDK.
            if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
               let bundleID = Bundle.main.bundleIdentifier {
                options.cacheDirectoryPath = caches.appendingPathComponent(bundleID).path
            }

            // Crashes and nothing else. Most of these are on by default, and some would
            // record tracker addresses, file names or every launch.
            options.enableAutoSessionTracking = false
            options.enableAutoPerformanceTracing = false
            options.enableAutoBreadcrumbTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableNetworkTracking = false
            options.enableCaptureFailedRequests = false
            options.enableFileIOTracing = false
            options.enableCoreDataTracing = false
            options.enableSwizzling = false
            options.enableAppHangTracking = false
            options.enableWatchdogTerminationTracking = false
            options.enableMetricKit = false
            options.enableMetrics = false
            options.sendClientReports = false
            options.maxBreadcrumbs = 0

            options.beforeSend = { scrub($0) }
        }
        #endif
    }

    private static func stop() {
        #if canImport(Sentry)
        SentrySDK.close()
        #endif
    }

    #if canImport(Sentry)
    /// Takes out what the SDK adds on its own and a crash can be fixed without.
    nonisolated private static func scrub(_ event: Event) -> Event {
        event.context?["app"]?["device_app_hash"] = nil
        // Sentry fills an empty location from the sender's address, down to the city.
        // ZZ is the code for an unknown country.
        let geo = Geo()
        geo.countryCode = "ZZ"
        let user = event.user ?? User()
        user.geo = geo
        event.user = user
        // An app kept in the home folder has the account name in its path.
        for image in event.debugMeta ?? [] { image.codeFile = image.codeFile.map(hideHome) }
        let stacks = (event.threads ?? []).map(\.stacktrace) + (event.exceptions ?? []).map(\.stacktrace)
        for frame in stacks.compactMap({ $0 }).flatMap(\.frames) {
            frame.package = frame.package.map(hideHome)
            frame.fileName = frame.fileName.map(hideHome)
        }
        for exception in event.exceptions ?? [] { exception.value = exception.value.map(hideHome) }
        return event
    }
    #endif

    nonisolated static func hideHome(_ text: String) -> String {
        text.replacingOccurrences(of: "/Users/[^/]+", with: "~", options: .regularExpression)
    }
}
