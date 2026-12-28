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

    private var actions: [ClaudeAction] = []
    private var buttons: [PillButton] = []
    private var stop: PillButton?
    private let marks = SessionMarksView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        addSubview(close)
        addSubview(marks)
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
                button.layer?.borderWidth = 1.5
                button.layer?.borderColor = NSColor.stopEdge.cgColor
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

    func show(_ sessions: [ClaudeSessionInfo]) {
        if marks.show(sessions) { needsLayout = true }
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
        var x = Self.closeWidth + Self.gap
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
    }
}

/// One small mark per session in up to two rows. Shape and colour both carry the state.
final class SessionMarksView: NSView {
    private static let cell: CGFloat = 14
    private static let limit = 6

    private var shown: [ClaudeActivity] = []
    private var cells: [CALayer] = []

    private(set) var width: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func look(_ activity: ClaudeActivity) -> (symbol: String, color: NSColor, rank: Int) {
        switch activity {
        case .waitingForUser: ("exclamationmark.triangle.fill", .systemOrange, 0)
        case .failed: ("xmark.octagon.fill", .systemRed, 1)
        case .thinking, .usingTool: ("ellipsis.circle.fill", .systemTeal, 2)
        case .finished: ("checkmark.circle.fill", .systemGreen, 3)
        case .sleeping: ("moon.circle.fill", .systemGray, 4)
        }
    }

    /// Returns true when the needed width changed.
    func show(_ sessions: [ClaudeSessionInfo]) -> Bool {
        // Those that need attention first, otherwise in the given order.
        let next = sessions.enumerated()
            .map { (rank: Self.look($0.element.activity).rank, index: $0.offset, activity: $0.element.activity) }
            .sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .map(\.activity)
        guard next != shown else { return false }
        shown = next

        cells.forEach { $0.removeFromSuperlayer() }
        let marks = next.count > Self.limit ? Self.limit - 1 : next.count
        cells = next.prefix(marks).map {
            let look = Self.look($0)
            return SymbolLayer(symbolBitmap(look.symbol, size: 10, weight: .bold, colors: [.black, look.color]))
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
        let waiting = next.filter { $0 == .waitingForUser }.count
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
