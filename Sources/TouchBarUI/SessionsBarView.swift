import AppKit
import Shared

/// One chip per session: which project, which chat, what is going on.
/// Chips keep their places until the bar is opened again, so nothing moves under a finger.
final class SessionsBarView: NSView {
    private struct Slot {
        var chip: ClaudeSessionChip
        var gone = false
        let button: PillButton
        let face: SessionChipFace
    }

    private static let limit = 4
    private static let gap: CGFloat = 6
    private static let sideWidth: CGFloat = 40
    private static let moreWidth: CGFloat = 30
    private static let widest: CGFloat = 210
    private static let narrowest: CGFloat = 112

    var onSession: ((String) -> Void)?
    var onTouch: (() -> Void)? {
        didSet { close.onTouch = onTouch; app.onTouch = onTouch }
    }
    let close = PillButton(symbol: "xmark", label: "Schließen", color: .pillStrong)
    let app = PillButton(symbol: "sparkle", label: "Claude öffnen", color: .claudeWarm)

    /// Without its own side buttons, inside the home bar.
    var isEmbedded = false {
        didSet {
            close.isHidden = isEmbedded
            app.isHidden = isEmbedded
            needsLayout = true
        }
    }
    private var side: CGFloat { isEmbedded ? 0 : Self.sideWidth + Self.gap }

    private let more = NSTextField(labelWithString: "")
    private var slots: [Slot] = []
    private var known: [ClaudeSessionChip] = []
    private var arrangedWidth: CGFloat = 0
    /// Chips the widths were chosen for.
    private var planned = 1

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        more.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        more.alignment = .center
        [close, app, more].forEach(addSubview)
        fillWidth(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    /// Starts over with a fresh order. Call when the bar opens.
    func arrange(_ chips: [ClaudeSessionChip]) {
        slots.forEach { $0.button.removeFromSuperview() }
        slots = []
        let fitting = isEmbedded ? max(1, min(Self.limit, Int((room + Self.gap) / (Self.narrowest + Self.gap)))) : Self.limit
        planned = min(max(chips.count, 1), fitting)
        known = chips
        arrangedWidth = bounds.width
        for chip in SessionLook.sorted(chips).prefix(planned) { append(chip) }
        countHidden(chips)
        needsLayout = true
    }

    /// Updates in place. An ended session leaves its chip dimmed; a new one goes to the end if there is room.
    func update(_ chips: [ClaudeSessionChip]) {
        known = chips
        for i in slots.indices {
            if let chip = chips.first(where: { $0.id == slots[i].chip.id }) {
                guard chip != slots[i].chip || slots[i].gone else { continue }
                slots[i].chip = chip
                slots[i].gone = false
            } else if !slots[i].gone {
                slots[i].gone = true
            } else {
                continue
            }
            show(slots[i])
        }
        for chip in SessionLook.sorted(chips) where !slots.contains(where: { $0.chip.id == chip.id }) {
            guard slots.count < capacity else { break }
            append(chip)
            needsLayout = true
        }
        countHidden(chips)
    }

    private func append(_ chip: ClaudeSessionChip) {
        let button = PillButton(color: .pill)
        button.layer?.masksToBounds = true
        let face = SessionChipFace()
        face.frame = button.bounds
        face.autoresizingMask = [.width, .height]
        button.addSubview(face)
        let id = chip.id
        button.onPress = { [weak self] in self?.onSession?(id) }
        button.onTouch = { [weak self] in self?.onTouch?() }
        addSubview(button)
        let slot = Slot(chip: chip, button: button, face: face)
        show(slot)
        slots.append(slot)
    }

    private func show(_ slot: Slot) {
        // Without a host session there is no chat to open: plain information, not a button.
        let opens = slot.chip.session.hostSessionID != nil
        slot.face.show(slot.chip)
        slot.button.isEnabled = opens && !slot.gone
        slot.button.fillColor = opens ? .pill : .infoOnly
        slot.button.alphaValue = slot.gone ? 0.35 : 1
        slot.button.setOutline(slot.chip.session.activity == .waitingForUser && !slot.gone ? .systemOrange : nil)
        slot.button.setAccessibilityLabel(slot.face.spokenText)
    }

    private func countHidden(_ chips: [ClaudeSessionChip]) {
        let hidden = chips.filter { chip in !slots.contains { $0.chip.id == chip.id } }
        let text = hidden.isEmpty ? "" : "+\(hidden.count)"
        if more.stringValue != text { more.stringValue = text }
        let urgent = hidden.contains { $0.session.activity == .waitingForUser }
        more.textColor = urgent ? .systemOrange : .white
    }

    // MARK: Places

    /// Room for chips; the places of "+n" and the side buttons are always kept.
    private var room: CGFloat {
        max(0, bounds.width - 2 * side - Self.moreWidth)
    }
    private var chipWidth: CGFloat {
        max(1, min(Self.widest, (room - CGFloat(planned - 1) * Self.gap) / CGFloat(planned)).rounded(.down))
    }
    private var capacity: Int {
        min(Self.limit, max(planned, Int((room + Self.gap) / (chipWidth + Self.gap))))
    }

    override func layout() {
        super.layout()
        // Music came or went, so another number of chips fits.
        if isEmbedded, bounds.width != arrangedWidth, !known.isEmpty { arrange(known) }
        let height = bounds.height
        close.frame = NSRect(x: 0, y: 0, width: Self.sideWidth, height: height)
        app.frame = NSRect(x: bounds.width - Self.sideWidth, y: 0, width: Self.sideWidth, height: height)
        let lineHeight = more.intrinsicContentSize.height
        more.frame = NSRect(x: bounds.width - side - Self.moreWidth, y: ((height - lineHeight) / 2).rounded(),
                            width: Self.moreWidth, height: lineHeight)
        for (i, slot) in slots.enumerated() {
            slot.button.frame = NSRect(x: side + CGFloat(i) * (chipWidth + Self.gap), y: 0,
                                       width: chipWidth, height: height)
        }
    }
}

/// Inside of a chip: colour edge, state mark, project above chat title.
final class SessionChipFace: NSView {
    private let edge = CALayer()
    private let mark = SymbolLayer(nil)
    private let project = SessionChipFace.label(size: 12, weight: .semibold)
    private let title = SessionChipFace.label(size: 11, weight: .regular)
    private var activity: ClaudeActivity?
    private(set) var spokenText = ""

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(edge)
        layer?.addSublayer(mark)
        addSubview(project)
        addSubview(title)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func label(size: CGFloat, weight: NSFont.Weight) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func show(_ chip: ClaudeSessionChip) {
        let color = ProjectColor.color(chip.colorIndex)
        let session = chip.session
        let look = SessionLook(session.activity)
        if session.activity != activity {
            activity = session.activity
            withoutAnimation { mark.contents = look.bitmap(size: 13) }
        }
        withoutAnimation { edge.backgroundColor = color.cgColor }
        project.textColor = color
        let name = session.project.isEmpty ? "Claude" : session.project
        if project.stringValue != name { project.stringValue = name }
        let chat = session.title ?? ""
        if title.stringValue != chat {
            title.stringValue = chat
            title.isHidden = chat.isEmpty
            needsLayout = true
        }
        spokenText = [name, chat, look.name].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func layout() {
        super.layout()
        withoutAnimation {
            edge.frame = CGRect(x: 0, y: 0, width: 4, height: bounds.height)
            mark.frame = CGRect(x: 8, y: 0, width: 16, height: bounds.height)
        }
        let x: CGFloat = 26, width = max(0, bounds.width - x - 4)
        if title.stringValue.isEmpty {
            project.frame = NSRect(x: x, y: ((bounds.height - 15) / 2).rounded(), width: width, height: 15)
        } else {
            project.frame = NSRect(x: x, y: 14, width: width, height: 15)
            title.frame = NSRect(x: x, y: 1, width: width, height: 14)
        }
    }
}
