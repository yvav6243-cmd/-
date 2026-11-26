import Foundation
import SwiftData

enum PersistenceController {
    static let schema = Schema([
        SavedManga.self,
        MangaCollection.self,
        ChapterProgressRecord.self,
        ReadingSessionRecord.self
    ])

    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let configuration = ModelConfiguration(
            "MangaFlowStore",
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // Fallback to an in-memory store rather than crashing if disk store cannot be opened
            let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            guard let fallback = try? ModelContainer(for: schema, configurations: [fallbackConfig]) else {
                fatalError("Unable to initialize SwiftData ModelContainer: \(error.localizedDescription)")
            }
            return fallback
        }
    }
}
