import Darwin
import Foundation

/// A chat's title as its transcript records it. The one the user gave wins over Claude's.
struct ChatTitle: Equatable {
    private var given: String?
    private var generated: String?

    var text: String? { given ?? generated }

    mutating func merge(_ newer: ChatTitle) {
        given = newer.given ?? given
        generated = newer.generated ?? generated
    }

    private struct Record: Decodable {
        var type: String?
        var aiTitle: String?
        var customTitle: String?
    }

    private static let marks = [Data(#""type":"custom-title""#.utf8), Data(#""type":"ai-title""#.utf8)]
    private static let maximumLine = 8 * 1024

    /// True when the line is a title record.
    mutating func note(_ line: Data) -> Bool {
        // Title records are short; most other lines need no search at all.
        guard line.count <= Self.maximumLine,
              Self.marks.contains(where: { line.range(of: $0) != nil }),
              let record = try? JSONDecoder().decode(Record.self, from: line) else { return false }
        switch record.type {
        case "custom-title": given = Self.clean(record.customTitle)
        case "ai-title": generated = Self.clean(record.aiTitle) ?? generated
        default: return false
        }
        return true
    }

    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(120))
    }

    // MARK: First look

    private static let chunk = 256 * 1024
    /// Claude Code repeats the title as a transcript grows; the widest gap seen was 1.4 MB.
    private static let searchLimit = 2 * 1024 * 1024

    /// Reads backwards from the end until a chunk holds a title, 2 MB at most.
    static func search(_ url: URL) -> ChatTitle {
        var found = ChatTitle()
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return found }
        defer { close(descriptor) }
        var end = lseek(descriptor, 0, SEEK_END)
        let limit = max(0, end - off_t(searchLimit))
        /// Start of a line whose beginning lies in the chunk before; only a short one can be a title.
        var carry = Data()
        while end > limit, found.text == nil {
            let start = max(limit, end - off_t(chunk))
            var data = Data(count: Int(end - start))
            let count = data.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, start) }
            guard count == data.count else { break }
            data.append(carry)
            for mark in marks {
                var upper = data.endIndex
                while let hit = data.range(of: mark, options: .backwards, in: data.startIndex..<upper) {
                    let before = data[..<hit.lowerBound].lastIndex(of: 0x0A)
                    let after = data[hit.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex
                    if before != nil || start == 0 {
                        let line = data[(before.map { $0 + 1 } ?? data.startIndex)..<after]
                        if found.note(Data(line)) { break }
                    }
                    upper = hit.lowerBound
                }
            }
            let first = data.firstIndex(of: 0x0A) ?? data.endIndex
            carry = first - data.startIndex <= maximumLine ? Data(data[..<first]) : Data()
            end = start
        }
        return found
    }
}
