import Foundation
import SwiftData

struct CollectionRoute: Hashable {
    let id: String
}

@Model
final class MangaCollection {
    @Attribute(.unique) var id: String
    var name: String
    var subtitle: String
    var iconSymbol: String
    var accentHex: String
    var createdAt: Date
    var updatedAt: Date
    var items: [SavedManga] = []

    init(
        id: String = UUID().uuidString,
        name: String,
        subtitle: String = "",
        iconSymbol: String = "books.vertical.fill",
        accentHex: String = "#5C69F5"
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.iconSymbol = iconSymbol
        self.accentHex = accentHex
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}
