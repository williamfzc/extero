// Entrypoint for Extero.app, a minimalist macOS menu bar utility wrapping ExteroCore and ExteroSensors.
// Exposes MenuBarExtra (.window) plus an on-demand History & Drill-Down window.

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

        Window("Extero · 历史与下钻", id: "detail") {
            DetailWindowView(model: model)
        }
        .defaultSize(width: 720, height: 560)
    }
}
