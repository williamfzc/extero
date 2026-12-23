// Entrypoint for Extero.app, a minimalist macOS menu bar utility wrapping ExteroCore and ExteroSensors.
// Exposes MenuBarExtra (.window) plus an on-demand History window.

import SwiftUI

@main
struct ExteroMenuBarApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(model: model)
        } label: {
            Image(systemName: menuBarIcon)
                .accessibilityLabel("Extero")
        }
        .menuBarExtraStyle(.window)

        Window("Extero · 历史记录", id: "detail") {
            DetailWindowView(model: model)
        }
        .defaultSize(width: 720, height: 560)
    }

    private var menuBarIcon: String {
        if model.isPaused { return "pause.circle" }
        if model.needsAttention { return "circle.badge.exclamationmark" }
        return "circle.dashed"
    }
}
