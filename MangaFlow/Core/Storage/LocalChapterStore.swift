import Foundation
import UIKit

struct LocalChapterDescriptor: Codable, Identifiable, Hashable {
    let id: String
    let mangaId: String
    let numberText: String
    let numberValue: Double?
    let title: String?
    let createdAt: Date
    let pageFileNames: [String]
}

final class LocalChapterStore {
    static let shared = LocalChapterStore()

    private let fileManager = FileManager.default

    private var rootDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = appSupport.appendingPathComponent("MangaFlowLocalContent", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var coversDirectory: URL {
        let dir = rootDirectory.appendingPathComponent("Covers", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func mangaDirectory(for mangaId: String) -> URL {
        let safeId = sanitizedComponent(mangaId)
        let dir = rootDirectory.appendingPathComponent("Manga_\(safeId)", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func manifestURL(for mangaId: String) -> URL {
        mangaDirectory(for: mangaId).appendingPathComponent("chapters.json")
    }

    func saveCustomCoverImage(_ data: Data, mangaId: String) throws -> URL {
        let filename = "\(sanitizedComponent(mangaId))_cover.jpg"
        let destination = coversDirectory.appendingPathComponent(filename)
        if let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.88) {
            try jpeg.write(to: destination, options: .atomic)
        } else {
            try data.write(to: destination, options: .atomic)
        }
        return destination
    }

    func listChapters(for mangaId: String) -> [Chapter] {
        let descriptors = loadDescriptors(for: mangaId)
        return descriptors
            .sorted { ($0.numberValue ?? 0) < ($1.numberValue ?? 0) }
            .map { desc in
                Chapter(
                    id: desc.id,
                    mangaId: desc.mangaId,
                    providerId: desc.id,
                    contentSource: .localOffline,
                    number: desc.numberValue,
                    numberText: desc.numberText,
                    volumeText: nil,
                    title: desc.title,
                    languageCode: "ru",
                    translationGroupId: "local-offline",
                    scanlationGroup: "Локальный импорт (RU)",
                    publishedAt: desc.createdAt,
                    pageCount: desc.pageFileNames.count,
                    deliveryKind: .localFiles,
                    externalURL: nil
                )
            }
    }

    func loadPages(mangaId: String, chapterId: String) -> [ChapterPage] {
        let descriptors = loadDescriptors(for: mangaId)
        guard let match = descriptors.first(where: { $0.id == chapterId }) else { return [] }
        let chapterFolder = mangaDirectory(for: mangaId)
            .appendingPathComponent(sanitizedComponent(chapterId), isDirectory: true)
        return match.pageFileNames.enumerated().map { idx, name in
            ChapterPage(
                index: idx,
                remoteURL: nil,
                localFileURL: chapterFolder.appendingPathComponent(name)
            )
        }
    }

    @discardableResult
    func importChapterImages(
        mangaId: String,
        chapterNumberText: String,
        chapterTitle: String?,
        imageURLs: [URL]
    ) throws -> Chapter {
        var collectedImageURLs: [URL] = []

        for url in imageURLs {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing { url.stopAccessingSecurityScopedResource() }
            }

            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let enumerator = fileManager.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    let folderFiles = enumerator.compactMap { $0 as? URL }
                        .filter { Self.isSupportedImageExtension($0.pathExtension) }
                        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    collectedImageURLs.append(contentsOf: folderFiles)
                }
            } else if Self.isSupportedImageExtension(url.pathExtension) {
                collectedImageURLs.append(url)
            }
        }

        guard !collectedImageURLs.isEmpty else {
            throw NetworkError.contentUnavailable("В выбранных элементах не найдено поддерживаемых изображений (.jpg, .png, .webp, .heic).")
        }

        let chapterId = "local-\(UUID().uuidString)"
        let chapterFolder = mangaDirectory(for: mangaId)
            .appendingPathComponent(sanitizedComponent(chapterId), isDirectory: true)
        try fileManager.createDirectory(at: chapterFolder, withIntermediateDirectories: true)

        var savedFileNames: [String] = []
        for (index, sourceURL) in collectedImageURLs.enumerated() {
            let accessing = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessing { sourceURL.stopAccessingSecurityScopedResource() }
            }
            let ext = sourceURL.pathExtension.isEmpty ? "jpg" : sourceURL.pathExtension.lowercased()
            let targetName = String(format: "page_%04d.%@", index + 1, ext)
            let targetURL = chapterFolder.appendingPathComponent(targetName)
            let data = try Data(contentsOf: sourceURL)
            try data.write(to: targetURL, options: .atomic)
            savedFileNames.append(targetName)
        }

        let cleanNumber = chapterNumberText.trimmingCharacters(in: .whitespacesAndNewlines)
        let numeric = Double(cleanNumber)
        let descriptor = LocalChapterDescriptor(
            id: chapterId,
            mangaId: mangaId,
            numberText: cleanNumber.isEmpty ? "1" : cleanNumber,
            numberValue: numeric,
            title: chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date(),
            pageFileNames: savedFileNames
        )

        var existing = loadDescriptors(for: mangaId)
        existing.append(descriptor)
        try saveDescriptors(existing, for: mangaId)

        return Chapter(
            id: descriptor.id,
            mangaId: mangaId,
            providerId: descriptor.id,
            contentSource: .localOffline,
            number: descriptor.numberValue,
            numberText: descriptor.numberText,
            volumeText: nil,
            title: descriptor.title,
            languageCode: "ru",
            translationGroupId: "local-offline",
            scanlationGroup: "Локальный импорт (RU)",
            publishedAt: descriptor.createdAt,
            pageCount: savedFileNames.count,
            deliveryKind: .localFiles,
            externalURL: nil
        )
    }

    func deleteLocalChapter(mangaId: String, chapterId: String) {
        var descriptors = loadDescriptors(for: mangaId)
        descriptors.removeAll { $0.id == chapterId }
        try? saveDescriptors(descriptors, for: mangaId)
        let folder = mangaDirectory(for: mangaId).appendingPathComponent(sanitizedComponent(chapterId), isDirectory: true)
        try? fileManager.removeItem(at: folder)
    }

    func totalDiskUsageBytes() -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func clearAllImportedFiles() {
        try? fileManager.removeItem(at: rootDirectory)
    }

    private func loadDescriptors(for mangaId: String) -> [LocalChapterDescriptor] {
        let url = manifestURL(for: mangaId)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([LocalChapterDescriptor].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveDescriptors(_ descriptors: [LocalChapterDescriptor], for mangaId: String) throws {
        let data = try JSONEncoder().encode(descriptors)
        try data.write(to: manifestURL(for: mangaId), options: .atomic)
    }

    private func sanitizedComponent(_ input: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return input.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
            .reduce(into: "") { $0.append($1) }
    }

    static func isSupportedImageExtension(_ ext: String) -> Bool {
        ["jpg", "jpeg", "png", "webp", "heic", "heif", "gif"].contains(ext.lowercased())
    }
}
