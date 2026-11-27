import Foundation
import Observation

@MainActor
@Observable
final class AppPreferences {
    static let shared = AppPreferences()

    private let defaults: UserDefaults

    var displayName: String {
        didSet { defaults.set(displayName, forKey: Keys.displayName) }
    }

    var avatarSymbol: String {
        didSet { defaults.set(avatarSymbol, forKey: Keys.avatarSymbol) }
    }

    var themePreference: AppThemePreference {
        didSet { defaults.set(themePreference.rawValue, forKey: Keys.themePreference) }
    }

    var accentPalette: AccentPalette {
        didSet { defaults.set(accentPalette.rawValue, forKey: Keys.accentPalette) }
    }

    var libraryGridColumns: Int {
        didSet { defaults.set(libraryGridColumns, forKey: Keys.libraryGridColumns) }
    }

    var useEditorialDescriptionFont: Bool {
        didSet { defaults.set(useEditorialDescriptionFont, forKey: Keys.useEditorialDescriptionFont) }
    }

    var defaultReadingMode: ReadingMode {
        didSet { defaults.set(defaultReadingMode.rawValue, forKey: Keys.defaultReadingMode) }
    }

    var defaultReadingDirection: ReadingDirection {
        didSet { defaults.set(defaultReadingDirection.rawValue, forKey: Keys.defaultReadingDirection) }
    }

    var defaultReaderBackground: ReaderBackgroundTheme {
        didSet { defaults.set(defaultReaderBackground.rawValue, forKey: Keys.defaultReaderBackground) }
    }

    var defaultPageFitMode: ReaderFitMode {
        didSet { defaults.set(defaultPageFitMode.rawValue, forKey: Keys.defaultPageFitMode) }
    }

    var showPersistentPageCounter: Bool {
        didSet { defaults.set(showPersistentPageCounter, forKey: Keys.showPersistentPageCounter) }
    }

    var keepScreenAwakeWhileReading: Bool {
        didSet { defaults.set(keepScreenAwakeWhileReading, forKey: Keys.keepScreenAwakeWhileReading) }
    }

    var useDataSaverImages: Bool {
        didSet { defaults.set(useDataSaverImages, forKey: Keys.useDataSaverImages) }
    }

    var preferredChapterLanguage: String {
        didSet { defaults.set(preferredChapterLanguage, forKey: Keys.preferredChapterLanguage) }
    }

    var preferredMetadataSource: MetadataSourceKind {
        didSet { defaults.set(preferredMetadataSource.rawValue, forKey: Keys.preferredMetadataSource) }
    }

    var weeklyChapterGoal: Int {
        didSet { defaults.set(weeklyChapterGoal, forKey: Keys.weeklyChapterGoal) }
    }

    var verticalPageSpacing: Double {
        didSet { defaults.set(verticalPageSpacing, forKey: Keys.verticalPageSpacing) }
    }

    var recentSearchQueries: [String] {
        didSet { defaults.set(recentSearchQueries, forKey: Keys.recentSearchQueries) }
    }

    var enabledProviderRawValues: [String] {
        didSet { defaults.set(enabledProviderRawValues, forKey: Keys.enabledProviders) }
    }

    var preloadNextChapterEnabled: Bool {
        didSet { defaults.set(preloadNextChapterEnabled, forKey: Keys.preloadNextChapter) }
    }

    var enabledProviders: Set<MetadataSourceKind> {
        let mapped = Set(enabledProviderRawValues.compactMap(MetadataSourceKind.init(rawValue:)))
        return mapped.isEmpty ? Set(MetadataSourceKind.remoteProviders) : mapped
    }

    func isProviderEnabled(_ provider: MetadataSourceKind) -> Bool {
        enabledProviders.contains(provider)
    }

    func setProvider(_ provider: MetadataSourceKind, enabled: Bool) {
        var current = enabledProviders
        if enabled {
            current.insert(provider)
        } else if current.count > 1 {
            current.remove(provider)
        }
        enabledProviderRawValues = MetadataSourceKind.remoteProviders
            .filter { current.contains($0) }
            .map(\.rawValue)
    }

    func recordSearchQuery(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        var updated = recentSearchQueries.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        recentSearchQueries = Array(updated.prefix(8))
    }

    func clearSearchHistory() {
        recentSearchQueries = []
    }

    var contentLanguage: ContentLanguage {
        get { ContentLanguage.from(code: preferredChapterLanguage) }
        set { preferredChapterLanguage = newValue.rawValue }
    }

    private enum Keys {
        static let displayName = "mf.profile.displayName.ru"
        static let avatarSymbol = "mf.profile.avatarSymbol"
        static let themePreference = "mf.appearance.theme"
        static let accentPalette = "mf.appearance.accent"
        static let libraryGridColumns = "mf.appearance.gridColumns"
        static let useEditorialDescriptionFont = "mf.appearance.editorialFont"
        static let defaultReadingMode = "mf.reader.mode"
        static let defaultReadingDirection = "mf.reader.direction"
        static let defaultReaderBackground = "mf.reader.background"
        static let defaultPageFitMode = "mf.reader.fitMode"
        static let showPersistentPageCounter = "mf.reader.pageCounter"
        static let keepScreenAwakeWhileReading = "mf.reader.keepAwake"
        static let useDataSaverImages = "mf.reader.dataSaver"
        static let preferredChapterLanguage = "mf.content.chapterLanguage.ruDefault"
        static let preferredMetadataSource = "mf.content.metadataSource.ruDefault"
        static let weeklyChapterGoal = "mf.stats.weeklyChapterGoal"
        static let verticalPageSpacing = "mf.reader.verticalSpacing"
        static let recentSearchQueries = "mf.discover.recentSearches"
        static let enabledProviders = "mf.providers.enabled.v14"
        static let preloadNextChapter = "mf.reader.preloadNextChapter"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.displayName = defaults.string(forKey: Keys.displayName) ?? "Читатель"
        self.avatarSymbol = defaults.string(forKey: Keys.avatarSymbol) ?? "book.pages.fill"
        self.themePreference = AppThemePreference(rawValue: defaults.string(forKey: Keys.themePreference) ?? "") ?? .system
        self.accentPalette = AccentPalette(rawValue: defaults.string(forKey: Keys.accentPalette) ?? "") ?? .indigo
        let storedCols = defaults.integer(forKey: Keys.libraryGridColumns)
        self.libraryGridColumns = (2...4).contains(storedCols) ? storedCols : 3
        self.useEditorialDescriptionFont = defaults.object(forKey: Keys.useEditorialDescriptionFont) as? Bool ?? false
        self.defaultReadingMode = ReadingMode(rawValue: defaults.string(forKey: Keys.defaultReadingMode) ?? "") ?? .horizontalPaged
        self.defaultReadingDirection = ReadingDirection(rawValue: defaults.string(forKey: Keys.defaultReadingDirection) ?? "") ?? .rightToLeft
        self.defaultReaderBackground = ReaderBackgroundTheme(rawValue: defaults.string(forKey: Keys.defaultReaderBackground) ?? "") ?? .pureBlack
        self.defaultPageFitMode = ReaderFitMode(rawValue: defaults.string(forKey: Keys.defaultPageFitMode) ?? "") ?? .fitWidth
        self.showPersistentPageCounter = defaults.object(forKey: Keys.showPersistentPageCounter) as? Bool ?? true
        self.keepScreenAwakeWhileReading = defaults.object(forKey: Keys.keepScreenAwakeWhileReading) as? Bool ?? true
        self.useDataSaverImages = defaults.object(forKey: Keys.useDataSaverImages) as? Bool ?? false
        self.preferredChapterLanguage = defaults.string(forKey: Keys.preferredChapterLanguage) ?? ContentLanguage.russian.rawValue
        self.preferredMetadataSource = MetadataSourceKind(rawValue: defaults.string(forKey: Keys.preferredMetadataSource) ?? "") ?? .shikimori
        let goal = defaults.integer(forKey: Keys.weeklyChapterGoal)
        self.weeklyChapterGoal = goal > 0 ? goal : 15
        self.verticalPageSpacing = defaults.object(forKey: Keys.verticalPageSpacing) as? Double ?? 0
        self.recentSearchQueries = defaults.stringArray(forKey: Keys.recentSearchQueries) ?? []
        let storedProviders = defaults.stringArray(forKey: Keys.enabledProviders) ?? []
        self.enabledProviderRawValues = storedProviders.isEmpty
            ? MetadataSourceKind.remoteProviders.map(\.rawValue)
            : storedProviders
        self.preloadNextChapterEnabled = defaults.object(forKey: Keys.preloadNextChapter) as? Bool ?? true
    }

    func resetToDefaults() {
        displayName = "Читатель"
        avatarSymbol = "book.pages.fill"
        themePreference = .system
        accentPalette = .indigo
        libraryGridColumns = 3
        useEditorialDescriptionFont = false
        defaultReadingMode = .horizontalPaged
        defaultReadingDirection = .rightToLeft
        defaultReaderBackground = .pureBlack
        defaultPageFitMode = .fitWidth
        showPersistentPageCounter = true
        keepScreenAwakeWhileReading = true
        useDataSaverImages = false
        preferredChapterLanguage = ContentLanguage.russian.rawValue
        preferredMetadataSource = .shikimori
        weeklyChapterGoal = 15
        verticalPageSpacing = 0
        enabledProviderRawValues = MetadataSourceKind.remoteProviders.map(\.rawValue)
        preloadNextChapterEnabled = true
    }
}
