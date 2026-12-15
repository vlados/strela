import AppKit
import Observation
import UniformTypeIdentifiers

enum Filter: String, CaseIterable, Identifiable {
    case all, downloading, seeding, completed, paused, error

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Всички"
        case .downloading: return "Изтегляне"
        case .seeding: return "Споделяне"
        case .completed: return "Завършени"
        case .paused: return "На пауза"
        case .error: return "Грешки"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "tray.full"
        case .downloading: return "arrow.down.circle"
        case .seeding: return "arrow.up.circle"
        case .completed: return "checkmark.circle"
        case .paused: return "pause.circle"
        case .error: return "exclamationmark.triangle"
        }
    }

    func matches(_ t: Torrent) -> Bool {
        switch self {
        case .all: return true
        case .downloading: return t.status == .downloading || t.status == .checking
        case .seeding: return t.status == .seeding
        case .completed: return t.finished
        case .paused: return t.state == "paused"
        case .error: return t.status == .error
        }
    }
}

struct SpeedSample: Identifiable {
    let id: Int
    let down: Double
    let up: Double
}

/// An `add` (or `create`) that the engine has not answered yet. Magnet links stay
/// here while their metadata is being fetched from the swarm.
struct PendingAdd: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let cancellable: Bool
}

struct RemovalRequest: Identifiable {
    let id = UUID()
    let ids: Set<Int>
}

@MainActor
@Observable
final class Store {
    static let shared = Store()

    enum Phase: Equatable {
        case starting
        case running
        case failed(String)
    }

    var phase: Phase = .starting
    var torrents: [Torrent] = []
    var session: SessionStats?
    var history: [SpeedSample] = []
    var pending: [PendingAdd] = []

    var filter: Filter = .all
    var search = ""
    var selection: Set<Int> = []

    var showInspector = Prefs.defaults.bool(forKey: Prefs.Key.showInspector) {
        didSet { Prefs.defaults.set(showInspector, forKey: Prefs.Key.showInspector) }
    }
    var details: TorrentDetails?
    var peers: [Peer] = []

    var showAddSheet = false
    var showDefaultAppPrompt = false
    var crashReport: CrashReport?
    var showCrashConsent = false
    var addSheetSource = ""
    var removal: RemovalRequest?
    var errorMessage: String?

    private var started = false
    private var sampleCounter = 0
    private var queuedURLs: [URL] = []
    private var recentSources: [String: Date] = [:]

    // MARK: Derived

    var visibleTorrents: [Torrent] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return torrents.filter { t in
            filter.matches(t) && (query.isEmpty || t.displayName.localizedCaseInsensitiveContains(query))
        }
    }

    var visiblePending: [PendingAdd] {
        (filter == .all || filter == .downloading) && search.isEmpty ? pending : []
    }

    func count(_ filter: Filter) -> Int {
        torrents.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    var selectedTorrents: [Torrent] {
        torrents.filter { selection.contains($0.id) }
    }

    var selectedTorrent: Torrent? {
        selection.count == 1 ? torrents.first { $0.id == selection.first } : nil
    }

    /// True when "resume" is the useful action for the current selection.
    var selectionIsPaused: Bool {
        let selected = selectedTorrents
        return !selected.isEmpty && selected.allSatisfy { $0.state == "paused" }
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        Prefs.register()
        offerCrashReport()
        let config = Prefs.engineConfig()
        let fallback = Prefs.engineConfig(port: 0)
        Task.detached(priority: .userInitiated) {
            var failure: String?
            do {
                try Engine.startBlocking(config: config)
            } catch {
                // Most likely the port is taken; a random one is better than not starting.
                do {
                    try Engine.startBlocking(config: fallback)
                } catch {
                    failure = error.localizedDescription
                }
            }
            await MainActor.run { [failure] in
                if let failure {
                    self.phase = .failed(failure)
                } else {
                    self.phase = .running
                    self.startPolling()
                    let queued = self.queuedURLs
                    self.queuedURLs = []
                    if !queued.isEmpty { self.handle(urls: queued) }
                    self.offerDefaultAppIfNeeded()
                    self.askAboutCrashReportsIfNeeded()
                }
            }
        }
    }

    /// After a crash, offers to report it. macOS needs a few seconds to write the report,
    /// so one that is missing at launch is looked for again a little later.
    private func offerCrashReport() {
        guard !CrashSender.isAllowed else {
            // Already on its way to Sentry, so it is not offered later either.
            Prefs.defaults.set(Date().timeIntervalSince1970, forKey: Prefs.Key.lastCrashSeen)
            return
        }
        guard Prefs.defaults.bool(forKey: Prefs.Key.offerCrashReports),
              let bundleID = Bundle.main.bundleIdentifier,
              let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else { return }
        // A crash from last month is no longer worth asking about.
        let seen = max(
            Date(timeIntervalSince1970: Prefs.defaults.double(forKey: Prefs.Key.lastCrashSeen)),
            Date(timeIntervalSinceNow: -7 * 86400)
        )
        Task {
            for delay in [0, 15] {
                try? await Task.sleep(for: .seconds(delay))
                let found = await Task.detached(priority: .utility) {
                    CrashReport.latest(after: seen, bundleID: bundleID, version: version)
                }.value
                guard let found else { continue }
                // Something else is being asked; the report is still there next time.
                guard !showAddSheet, !showDefaultAppPrompt, !showCrashConsent,
                      errorMessage == nil, removal == nil else { return }
                Prefs.defaults.set(found.written.timeIntervalSince1970, forKey: Prefs.Key.lastCrashSeen)
                crashReport = found.report
                return
            }
        }
    }

    /// Opens the filled-in issue in the browser, where the user reads and submits it.
    func reportCrash(_ report: CrashReport) {
        if let url = report.issueURL { NSWorkspace.shared.open(url) }
    }

    /// Asked once, and not on top of an add sheet that the launch itself opened.
    private func offerDefaultAppIfNeeded() {
        guard !Prefs.offline, !showAddSheet, crashReport == nil,
              !Prefs.defaults.bool(forKey: Prefs.Key.askedDefaultApp) else { return }
        Prefs.defaults.set(true, forKey: Prefs.Key.askedDefaultApp)
        if !DefaultApp.isStrelaEverywhere { showDefaultAppPrompt = true }
    }

    /// Asked once. When another question is already open it waits for the next launch.
    private func askAboutCrashReportsIfNeeded() {
        guard CrashSender.isAvailable, !Prefs.offline,
              !Prefs.defaults.bool(forKey: Prefs.Key.askedCrashReports),
              !showAddSheet, !showDefaultAppPrompt, crashReport == nil, errorMessage == nil else { return }
        showCrashConsent = true
    }

    func makeDefaultApp() {
        Task {
            do {
                try await DefaultApp.claim()
            } catch {
                errorMessage = "Strela не можа да стане приложение по подразбиране: \(error.localizedDescription)"
            }
        }
    }

    private func startPolling() {
        Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                // Poll lazily while nobody is looking at the window.
                let visible = NSApp.occlusionState.contains(.visible)
                try? await Task.sleep(for: .seconds(visible ? 1 : 4))
            }
        }
    }

    func refresh() async {
        guard let snapshot = try? await Engine.call(["cmd": "snapshot"], as: Snapshot.self) else { return }
        if snapshot.torrents != torrents {
            torrents = snapshot.torrents
            let alive = Set(torrents.map(\.id))
            if !selection.isSubset(of: alive) { selection.formIntersection(alive) }
        }
        if snapshot.session != session { session = snapshot.session }
        sampleCounter += 1
        history.append(SpeedSample(id: sampleCounter, down: Double(snapshot.session.downBps), up: Double(snapshot.session.upBps)))
        if history.count > 60 { history.removeFirst(history.count - 60) }
        await refreshInspector()
    }

    func refreshInspector() async {
        guard showInspector, let id = selectedTorrent?.id else {
            if details != nil { details = nil }
            if !peers.isEmpty { peers = [] }
            return
        }
        let newDetails = try? await Engine.call(["cmd": "details", "id": id], as: TorrentDetails.self)
        let newPeers = (try? await Engine.call(["cmd": "peers", "id": id], as: [Peer].self)) ?? []
        // The selection may have moved while we were waiting.
        guard selectedTorrent?.id == id else { return }
        if newDetails != details { details = newDetails }
        if newPeers != peers { peers = newPeers }
    }

    // MARK: Adding

    func presentAddSheet(source: String = "") {
        addSheetSource = source
        showAddSheet = true
    }

    func add(source: String, folder: String?, paused: Bool) {
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        let isMagnet = source.lowercased().hasPrefix("magnet:")
        let item = PendingAdd(
            id: UUID().uuidString,
            title: Self.title(for: source),
            subtitle: isMagnet ? "Търсене на метаданни в мрежата…" : "Добавяне…",
            cancellable: true
        )
        pending.append(item)
        var command: [String: Any] = [
            "cmd": "add",
            "source": source,
            "paused": paused,
            "request_id": item.id,
        ]
        if let folder, folder != Prefs.downloadDir { command["output_folder"] = folder }
        if !Prefs.initialPeers.isEmpty { command["initial_peers"] = Prefs.initialPeers }
        Task {
            do {
                let added = try await Engine.call(command, as: AddedTorrent.self)
                await refresh()
                if let id = added.id { selection = [id] }
            } catch {
                if error.localizedDescription != "cancelled" { errorMessage = Self.describe(error, isMagnet: isMagnet) }
            }
            pending.removeAll { $0.id == item.id }
        }
    }

    /// The engine reports a magnet link that nobody answered for in its own terms;
    /// say what it means and what to try instead.
    private static func describe(_ error: Error, isMagnet: Bool) -> String {
        let text = error.localizedDescription
        if isMagnet, text.contains("no way to discover torrent metainfo") {
            return "Не открих пиъри, от които да взема данните за този торент. Провери интернет връзката и опитай отново."
        }
        return text
    }

    func cancel(_ item: PendingAdd) {
        Task { try? await Engine.run(["cmd": "cancel_add", "request_id": item.id]) }
    }

    /// Entry point for files and links coming from Finder, the browser or drag and drop.
    func handle(urls: [URL]) {
        guard phase == .running else {
            queuedURLs.append(contentsOf: urls)
            return
        }
        let now = Date()
        let sources = urls.compactMap { url -> String? in
            let source: String
            if url.isFileURL {
                guard url.pathExtension.lowercased() == "torrent" else { return nil }
                source = url.path
            } else if url.scheme?.lowercased() == "magnet" {
                source = url.absoluteString
            } else {
                return nil
            }
            // The same open event can arrive through two AppKit paths.
            if let last = recentSources[source], now.timeIntervalSince(last) < 2 { return nil }
            recentSources[source] = now
            return source
        }
        // Files opened together can arrive as separate events; a sheet that is already up
        // keeps its own source and the rest are added directly instead of replacing it.
        if sources.count == 1 && !showAddSheet {
            presentAddSheet(source: sources[0])
        } else {
            sources.forEach { add(source: $0, folder: nil, paused: false) }
        }
    }

    func openTorrentFile() {
        let panel = NSOpenPanel()
        panel.title = "Избери .torrent файл"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        guard panel.runModal() == .OK else { return }
        handle(urls: panel.urls)
    }

    func createTorrent() {
        let open = NSOpenPanel()
        open.title = "Избери файл или папка за споделяне"
        open.prompt = "Избери"
        open.canChooseFiles = true
        open.canChooseDirectories = true
        guard open.runModal() == .OK, let source = open.url else { return }

        let save = NSSavePanel()
        save.title = "Запази .torrent файла"
        save.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + ".torrent"
        save.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        guard save.runModal() == .OK, let target = save.url else { return }

        let item = PendingAdd(
            id: UUID().uuidString,
            title: source.lastPathComponent,
            subtitle: "Създаване на торент…",
            cancellable: false
        )
        pending.append(item)
        Task {
            do {
                let created = try await Engine.call(
                    ["cmd": "create", "path": source.path, "save_to": target.path],
                    as: CreatedTorrent.self
                )
                await refresh()
                selection = [created.id]
            } catch {
                errorMessage = error.localizedDescription
            }
            pending.removeAll { $0.id == item.id }
        }
    }

    private static func title(for source: String) -> String {
        if source.lowercased().hasPrefix("magnet:"),
           let items = URLComponents(string: source)?.queryItems {
            if let name = items.first(where: { $0.name == "dn" })?.value, !name.isEmpty {
                return name.replacingOccurrences(of: "+", with: " ")
            }
            if let hash = items.first(where: { $0.name == "xt" })?.value?.split(separator: ":").last {
                return String(hash)
            }
        }
        if source.hasPrefix("/") { return (source as NSString).lastPathComponent }
        return source
    }

    // MARK: Actions

    private func perform(_ commands: [[String: Any]]) {
        Task {
            for command in commands {
                do {
                    try await Engine.run(command)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            await refresh()
        }
    }

    func pause(_ ids: Set<Int>) {
        let live = torrents.filter { ids.contains($0.id) && $0.state != "paused" }
        perform(live.map { ["cmd": "pause", "id": $0.id] })
    }

    func resume(_ ids: Set<Int>) {
        let paused = torrents.filter { ids.contains($0.id) && $0.state == "paused" }
        perform(paused.map { ["cmd": "resume", "id": $0.id] })
    }

    func toggleSelection() {
        selectionIsPaused ? resume(selection) : pause(selection)
    }

    func requestRemoval(_ ids: Set<Int>) {
        guard !ids.isEmpty else { return }
        removal = RemovalRequest(ids: ids)
    }

    func remove(_ ids: Set<Int>, deleteFiles: Bool) {
        selection.subtract(ids)
        perform(ids.sorted().map { ["cmd": "remove", "id": $0, "delete_files": deleteFiles] })
    }

    func setFiles(id: Int, included: [Int]) {
        perform([["cmd": "set_files", "id": id, "files": included]])
    }

    func setLimits(downKB: Int, upKB: Int) {
        Prefs.defaults.set(max(0, downKB), forKey: Prefs.Key.downLimitKB)
        Prefs.defaults.set(max(0, upKB), forKey: Prefs.Key.upLimitKB)
        guard phase == .running else { return }
        perform([[
            "cmd": "set_limits",
            "download_bps": max(0, downKB) * 1000,
            "upload_bps": max(0, upKB) * 1000,
        ]])
    }

    func reveal(_ torrent: Torrent) {
        let folder = torrent.outputFolder
        let file = (folder as NSString).appendingPathComponent(torrent.name ?? "")
        if torrent.name != nil, FileManager.default.fileExists(atPath: file) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder)
        }
    }

    func copyMagnet(_ torrents: [Torrent]) {
        guard !torrents.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(torrents.map(\.magnetLink).joined(separator: "\n"), forType: .string)
    }
}
