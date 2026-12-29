import Foundation
import Supabase

/// Owns the one Supabase client the app uses, and what's saved on the phone. Supabase keeps the session in the Keychain.
struct Backend {
    let client: SupabaseClient
    let webAppURL: URL?
    let tripCache = TripCache()
    let photos: PhotoLoader

    init(config: AppConfig) {
        webAppURL = config.webAppURL
        client = SupabaseClient(
            supabaseURL: config.supabaseURL,
            supabaseKey: config.supabaseAnonKey,
            options: SupabaseClientOptions(
                auth: SupabaseClientOptions.AuthOptions(emitLocalSessionAsInitialSession: true)
            )
        )
        photos = PhotoLoader(links: PhotoLinks(client: client))
    }

    /// Opens this person's saved data and deletes anyone else's.
    func activateLocalData(for userID: UUID) async {
        await tripCache.activate(userID)
        await photos.activate(userID)
    }

    func clearLocalData() async {
        await tripCache.clear()
        await photos.clear()
    }
}
