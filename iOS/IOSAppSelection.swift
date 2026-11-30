import FamilyControls
import SwiftUI

@MainActor
struct AppSelectionControls: View {
    @ObservedObject var model: FocusModel
    @State private var showsApps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(model.selection.applicationTokens), id: \.self) { token in
                Label(token)
            }
            ForEach(Array(model.selection.categoryTokens), id: \.self) { token in
                Label(token)
            }
            if !model.hasSelection {
                Text("Choose the apps you want unavailable during the session.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button {
                showsApps = true
            } label: {
                Label(model.hasSelection ? "Edit apps" : "Choose apps", systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .disabled(model.access != .ready || model.isBusy)
        }
        .familyActivityPicker(isPresented: $showsApps, selection: $model.selection)
    }
}
