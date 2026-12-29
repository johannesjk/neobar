import Darwin
import Foundation

/// The Claude project a chat belongs to. Claude Code notes it once, near the start of the transcript,
/// where it describes the chat's surroundings. Only the name and the id are taken from there.
struct ProjectLabel: Equatable {
    var name: String
    var id: String

    private static let mark = Data(#"Where you are\n\nProject: \""#.utf8)
    private static let middle = Data(#"\" (id: `"#.utf8)
    /// Seen at about 215 KB.
    private static let searchLimit = 1024 * 1024
    private static let longest = 600

    enum Result { case found(ProjectLabel), none, tooEarly }

    /// `tooEarly` while the transcript is still so short that the note may follow.
    static func search(_ url: URL) -> Result {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return .tooEarly }
        defer { close(descriptor) }
        var data = Data(count: searchLimit)
        let count = data.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
        guard count > 0 else { return .tooEarly }
        if let label = find(in: data.prefix(count)) { return .found(label) }
        return count == searchLimit ? .none : .tooEarly
    }

    static func find(in data: Data) -> ProjectLabel? {
        guard let start = data.range(of: mark) else { return nil }
        let rest = data[start.upperBound...].prefix(longest)
        guard let split = rest.range(of: middle),
              let end = rest[split.upperBound...].firstIndex(of: UInt8(ascii: "`")),
              let id = String(data: rest[split.upperBound..<end], encoding: .utf8),
              id.hasPrefix("chan_"), id.utf8.allSatisfy({ isWord($0) }) else { return nil }
        // The name is text inside a JSON string.
        let quoted = Data("\"".utf8) + rest[rest.startIndex..<split.lowerBound] + Data("\"".utf8)
        guard let name = ChatTitle.clean(try? JSONDecoder().decode(String.self, from: quoted)) else { return nil }
        return ProjectLabel(name: name, id: id)
    }

    private static func isWord(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
    }
}
