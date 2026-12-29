import Darwin
import Foundation

/// Follows the end of one busy session's transcript and keeps only three facts:
/// is a tool running, did the turn end on an API error, and the chat's title.
///
/// Reads newly appended bytes only. Texts, tool inputs and results are neither decoded nor kept.
final class TranscriptTail {
    private(set) var isToolRunning = false
    private(set) var title = ChatTitle()
    private var hasFailed = false

    private static let initialWindow = 64 * 1024
    private static let maximumRead = 512 * 1024
    private static let coalescing: DispatchTimeInterval = .seconds(1)
    private static let leeway: DispatchTimeInterval = .milliseconds(300)

    private let descriptor: Int32
    private let queue: DispatchQueue
    private let source: DispatchSourceFileSystemObject
    private let onChange: () -> Void
    private var offset: off_t
    private var partial = Data()
    private var skipsToNewline: Bool
    private var openTools = Set<String>()
    /// One shot, set while a read is due.
    private var pendingRead: DispatchSourceTimer?
    private var isStopped = false

    init?(url: URL, queue: DispatchQueue, onChange: @escaping () -> Void) {
        descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        self.queue = queue
        self.onChange = onChange
        let size = lseek(descriptor, 0, SEEK_END)
        offset = max(0, size - off_t(Self.initialWindow))
        skipsToNewline = offset > 0
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.extend, .write], queue: queue)
        let descriptor = descriptor
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in self?.scheduleRead() }
        source.resume()
        read()
    }

    deinit { stop() }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        source.cancel()
        pendingRead?.cancel(); pendingRead = nil
    }

    /// Reads what is left when the turn ends; true when an API error ended it.
    func finish() -> Bool {
        if !isStopped { read() }
        return hasFailed
    }

    /// One read per second at most, however many lines arrive.
    private func scheduleRead() {
        guard pendingRead == nil, !isStopped else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.coalescing, leeway: Self.leeway)
        timer.setEventHandler { [weak self] in
            guard let self, !self.isStopped else { return }
            self.pendingRead?.cancel(); self.pendingRead = nil
            let before = (self.isToolRunning, self.title)
            self.read()
            if (self.isToolRunning, self.title) != before { self.onChange() }
        }
        pendingRead = timer
        timer.resume()
    }

    private func read() {
        let size = lseek(descriptor, 0, SEEK_END)
        if size < offset { reset(to: size) }
        if size - offset > off_t(Self.maximumRead) { reset(to: size - off_t(Self.initialWindow)) }
        var remaining = Int(size - offset)
        guard remaining > 0 else { return }
        var chunk = Data(count: remaining)
        let count = chunk.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, remaining, offset) }
        guard count > 0 else { return }
        remaining = count
        offset += off_t(count)
        partial.append(chunk.prefix(count))

        while let newline = partial.firstIndex(of: 0x0A) {
            let line = partial[partial.startIndex..<newline]
            if skipsToNewline { skipsToNewline = false } else { note(line) }
            partial = partial[partial.index(after: newline)...]
        }
        if partial.count > Self.maximumRead {
            // One oversized record: drop it, resume at the next line.
            partial = Data()
            skipsToNewline = true
            openTools = []
        } else {
            partial = Data(partial)
        }
        isToolRunning = !openTools.isEmpty
    }

    private func reset(to position: off_t) {
        offset = max(0, position)
        partial = Data()
        skipsToNewline = offset > 0
        // Results may lie in the skipped part; "thinking" is the safe reading.
        openTools = []
    }

    // MARK: Records

    private struct Record: Decodable {
        struct Block: Decodable {
            var type: String?
            var id: String?
            var tool_use_id: String?
        }
        struct Message: Decodable {
            var blocks: [Block]
            enum CodingKeys: String, CodingKey { case content }
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                // A plain text content fails to decode as blocks and is ignored.
                blocks = (try? container.decode([Block].self, forKey: .content)) ?? []
            }
        }
        var type: String?
        var isSidechain: Bool?
        var isApiErrorMessage: Bool?
        var message: Message?
    }

    private static let errorMark = Data(#""isApiErrorMessage":true"#.utf8)
    private static let assistantMark = Data(#""type":"assistant""#.utf8)
    /// Inside texts the quotes are escaped, so these bytes only match real fields.
    private static let marks = [
        Data(#""type":"tool_use""#.utf8), Data(#""type":"user""#.utf8), errorMark,
    ]

    private func note(_ line: Data) {
        if title.note(line) { return }
        guard Self.marks.contains(where: { line.range(of: $0) != nil }) else {
            // An answer after an error: the turn went on.
            if hasFailed, line.range(of: Self.assistantMark) != nil { hasFailed = false }
            return
        }
        guard
              let record = try? JSONDecoder().decode(Record.self, from: line),
              record.isSidechain != true else { return }
        switch record.type {
        case "assistant":
            hasFailed = record.isApiErrorMessage == true
            for block in record.message?.blocks ?? [] where block.type == "tool_use" {
                if let id = block.id { openTools.insert(id) }
            }
        case "user":
            hasFailed = false
            let results = (record.message?.blocks ?? []).filter { $0.type == "tool_result" }
            // A new prompt means that nothing from the turn before is still running.
            if results.isEmpty { openTools = [] }
            for block in results { if let id = block.tool_use_id { openTools.remove(id) } }
        default:
            break
        }
    }
}
