import AppKit
import SwiftUI

@MainActor
struct AppSelectionControls: View {
    @ObservedObject var model: FocusModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.apps) { app in
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                        .resizable()
                        .frame(width: 25, height: 25)
                        .accessibilityHidden(true)
                    Text(app.name).lineLimit(1)
                    Spacer()
                    Button {
                        model.remove(app)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(app.name)")
                    .disabled(model.isBusy)
                }
            }
            if !model.hasSelection {
                Text("Choose the apps you want unavailable during the session.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button {
                model.chooseApps()
            } label: {
                Label(model.hasSelection ? "Add apps" : "Choose apps", systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .disabled(model.isBusy)
        }
    }
}
