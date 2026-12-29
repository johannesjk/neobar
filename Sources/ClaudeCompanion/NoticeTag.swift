import AppKit
import Shared

/// The project a notice is about: its colour on the pot, its name beside the figure.
struct NoticeTag: Equatable {
    var project: String
    var colorIndex: Int

    init(_ notice: ClaudeNotice) {
        project = notice.project.trimmingCharacters(in: .whitespacesAndNewlines)
        colorIndex = notice.colorIndex
    }

    var color: CGColor { ProjectColor.color(colorIndex).cgColor }

    /// "Web-Shop" is Web, Shop; "NeoBar" is Neo, Bar.
    static func words(_ name: String) -> [String] {
        var words = [""], previous: Character = " "
        for c in name {
            if !c.isLetter && !c.isNumber {
                words.append("")
            } else {
                if c.isUppercase && previous.isLowercase { words.append("") }
                words[words.count - 1].append(c)
            }
            previous = c
        }
        return words.filter { !$0.isEmpty }
    }

    var initials: String {
        let letters = Self.words(project).compactMap(\.first)
        guard let first = letters.first else { return "?" }
        return (letters.count > 1 ? "\(first)\(letters[letters.count - 1])" : "\(first)").uppercased()
    }

    /// The longest form that `fits`: whole name, "KI-W", first word, cut first word.
    func name(fits: (String) -> Bool) -> String {
        let words = Self.words(project)
        guard let first = words.first, let last = words.last else { return "?" }
        if fits(project) { return project }
        if words.count > 1, let initial = last.first, fits("\(first)-\(initial)") { return "\(first)-\(initial)" }
        if fits(first) { return first }
        var cut = first
        while cut.count > 1, !fits(cut + "…") { cut.removeLast() }
        return cut + "…"
    }

    static func word(_ activity: ClaudeActivity) -> String {
        switch activity {
        case .sleeping: "schläft"
        case .thinking: "denkt"
        case .usingTool: "arbeitet"
        case .waitingForUser: "fragt"
        case .finished: "fertig"
        case .failed: "Fehler"
        }
    }
}

extension UsageGauge {
    /// Name over state, with the main usage bar still below. Only the two states that need the user get a plate.
    static func draw(_ tag: NoticeTag, _ activity: ClaudeActivity, over face: UsageFace, form: CompanionForm, in c: CGContext) {
        let size = form.textSize(noticed: true)
        c.saveGState()
        c.setAlpha(face.stale ? 0.5 : 1)
        if !Theme.hasFoot && !Theme.isGlass || form == .small { mainBar(c, CGRect(x: 0, y: 0, width: size.width, height: form == .small ? 3.5 : 2.5), face.percent, color(face.level)) }
        c.restoreGState()
        guard form != .small else { return }   // initials are on the pot

        let left: CGFloat = 1, space = size.width - left - 0.5   // clear of the figure and of the edge
        let nameSize: CGFloat = form == .wide ? 14 : 12, smallest: CGFloat = form == .wide ? 11 : 8.4
        func width(_ s: String, _ size: CGFloat) -> CGFloat { condensed(s, size, .bold, tag.color).width }
        let name = tag.name { width($0, smallest) <= space }
        let fitted = min(nameSize, nameSize * space / max(1, width(name, nameSize)))
        condensed(name, fitted, .bold, tag.color).draw(c, x: left, middle: 23.6)

        let plate: CGColor? = activity == .waitingForUser ? Ink.amber : activity == .failed ? Ink.red : nil
        let ink = plate == nil ? Ink.cream : Ink.black, room = space - (plate == nil ? 0 : 6)
        var word = condensed(NoticeTag.word(activity), 10.5, .semibold, ink)
        if word.width > room { word = condensed(NoticeTag.word(activity), 10.5 * room / word.width, .semibold, ink) }
        if let plate {
            let box = CGRect(x: left, y: 4.5, width: word.width + 6, height: 12.5)
            c.setFillColor(plate)
            c.addPath(CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil)); c.fillPath()
        }
        word.draw(c, x: plate == nil ? left : left + 3, middle: 10.75)
    }

    struct Line {
        let line: CTLine, width: CGFloat, capHeight: CGFloat
        func draw(_ c: CGContext, x: CGFloat, middle: CGFloat) {
            c.textPosition = CGPoint(x: x, y: middle - capHeight / 2)
            CTLineDraw(line, c)
        }
    }

    static func condensed(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: CGColor) -> Line {
        let font = NSFont.systemFont(ofSize: size, weight: weight, width: .condensed)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))
        return Line(line: line, width: CTLineGetTypographicBounds(line, nil, nil, nil), capHeight: font.capHeight)
    }
}
