import SwiftUI

struct AuthView: View {
    private enum Mode { case signIn, signUp }
    private enum Field { case email, password, confirmation }

    @Environment(AuthStore.self) private var auth
    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var message: String?
    @State private var isError = false
    @State private var isSubmitting = false
    @FocusState private var focus: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                    SecureField("Password", text: $password)
                        .textContentType(mode == .signIn ? .password : .newPassword)
                        .focused($focus, equals: .password)
                        .submitLabel(mode == .signIn ? .go : .next)
                        .onSubmit { mode == .signIn ? submit() : (focus = .confirmation) }
                    if mode == .signUp {
                        SecureField("Confirm password", text: $confirmation)
                            .textContentType(.newPassword)
                            .focused($focus, equals: .confirmation)
                            .submitLabel(.go)
                            .onSubmit(submit)
                    }
                } footer: {
                    if let message {
                        Text(message).foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                }

                Section {
                    Button(action: submit) {
                        HStack {
                            Text(mode == .signIn ? "Sign In" : "Create Account").fontWeight(.semibold)
                            if isSubmitting { ProgressView() }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(!canSubmit)
                }

                Section {
                    Button(mode == .signIn ? "New here? Create an account" : "Have an account? Sign in") {
                        withAnimation { mode = mode == .signIn ? .signUp : .signIn }
                        message = nil
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle(mode == .signIn ? "Welcome Back" : "Create Account")
        }
    }

    private var canSubmit: Bool {
        !isSubmitting && email.nilIfBlank != nil && !password.isEmpty && (mode == .signIn || !confirmation.isEmpty)
    }

    private func submit() {
        guard canSubmit else { return }
        guard mode == .signIn || password == confirmation else {
            show("Passwords don't match.", isError: true)
            return
        }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        isSubmitting = true
        message = nil
        Task {
            defer { isSubmitting = false }
            do {
                switch mode {
                case .signIn:
                    try await auth.signIn(email: address, password: password)
                case .signUp:
                    if try await auth.signUp(email: address, password: password) == .needsEmailConfirmation {
                        mode = .signIn
                        show("Check your email to confirm the account, then sign in.", isError: false)
                    }
                }
            } catch {
                show(error.localizedDescription, isError: true)
            }
        }
    }

    private func show(_ text: String, isError: Bool) {
        message = text
        self.isError = isError
    }
}
