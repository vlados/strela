import Charts
import SwiftUI

struct ContentView: View {
    @Bindable var store: Store

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 300)
        } detail: {
            TorrentListView(store: store)
                .inspector(isPresented: $store.showInspector) {
                    InspectorView(store: store)
                        .inspectorColumnWidth(min: 290, ideal: 330, max: 480)
                }
                .navigationTitle(store.filter.title)
                .navigationSubtitle(Fmt.torrents(store.visibleTorrents.count))
                .toolbar { toolbar }
        }
        .searchable(text: $store.search, placement: .toolbar, prompt: "Търсене")
        .sheet(isPresented: $store.showAddSheet) {
            AddTorrentSheet(store: store)
        }
        .alert("Възникна грешка", isPresented: errorBinding) {
            Button("Добре", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .alert("Да отваря ли Strela торентите по подразбиране?", isPresented: $store.showDefaultAppPrompt) {
            Button("Направи по подразбиране") { store.makeDefaultApp() }
            Button("Не сега", role: .cancel) {}
        } message: {
            Text("Така .torrent файловете и magnet връзките ще се отварят със Strela. Можеш да го промениш и по-късно от настройките.")
        }
        .alert("Strela се затвори неочаквано", isPresented: crashBinding, presenting: store.crashReport) { report in
            Button("Докладвай в GitHub…") { store.reportCrash(report) }
            Button("Не сега", role: .cancel) {}
        } message: { _ in
            Text("Ще се отвори браузърът с готов доклад, който преглеждаш и изпращаш ти. В него има версии, модел на компютъра и мястото на срива в кода, без торенти, файлове и папки. Докладът е публичен.")
        }
        .alert("Да изпраща ли Strela доклади за сривове?", isPresented: $store.showCrashConsent) {
            Button("Изпращай") { CrashSender.setAllowed(true) }
            Button("Не, благодаря", role: .cancel) { CrashSender.setAllowed(false) }
        } message: {
            Text("След срив Strela ще праща доклад до разработчика през Sentry. В него има версии, модел на компютъра, мястото на срива в кода и случаен номер на инсталацията, без торенти, файлове и папки. Можеш да го промениш от настройките.")
        }
        .confirmationDialog(
            removalTitle,
            isPresented: removalBinding,
            presenting: store.removal
        ) { request in
            Button("Премахни от списъка") { store.remove(request.ids, deleteFiles: false) }
            Button("Премахни и изтрий файловете", role: .destructive) {
                store.remove(request.ids, deleteFiles: true)
            }
            Button("Отказ", role: .cancel) {}
        } message: { _ in
            Text("Изтриването на файловете е необратимо.")
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.handle(urls: urls)
            return true
        }
        .onOpenURL { store.handle(urls: [$0]) }
    }

    private var removalTitle: String {
        let count = store.removal?.ids.count ?? 0
        return count == 1 ? "Премахване на торента?" : "Премахване на \(count) торента?"
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })
    }

    private var crashBinding: Binding<Bool> {
        Binding(get: { store.crashReport != nil }, set: { if !$0 { store.crashReport = nil } })
    }

    private var removalBinding: Binding<Bool> {
        Binding(get: { store.removal != nil }, set: { if !$0 { store.removal = nil } })
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                store.presentAddSheet()
            } label: {
                Label("Добави", systemImage: "plus")
            }
            .help("Добави торент")

            Button {
                store.toggleSelection()
            } label: {
                Label(
                    store.selectionIsPaused ? "Продължи" : "Пауза",
                    systemImage: store.selectionIsPaused ? "play.fill" : "pause.fill"
                )
            }
            .help(store.selectionIsPaused ? "Продължи избраните" : "Постави избраните на пауза")
            .disabled(store.selection.isEmpty)

            Button {
                store.requestRemoval(store.selection)
            } label: {
                Label("Премахни", systemImage: "trash")
            }
            .help("Премахни избраните")
            .disabled(store.selection.isEmpty)

            SpeedLimitMenu(store: store)

            Button {
                store.showInspector.toggle()
            } label: {
                Label("Детайли", systemImage: "sidebar.trailing")
            }
            .help("Покажи или скрий детайлите")
        }
    }
}

// MARK: - Speed limits

struct SpeedLimitMenu: View {
    @Bindable var store: Store
    @AppStorage(Prefs.Key.downLimitKB) private var downKB = 0
    @AppStorage(Prefs.Key.upLimitKB) private var upKB = 0

    private static let downPresets = [0, 500, 1000, 2000, 5000, 10000]
    private static let upPresets = [0, 50, 100, 500, 1000, 2000]

    var body: some View {
        Menu {
            Picker("Изтегляне", selection: Binding(get: { downKB }, set: { store.setLimits(downKB: $0, upKB: upKB) })) {
                ForEach(options(Self.downPresets, current: downKB), id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Качване", selection: Binding(get: { upKB }, set: { store.setLimits(downKB: downKB, upKB: $0) })) {
                ForEach(options(Self.upPresets, current: upKB), id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Ограничения", systemImage: downKB > 0 || upKB > 0 ? "gauge.with.dots.needle.33percent" : "gauge.with.dots.needle.67percent")
        }
        .help("Ограничения на скоростта")
        .accessibilityLabel("Ограничения на скоростта")
    }

    /// A custom value typed in Settings still needs a row so the picker shows a checkmark.
    private func options(_ presets: [Int], current: Int) -> [Int] {
        presets.contains(current) ? presets : (presets + [current]).sorted()
    }

    private func title(_ kb: Int) -> String {
        kb == 0 ? "Без ограничение" : Fmt.speed(Int64(kb) * 1000)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Bindable var store: Store

    var body: some View {
        List(selection: Binding<Filter?>(get: { store.filter }, set: { if let value = $0 { store.filter = value } })) {
            Section("Торенти") {
                ForEach(Filter.allCases) { filter in
                    Label(filter.title, systemImage: filter.symbol)
                        .badge(store.count(filter))
                        .tag(filter)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SpeedPanel(store: store)
        }
    }
}

struct SpeedPanel: View {
    let store: Store

    private var speedDomain: ClosedRange<Double> {
        let peak = store.history.reduce(0.0) { max($0, $1.down, $1.up) }
        return 0...max(65_536, peak * 1.15)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Мрежа")
                .font(.subheadline.weight(.semibold))
            speedRow("Изтегляне", symbol: "arrow.down", rate: store.session?.downBps ?? 0,
                     samples: \.down, color: .teal)
            speedRow("Качване", symbol: "arrow.up", rate: store.session?.upBps ?? 0,
                     samples: \.up, color: .blue)
            Divider()
            Text(statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding(10)
    }

    private func speedRow(_ title: String, symbol: String, rate: Int64,
                          samples: KeyPath<SpeedSample, Double>, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
            Text(Fmt.speed(rate))
                .font(.callout.monospacedDigit())
            Spacer(minLength: 4)
            Chart(store.history) { (sample: SpeedSample) in
                LineMark(x: .value("Време", sample.id),
                         y: .value("Скорост", sample[keyPath: samples]))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .interpolationMethod(.monotone)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: speedDomain)
            .frame(width: 44, height: 18)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Fmt.speed(rate))
        .help(title)
    }

    private var statusLine: String {
        switch store.phase {
        case .starting: return "Стартиране…"
        case .failed: return "Ядрото не е активно"
        case .running:
            guard let session = store.session else { return "Свързване…" }
            var parts = [Fmt.peers(session.peersLive)]
            if let nodes = session.dhtNodes { parts.append("DHT \(nodes)") }
            if let port = session.listenPort { parts.append("порт \(port)") }
            return parts.joined(separator: " · ")
        }
    }
}

struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

// MARK: - Torrent list

struct TorrentListView: View {
    @Bindable var store: Store
    @State private var keys = ListSelection()
    @FocusState private var focused: Bool

    var body: some View {
        let torrents = store.visibleTorrents
        let pending = store.visiblePending
        Group {
            if case .failed(let message) = store.phase {
                ContentUnavailableView {
                    Label("Ядрото не стартира", systemImage: "bolt.slash")
                } description: {
                    Text(message)
                }
            } else if store.torrents.isEmpty && store.pending.isEmpty {
                ContentUnavailableView {
                    Label("Няма торенти", systemImage: "tray.and.arrow.down")
                } description: {
                    Text("Плъзни .torrent файл в прозореца или добави magnet връзка.")
                } actions: {
                    Button("Добави торент…") { store.presentAddSheet() }
                        .buttonStyle(.borderedProminent)
                    Button("Отвори файл…") { store.openTorrentFile() }
                }
            } else if torrents.isEmpty && pending.isEmpty {
                if store.search.isEmpty {
                    ContentUnavailableView(
                        "Няма торенти в „\(store.filter.title)“",
                        systemImage: store.filter.symbol
                    )
                } else {
                    ContentUnavailableView("Няма резултати за „\(store.search)“",
                                           systemImage: "magnifyingglass",
                                           description: Text("Потърси торента с друга част от името му."))
                }
            } else {
                // Rows are drawn here rather than by a List: a List paints the selection
                // itself and turns the row's text white on it, which left the progress and
                // the time remaining hard to read on exactly the torrent being looked at.
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(pending) { item in
                                PendingRow(item: item) { store.cancel(item) }
                                    .padding(.horizontal, 10)
                            }
                            ForEach(torrents) { torrent in
                                TorrentRow(torrent: torrent, selected: store.selection.contains(torrent.id))
                                    .id(torrent.id)
                                    .onTapGesture { click(torrent, in: torrents) }
                                    // VoiceOver and other assistive clients press the row instead of clicking it.
                                    .accessibilityAction {
                                        focused = true
                                        update { $0.click(torrent.id, in: torrents.map(\.id), command: false, shift: false) }
                                    }
                                    .contextMenu {
                                        rowMenu(store.selection.contains(torrent.id) ? store.selection : [torrent.id])
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { store.selection = [] }
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focused)
                    // So the arrow keys and Select All work before the first click.
                    .onAppear { focused = true }
                    .onMoveCommand { direction in
                        let step = direction == .up ? -1 : direction == .down ? 1 : 0
                        guard step != 0 else { return }
                        let extend = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
                        update { $0.move(step, in: torrents.map(\.id), extend: extend) }
                        if let cursor = keys.cursor { proxy.scrollTo(cursor) }
                    }
                    .onExitCommand { store.selection = [] }
                    .onDeleteCommand { store.requestRemoval(store.selection) }
                    .onCommand(#selector(NSResponder.selectAll(_:))) {
                        store.selection = Set(torrents.map(\.id))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func click(_ torrent: Torrent, in torrents: [Torrent]) {
        focused = true
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        update {
            $0.click(torrent.id, in: torrents.map(\.id),
                     command: flags.contains(.command), shift: flags.contains(.shift))
        }
        if event?.clickCount == 2, flags.isDisjoint(with: [.command, .shift]) { store.reveal(torrent) }
    }

    /// The store owns the selection (menus and new torrents change it too), so the
    /// click rules always start from what is selected right now.
    private func update(_ change: (inout ListSelection) -> Void) {
        keys.selected = store.selection
        change(&keys)
        store.selection = keys.selected
    }

    @ViewBuilder
    private func rowMenu(_ ids: Set<Int>) -> some View {
        let selected = store.torrents.filter { ids.contains($0.id) }
        if !selected.isEmpty {
            if selected.contains(where: { $0.state == "paused" }) {
                Button("Продължи", systemImage: "play") { store.resume(ids) }
            }
            if selected.contains(where: { $0.state != "paused" }) {
                Button("Пауза", systemImage: "pause") { store.pause(ids) }
            }
            Divider()
            if let first = selected.first, selected.count == 1 {
                Button("Покажи във Finder", systemImage: "folder") { store.reveal(first) }
            }
            Button("Копирай magnet връзка", systemImage: "link") { store.copyMagnet(selected) }
            Divider()
            Button("Премахни…", systemImage: "trash", role: .destructive) { store.requestRemoval(ids) }
        }
    }
}

struct TorrentRow: View {
    let torrent: Torrent
    let selected: Bool
    @State private var hovered = false

    var body: some View {
        let status = torrent.status
        HStack(spacing: 12) {
            Image(systemName: status.symbol)
                .font(.title3.weight(.semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(status.color)
                .frame(width: 34, height: 34)
                .background(status.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 5) {
                Text(torrent.displayName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(torrent.displayName)
                ProgressBar(fraction: torrent.fraction, tint: status.color)
                Text(subtitle)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(status == .error ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .help(subtitle)
            }

            // The two things looked for first: how far along it is and how long is left.
            VStack(alignment: .trailing, spacing: 3) {
                Text(Fmt.percent(torrent.fraction))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(status == .paused ? .secondary : .primary)
                Text(remaining)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(status == .error ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: 92, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(background, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(torrent.displayName)
        .accessibilityValue([status.label, Fmt.percent(torrent.fraction), remaining, subtitle].joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// The selection is a tint, not a solid fill, so the row keeps its own colours on it.
    private var background: AnyShapeStyle {
        if selected { return AnyShapeStyle(Color.accentColor.opacity(0.16)) }
        return hovered ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear)
    }

    /// Under the percentage: the time left while downloading, otherwise the state in a word.
    private var remaining: String {
        switch torrent.status {
        case .downloading:
            if let eta = torrent.etaSecs { return "още \(Fmt.eta(eta))" }
            return torrent.peersLive == 0 ? "чака пиъри" : "изчислява се…"
        case .checking: return "проверка"
        case .paused: return "на пауза"
        case .seeding: return "споделя се"
        case .completed: return "завършен"
        case .error: return "грешка"
        }
    }

    private var subtitle: String {
        let done = Fmt.bytes(torrent.progressBytes)
        let total = Fmt.bytes(torrent.totalBytes)
        let up = torrent.upBps > 0 ? "↑ \(Fmt.speed(torrent.upBps))" : nil
        let uploaded = torrent.uploadedBytes > 0 ? "качени \(Fmt.bytes(torrent.uploadedBytes))" : nil
        let parts: [String?]
        switch torrent.status {
        case .error:
            return torrent.error ?? "Неизвестна грешка"
        case .checking:
            return "Проверка на данните…"
        case .downloading:
            parts = ["\(done) от \(total)", "↓ \(Fmt.speed(torrent.downBps))", up, Fmt.peers(torrent.peersLive)]
        case .seeding:
            parts = [total, up, uploaded, Fmt.peers(torrent.peersLive)]
        case .paused:
            parts = ["\(done) от \(total)"]
        case .completed:
            parts = [total, uploaded]
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

/// Drawn instead of `ProgressView(value:)`: AppKit's progress indicator posts an accessibility
/// notification from inside a SwiftUI update, and with an assistive client attached (VoiceOver,
/// UI automation) that re-enters the view graph and hangs the app while a listed torrent downloads.
struct ProgressBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        let value = min(1, max(0, fraction))
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if value > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(proxy.size.height, proxy.size.width * value))
                }
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

struct PendingRow: View {
    let item: PendingAdd
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if item.cancellable {
                Button("Отказ", action: cancel)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 9)
    }
}

extension TorrentStatus {
    var color: Color {
        switch self {
        case .checking: return .orange
        case .downloading: return .accentColor
        case .seeding: return .green
        case .paused: return .gray
        case .completed: return .green
        case .error: return .red
        }
    }
}
