import AppKit
import Shared

/// One chip per project or per chat: which one it is and what is going on.
/// Chips keep their places until the chats change or one needs an answer, so nothing moves under a finger.
final class SessionsBarView: NSView, Themed {
    private struct Slot {
        var chip: ClaudeSessionChip
        var gone = false
        let button: PillButton
        let face: SessionChipFace
    }

    private static let gap: CGFloat = 6
    private static let moreWidth: CGFloat = 30
    private static let widest: CGFloat = 210
    private static let narrowest: CGFloat = 112
    /// How much wider a chip is that waits for the user.
    private static let emphasis: CGFloat = 1.45

    var onSession: ((String) -> Void)?
    var onTouch: (() -> Void)? { didSet { moreButton.onTouch = onTouch } }
    /// Resting projects step back behind those that work, and one that waits for the user stands out.
    var isForProjects = false
    /// A tap on "+n".
    var onMore: (() -> Void)?

    private let limit: Int
    private let moreButton = PillButton(color: .clear)
    private let more = Label(13, .semibold, digits: true)
    private var slots: [Slot] = []
    private(set) var known: [ClaudeSessionChip] = []
    private var arrangedWidth: CGFloat = 0
    /// Chips the widths were chosen for.
    private var planned = 1
    /// Few chips share the whole width instead of leaving some.
    private var fills = false
    /// Not all chips fit, so there is a place for "+n".
    private var keepsMore = false

    init(limit: Int = 4) {
        self.limit = limit
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        more.alignment = .center
        moreButton.addSubview(more)
        moreButton.setAccessibilityLabel("Alle Chats")
        moreButton.onPress = { [weak self] in self?.onMore?() }
        addSubview(moreButton)
        fillWidth(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    /// Starts over with a fresh order. Call when the bar opens.
    func arrange(_ chips: [ClaudeSessionChip]) {
        // Buttons are kept: building them is what costs.
        var old = Dictionary(slots.map { ($0.chip.id, $0) }, uniquingKeysWith: { a, _ in a })
        slots = []
        func fitting() -> Int { max(1, min(limit, Int((room + Self.gap) / (Self.narrowest + Self.gap)))) }
        keepsMore = false
        keepsMore = chips.count > fitting()
        planned = min(max(chips.count, 1), fitting())
        known = chips
        arrangedWidth = bounds.width
        for chip in SessionLook.sorted(chips).prefix(planned) {
            if var slot = old.removeValue(forKey: chip.id) {
                let same = !slot.gone && slot.chip.looksLike(chip)
                slot.chip = chip
                slot.gone = false
                if !same { show(slot) }
                slots.append(slot)
            } else {
                append(chip)
            }
        }
        old.values.forEach { $0.button.removeFromSuperview() }
        countHidden(chips)
        needsLayout = true
    }

    /// Takes this width and returns how much of it the chips use.
    func fit(_ width: CGFloat, fills: Bool) -> CGFloat {
        if fills != self.fills { self.fills = fills; needsLayout = true }
        if frame.width != width { setFrameSize(NSSize(width: width, height: frame.height)); needsLayout = true }
        if bounds.width != arrangedWidth, !known.isEmpty { arrange(known) }
        return more.stringValue.isEmpty ? slotPlaces().last.map { $0.x + $0.width } ?? 0 : width
    }

    /// The same, but known chips glide to their new places.
    func rearrange(_ chips: [ClaudeSessionChip]) {
        let old = places
        arrange(chips)
        layoutSubtreeIfNeeded()
        slide(from: old, .spring(stiffness: 190, damping: 22))
    }

    /// Where every chip is now, for `slide`.
    var places: [String: NSRect] { Dictionary(slots.map { ($0.chip.id, $0.button.frame) }, uniquingKeysWith: { a, _ in a }) }

    /// Chips glide from their old places to the present ones; new ones grow.
    func slide(from old: [String: NSRect], _ pace: Motion.Pace) {
        guard window != nil, !Motion.isReduced else { return }
        for slot in slots {
            if let frame = old[slot.chip.id] {
                Motion.slide(slot.button, from: frame, pace)
            } else if let layer = slot.button.layer {
                Motion.grow(layer, from: 0.7, .spring(stiffness: 240, damping: 19))
                Motion.follow(layer, "opacity", by: -1, .ease(0.2))
            }
        }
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
        button.foot = face.foot
        face.frame = button.bounds
        button.layer?.masksToBounds = !Theme.isLight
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
        // Without an id there is no chat to open: plain information, not a button.
        let opens = slot.chip.session.canOpen
        slot.face.show(slot.chip)
        // Chips are as wide as their words.
        if Theme.isCompact { needsLayout = true; superview?.needsLayout = true }
        slot.button.isEnabled = opens && !slot.gone
        slot.button.fillColor = opens ? .pill : .infoOnly
        slot.button.alphaValue = slot.gone ? 0.35 : isForProjects && slot.chip.session.activity == .sleeping ? 0.6 : 1
        slot.button.setOutline(Theme.hasTiles && slot.chip.session.activity == .waitingForUser && !slot.gone ? .systemOrange : nil)
        slot.button.setAccessibilityLabel(slot.face.spokenText)
    }

    func themeChanged() {
        slots.forEach(show)
        countHidden(known)
        // Chips are as wide as their words in some themes only.
        needsLayout = true
    }

    private func countHidden(_ chips: [ClaudeSessionChip]) {
        let hidden = chips.filter { chip in !slots.contains { $0.chip.id == chip.id } }
        let text = hidden.isEmpty ? "" : "+\(hidden.count)"
        if more.stringValue != text { more.stringValue = text; needsLayout = true }
        let urgent = hidden.contains { $0.session.activity == .waitingForUser }
        more.textColor = urgent ? Look.color(.waitingForUser) : .white
    }

    /// The chips by session, for a transition.
    var chipViews: [(id: String, view: NSView)] { slots.map { ($0.chip.id, $0.button) } }

    // MARK: Places

    /// Room for chips.
    private var room: CGFloat {
        max(0, bounds.width - (keepsMore ? Self.moreWidth : 0))
    }
    private func weight(_ slot: Slot) -> CGFloat {
        isForProjects && slot.chip.session.activity == .waitingForUser && !slot.gone ? Self.emphasis : 1
    }
    private var chipWidth: CGFloat {
        let extra = slots.reduce(0) { $0 + weight($1) - 1 }
        return max(1, min(fills ? .infinity : Self.widest, (room - CGFloat(planned - 1) * Self.gap) / (CGFloat(planned) + extra)).rounded(.down))
    }
    private var capacity: Int {
        min(limit, max(planned, Int((room + Self.gap) / (chipWidth + Self.gap))))
    }

    override func layout() {
        super.layout()
        // Music came or went, so another number of chips fits.
        if bounds.width != arrangedWidth, !known.isEmpty { arrange(known) }
        let height = bounds.height
        let lineHeight = more.intrinsicContentSize.height
        moreButton.isHidden = more.stringValue.isEmpty
        moreButton.frame = NSRect(x: bounds.width - Self.moreWidth, y: 0, width: Self.moreWidth, height: height)
        more.frame = NSRect(x: 0, y: ((height - lineHeight) / 2).rounded(), width: Self.moreWidth, height: lineHeight)
        for (slot, place) in zip(slots, slotPlaces()) {
            slot.button.frame = NSRect(x: place.x, y: 0, width: place.width, height: height)
        }
    }

    /// Among glass the overview has all the room for its chats.
    private var isCompact: Bool { Theme.isDots || Theme.isGlass && isForProjects }

    private func slotPlaces() -> [(x: CGFloat, width: CGFloat)] {
        let width = chipWidth
        var x: CGFloat = 0
        return slots.enumerated().map { i, slot in
            var own = (width * weight(slot)).rounded(.down)
            if !fills { own = min(Self.widest * 1.2, own) }
            if isCompact, !fills { own = min(own, slot.face.wish) }
            // The last one takes what rounding left.
            if !isCompact || fills, i == slots.count - 1, room - x - own > 0, room - x - own < CGFloat(2 * slots.count + 2) { own = room - x }
            defer { x += own + Self.gap }
            return (x, own)
        }
    }
}

/// Inside of a chip: colour edge, state mark, project above chat title.
final class SessionChipFace: NSView {
    /// The colour of the state, in the themes without tiles.
    let foot = Foot(.element)
    private let edge = CALayer()
    private let mark = SymbolLayer(nil)
    private let project = Label(12, .semibold, open: 14)
    private let title = Label(11, .regular, open: 10.5)
    private var activity: ClaudeActivity?
    private var theme: Theme?
    private(set) var spokenText = ""

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(foot)
        layer?.addSublayer(edge)
        layer?.addSublayer(mark)
        addSubview(project)
        addSubview(title)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ chip: ClaudeSessionChip) {
        let color = ProjectColor.color(chip.colorIndex)
        let session = chip.session
        let look = SessionLook(session.activity)
        if session.activity != activity || theme != Theme.current {
            activity = session.activity
            theme = Theme.current
            withoutAnimation { mark.contents = look.bitmap(size: 13, color: Theme.hasTiles ? nil : Look.color(session.activity)) }
            needsLayout = true
        }
        withoutAnimation {
            edge.backgroundColor = color.cgColor
            edge.isHidden = !Theme.hasTiles
            // The line and the words say it.
            mark.isHidden = Theme.hasFoot
        }
        project.textColor = Theme.hasTiles ? color : .white
        foot.color = Look.color(session.activity).withAlphaComponent([.thinking, .usingTool].contains(session.activity) ? 0.75 : 1).cgColor
        foot.end = Look.next(Look.color(session.activity), by: -0.03).cgColor
        foot.arrange()
        superview?.layer?.masksToBounds = !Theme.isLight
        let calls = session.activity == .waitingForUser || session.activity == .failed
        title.textColor = Theme.hasTiles ? .white : Theme.isVivid ? NSColor(white: 0.82, alpha: 1) : calls ? Look.color(session.activity) : NSColor(white: 0.6, alpha: 1)
        let name = session.project.isEmpty ? "Claude" : session.project
        if project.stringValue != name { project.stringValue = name }
        let named = session.title.flatMap { $0.contains { !$0.isWhitespace } ? $0 : nil }
        let chat = named ?? [chip.number.map { "Chat \($0)" }, look.name].compactMap(\.self).joined(separator: ", ")
        if title.stringValue != chat {
            title.stringValue = chat
            title.isHidden = chat.isEmpty
            needsLayout = true
        }
        spokenText = [name, chat, named == nil ? "" : look.name].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var markWidth: CGFloat { (mark.contents as! CGImage?).map { CGFloat($0.width) / 2 } ?? 0 }
    /// What it needs in the dots theme for all it has to say.
    var wish: CGFloat { 11 + (Theme.isGlass ? 14 : 0) + markWidth + max(project.intrinsicContentSize.width, title.stringValue.isEmpty ? 0 : title.intrinsicContentSize.width).rounded(.up) + 10 }

    override func layout() {
        super.layout()
        withoutAnimation {
            edge.frame = CGRect(x: 0, y: 0, width: 4, height: bounds.height)
            mark.frame = CGRect(x: 8 + Look.indent / 2, y: 0, width: 16, height: bounds.height)
        }
        foot.place(bounds.insetBy(dx: Theme.isVivid ? 0 : 6, dy: 0))
        var x: CGFloat = 26 + Look.indent
        if Theme.isDots {
            withoutAnimation { mark.frame = CGRect(x: 4, y: 0, width: markWidth, height: bounds.height) }
            x = 4 + markWidth + 7
        }
        if Theme.hasFoot { x = Theme.isLight ? 8 : 4 }
        let width = max(0, bounds.width - x - 4 - Look.indent)
        if title.stringValue.isEmpty {
            project.frame = NSRect(x: x, y: ((bounds.height - 15) / 2).rounded() + Look.raise, width: width, height: 17)
        } else {
            project.frame = NSRect(x: x, y: 14 + Look.spread, width: width, height: Theme.hasFoot ? 17 : 15)
            title.frame = NSRect(x: x, y: 1 - Look.spread + Look.raiseLower, width: width, height: 14)
        }
    }
}
