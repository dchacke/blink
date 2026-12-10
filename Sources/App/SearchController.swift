import AppKit

/// The search panel: a text field over up to eight results. It never
/// activates Blink, so the app you were in keeps its menu bar and gets focus
/// back when the panel closes.
final class SearchController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private enum Result {
        case calculation(String)
        case app(App)
        case file(FoundFile)

        // What stays the same across searches, to keep a result selected.
        var id: String {
            switch self {
            case .calculation: "="
            case .app(let app): app.url.path
            case .file(let file): file.path
            }
        }
    }

    private static let width: CGFloat = 640
    private static let fieldHeight: CGFloat = 57
    private static let rowHeight: CGFloat = 44
    private static let inset: CGFloat = 8
    private static let maxResults = 8
    private static let cornerRadius: CGFloat = 16

    private let index: AppIndex
    private let files: FileIndex
    private let icons = NSCache<NSString, NSImage>()
    private let history = SearchHistory()
    private let panel = Panel(
        contentRect: .zero,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    private let field = NSTextField()
    private let separator = NSBox()
    private var rows: [ResultRow] = []
    private var results: [Result] = []
    private var selection = 0
    private var topLeft = NSPoint.zero
    // The app the panel opened over, which keeps the menu bar.
    private var activeApp: NSRunningApplication?

    init(index: AppIndex, files: FileIndex) {
        self.index = index
        self.files = files
        super.init()
    }

    /// Builds the panel up front so the first ⌘Space is as fast as the rest.
    func prepare() {
        // Passing .nonactivatingPanel to the initializer doesn't tell the
        // window server the panel never activates Blink; setting it again
        // does. Without that, the panel can't open over another app's full
        // screen space, only on the desktop.
        panel.styleMask.remove(.nonactivatingPanel)
        panel.styleMask.insert(.nonactivatingPanel)
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self

        let content = FlippedView()
        content.autoresizingMask = [.width, .height]

        field.frame = NSRect(
            x: 18, y: (Self.fieldHeight - 30) / 2, width: Self.width - 36, height: 30
        )
        field.font = .systemFont(ofSize: 24)
        field.placeholderString = "Search"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        content.addSubview(field)

        separator.boxType = .separator
        separator.frame = NSRect(x: 0, y: Self.fieldHeight, width: Self.width, height: 1)
        content.addSubview(separator)

        for i in 0..<Self.maxResults {
            let row = ResultRow(frame: NSRect(
                x: Self.inset,
                y: Self.fieldHeight + Self.inset + CGFloat(i) * Self.rowHeight,
                width: Self.width - 2 * Self.inset,
                height: Self.rowHeight
            ))
            row.onClick = { [weak self] in self?.activate(i) }
            row.onMenu = { [weak self] in self?.menu(for: i) }
            rows.append(row)
            content.addSubview(row)
        }

        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = Self.cornerRadius
        blur.layer?.masksToBounds = true
        // The layer's corner radius doesn't round the blur of what's behind
        // the window, only a mask does.
        blur.maskImage = Self.roundedMask()
        panel.contentView = blur

        if #available(macOS 26, *) {
            // Regular glass frosts over as the panel grows with results;
            // clear glass looks the same at any size. The blur under it keeps
            // text behind the panel from competing with the query.
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = content
            glass.autoresizingMask = [.width, .height]
            blur.addSubview(glass)
        } else {
            blur.addSubview(content)
        }
    }

    private static func roundedMask() -> NSImage {
        let r = cornerRadius
        let mask = NSImage(size: NSSize(width: 2 * r + 1, height: 2 * r + 1), flipped: false) {
            NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        return mask
    }

    func toggle() {
        panel.isVisible ? hide() : show()
    }

    private func show() {
        history.stopBrowsing()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        // Where Spotlight opens: 289 points above the middle of the screen.
        topLeft = NSPoint(
            x: visible.midX - Self.width / 2,
            y: screen.frame.midY + 289
        )
        // Picks up where you left off: the last query, searched again in
        // case files changed, with the same result selected. The query is
        // selected, so typing replaces it.
        update(keepingSelection: true)
        activeApp = NSWorkspace.shared.frontmostApplication
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.selectText(nil)
    }

    private func hide() {
        panel.orderOut(nil)
    }

    private func update(keepingSelection: Bool = false) {
        let selected = keepingSelection && results.indices.contains(selection) ? results[selection].id : nil
        let query = field.stringValue
        results = []
        if let value = Calculator.evaluate(query) {
            results.append(.calculation(Calculator.format(value)))
        }
        let room = Self.maxResults - results.count
        var apps = index.search(query, limit: room)[...]
        var files = files.search(query, limit: room)[...]
        // Apps first, unless a file that isn't named like a hash matches in a
        // better tier.
        while results.count < Self.maxResults, !apps.isEmpty || !files.isEmpty {
            let fileFirst = files.first.map { file in
                apps.first.map { !file.looksLikeHash && file.match.tier.rawValue > $0.match.tier.rawValue } ?? true
            } ?? false
            if fileFirst {
                results.append(.file(files.removeFirst()))
            } else {
                results.append(.app(apps.removeFirst().app))
            }
        }
        selection = selected.flatMap { id in results.firstIndex { $0.id == id } } ?? 0

        for (i, row) in rows.enumerated() {
            row.isHidden = i >= results.count
            guard i < results.count else { continue }
            switch results[i] {
            case .calculation(let value): row.show(title: value, icon: ResultRow.calculatorIcon)
            case .app(let app): row.show(title: app.name, icon: app.icon)
            case .file(let file):
                let folder = ((file.path as NSString).deletingLastPathComponent as NSString)
                row.show(title: file.name, detail: folder.abbreviatingWithTildeInPath, icon: icon(for: file))
                row.toolTip = file.path
            }
            row.isSelected = i == selection
        }

        separator.isHidden = results.isEmpty
        var height = Self.fieldHeight
        if !results.isEmpty { height += 2 * Self.inset + CGFloat(results.count) * Self.rowHeight }
        let frame = NSRect(x: topLeft.x, y: topLeft.y - height, width: Self.width, height: height)
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func icon(for file: FoundFile) -> NSImage {
        if let icon = icons.object(forKey: file.path as NSString) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: file.path)
        icon.size = NSSize(width: 32, height: 32)
        icons.setObject(icon, forKey: file.path as NSString)
        return icon
    }

    private func select(_ i: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(i, 0), results.count - 1)
        for (i, row) in rows.enumerated() { row.isSelected = i == selection }
    }

    // Opens the app or file, or copies the calculation's result.
    private func activate(_ i: Int) {
        guard results.indices.contains(i) else { return }
        history.record(field.stringValue)
        hide()
        switch results[i] {
        case .calculation(let value):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
        case .app(let app):
            index.recordLaunch(of: app)
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
        case .file(let file):
            files.recordOpen(file)
            NSWorkspace.shared.open(URL(fileURLWithPath: file.path))
        }
    }

    // For a two-finger click on an app or file.
    private func menu(for i: Int) -> NSMenu? {
        guard results.indices.contains(i) else { return nil }
        let url: URL
        switch results[i] {
        case .calculation: return nil
        case .app(let app): url = app.url
        case .file(let file): url = URL(fileURLWithPath: file.path)
        }
        select(i)
        let menu = NSMenu()
        for (title, action) in [
            ("Copy File", #selector(copyFile(_:))),
            ("Copy Path", #selector(copyPath(_:))),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = url
            menu.addItem(item)
        }
        return menu
    }

    // Pastes as the file itself in Finder, Mail and the like.
    @objc private func copyFile(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        hide()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
    }

    @objc private func copyPath(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        hide()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    func controlTextDidChange(_ notification: Notification) {
        history.stopBrowsing()
        update()
    }

    // Puts a past search in the field, with the cursor at its end.
    private func recall(_ query: String) {
        field.stringValue = query
        update()
        field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
    }

    func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
    ) -> Bool {
        switch selector {
        // Up from the top result goes to past searches, and up and down
        // step through them until you type.
        case #selector(NSResponder.moveDown(_:)):
            if history.isBrowsing, let query = history.newer() {
                recall(query)
            } else {
                select(selection + 1)
            }
        case #selector(NSResponder.moveUp(_:)):
            if history.isBrowsing || selection == 0, let query = history.older(than: field.stringValue) {
                recall(query)
            } else {
                select(selection - 1)
            }
        case #selector(NSResponder.insertNewline(_:)): activate(selection)
        case #selector(NSResponder.cancelOperation(_:)): hide()
        default: return false
        }
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        // When the app the panel opened over quits, macOS makes another app
        // active, which takes the keyboard. Take it back instead of closing,
        // so you can keep typing.
        if let app = activeApp, app.hasQuit {
            activeApp = nil
            DispatchQueue.main.async { [self] in
                guard panel.isVisible else { return }
                activeApp = NSWorkspace.shared.frontmostApplication.flatMap {
                    $0.processIdentifier == app.processIdentifier ? nil : $0
                }
                panel.makeKey()
            }
            return
        }
        hide()
    }
}

private extension NSRunningApplication {
    /// Whether the app has quit or is on its way out. Asks the kernel, since
    /// `isTerminated` can lag behind the next app becoming active.
    var hasQuit: Bool {
        if isTerminated { return true }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, processIdentifier]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return false }
        return size == 0 || Int32(info.kp_proc.p_stat) == SZOMB || info.kp_proc.p_flag & P_WEXIT != 0
    }
}

private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }

    // Blink has no menu bar, which normally provides these shortcuts.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let actions = [
            "x": #selector(NSText.cut(_:)),
            "c": #selector(NSText.copy(_:)),
            "v": #selector(NSText.paste(_:)),
            "a": #selector(NSText.selectAll(_:)),
        ]
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let action = event.charactersIgnoringModifiers.flatMap({ actions[$0] }),
           NSApp.sendAction(action, to: nil, from: self) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class ResultRow: NSView {
    static let calculatorIcon = NSImage(
        systemSymbolName: "equal.circle.fill",
        accessibilityDescription: "Result"
    )!.withSymbolConfiguration(.init(pointSize: 26, weight: .regular))!

    var onClick: (() -> Void)?
    var onMenu: (() -> NSMenu?)?
    var isSelected = false {
        didSet {
            layer?.backgroundColor = isSelected ? NSColor.controlAccentColor.cgColor : nil
            title.textColor = isSelected ? .white : .labelColor
            detail.textColor = isSelected ? .white.withAlphaComponent(0.75) : .secondaryLabelColor
            icon.contentTintColor = isSelected ? .white : .secondaryLabelColor
        }
    }

    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        icon.frame = NSRect(x: 8, y: bounds.midY - 16, width: 32, height: 32)
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 17)
        title.allowsDefaultTighteningForTruncation = true
        detail.font = .systemFont(ofSize: 12)
        detail.lineBreakMode = .byTruncatingHead
        detail.allowsDefaultTighteningForTruncation = true
        detail.textColor = .secondaryLabelColor
        addSubview(icon)
        addSubview(title)
        addSubview(detail)
    }

    required init?(coder: NSCoder) { fatalError() }

    // The detail, like a file's folder, goes under the title in smaller
    // type. Long titles lose their middle, so a file's extension stays.
    func show(title: String, detail: String? = nil, icon: NSImage) {
        self.title.stringValue = title
        self.detail.stringValue = detail ?? ""
        self.detail.isHidden = detail == nil
        self.icon.image = icon
        toolTip = nil
        let width = bounds.width - 60
        if detail == nil {
            self.title.lineBreakMode = .byTruncatingTail
            self.title.frame = NSRect(x: 50, y: bounds.midY - 11, width: width, height: 22)
        } else {
            self.title.lineBreakMode = .byTruncatingMiddle
            self.title.frame = NSRect(x: 50, y: bounds.midY - 2, width: width, height: 21)
            self.detail.frame = NSRect(x: 50, y: bounds.midY - 18, width: width, height: 16)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            onClick?()
        }
    }

    // A two-finger or Control-click.
    override func rightMouseDown(with event: NSEvent) {
        guard let menu = onMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
