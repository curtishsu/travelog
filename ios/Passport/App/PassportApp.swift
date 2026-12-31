import SwiftUI

@main
struct PassportApp: App {
    private let backend: Backend?

    init() {
        Performance.markLaunch()
        backend = AppConfig.current.map(Backend.init(config:))
    }

    var body: some Scene {
        WindowGroup {
            if let backend {
                RootView(backend: backend)
            } else {
                ContentUnavailableView(
                    "Keys missing",
                    systemImage: "key",
                    description: Text("Copy Config/Secrets.example.xcconfig to Config/Secrets.xcconfig, fill it in, and build again.")
                )
            }
        }
    }
}
