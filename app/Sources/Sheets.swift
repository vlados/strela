import SwiftUI
import UniformTypeIdentifiers

struct AddTorrentSheet: View {
    @Bindable var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var source = ""
    @State private var folder = Prefs.downloadDir
    @State private var startNow = true
    @FocusState private var sourceFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Label("Добавяне на торент", systemImage: "tray.and.arrow.down")
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            Divider()
            Form {
                Section {
                    TextField("Източник", text: $source, prompt: Text("Magnet връзка, адрес или хеш на торент"), axis: .vertical)
                        .lineLimit(2...4)
                        .labelsHidden()
                        .focused($sourceFocused)
                    HStack {
                        Button("Избери .torrent файл…", systemImage: "doc", action: chooseFile)
                        Spacer()
                        Button("Постави", systemImage: "doc.on.clipboard", action: paste)
                    }
                } header: {
                    Text("Източник")
                }
                Section("Изтегляне") {
                    LabeledContent("Запази в") {
                        HStack(spacing: 8) {
                            Text(Fmt.abbreviatedPath(folder))
                                .lineLimit(1)
                                .truncationMode(.head)
                                .help(folder)
                            Button("Промени…", action: chooseFolder)
                        }
                    }
                    Toggle("Започни веднага", isOn: $startNow)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            Divider()
            HStack {
                Spacer()
                Button("Отказ", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Добави") {
                    store.add(source: source, folder: folder, paused: !startNow)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 510)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            source = store.addSheetSource
            if source.isEmpty, let clip = clipboardLink() { source = clip }
            sourceFocused = true
        }
    }

    /// Only offers the clipboard when it clearly holds a torrent link.
    private func clipboardLink() -> String? {
        guard let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let lower = text.lowercased()
        let isHash = text.count == 40 && text.allSatisfy(\.isHexDigit)
        return lower.hasPrefix("magnet:") || lower.hasSuffix(".torrent") && lower.hasPrefix("http") || isHash ? text : nil
    }

    private func paste() {
        if let text = NSPasteboard.general.string(forType: .string) {
            source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        if panel.runModal() == .OK, let url = panel.url { source = url.path }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: folder)
        panel.prompt = "Избери"
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}

struct SettingsView: View {
    let store: Store

    @AppStorage(Prefs.Key.downloadDir) private var downloadDir = Prefs.defaultDownloadDir
    @AppStorage(Prefs.Key.listenPort) private var listenPort = 51413
    @AppStorage(Prefs.Key.enableDHT) private var enableDHT = true
    @AppStorage(Prefs.Key.enableUPnP) private var enableUPnP = true
    @AppStorage(Prefs.Key.enableLSD) private var enableLSD = true
    @AppStorage(Prefs.Key.enableUTP) private var enableUTP = false
    @AppStorage(Prefs.Key.downLimitKB) private var downKB = 0
    @AppStorage(Prefs.Key.upLimitKB) private var upKB = 0
    @AppStorage(Prefs.Key.offerCrashReports) private var offerCrashReports = true
    @AppStorage(Prefs.Key.sendCrashReports) private var sendCrashReports = false

    @State private var torrentHandler: String?
    @State private var magnetHandler: String?
    @State private var isDefaultApp = false
    @State private var defaultAppError: String?

    var body: some View {
        Form {
            Section {
                LabeledContent(".torrent файлове", value: torrentHandler ?? "Няма")
                LabeledContent("Magnet връзки", value: magnetHandler ?? "Няма")
                Button("Направи Strela приложение по подразбиране", action: makeDefaultApp)
                    .disabled(isDefaultApp)
            } header: {
                Text("Отваряне по подразбиране")
            } footer: {
                if let defaultAppError {
                    Text(defaultAppError).foregroundStyle(.red)
                } else if isDefaultApp {
                    Text("Strela отваря .torrent файловете и magnet връзките.")
                } else {
                    Text("Показано е приложението, което ги отваря в момента.")
                }
            }
            Section("Изтегляния") {
                LabeledContent("Папка по подразбиране") {
                    HStack(spacing: 8) {
                        Text(Fmt.abbreviatedPath(downloadDir))
                            .lineLimit(1)
                            .truncationMode(.head)
                        Button("Промени…", action: chooseFolder)
                    }
                }
            }
            Section {
                TextField("Изтегляне (kB/s)", value: $downKB, format: .number)
                TextField("Качване (kB/s)", value: $upKB, format: .number)
            } header: {
                Text("Ограничения на скоростта")
            } footer: {
                Text("0 означава без ограничение. Прилага се веднага.")
            }
            Section {
                TextField("Порт за входящи връзки", value: $listenPort, format: .number.grouping(.never))
                Toggle("DHT (откриване на пиъри без тракер)", isOn: $enableDHT)
                Toggle("UPnP пренасочване на порта", isOn: $enableUPnP)
                Toggle("Откриване в локалната мрежа (LSD)", isOn: $enableLSD)
                Toggle("uTP (експериментално)", isOn: $enableUTP)
            } header: {
                Text("Мрежа")
            } footer: {
                Text("Промените в папката и мрежата влизат в сила след рестартиране на Strela.")
            }
            Section {
                if CrashSender.isAvailable {
                    Toggle("Изпращай доклади за сривове", isOn: Binding(
                        get: { sendCrashReports },
                        set: { CrashSender.setAllowed($0) }
                    ))
                }
                if !CrashSender.isAvailable || !sendCrashReports {
                    Toggle("Предлагай доклад в GitHub след срив", isOn: $offerCrashReports)
                }
            } footer: {
                if CrashSender.isAvailable && sendCrashReports {
                    Text("След срив докладът отива при разработчика през Sentry, без торенти, файлове и папки.")
                } else {
                    Text("Нищо не се изпраща само: докладът се отваря в браузъра и го публикуваш ти.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: refreshDefaultApp)
        // The choice can also be changed in Finder while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshDefaultApp()
        }
        .onChange(of: downKB) { store.setLimits(downKB: downKB, upKB: upKB) }
        .onChange(of: upKB) { store.setLimits(downKB: downKB, upKB: upKB) }
        .onChange(of: listenPort) {
            // 0 lets the system pick; anything else must be a valid unprivileged port.
            if listenPort != 0, !(1024...65535).contains(listenPort) { listenPort = 51413 }
        }
    }

    private func refreshDefaultApp() {
        torrentHandler = DefaultApp.handlerName(for: .torrentFiles)
        magnetHandler = DefaultApp.handlerName(for: .magnetLinks)
        isDefaultApp = DefaultApp.isStrelaEverywhere
    }

    private func makeDefaultApp() {
        defaultAppError = nil
        Task {
            do {
                try await DefaultApp.claim()
            } catch {
                defaultAppError = error.localizedDescription
            }
            refreshDefaultApp()
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: downloadDir)
        panel.prompt = "Избери"
        if panel.runModal() == .OK, let url = panel.url { downloadDir = url.path }
    }
}
