import Foundation
import Observation
import Supabase

@MainActor
@Observable
final class AuthStore {
    enum State: Equatable {
        case loading
        case signedOut
        case signedIn(UUID)
    }

    enum SignUpResult {
        case signedIn
        case needsEmailConfirmation
    }

    private(set) var state: State = .loading
    private(set) var email: String?
    private let backend: Backend
    private var client: SupabaseClient { backend.client }

    init(backend: Backend) {
        self.backend = backend
    }

    func observe() async {
        for await (_, session) in client.auth.authStateChanges {
            email = session?.user.email
            if let session {
                // Token refreshes arrive here too, and must not redraw the whole app.
                guard state != .signedIn(session.user.id) else { continue }
                await backend.activateLocalData(for: session.user.id)
                state = .signedIn(session.user.id)
            } else {
                state = .signedOut
                await backend.clearLocalData()
            }
        }
    }

    func signIn(email: String, password: String) async throws {
        _ = try await client.auth.signIn(email: email, password: password)
    }

    func signUp(email: String, password: String) async throws -> SignUpResult {
        switch try await client.auth.signUp(email: email, password: password) {
        case .session: return .signedIn
        case .user: return .needsEmailConfirmation
        }
    }

    /// Signs out of this device only, so the web app stays signed in.
    func signOut() async throws {
        try await client.auth.signOut(scope: .local)
    }
}
