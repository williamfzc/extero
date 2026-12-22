// Entrypoint for Extero.app, a minimalist macOS menu bar utility wrapping ExteroCore and ExteroSensors.
// Uses MenuBarExtra (.window) with an adaptive monochrome popover.

import SwiftUI

@main
struct ExteroMenuBarApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(model: model)
        } label: {
            Image(systemName: model.needsAttention ? "circle.badge.exclamationmark" : "circle.dashed")
                .accessibilityLabel("Extero")
        }
        .menuBarExtraStyle(.window)
    }
}
