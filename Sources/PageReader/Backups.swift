import AppKit
import Observation
import PageText
import SwiftUI
import UniformTypeIdentifiers

/// Keeps a copy of the library in a folder the reader chose once: at the start, and every half hour
/// while the app is open. So that notes outlive this Mac, the folder is best on another disk.
@MainActor @Observable
final class Backups {
    enum State: Equatable {
        case off
        /// `saved` is when the file was written, `checked` when it was last known to have everything:
        /// a library that did not change is not written again.
        case on(saved: Date?, checked: Date?)
        /// The disk is not connected, most likely.
        case folderMissing
        case failed(String)
    }

    private(set) var state = State.off
    private(set) var folder: URL?
    @ObservationIgnored private weak var library: Library?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The changes that the newest backup has.
    @ObservationIgnored private var saved: Int?

    /// Beside the library and not in it: it is about this Mac, and must not come back with a backup.
    private struct Choice: Codable { var folder: String? }
    private var choice: URL? { library.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent().appendingPathComponent("backup.json") } }

    func start(_ library: Library) {
        self.library = library
        folder = choice.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Choice.self, from: $0) }?.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        repeatFromNow()
    }

    func use(_ folder: URL?) {
        do {
            if let choice { try JSONEncoder().encode(Choice(folder: folder?.path)).write(to: choice, options: .atomic) }
        } catch { return state = .failed(error.localizedDescription) }
        self.folder = folder
        repeatFromNow()
    }

    /// Another library is in its place now.
    func forget() {
        saved = nil
        repeatFromNow()
    }

    private func repeatFromNow() {
        task?.cancel()
        guard folder != nil else { return state = .off }
        state = .on(saved: nil, checked: nil)
        saved = nil
        task = Task {
            while !Task.isCancelled {
                await backUp()
                try? await Task.sleep(for: .seconds(30 * 60))
            }
        }
    }

    private func backUp() async {
        guard let library, let folder else { return }
        let path = library.path, changes = library.changes, now = Date(), file = folder.appendingPathComponent(Library.automaticName(now)), isSaved = saved == changes
        // Away from the window, which a slow or sleeping disk would hold up.
        let result = await Task.detached { () -> State in
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return .folderMissing }
            do {
                if !isSaved || !FileManager.default.fileExists(atPath: file.path) { try Library.backUp(path, into: folder, on: now) }
                return .on(saved: try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, checked: now)
            } catch { return .failed(error.localizedDescription) }
        }.value
        if Task.isCancelled { return }
        state = result
        if case .on = result { saved = changes }
    }

    // MARK: Asking the reader

    func chooseFolder() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
        panel.message = "本棚を毎日自動で保存するフォルダを選んでください。別のディスクや iCloud Drive だと、この Mac が壊れても残ります。"
        panel.prompt = "ここに保存"
        if panel.runModal() == .OK, let url = panel.url { use(url) }
    }

    func exportNow() -> String? {
        guard let library else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "page-reader-" + Library.automaticName(.now).dropFirst("page-reader-auto-".count)
        panel.allowedContentTypes = [UTType(filenameExtension: "db") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { try Library.export(library.path, to: url) } catch { return "バックアップを書き出せませんでした。\(error.localizedDescription)" }
        return nil
    }

    func chooseBackup() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "db") ?? .data]
        panel.message = "戻すバックアップを選んでください。PDF Reader のバックアップも選べます。"
        panel.directoryURL = folder
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// One line below the shelf: whether the library is kept safe. The rest is in the menu.
struct BackupBar: View {
    let reader: Reader
    private var backups: Backups { reader.backups }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol.name).foregroundStyle(symbol.color).frame(width: 16)
            if backups.folder == nil {
                Button("自動バックアップを始める…") { backups.chooseFolder() }.buttonStyle(.plain)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(2)
                    Text(backups.folder?.lastPathComponent ?? "").foregroundStyle(.secondary).lineLimit(1)
                }
                .help(backups.folder?.path ?? "")
            }
            Spacer(minLength: 0)
            Menu("バックアップ", systemImage: "ellipsis.circle") {
                Button(backups.folder == nil ? "自動バックアップの保存先を選ぶ…" : "自動バックアップの保存先を変える…") { backups.chooseFolder() }
                if backups.folder != nil { Button("自動バックアップをやめる") { backups.use(nil) } }
                Divider()
                Button("今すぐファイルに書き出す…") { if let problem = backups.exportNow() { reader.problem = problem } }
                Button("バックアップから戻す…") { if let url = backups.chooseBackup() { reader.look(at: url) } }
            }
            .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("バックアップの操作")
        }
        .font(.caption)
    }

    private var title: String {
        switch backups.state {
        case .off: ""
        case .on(_, let checked?): "自動バックアップ済み (\(when(checked)))"
        case .on: "バックアップしています…"
        case .folderMissing: "保存先が見つかりません。ディスクをつなぐと保存します"
        case .failed(let why): "保存できませんでした: \(why)"
        }
    }

    private var symbol: (name: String, color: Color) {
        switch backups.state {
        case .off: ("shield.slash", .secondary)
        case .on: ("checkmark.shield", .green)
        case .folderMissing: ("exclamationmark.shield", .orange)
        case .failed: ("exclamationmark.shield", .red)
        }
    }

    private func when(_ date: Date) -> String {
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
        return Calendar.current.isDateInToday(date) ? "今日 \(time)" : date.formatted(.dateTime.month(.defaultDigits).day()) + " \(time)"
    }
}
