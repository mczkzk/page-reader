import AppKit
import PageText

/// `CHECK="backup <book> <page> <picture>"`: automatic backups, and going back to one.
extension SelfCheck {
    static func checkBackups(_ reader: Reader, _ window: NSWindow, _ book: Library.Book, _ path: String) async {
        let hand = Hand(window: window), backups = reader.backups, files = FileManager.default
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("backups")
        func isDone() -> Bool { if case .on(_?, _?) = backups.state { true } else { false } }
        func until(_ isTrue: () -> Bool) async -> Bool {
            for _ in 0..<200 { if isTrue() { return true }; await hand.wait(50) }
            return false
        }
        reader.side = .books
        hand.check("off until a folder is chosen", backups.state == .off)
        backups.use(folder)
        hand.check("a folder that is not there is told", await until { backups.state == .folderMissing }, backups.state)
        try! files.createDirectory(at: folder, withIntermediateDirectories: true)
        let start = Date()
        backups.use(folder)
        hand.check("the library is backed up", await until(isDone), backups.state)
        let file = folder.appendingPathComponent(Library.automaticName(.now))
        print(String(format: "   in %.2f s, %d KB", Date().timeIntervalSince(start), ((try? files.attributesOfItem(atPath: file.path)[.size]) as? Int ?? 0) / 1024))
        await picture(of: window, to: path)

        let count = reader.books.count
        reader.remove(book)
        hand.check("the book is gone", reader.books.count == count - 1 && reader.document == nil)
        reader.look(at: file)
        await hand.wait(500)
        hand.check("the reader is asked first", reader.incoming?.books == count && reader.books.count == count - 1 && window.attachedSheet != nil, reader.problem ?? "")
        print("   last read:", reader.incoming?.lastRead?.description ?? "never", "marks:", reader.incoming?.marks ?? -1)
        await picture(of: window, to: path.replacingOccurrences(of: ".png", with: "-question.png"))
        if let incoming = reader.incoming {
            reader.incoming = nil
            reader.restore(incoming)
        }
        await hand.wait(800)
        hand.check("the book is back and open", reader.books.count == count && reader.book?.id == book.id && reader.document != nil, reader.problem ?? "")
        hand.check("the library before is kept", reader.replaced.map { files.fileExists(atPath: $0.path) } == true)
        reader.replaced = nil
        hand.check("and a new backup is made", await until(isDone), backups.state)
        let left = (try? files.contentsOfDirectory(atPath: URL(fileURLWithPath: path).deletingLastPathComponent().path).filter { $0.contains("restoring") }) ?? []
        hand.check("nothing half done is left", left.isEmpty, left)
        backups.use(nil)
        hand.check("it can be ended", backups.state == .off)
    }
}
