import Foundation
import Supabase
import UIKit

/// The only place that reads or writes journal data. Views and stores never touch Supabase
/// directly, so a step such as encryption can be added here without changing the screens.
struct TripRepository {
    private let client: SupabaseClient
    private let photos: PhotoLoader
    private let cache: TripCache
    /// Nil when no web app address is set. Trips are then read from Supabase and can't be changed.
    private let api: WebAPI?

    init(backend: Backend) {
        client = backend.client
        photos = backend.photos
        cache = backend.tripCache
        let client = backend.client
        api = backend.webAppURL.map { WebAPI(baseURL: $0) { try await client.auth.session.accessToken } }
    }

    /// Changes go through the web app, because only its server can encrypt journal text.
    var canEdit: Bool { api != nil }

    // MARK: Trips

    /// The trips saved on this phone after the last successful load.
    func savedTrips(for userID: UUID) async -> [Trip]? {
        guard let data = await cache.trips(for: userID) else { return nil }
        do {
            return try decodeTrips(data)
        } catch {
            // Most likely saved by another version of the app.
            await cache.removeTrips(for: userID)
            return nil
        }
    }

    /// The latest trips, and the response to save once they're accepted.
    func fetchTrips() async throws -> (trips: [Trip], response: Data) {
        let request = Performance.Interval("trips request")
        let data = try await fetchTripData()
        request.end()
        Performance.log("trips response", kilobytes: data.count / 1024)
        return (try decodeTrips(data), data)
    }

    func saveTrips(_ response: Data, for userID: UUID) async {
        await cache.saveTrips(response, for: userID)
    }

    func saveTrips(_ trips: [Trip], for userID: UUID) async {
        guard let data = try? JSONEncoder().encode(TripsResponse(trips: trips)) else { return }
        await cache.saveTrips(data, for: userID)
    }

    private func decodeTrips(_ data: Data) throws -> [Trip] {
        try Performance.measure("trips decode") {
            // The web app wraps the list in an object. Supabase returns the list itself.
            data.first == UInt8(ascii: "[")
                ? try JSONDecoder().decode([Trip].self, from: data)
                : try JSONDecoder().decode(TripsResponse.self, from: data).trips
        }
    }

    /// Reads through the web app when it's configured, because only its server can decrypt journal
    /// text. A failure there is shown rather than falling back to Supabase, which would return
    /// encrypted text.
    private func fetchTripData() async throws -> Data {
        if let api { return try await api.data("api/trips", query: ["include": "details"]) }
        let response: PostgrestResponse<Void> = try await client
            .from("trips")
            .select(
                """
                *, trip_links(*), trip_types(*),
                trip_days(*, trip_locations(*), photos(*), trip_day_hashtags(*), trip_day_paragraphs(*)),
                trip_companion_groups(trip_group_id), trip_companion_people(person_id)
                """
            )
            .order("start_date", ascending: false)
            .order("day_index", ascending: true, referencedTable: "trip_days")
            .execute()
        return response.data
    }

    // MARK: Changes

    /// Creates the trip and returns its id. The server also makes a day for each date.
    func createTrip(_ trip: TripCreate) async throws -> (id: UUID, overlap: OverlapWarning?) {
        let response: CreatedTripResponse = try await editingAPI().send("POST", "api/trips", body: trip)
        return (response.trip.id, response.overlapWarning)
    }

    func fetchTrip(_ id: UUID) async throws -> Trip {
        let response: TripResponse = try await editingAPI().get("api/trips/\(id.apiValue)")
        return response.trip
    }

    func updateTrip(_ id: UUID, _ update: TripUpdate) async throws -> (trip: Trip, overlap: OverlapWarning?) {
        let response: TripResponse = try await editingAPI().send("PATCH", "api/trips/\(id.apiValue)", body: update)
        return (response.trip, response.overlapWarning)
    }

    func deleteTrip(_ id: UUID) async throws {
        try await editingAPI().delete("api/trips/\(id.apiValue)")
    }

    func updateDay(_ dayIndex: Int, of tripID: UUID, _ update: DayUpdate) async throws -> TripDay {
        let response: DayResponse = try await editingAPI()
            .send("PATCH", "api/trips/\(tripID.apiValue)/days/\(dayIndex)", body: update)
        return response.tripDay
    }

    func searchPlaces(_ query: String) async throws -> [PlaceSuggestion] {
        let response: PlacesResponse = try await editingAPI().get("api/locations/search", query: ["q": query])
        return response.suggestions
    }

    func uploadPhoto(
        _ jpeg: Data, tripID: UUID, dayID: UUID, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> TripPhoto {
        let response: PhotoResponse = try await editingAPI().upload(
            "api/photos/upload",
            jpeg: jpeg,
            fields: ["tripId": tripID.apiValue, "tripDayId": dayID.apiValue],
            progress: progress
        )
        return response.photo
    }

    func deletePhoto(_ id: UUID) async throws {
        try await editingAPI().delete("api/photos/\(id.apiValue)")
    }

    // MARK: Companions

    func savedCompanions(for userID: UUID) async -> Companions? { await cache.companions(for: userID) }
    func saveCompanions(_ companions: Companions, for userID: UUID) async { await cache.saveCompanions(companions, for: userID) }

    func fetchCompanions() async throws -> Companions {
        let api = try editingAPI()
        async let people: PeopleResponse = api.get("api/people")
        async let groups: GroupsResponse = api.get("api/trip-groups")
        return try await Companions(people: people.people, groups: groups.groups)
    }

    func createPerson(_ input: PersonInput) async throws -> Person {
        let response: PersonResponse = try await editingAPI().send("POST", "api/people", body: input)
        return response.person
    }

    func updatePerson(_ id: UUID, _ input: PersonInput) async throws -> Person {
        let response: PersonResponse = try await editingAPI().send("PATCH", "api/people/\(id.apiValue)", body: input)
        return response.person
    }

    func deletePerson(_ id: UUID) async throws {
        try await editingAPI().delete("api/people/\(id.apiValue)")
    }

    func createGroup(_ input: GroupInput) async throws -> TripGroup {
        let response: GroupResponse = try await editingAPI().send("POST", "api/trip-groups", body: input)
        return response.group
    }

    func updateGroup(_ id: UUID, _ input: GroupInput) async throws -> TripGroup {
        let response: GroupResponse = try await editingAPI().send("PATCH", "api/trip-groups/\(id.apiValue)", body: input)
        return response.group
    }

    func deleteGroup(_ id: UUID) async throws {
        try await editingAPI().delete("api/trip-groups/\(id.apiValue)")
    }

    private func editingAPI() throws -> WebAPI {
        guard let api else { throw APIError(message: "Editing isn't set up in this copy of the app.") }
        return api
    }

    // MARK: Photos

    /// Every photo in the app loads through here.
    func photo(for storedURL: String, target: PhotoTarget) async -> UIImage? {
        await photos.image(for: storedURL, target: target)
    }

    func cachedPhoto(for storedURL: String, target: PhotoTarget) -> UIImage? {
        photos.cachedImage(for: storedURL, target: target)
    }

    /// Gets links for photos that are about to appear, in a few requests instead of one each.
    func preparePhotos(_ storedURLs: [String]) async {
        await photos.prepare(storedURLs)
    }

    // MARK: Guest Mode

    func savedGuestMode(for userID: UUID) async -> Bool? { await cache.guestMode(for: userID) }
    func saveGuestMode(_ enabled: Bool, for userID: UUID) async { await cache.saveGuestMode(enabled, for: userID) }

    func fetchGuestMode() async throws -> Bool {
        let rows: [GuestModeRow] = try await client
            .from("user_settings")
            .select("guest_mode_enabled")
            .execute()
            .value
        return rows.first?.guestModeEnabled ?? false
    }

    func turnOnGuestMode() async throws {
        if let api {
            let _: GuestModeResponse = try await api.send("PATCH", "api/settings/guest-mode", body: GuestModeUpdate(guestModeEnabled: true))
            return
        }
        let userID = try await client.auth.session.user.id
        try await client
            .from("user_settings")
            .upsert(GuestModeUpsert(userID: userID, guestModeEnabled: true), onConflict: "user_id")
            .execute()
    }

    /// The web app checks the password. This session stays as it is, whatever the answer.
    func turnOffGuestMode(password: String) async throws {
        guard let api else {
            throw APIError(message: "This copy of the app can't check your password. Turn Guest Mode off on the website instead.")
        }
        do {
            let _: GuestModeResponse = try await api.send(
                "PATCH", "api/settings/guest-mode", body: GuestModeUpdate(guestModeEnabled: false, password: password)
            )
        } catch let error as APIError {
            throw Self.passwordError(error)
        }
    }

    /// The server answers 401 for a wrong password and for an expired sign-in, with different words.
    static func passwordError(_ error: APIError) -> APIError {
        guard error.status == 401, let message = error.serverMessage, message != "Unauthorized" else { return error }
        let wrong = ["incorrect password.", "invalid_grant", "invalid login credentials"]
        return APIError(message: wrong.contains(message.lowercased()) ? "That password isn't right. Try again." : message)
    }
}

private struct TripsResponse: Codable {
    let trips: [Trip]
}

private struct TripResponse: Decodable {
    let trip: Trip
    let overlapWarning: OverlapWarning?
}

private struct CreatedTripResponse: Decodable {
    struct CreatedTrip: Decodable { let id: UUID }
    let trip: CreatedTrip
    let overlapWarning: OverlapWarning?
}

private struct DayResponse: Decodable {
    let tripDay: TripDay
}

private struct PhotoResponse: Decodable {
    let photo: TripPhoto
}

private struct PeopleResponse: Decodable { let people: [Person] }
private struct PersonResponse: Decodable { let person: Person }
private struct GroupsResponse: Decodable { let groups: [TripGroup] }
private struct GroupResponse: Decodable { let group: TripGroup }

private struct PlacesResponse: Decodable {
    let suggestions: [PlaceSuggestion]
}

private struct GuestModeRow: Decodable {
    let guestModeEnabled: Bool
    enum CodingKeys: String, CodingKey { case guestModeEnabled = "guest_mode_enabled" }
}

private struct GuestModeUpdate: Encodable {
    let guestModeEnabled: Bool
    var password: String?
}

private struct GuestModeResponse: Decodable { let guestModeEnabled: Bool }

private struct GuestModeUpsert: Encodable {
    let userID: UUID
    let guestModeEnabled: Bool
    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case guestModeEnabled = "guest_mode_enabled"
    }
}
