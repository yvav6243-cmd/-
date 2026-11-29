import Foundation
import UIKit
import CryptoKit

struct ImageCacheMetrics: Equatable {
    let memoryHits: Int
    let diskHits: Int
    let networkFetches: Int
    let cancelledPrefetches: Int
    let diskBytes: Int64
    let diskFileCount: Int
}

/// Manages off-main-thread raw-byte disk persistence and automatic LRU cache eviction.
/// Saves original downloaded image bytes losslessly (zero JPEG re-encoding -> preserves full resolution & eliminates CPU spikes).
actor ImageDiskCacheStore {
    private let diskDirectory: URL
    private let maxDiskBytes: Int64
    private let trimTargetBytes: Int64
    private var writesSinceLastPrune: Int = 0

    init(directory: URL, maxDiskBytes: Int64 = 350 * 1024 * 1024) {
        self.diskDirectory = directory
        self.maxDiskBytes = maxDiskBytes
        self.trimTargetBytes = Int64(Double(maxDiskBytes) * 0.80)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    func loadRawData(forKey key: String) -> Data? {
        let primaryPath = fileURL(forKey: key, ext: "img")
        let legacyPath = fileURL(forKey: key, ext: "jpg")
        let fm = FileManager.default

        let targetURL: URL
        if fm.fileExists(atPath: primaryPath.path) {
            targetURL = primaryPath
        } else if fm.fileExists(atPath: legacyPath.path) {
            targetURL = legacyPath
        } else {
            return nil
        }

        guard let data = try? Data(contentsOf: targetURL, options: .mappedIfSafe), !data.isEmpty else {
            return nil
        }

        // Touch modification timestamp asynchronously for accurate LRU ordering
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: targetURL.path)
        return data
    }

    func saveRawData(_ data: Data, forKey key: String) {
        guard !data.isEmpty else { return }
        let path = fileURL(forKey: key, ext: "img")
        try? data.write(to: path, options: .atomic)

        writesSinceLastPrune += 1
        if writesSinceLastPrune >= 20 {
            writesSinceLastPrune = 0
            pruneIfNeeded()
        }
    }

    func hasFile(forKey key: String) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: fileURL(forKey: key, ext: "img").path)
            || fm.fileExists(atPath: fileURL(forKey: key, ext: "jpg").path)
    }

    func usageStats() -> (bytes: Int64, fileCount: Int) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else {
            return (0, 0)
        }

        var totalBytes: Int64 = 0
        var count = 0
        for case let url as URL in enumerator {
            if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true,
               let size = vals.fileSize {
                totalBytes += Int64(size)
                count += 1
            }
        }
        return (totalBytes, count)
    }

    func pruneIfNeeded() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: .skipsHiddenFiles
        ) else {
            return
        }

        var entries: [(url: URL, size: Int64, modified: Date)] = []
        var totalSize: Int64 = 0

        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true else { continue }
            let size = Int64(vals.fileSize ?? 0)
            let modified = vals.contentModificationDate ?? .distantPast
            totalSize += size
            entries.append((url, size, modified))
        }

        guard totalSize > maxDiskBytes else { return }

        // Evict least-recently-used files first until we reach 80% of the disk cap
        entries.sort { $0.modified < $1.modified }
        for entry in entries {
            guard totalSize > trimTargetBytes else { break }
            try? fm.removeItem(at: entry.url)
            totalSize -= entry.size
        }
    }

    func clearAll() {
        let fm = FileManager.default
        try? fm.removeItem(at: diskDirectory)
        try? fm.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        writesSinceLastPrune = 0
    }

    private func fileURL(forKey key: String, ext: String) -> URL {
        diskDirectory.appendingPathComponent("\(key).\(ext)")
    }
}

/// Coordinates in-flight image download deduplication, off-main-thread decoding,
/// prioritized prefetching, and automatic cancellation of obsolete prefetch tasks.
actor ImageDownloadCoordinator {
    private var inFlightTasks: [String: Task<(image: UIImage, rawData: Data?), Error>] = [:]
    private var prefetchTasks: [String: Task<Void, Never>] = [:]
    private var activeBackgroundCount: Int = 0
    private let maxConcurrentBackgroundPrefetches = 3
    private let httpClient: HTTPClientProtocol
    private(set) var cancelledPrefetchCount: Int = 0

    init(httpClient: HTTPClientProtocol) {
        self.httpClient = httpClient
    }

    func download(url: URL, cacheKey: String) async throws -> (image: UIImage, rawData: Data?) {
        if let existingTask = inFlightTasks[cacheKey] {
            return try await existingTask.value
        }

        let client = httpClient
        let task = Task<(image: UIImage, rawData: Data?), Error> {
            let data: Data
            if url.isFileURL {
                data = try Data(contentsOf: url, options: .mappedIfSafe)
            } else {
                data = try await client.fetchData(from: url, useCache: true)
            }

            try Task.checkCancellation()
            guard let decoded = Self.decodeAndPrepareImage(from: data) else {
                throw NetworkError.decodingFailed("Invalid image format")
            }
            return (decoded, url.isFileURL ? nil : data)
        }

        inFlightTasks[cacheKey] = task
        defer { inFlightTasks[cacheKey] = nil }
        return try await task.value
    }

    func registerPrefetch(
        key: String,
        priority: TaskPriority,
        work: @escaping @Sendable () async -> Void
    ) {
        guard prefetchTasks[key] == nil, inFlightTasks[key] == nil else { return }

        let task = Task.detached(priority: priority) { [weak self] in
            var acquiredSlot = false
            if priority == .utility || priority == .background {
                acquiredSlot = await self?.acquireBackgroundSlot() ?? false
            }
            defer {
                let shouldRelease = acquiredSlot
                Task { [weak self] in
                    if shouldRelease {
                        await self?.releaseBackgroundSlot()
                    }
                    await self?.removePrefetchEntry(key: key)
                }
            }
            guard !Task.isCancelled else { return }
            await work()
        }
        prefetchTasks[key] = task
    }

    func cancelPrefetchesNotIn(_ retainedKeys: Set<String>) {
        var toRemove: [String] = []
        for (key, task) in prefetchTasks where !retainedKeys.contains(key) {
            task.cancel()
            toRemove.append(key)
            cancelledPrefetchCount += 1
        }
        for key in toRemove {
            prefetchTasks[key] = nil
        }
    }

    func cancelAllPrefetches() {
        for (_, task) in prefetchTasks {
            task.cancel()
            cancelledPrefetchCount += 1
        }
        prefetchTasks.removeAll()
    }

    private func removePrefetchEntry(key: String) {
        prefetchTasks[key] = nil
    }

    private func acquireBackgroundSlot() async -> Bool {
        while activeBackgroundCount >= maxConcurrentBackgroundPrefetches && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        if !Task.isCancelled {
            activeBackgroundCount += 1
            return true
        }
        return false
    }

    private func releaseBackgroundSlot() {
        activeBackgroundCount = max(0, activeBackgroundCount - 1)
    }

    /// Decodes image bytes off the main thread and triggers hardware bitmap preparation (`preparingForDisplay`)
    /// so SwiftUI renders full-resolution pages without frame drops while scrolling.
    nonisolated static func decodeAndPrepareImage(from data: Data) -> UIImage? {
        guard let rawImage = UIImage(data: data) else { return nil }
        return rawImage.preparingForDisplay() ?? rawImage
    }
}

final class ImageCacheService: @unchecked Sendable {
    static let shared = ImageCacheService()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let coordinator: ImageDownloadCoordinator
    private let diskStore: ImageDiskCacheStore
    private let diskDirectory: URL
    private var memoryWarningObserver: NSObjectProtocol?

    // Lightweight thread-safe telemetry counters
    private let statsLock = NSLock()
    private var memoryHits: Int = 0
    private var diskHits: Int = 0
    private var networkFetches: Int = 0

    init(
        httpClient: HTTPClientProtocol = HTTPClient.shared,
        diskDirectory: URL? = nil,
        maxDiskBytes: Int64 = 350 * 1024 * 1024,
        maxMemoryBytes: Int = 140 * 1024 * 1024
    ) {
        self.coordinator = ImageDownloadCoordinator(httpClient: httpClient)
        self.memoryCache.countLimit = 240
        self.memoryCache.totalCostLimit = maxMemoryBytes

        let resolvedDir: URL
        if let diskDirectory {
            resolvedDir = diskDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            resolvedDir = caches.appendingPathComponent("MangaFlowImageDiskCache", isDirectory: true)
        }
        self.diskDirectory = resolvedDir
        self.diskStore = ImageDiskCacheStore(directory: resolvedDir, maxDiskBytes: maxDiskBytes)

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

    /// Synchronous zero-allocation memory cache lookup for frame-0 rendering.
    func cachedMemoryImage(for url: URL) -> UIImage? {
        let key = cacheKey(for: url) as NSString
        if let hit = memoryCache.object(forKey: key) {
            recordMemoryHit()
            return hit
        }
        return nil
    }

    func image(for url: URL) async throws -> UIImage {
        let key = cacheKey(for: url)

        // Tier 1: In-memory decoded image cache (instantaneous)
        if let memImage = memoryCache.object(forKey: key as NSString) {
            recordMemoryHit()
            return memImage
        }

        // Tier 2: Off-main-thread lossless disk cache + background pre-decode
        if !url.isFileURL, let diskData = await diskStore.loadRawData(forKey: key) {
            if let decoded = await Task.detached(priority: .userInitiated, operation: {
                ImageDownloadCoordinator.decodeAndPrepareImage(from: diskData)
            }).value {
                recordDiskHit()
                storeInMemory(decoded, key: key)
                return decoded
            }
        }

        // Tier 3: Deduplicated network fetch + original raw-byte disk save (zero quality loss)
        let result = try await coordinator.download(url: url, cacheKey: key)
        recordNetworkFetch()
        storeInMemory(result.image, key: key)

        if let rawData = result.rawData, !url.isFileURL {
            Task.detached(priority: .utility) { [diskStore] in
                await diskStore.saveRawData(rawData, forKey: key)
            }
        }

        return result.image
    }

    /// Intelligently prioritizes pages near the current reading position, progressively loads
    /// upcoming pages in background, and cancels obsolete prefetches outside the active window.
    func updatePrefetchWindow(priorityURLs: [URL], backgroundURLs: [URL]) {
        let priorityPairs = priorityURLs.map { (url: $0, key: cacheKey(for: $0)) }
        let backgroundPairs = backgroundURLs.map { (url: $0, key: cacheKey(for: $0)) }
        let retainedKeys = Set(priorityPairs.map(\.key) + backgroundPairs.map(\.key))

        Task.detached(priority: .userInitiated) { [weak self, coordinator] in
            await coordinator.cancelPrefetchesNotIn(retainedKeys)

            guard let self else { return }

            for pair in priorityPairs {
                if self.memoryCache.object(forKey: pair.key as NSString) != nil { continue }
                await coordinator.registerPrefetch(key: pair.key, priority: .userInitiated) { [weak self] in
                    _ = try? await self?.image(for: pair.url)
                }
            }

            for pair in backgroundPairs {
                if self.memoryCache.object(forKey: pair.key as NSString) != nil { continue }
                await coordinator.registerPrefetch(key: pair.key, priority: .utility) { [weak self] in
                    _ = try? await self?.image(for: pair.url)
                }
            }
        }
    }

    /// Backwards-compatible prefetch helper that treats the first 3 URLs as high priority and the rest as background.
    func prefetch(urls: [URL]) {
        let priority = Array(urls.prefix(3))
        let background = Array(urls.dropFirst(3).prefix(5))
        updatePrefetchWindow(priorityURLs: priority, backgroundURLs: background)
    }

    func cancelAllPrefetches() {
        Task.detached(priority: .utility) { [coordinator] in
            await coordinator.cancelAllPrefetches()
        }
    }

    func trimMemoryCache() {
        memoryCache.removeAllObjects()
    }

    func diskCacheUsageBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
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

    private func counterSnapshot() -> (memoryHits: Int, diskHits: Int, networkFetches: Int) {
        statsLock.lock()
        defer { statsLock.unlock() }
        return (memoryHits, diskHits, networkFetches)
    }

    private func resetCounters() {
        statsLock.lock()
        memoryHits = 0
        diskHits = 0
        networkFetches = 0
        statsLock.unlock()
    }

    func metricsSnapshot() async -> ImageCacheMetrics {
        let disk = await diskStore.usageStats()
        let cancelled = await coordinator.cancelledPrefetchCount
        let counters = counterSnapshot()
        return ImageCacheMetrics(
            memoryHits: counters.memoryHits,
            diskHits: counters.diskHits,
            networkFetches: counters.networkFetches,
            cancelledPrefetches: cancelled,
            diskBytes: disk.bytes,
            diskFileCount: disk.fileCount
        )
    }

    func clearAllCaches() {
        cancelAllPrefetches()
        memoryCache.removeAllObjects()
        HTTPClient.shared.clearNetworkCache()
        resetCounters()
        Task.detached(priority: .userInitiated) { [diskStore] in
            await diskStore.clearAll()
        }
    }

    func clearAllCachesAsync() async {
        await coordinator.cancelAllPrefetches()
        memoryCache.removeAllObjects()
        await diskStore.clearAll()
        HTTPClient.shared.clearNetworkCache()
        resetCounters()
    }

    func cacheKey(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func storeInMemory(_ image: UIImage, key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memoryCache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }

    private func recordMemoryHit() {
        statsLock.lock()
        memoryHits += 1
        statsLock.unlock()
    }

    private func recordDiskHit() {
        statsLock.lock()
        diskHits += 1
        statsLock.unlock()
    }

    private func recordNetworkFetch() {
        statsLock.lock()
        networkFetches += 1
        statsLock.unlock()
    }
}
