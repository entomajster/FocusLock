import SwiftUI

@main
@MainActor
struct FocusLockApp: App {
    @StateObject private var model = FocusModel()

    var body: some Scene {
        #if os(macOS)
        Window("Focus Lock", id: "focus-lock") {
            FocusDashboard(model: model)
                .frame(minWidth: 475, minHeight: 540)
        }
        .defaultSize(width: 710, height: 730)
        #else
        WindowGroup {
            FocusDashboard(model: model)
        }
        #endif
    }
}
