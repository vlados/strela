import SwiftUI

struct InspectorView: View {
    @Bindable var store: Store
    @State private var tab = Tab.general

    enum Tab: String, CaseIterable, Identifiable {
        case general = "Общи"
        case files = "Файлове"
        case peers = "Пиъри"
        var id: String { rawValue }
    }

    var body: some View {
        if let torrent = store.selectedTorrent {
            VStack(spacing: 0) {
                header(torrent)
                Picker("Раздел", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                Divider()
                Group {
                    switch tab {
                    case .general: GeneralTab(store: store, torrent: torrent)
                    case .files: FilesTab(store: store, torrent: torrent)
                    case .peers: PeersTab(peers: store.peers)
                    }
                }
                // Keeps the header pinned to the top even when a tab shows an empty state.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .task(id: torrent.id) { await store.refreshInspector() }
        } else {
            ContentUnavailableView {
                Label(
                    store.selection.count > 1 ? "Избрани са \(Fmt.torrents(store.selection.count))" : "Няма избран торент",
                    systemImage: "sidebar.trailing"
                )
            } description: {
                Text("Избери един торент, за да видиш детайли, файлове и пиъри.")
            }
        }
    }

    private func header(_ torrent: Torrent) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: torrent.status.symbol)
                .font(.title2.weight(.semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(torrent.status.color)
                .frame(width: 42, height: 42)
                .background(torrent.status.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(torrent.displayName)
                    .font(.title3.weight(.semibold))
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .help(torrent.displayName)
                Text("\(torrent.status.label) · \(Fmt.percent(torrent.fraction))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }
}

private struct GeneralTab: View {
    let store: Store
    let torrent: Torrent

    var body: some View {
        Form {
            if let error = torrent.error {
                Section("Грешка") {
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                }
            }
            Section("Напредък") {
                LabeledContent("Изтеглени", value: "\(Fmt.bytes(torrent.progressBytes)) от \(Fmt.bytes(torrent.totalBytes))")
                LabeledContent("Качени", value: Fmt.bytes(torrent.uploadedBytes))
                LabeledContent("Съотношение", value: Fmt.ratio(torrent.ratio))
                if let eta = torrent.etaSecs {
                    LabeledContent("Оставащо време", value: Fmt.eta(eta))
                }
            }
            Section("Връзка") {
                LabeledContent("Изтегляне", value: Fmt.speed(torrent.downBps))
                LabeledContent("Качване", value: Fmt.speed(torrent.upBps))
                LabeledContent("Пиъри", value: "\(torrent.peersLive) свързани · \(torrent.peersSeen) открити")
            }
            Section("Торент") {
                LabeledContent("Папка") {
                    HStack(spacing: 6) {
                        Text(Fmt.abbreviatedPath(torrent.outputFolder))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(torrent.outputFolder)
                        Button {
                            store.reveal(torrent)
                        } label: {
                            Image(systemName: "arrow.right.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Покажи във Finder")
                        .accessibilityLabel("Покажи във Finder")
                    }
                }
                if let pieces = store.details?.totalPieces, pieces > 0 {
                    LabeledContent("Парчета", value: "\(pieces)")
                }
                LabeledContent("Хеш на торента") {
                    Text(torrent.infoHash)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Button("Копирай magnet връзка") { store.copyMagnet([torrent]) }
            }
        }
        .formStyle(.grouped)
        .monospacedDigit()
    }
}

private struct FilesTab: View {
    let store: Store
    let torrent: Torrent

    var body: some View {
        if let files = store.details?.files, !files.isEmpty {
            let progress = store.details?.fileProgress ?? []
            List {
                ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                    Toggle(isOn: binding(index: index, files: files)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Text(caption(file: file, done: index < progress.count ? progress[index] : 0))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.inset)
        } else {
            ContentUnavailableView("Няма данни за файловете", systemImage: "doc.on.doc",
                                   description: Text("Списъкът ще се появи след получаване на метаданните."))
        }
    }

    private func caption(file: TorrentFile, done: Int64) -> String {
        let fraction = file.length > 0 ? Double(done) / Double(file.length) : 1
        return "\(Fmt.bytes(file.length)) · \(file.included ? Fmt.percent(fraction) : "пропуснат")"
    }

    private func binding(index: Int, files: [TorrentFile]) -> Binding<Bool> {
        Binding(
            get: { files[index].included },
            set: { include in
                var included = Set(files.indices.filter { files[$0].included })
                if include { included.insert(index) } else { included.remove(index) }
                // The engine needs at least one file to keep the torrent meaningful.
                guard !included.isEmpty else { return }
                store.setFiles(id: torrent.id, included: included.sorted())
            }
        )
    }
}

private struct PeersTab: View {
    let peers: [Peer]

    var body: some View {
        if peers.isEmpty {
            ContentUnavailableView("Няма свързани пиъри", systemImage: "person.2.slash",
                                   description: Text("Тук ще виждаш с кого обменяш данни за този торент."))
        } else {
            // Not a List: peers join, leave and overtake each other between two polls, and
            // on macOS a List (NSTableView) can log a reentrancy warning for such mixed updates.
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(peers) { peer in
                        PeerRow(peer: peer)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                        Divider().padding(.leading, 14)
                    }
                }
            }
        }
    }
}

private struct PeerRow: View {
    let peer: Peer

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.addr)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text([peer.client, peer.kind?.uppercased()].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Label(Fmt.bytes(peer.fetchedBytes), systemImage: "arrow.down")
                    .accessibilityLabel("Изтеглени")
                    .accessibilityValue(Fmt.bytes(peer.fetchedBytes))
                Label(Fmt.bytes(peer.uploadedBytes), systemImage: "arrow.up")
                    .accessibilityLabel("Качени")
                    .accessibilityValue(Fmt.bytes(peer.uploadedBytes))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .labelStyle(TightLabelStyle())
        }
        .accessibilityElement(children: .combine)
    }
}
