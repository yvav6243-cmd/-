import SwiftUI
import SwiftData

@main
struct MangaFlowApp: App {
    private let modelContainer: ModelContainer
    @State private var appContainer = AppContainer()

    init() {
        self.modelContainer = PersistenceController.makeContainer()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(appContainer)
        }
        .modelContainer(modelContainer)
    }
}
