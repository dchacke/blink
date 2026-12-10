import AppKit

// The search field has nothing to AutoFill, so don't let macOS start an
// AutoFill helper process for it. These AppKit settings are undocumented.
UserDefaults.standard.register(defaults: [
    "NSAutoFillHeuristicsEnabled": false,
    "NSAutoFillPanelEnabled": false,
])

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
