// A floating Bit with your limits, their reset timers and this month's credits underneath.
// Drag it anywhere, click it to open the panel, right-click it to hide it.

import SwiftUI
import AppKit

/// One line under Bit, e.g. "Session  42% · 2h 14m".
struct FloatingBitRow: Identifiable {
    let label: String
    let value: String
    let severity: Severity
    var id: String { label }
}

extension UsageStore {
    /// Empty until the first successful refresh.
    var floatingBitRows: [FloatingBitRow] {
        guard !windows.isEmpty else { return [] }
        func row(_ label: String, _ w: LimitWindow) -> FloatingBitRow {
            let timer = w.resetsAt.map { " · " + (timeUntil($0) ?? "resetting…") } ?? ""
            return FloatingBitRow(label: label, value: "\(Int(w.utilization.rounded()))%" + timer,
                                  severity: severity(w.utilization, thresholds))
        }
        var rows: [FloatingBitRow] = []
        if let w = sessionWindow { rows.append(row("Session", w)) }
        if let w = weekWindow { rows.append(row("Week", w)) }
        // Locked out by some other limit, e.g. the weekly Opus one.
        if let w = blockingWindow, w.id != sessionWindow?.id, w.id != weekWindow?.id { rows.append(row(w.label, w)) }
        if let x = extra, x.enabled, let used = x.used {
            let spent = used >= 0.01
            rows.append(FloatingBitRow(label: "Credits", value: (spent ? "−" : "") + money(used, x.currency),
                                       severity: creditsDraining ? .critical : spent ? .warning : .normal))
        }
        return rows
    }
}

struct FloatingBitView: View {
    static let size = NSSize(width: 210, height: 150)

    @ObservedObject var store: UsageStore
    var themeOverride: ThemeID? = nil

    var body: some View {
        let theme = themeOverride.map(Theme.get) ?? store.theme
        let shape = RoundedRectangle(cornerRadius: theme.squareCorners ? 0 : 11)
        VStack(spacing: 4) {
            Image(nsImage: Pet.image(store.mood, frame: store.frame, scale: 4, level: store.levelInfo.level,
                                     theme: theme.id))
            details(theme)
                .font(theme.font(11, .semibold)).monospacedDigit().lineLimit(1)
                .padding(.horizontal, 9).padding(.vertical, 5)
                // A separate view, not `.background(_:in:)`: that restyles the text over a material,
                // which made Minimal's labels stand out more than its values.
                .background { shape.fill(theme.background.map(AnyShapeStyle.init) ?? AnyShapeStyle(.regularMaterial)) }
                .overlay(shape.stroke(theme.secondary.opacity(0.35), lineWidth: 1))
        }
        // A fixed size, filled from the top, so Bit stays put when the text or number of rows changes.
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .transformEnvironment(\.colorScheme) { if let s = theme.colorScheme { $0 = s } }
    }

    @ViewBuilder
    private func details(_ theme: Theme) -> some View {
        let rows = store.floatingBitRows
        if rows.isEmpty {
            Text(store.menuBarTitle).foregroundStyle(theme.foreground)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                ForEach(rows) { r in
                    GridRow {
                        Text(r.label).foregroundStyle(theme.secondary)
                        Text(r.value)
                            .foregroundStyle(r.severity == .normal ? theme.foreground : theme.color(r.severity))
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
        }
    }
}

@MainActor
final class FloatingBitController {
    private static let originKey = "floatingBitOrigin"
    private let window: FloatingBitWindow
    private var observers: [NSObjectProtocol] = []

    init(store: UsageStore) {
        window = FloatingBitWindow(contentRect: NSRect(origin: .zero, size: FloatingBitView.size),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.contentView = FloatingBitContainer(store: store)
        restorePosition()

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.savePosition() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOnScreen() }
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func show() {
        keepOnScreen()
        window.orderFrontRegardless()
    }

    func hide() { window.orderOut(nil) }

    private func savePosition() {
        UserDefaults.standard.set(NSStringFromPoint(window.frame.origin), forKey: Self.originKey)
    }

    private func restorePosition() {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            window.setFrameOrigin(NSPointFromString(saved))
            // The spot may have been saved by a version with a smaller window.
            if let screen = currentScreen { moveInside(screen.visibleFrame) }
        } else if let area = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: area.maxX - window.frame.width - 20, y: area.minY + 20))
        }
    }

    /// The screen Bit's center is on, if any.
    private var currentScreen: NSScreen? {
        let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    /// Brings Bit back when its spot is no longer on any screen (e.g. a monitor was unplugged).
    private func keepOnScreen() {
        guard currentScreen == nil, let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        moveInside(area)
    }

    private func moveInside(_ area: NSRect) {
        let f = window.frame
        window.setFrameOrigin(NSPoint(x: min(max(f.minX, area.minX), area.maxX - f.width),
                                      y: min(max(f.minY, area.minY), area.maxY - f.height)))
    }
}

/// Never takes keyboard focus from the app you're working in.
private final class FloatingBitWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes every mouse event itself, to tell a click from a drag.
private final class FloatingBitContainer: NSView {
    private unowned let store: UsageStore
    private var mouseDownEvent: NSEvent?
    private var panelWasOpen = false          // when the mouse went down
    private var panelClosedAt = Date.distantPast
    private var resignObserver: NSObjectProtocol?

    init(store: UsageStore) {
        self.store = store
        super.init(frame: NSRect(origin: .zero, size: FloatingBitView.size))
        let host = NSHostingView(rootView: FloatingBitView(store: store))
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                if let w = note.object as? NSWindow, HotKey.isPanel(w) { self?.panelClosedAt = Date() }
            }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(Pet.name), Claude usage")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { resignObserver.map(NotificationCenter.default.removeObserver) }

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityValue() -> Any? {
        let rows = store.floatingBitRows
        return rows.isEmpty ? store.menuBarTitle : rows.map { "\($0.label) \($0.value)" }.joined(separator: ", ")
    }
    override func accessibilityPerformPress() -> Bool { HotKey.togglePanel(); return true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        panelWasOpen = HotKey.isPanelOpen || Date().timeIntervalSince(panelClosedAt) < 0.3
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent else { return }
        let a = start.locationInWindow, b = event.locationInWindow
        guard hypot(b.x - a.x, b.y - a.y) > 3 else { return }
        mouseDownEvent = nil
        window?.performDrag(with: start)
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownEvent != nil else { return }
        mouseDownEvent = nil
        // Pressing the mouse outside the panel may already have closed it; don't reopen it then.
        if panelWasOpen && !HotKey.isPanelOpen { return }
        HotKey.togglePanel()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [("Open usage panel", #selector(openPanel)), ("Refresh", #selector(refresh)),
                                ("Hide \(Pet.name)", #selector(hideBit))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        return menu
    }

    @objc private func openPanel() { HotKey.togglePanel() }
    @objc private func refresh() { Task { await store.refresh() } }
    @objc private func hideBit() { store.floatingBit = false }
}
