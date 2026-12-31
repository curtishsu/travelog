import SwiftUI

/// A button that changes something. When changes aren't possible, it explains why instead.
struct EditingButton<Content: View>: View {
    var role: ButtonRole?
    let action: () -> Void
    @ViewBuilder let label: Content
    @Environment(TripStore.self) private var store
    @State private var isExplaining = false

    var body: some View {
        Button(role: role) {
            if store.editingBlock == nil { action() } else { isExplaining = true }
        } label: {
            label
        }
        .alert("Can't edit right now", isPresented: $isExplaining) {
            Button("OK") {}
        } message: {
            Text(store.editingBlock ?? "")
        }
    }
}

extension View {
    /// Shows an error message until it's dismissed.
    func errorAlert(_ title: LocalizedStringKey, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
