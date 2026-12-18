// Global ⌥⌘U to open/close the panel. Carbon's RegisterEventHotKey needs no Accessibility permission.

import AppKit
import Carbon

final class HotKey {
    private static var action: (() -> Void)?
    private static var handlerInstalled = false
    private var ref: EventHotKeyRef?

    static let display = "⌥⌘U"

    /// Returns nil when macOS refuses the shortcut (for example, another app already owns it).
    init?(action: @escaping () -> Void) {
        HotKey.action = action
        if !HotKey.handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.action?() }
                return noErr
            }, 1, &spec, nil, nil)
            HotKey.handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x43554221), id: 1)   // "CUB!"
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_U), UInt32(cmdKey | optionKey), id,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { return nil }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
    }

    /// SwiftUI's MenuBarExtra has no API to open its window, so press its status bar button.
    static func togglePanel() {
        func find(_ v: NSView) -> NSStatusBarButton? {
            if let b = v as? NSStatusBarButton { return b }
            for s in v.subviews { if let b = find(s) { return b } }
            return nil
        }
        for w in NSApp.windows where w.className.contains("StatusBarWindow") {
            if let content = w.contentView, let button = find(content) {
                button.performClick(nil)
                return
            }
        }
    }
}
