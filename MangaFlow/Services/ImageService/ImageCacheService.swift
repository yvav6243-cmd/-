import Foundation
import UIKit
import CryptoKit

actor ImageDownloadCoordinator {
    private var inFlightTasks: [String: Task<UIImage, Error>] = [:]
    private let httpClient: HTTPClientProtocol

    init(httpClient: HTTPClientProtocol) {
        self.httpClient = httpClient
    }

    func download(url: URL, cacheKey: String) async throws -> UIImage {
        if let existingTask = inFlightTasks[cacheKey] {
            return try await existingTask.value
        }

        let task = Task<UIImage, Error> {
            if url.isFileURL {
                let data = try Data(contentsOf: url)
                guard let image = UIImage(data: data) else {
                    throw NetworkError.decodingFailed("Invalid local image format")
                }
                return image
            } else {
                let data = try await httpClient.fetchData(from: url, useCache: true)
                guard let image = UIImage(data: data) else {
                    throw NetworkError.decodingFailed("Invalid remote image data")
                }
                return image
            }
        }

        inFlightTasks[cacheKey] = task
        defer { inFlightTasks[cacheKey] = nil }
        return try await task.value
    }
}

final class ImageCacheService {
    static let shared = ImageCacheService()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let coordinator: ImageDownloadCoordinator
    private let fileManager = FileManager.default
    private let diskDirectory: URL
    private var memoryWarningObserver: NSObjectProtocol?

    init(httpClient: HTTPClientProtocol = HTTPClient.shared) {
        self.coordinator = ImageDownloadCoordinator(httpClient: httpClient)
        self.memoryCache.countLimit = 180
        self.memoryCache.totalCostLimit = 90 * 1024 * 1024

        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = caches.appendingPathComponent("MangaFlowImageDiskCache", isDirectory: true)
        self.diskDirectory = dir
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.memoryCache.removeAllObjects()
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func cachedMemoryImage(for url: URL) -> UIImage? {
        let key = cacheKey(for: url) as NSString
        return memoryCache.object(forKey: key)
    }

    func image(for url: URL) async throws -> UIImage {
        let key = cacheKey(for: url)
        if let memImage = memoryCache.object(forKey: key as NSString) {
            return memImage
        }

        if !url.isFileURL, let diskImage = loadFromDisk(key: key) {
            let cost = Int(diskImage.size.width * diskImage.size.height * 4)
            memoryCache.setObject(diskImage, forKey: key as NSString, cost: cost)
            return diskImage
        }

        let downloaded = try await coordinator.download(url: url, cacheKey: key)
        let cost = Int(downloaded.size.width * downloaded.size.height * 4)
        memoryCache.setObject(downloaded, forKey: key as NSString, cost: cost)

        if !url.isFileURL {
            saveToDisk(image: downloaded, key: key)
        }
        return downloaded
    }

    func prefetch(urls: [URL]) {
        for url in urls.prefix(4) {
            let key = cacheKey(for: url)
            if memoryCache.object(forKey: key as NSString) != nil {
                continue
            }
            Task.detached(priority: .utility) { [weak self] in
                _ = try? await self?.image(for: url)
            }
        }
    }

    func diskCacheUsageBytes() -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: diskDirectory,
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

    func clearAllCaches() {
        memoryCache.removeAllObjects()
        try? fileManager.removeItem(at: diskDirectory)
        try? fileManager.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        HTTPClient.shared.clearNetworkCache()
    }

    private func cacheKey(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func diskFileURL(for key: String) -> URL {
        diskDirectory.appendingPathComponent("\(key).jpg")
    }

    private func loadFromDisk(key: String) -> UIImage? {
        let path = diskFileURL(for: key)
        guard let data = try? Data(contentsOf: path) else { return nil }
        return UIImage(data: data)
    }

    private func saveToDisk(image: UIImage, key: String) {
        let path = diskFileURL(for: key)
        Task.detached(priority: .background) {
            guard let data = image.jpegData(compressionQuality: 0.88) else { return }
            try? data.write(to: path, options: .atomic)
        }
    }
}
