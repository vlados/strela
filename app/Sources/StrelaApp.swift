import SwiftUI

@main
struct StrelaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store.shared

    init() {
        CrashSender.startIfAllowed()
    }

    var body: some Scene {
        Window("Strela", id: "main") {
            ContentView(store: store)
                .frame(minWidth: 780, minHeight: 460)
                .onAppear { store.start() }
        }
        .defaultSize(width: 1080, height: 660)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Добави торент…") { store.presentAddSheet() }
                    .keyboardShortcut("n")
                Button("Отвори .torrent файл…") { store.openTorrentFile() }
                    .keyboardShortcut("o")
                Divider()
                Button("Създай торент…") { store.createTorrent() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu("Торент") {
                Button(store.selectionIsPaused ? "Продължи" : "Пауза") { store.toggleSelection() }
                    .keyboardShortcut("p")
                    .disabled(store.selection.isEmpty)
                Button("Покажи във Finder") {
                    if let torrent = store.selectedTorrents.first { store.reveal(torrent) }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(store.selection.isEmpty)
                Button("Копирай magnet връзка") { store.copyMagnet(store.selectedTorrents) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(store.selection.isEmpty)
                Button("Премахни…") { store.requestRemoval(store.selection) }
                    .keyboardShortcut(.delete)
                    .disabled(store.selection.isEmpty)
                Divider()
                Button("Пауза на всички") { store.pause(Set(store.torrents.map(\.id))) }
                Button("Продължи всички") { store.resume(Set(store.torrents.map(\.id))) }
                Divider()
                Toggle("Детайли", isOn: $store.showInspector)
                    .keyboardShortcut("i")
            }
        }

        Settings {
            SettingsView(store: store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// .torrent files from Finder and magnet: links from the browser land here.
    func application(_ application: NSApplication, open urls: [URL]) {
        Store.shared.handle(urls: urls)
    }

    /// Torrents keep running when the window is closed; the Dock icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Gives the engine a moment to flush its session state to disk.
    func applicationWillTerminate(_ notification: Notification) {
        Engine.callBlocking(["cmd": "shutdown"])
    }
}
