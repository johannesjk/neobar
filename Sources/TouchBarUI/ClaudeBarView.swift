import AppKit
import Shared

/// Buttons for the Claude app: close, the offered actions, "stop" on its own, session marks.
/// Places its subviews by hand, only when the content or the width changes.
final class ClaudeBarView: NSView {
    /// This action interrupts work, so it looks different and keeps its distance.
    private static let stopID = "stop"
    private static let gap: CGFloat = 6
    private static let closeWidth: CGFloat = 40
    private static let stopWidth: CGFloat = 48
    private static let stopDistance: CGFloat = 16

    var onAction: ((String) -> Void)?
    var onTouch: (() -> Void)? { didSet { close.onTouch = onTouch } }
    let close = PillButton(symbol: "xmark", label: "Schließen", color: .pillStrong)

    /// Without its own close button, inside the home bar.
    var isEmbedded = false { didSet { close.isHidden = isEmbedded; needsLayout = true } }

    private var actions: [ClaudeAction] = []
    private var buttons: [PillButton] = []
    private var stop: PillButton?
    private let marks = SessionMarksView()
    private let meters = UsageMetersView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        addSubview(close)
        addSubview(marks)
        addSubview(meters)
        fillWidth(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    func show(_ new: [ClaudeAction]) {
        guard new != actions else { return }
        actions = new
        buttons.forEach { $0.removeFromSuperview() }
        stop?.removeFromSuperview()
        stop = nil
        buttons = []
        for action in new {
            let isStop = action.id == Self.stopID
            let button = PillButton(color: isStop ? .stopFill : .pill)
            if isStop {
                button.setContent(title: "", symbol: action.symbolName ?? "stop.fill", fontSize: 15)
                button.setOutline(.stopEdge)
                stop = button
            } else {
                buttons.append(button)
            }
            button.setAccessibilityLabel(action.title)
            button.onPress = { [weak self] in self?.onAction?(action.id) }
            button.onTouch = { [weak self] in self?.onTouch?() }
            addSubview(button)
        }
        needsLayout = true
    }

    func show(_ sessions: [ClaudeSessionChip]) {
        if marks.show(sessions) { needsLayout = true }
    }

    func show(_ usage: ClaudeUsage?) {
        if meters.show(usage) { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        close.frame = NSRect(x: 0, y: 0, width: Self.closeWidth, height: height)

        var right = bounds.width
        if marks.width > 0 {
            right -= marks.width
            marks.frame = NSRect(x: right, y: 0, width: marks.width, height: height)
            right -= 8
        }
        // Room for "stop" is always kept free, so the other buttons do not move when it comes or goes.
        right -= Self.stopWidth
        stop?.frame = NSRect(x: right, y: 0, width: Self.stopWidth, height: height)
        right -= Self.stopDistance

        let plain = actions.filter { $0.id != Self.stopID }
        guard !plain.isEmpty else { return }
        var x = isEmbedded ? 0 : Self.closeWidth + Self.gap
        let room = max(0, right - x - Self.gap * CGFloat(plain.count - 1))

        // The roomiest style that fits; if none does, the narrowest one, shrunk evenly.
        let styles: [(font: CGFloat, icon: Bool)] = [(14, true), (13, true), (12, true), (13, false), (12, false), (11, false)]
        func widths(_ style: (font: CGFloat, icon: Bool)) -> [CGFloat] {
            plain.map { PillButton.width(title: $0.title, fontSize: style.font, icon: style.icon && $0.symbolName != nil) }
        }
        let style = styles.first { widths($0).reduce(0, +) <= room } ?? styles.last!
        let natural = widths(style)
        let scale = min(1, room / natural.reduce(0, +))
        for (i, action) in plain.enumerated() {
            let width = (natural[i] * scale).rounded(.down)
            buttons[i].setContent(title: action.title, symbol: style.icon ? action.symbolName : nil, fontSize: style.font)
            buttons[i].frame = NSRect(x: x, y: 0, width: width, height: height)
            x += width + Self.gap
        }
        // Whatever is left between the actions and "stop" belongs to the limits.
        let free = right - x
        let fitting = (0...meters.count).last { UsageMetersView.width($0) + Self.stopDistance <= free } ?? 0
        meters.visible = fitting
        let used = UsageMetersView.width(fitting)
        meters.frame = NSRect(x: (x + (free - used) / 2).rounded(), y: 0, width: used, height: height)
    }
}

/// One small mark per session in up to two rows. The shape shows the state, the colour the project.
final class SessionMarksView: NSView {
    private struct Mark: Equatable {
        let activity: ClaudeActivity
        let colorIndex: Int
    }

    private static let cell: CGFloat = 14
    private static let limit = 6

    private var shown: [Mark] = []
    private var cells: [CALayer] = []

    private(set) var width: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Returns true when the needed width changed.
    func show(_ sessions: [ClaudeSessionChip]) -> Bool {
        let next = SessionLook.sorted(sessions).map { Mark(activity: $0.session.activity, colorIndex: $0.colorIndex) }
        guard next != shown else { return false }
        shown = next

        cells.forEach { $0.removeFromSuperlayer() }
        let marks = next.count > Self.limit ? Self.limit - 1 : next.count
        cells = next.prefix(marks).map {
            SymbolLayer(SessionLook($0.activity).bitmap(size: 10, color: ProjectColor.color($0.colorIndex)))
        }
        if next.count > marks {
            let more = CATextLayer()
            more.string = "+\(next.count - marks)"
            more.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
            more.fontSize = 10
            more.alignmentMode = .center
            more.contentsScale = 2
            more.foregroundColor = .white
            cells.append(more)
        }
        cells.forEach { layer?.addSublayer($0) }
        let waiting = next.filter { $0.activity == .waitingForUser }.count
        setAccessibilityValue("\(next.count) Sitzungen, \(waiting) warten auf dich")

        let old = width
        let perRow = cells.count <= 2 ? 1 : (cells.count + 1) / 2
        width = cells.isEmpty ? 0 : CGFloat(perRow) * Self.cell + 2
        needsLayout = true
        return width != old
    }

    override func layout() {
        super.layout()
        let rows = cells.count == 1 ? 1 : 2
        let perRow = cells.count <= 2 ? 1 : (cells.count + 1) / 2
        withoutAnimation {
            for (i, cell) in cells.enumerated() {
                let y = rows == 1 ? (bounds.height - Self.cell) / 2 : (i / perRow == 0 ? bounds.height / 2 : bounds.height / 2 - Self.cell)
                cell.frame = CGRect(x: 1 + CGFloat(i % perRow) * Self.cell, y: y, width: Self.cell, height: Self.cell)
            }
        }
    }
}
