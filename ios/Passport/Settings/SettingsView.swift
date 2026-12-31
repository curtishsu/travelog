import SwiftUI

struct SettingsView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(TripStore.self) private var store
    @State private var confirmsSignOut = false
    @State private var signOutError: String?
    @State private var isAskingForPassword = false
    @State private var isTurningOn = false
    @State private var guestModeError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if store.guestMode {
                        LabeledContent("Guest Mode", value: "On")
                        Button("Turn Off Guest Mode") { isAskingForPassword = true }
                    } else {
                        LabeledContent("Guest Mode", value: "Off")
                        Button("Turn On Guest Mode", action: turnOn).disabled(isTurningOn)
                    }
                } footer: {
                    Text(footer)
                }
                .disabled(!store.hasLoaded)
                Section {
                    NavigationLink { TripGroupsView() } label: { Label("Trip Groups and People", systemImage: "person.2") }
                }
                Section("Account") {
                    if let email = auth.email { LabeledContent("Email", value: email) }
                    Button("Sign Out", role: .destructive) { confirmsSignOut = true }
                    if let signOutError { Text(signOutError).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $isAskingForPassword) { GuestModePasswordView().presentationDetents([.medium, .large]) }
            .errorAlert("Guest Mode is still off", message: $guestModeError)
            .confirmationDialog("Sign out of Travelog?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) {
                    Task {
                        do { try await auth.signOut() } catch { signOutError = error.localizedDescription }
                    }
                }
            }
        }
    }

    private var footer: String {
        if !store.hasLoaded { return "Loading…" }
        return store.guestMode
            ? "Locked entries are hidden, and nothing can be edited. Turning this off needs your account password."
            : "Hides locked entries when you hand someone your phone. You'll need your account password to turn it off again."
    }

    private func turnOn() {
        isTurningOn = true
        Task {
            defer { isTurningOn = false }
            do { try await store.turnOnGuestMode() } catch { guestModeError = error.localizedDescription }
        }
    }
}

/// Asks for the account password, which only goes to the web app to be checked.
private struct GuestModePasswordView: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var password = ""
    @State private var error: String?
    @State private var isChecking = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($isFocused)
                        .submitLabel(.go)
                        .onSubmit(submit)
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("Enter your Travelog account password to show locked entries again.")
                    }
                }
            }
            .disabled(isChecking)
            .navigationTitle("Turn Off Guest Mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isChecking {
                        ProgressView()
                    } else {
                        Button("Turn Off", action: submit).disabled(password.nilIfBlank == nil)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isChecking)
        .onAppear { isFocused = true }
        .onDisappear { password = "" }
        .onChange(of: scenePhase) { if scenePhase == .background { password = "" } }
    }

    private func submit() {
        guard !isChecking, password.nilIfBlank != nil else { return }
        let entered = password
        password = ""
        error = nil
        isChecking = true
        Task {
            defer { isChecking = false }
            do {
                try await store.turnOffGuestMode(password: entered)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                isFocused = true
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
        }
    }
}
