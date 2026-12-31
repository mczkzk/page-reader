import PageText
@preconcurrency import ScreenCaptureKit
import Vision

/// The picture of the Kindle window, through macOS's own window chooser.
///
/// The reader picks the window in a chooser that macOS draws, and macOS then hands over that one
/// window. So the app never holds the "Screen Recording" permission, which would open every window
/// and the whole screen to it. That only works for a continuous stream: asking for single pictures
/// is refused without the permission even after a pick.
///
/// Only the newest picture is kept, in memory, and nothing is written to disk.
@MainActor
final class KindleWatch: NSObject {
    enum Problem: LocalizedError {
        case notKindle, notShown, notWatching
        case picker(String), capture(String)
        var errorDescription: String? {
            switch self {
            case .notKindle: "選ばれたのは Kindle のウィンドウではありません。何も読み取っていません。"
            case .notShown: "Kindle の画面が届いていません。最小化したり隠したりしている場合は、表示してからもう一度試してください。"
            case .notWatching: "Kindle のウィンドウが選ばれていません。"
            case .picker(let why): "ウィンドウの選択画面を開けませんでした: \(why)"
            case .capture(let why): "Kindle の画面を受け取れませんでした: \(why)"
            }
        }
    }

    /// Called when the window shows something else, most often another page.
    var onTurn: () -> Void = {}
    /// Called when the watching ends without the reader having stopped it here: Kindle was closed,
    /// or it was stopped from the menu bar.
    var onEnd: () -> Void = {}

    private struct Running {
        let stream: SCStream
        var picture: CVPixelBuffer?
        /// When the stream last gave any sign of life, with a new picture or without.
        var lastSign = Date()
        /// When the window was last in sight.
        var lastSeen = Date()
        var turns = Turns()
    }
    private var running: Running?
    /// How long the window may be out of sight before the watching ends by itself. A window that is
    /// gone ends it at once, but one that its app closed and only keeps hidden looks to macOS just
    /// like one put into the Dock (tried on macOS 27.3), so after a while it counts as closed.
    var patience: TimeInterval = 60
    private var guarding: Task<Void, Never>?
    private var answer: CheckedContinuation<SCContentFilter?, Error>?
    private var isObserving = false

    var isWatching: Bool { running != nil }

    /// Lets the reader pick the window and watches it. Gives its title, or `nil` when the chooser
    /// was closed.
    func pick() async throws -> String? {
        let picker = SCContentSharingPicker.shared
        if !isObserving {
            picker.add(self)
            isObserving = true
        }
        // Asked again while the chooser was open: the first request is over.
        reply(.success(nil))
        var settings = SCContentSharingPickerConfiguration()
        settings.allowedPickerModes = .singleWindow
        // The window watched is never swapped for another behind the app's back.
        settings.allowsChangingSelectedContent = false
        picker.defaultConfiguration = settings
        picker.isActive = true
        let picked: SCContentFilter? = try await withCheckedThrowingContinuation {
            answer = $0
            picker.present(using: .window)
        }
        guard let picked else { return nil }
        guard let window = Self.kindleWindow(in: picked) else {
            putChooserAway()
            throw Problem.notKindle
        }
        try await watch(picked)
        return window.title ?? ""
    }

    private func reply(_ result: Result<SCContentFilter?, Error>) {
        let waiting = answer
        answer = nil
        waiting?.resume(with: result)
    }

    /// The picked window if it is one window of Kindle, and `nil` for anything else.
    static func kindleWindow(in filter: SCContentFilter) -> SCWindow? {
        guard filter.style == .window, filter.includedWindows.count == 1, let window = filter.includedWindows.first,
              window.owningApplication?.bundleIdentifier == "com.amazon.Lassen" else { return nil }
        return window
    }

    func watch(_ filter: SCContentFilter) async throws {
        end()
        let settings = SCStreamConfiguration()
        settings.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        settings.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        settings.showsCursor = false
        // As `Sketch` expects it.
        settings.pixelFormat = kCVPixelFormatType_32BGRA
        // Twice a second at most: a page of a book does not change faster than it is read.
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 2)
        let stream = SCStream(filter: filter, configuration: settings, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "kindle-window"))
            running = Running(stream: stream)
            try await stream.startCapture()
            guarding = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, let running = self.running, running.stream === stream else { return }
                    if Date().timeIntervalSince(running.lastSeen) > self.patience { return self.ended(stream) }
                }
            }
        } catch {
            if running?.stream === stream { running = nil }
            putChooserAway()
            throw Problem.capture(error.localizedDescription)
        }
    }

    /// Stops watching, and forgets a chooser still open: a pick made in it later is ignored.
    func stop() {
        end()
        reply(.success(nil))
        putChooserAway()
    }

    private func end() {
        let stream = running?.stream
        running = nil
        guarding?.cancel()
        // Stopping one that has already stopped only reports an error.
        stream?.stopCapture { _ in }
    }

    /// Left active, macOS would go on offering the chooser for this app in the menu bar.
    private func putChooserAway() { if isObserving { SCContentSharingPicker.shared.isActive = false } }

    private func received(_ picture: CVPixelBuffer?, _ sketch: Sketch?, isInSight: Bool, from stream: SCStream) {
        // A stream just replaced or stopped may still deliver what it had under way.
        guard running?.stream === stream else { return }
        running!.lastSign = Date()
        if isInSight { running!.lastSeen = Date() }
        if let picture { running!.picture = picture }
        if running!.turns.next(sketch) { onTurn() }
    }

    /// The window was closed, or macOS ended the stream.
    private func ended(_ stream: SCStream) {
        guard running?.stream === stream else { return }
        end()
        putChooserAway()
        onEnd()
    }

    /// Reads what the window shows now.
    func read() async throws -> SeenPage {
        for _ in 0..<20 {
            guard let running else { throw Problem.notWatching }
            // While a window is in sight, word of it comes about every half second even if nothing
            // changes (measured). After longer silence, the last picture may be an old one.
            if Date().timeIntervalSince(running.lastSign) > 3 { throw Problem.notShown }
            if let picture = running.picture { return try await words(in: picture) }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Problem.notShown
    }
}

extension KindleWatch: SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    // macOS calls these on threads of its own.
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { self.reply(.success(nil)) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        DispatchQueue.main.async { self.reply(.success(filter)) }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { self.reply(.failure(Problem.picker(error.localizedDescription))) }
    }
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        // Only read from here on, by whoever has it.
        nonisolated(unsafe) let picture = sample.imageBuffer
        let sketch = picture.flatMap(sketch(of:))
        let status = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first?[.status] as? Int
        let isInSight = status != SCFrameStatus.suspended.rawValue && status != SCFrameStatus.stopped.rawValue
        DispatchQueue.main.async { self.received(picture, sketch, isInSight: isInSight, from: stream) }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.ended(stream) }
    }
    // The watched window was closed. Not every macOS says so: see `patience`.
    nonisolated func streamDidBecomeInactive(_ stream: SCStream) {
        DispatchQueue.main.async { self.ended(stream) }
    }
}

private func sketch(of picture: CVPixelBuffer) -> Sketch? {
    guard CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
    guard let start = CVPixelBufferGetBaseAddress(picture) else { return nil }
    let height = CVPixelBufferGetHeight(picture), stride = CVPixelBufferGetBytesPerRow(picture)
    return Sketch(UnsafeRawBufferPointer(start: start, count: stride * height), width: CVPixelBufferGetWidth(picture), height: height, stride: stride)
}

/// Read on this Mac. Takes a few tenths of a second, but about half a minute the very first time
/// after the app is installed or updated, while macOS prepares for it.
private func words(in picture: CVPixelBuffer) async throws -> SeenPage {
    try await Task.detached(priority: .userInitiated) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cvPixelBuffer: picture).perform([request])
        let width = Double(CVPixelBufferGetWidth(picture)), height = Double(CVPixelBufferGetHeight(picture))
        return SeenPage(width: width, lines: (request.results ?? []).compactMap { line in
            guard let text = line.topCandidates(1).first?.string else { return nil }
            // In shares of the picture, from its bottom left.
            let box = line.boundingBox
            return SeenLine(text: text, left: box.minX * width, top: (1 - box.maxY) * height, width: box.width * width, height: box.height * height)
        })
    }.value
}
