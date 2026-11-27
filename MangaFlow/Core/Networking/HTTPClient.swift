import Foundation

protocol HTTPClientProtocol {
    func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T
    func fetchData(from url: URL, useCache: Bool) async throws -> Data
}

/// Deduplicates identical concurrent GET requests so rapid preloads and parallel UI calls
/// reuse a single in-flight network request instead of hitting the server multiple times.
actor InFlightRequestDeduplicator {
    private var activeTasks: [String: Task<Data, Error>] = [:]
    private(set) var deduplicatedHitCount: Int = 0
    private(set) var totalRequestCount: Int = 0

    func run(key: String, operation: @escaping @Sendable () async throws -> Data) async throws -> Data {
        totalRequestCount += 1
        if let existing = activeTasks[key] {
            deduplicatedHitCount += 1
            return try await existing.value
        }

        let task = Task<Data, Error> {
            try await operation()
        }
        activeTasks[key] = task
        defer { activeTasks[key] = nil }
        return try await task.value
    }

    func metricsSnapshot() -> (total: Int, deduplicated: Int) {
        (totalRequestCount, deduplicatedHitCount)
    }

    func resetMetrics() {
        totalRequestCount = 0
        deduplicatedHitCount = 0
    }
}

final class HTTPClient: HTTPClientProtocol, @unchecked Sendable {
    static let shared = HTTPClient()

    private let apiSession: URLSession
    private let imageSession: URLSession
    private let deduplicator = InFlightRequestDeduplicator()
    let urlCache: URLCache

    init(
        memoryCapacity: Int = 60 * 1024 * 1024,
        diskCapacity: Int = 300 * 1024 * 1024
    ) {
        let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("MangaFlowNetworkCache", isDirectory: true)

        let cache = URLCache(
            memoryCapacity: memoryCapacity,
            diskCapacity: diskCapacity,
            directory: cacheURL
        )
        self.urlCache = cache

        // Tuned metadata/API session with persistent HTTP/2 connection reuse
        let apiConfig = URLSessionConfiguration.default
        apiConfig.urlCache = cache
        apiConfig.requestCachePolicy = .useProtocolCachePolicy
        apiConfig.timeoutIntervalForRequest = 18
        apiConfig.timeoutIntervalForResource = 40
        apiConfig.httpMaximumConnectionsPerHost = 6
        apiConfig.httpShouldUsePipelining = true
        apiConfig.waitsForConnectivity = false
        apiConfig.httpAdditionalHeaders = [
            "User-Agent": "MangaFlow/1.4 (iOS; Native SwiftUI Reader)"
        ]
        self.apiSession = URLSession(configuration: apiConfig)

        // Dedicated high-throughput image session so chapter page downloads never block metadata calls
        // and reuse persistent keep-alive connections across CDN image hosts.
        let imgConfig = URLSessionConfiguration.default
        imgConfig.urlCache = cache
        imgConfig.requestCachePolicy = .returnCacheDataElseLoad
        imgConfig.timeoutIntervalForRequest = 20
        imgConfig.timeoutIntervalForResource = 45
        imgConfig.httpMaximumConnectionsPerHost = 8
        imgConfig.httpShouldUsePipelining = true
        imgConfig.networkServiceType = .responsiveData
        imgConfig.waitsForConnectivity = false
        imgConfig.httpAdditionalHeaders = [
            "User-Agent": "MangaFlow/1.4 (iOS; Native SwiftUI Reader)"
        ]
        self.imageSession = URLSession(configuration: imgConfig)
    }

    func send<T: Decodable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder = JSONDecoder()
    ) async throws -> T {
        let request = try endpoint.makeURLRequest()
        let data: Data

        if endpoint.method == .get, let urlString = request.url?.absoluteString {
            let dedupKey = "GET|\(request.cachePolicy.rawValue)|\(urlString)"
            data = try await deduplicator.run(key: dedupKey) { [apiSession, urlCache] in
                try await Self.performWithRetry(
                    request: request,
                    session: apiSession,
                    urlCache: urlCache,
                    maxAttempts: 3
                )
            }
        } else {
            data = try await Self.performWithRetry(
                request: request,
                session: apiSession,
                urlCache: urlCache,
                maxAttempts: 3
            )
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch let decodingError {
            throw NetworkError.decodingFailed(decodingError.localizedDescription)
        }
    }

    func fetchData(from url: URL, useCache: Bool = true) async throws -> Data {
        var mutableRequest = URLRequest(
            url: url,
            cachePolicy: useCache ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData,
            timeoutInterval: 22
        )
        mutableRequest.setValue("MangaFlow/1.4 (iOS; Native SwiftUI Reader)", forHTTPHeaderField: "User-Agent")
        let request = mutableRequest

        let dedupKey = "IMG|\(useCache)|\(url.absoluteString)"
        return try await deduplicator.run(key: dedupKey) { [imageSession, urlCache] in
            try await Self.performWithRetry(
                request: request,
                session: imageSession,
                urlCache: urlCache,
                maxAttempts: 3
            )
        }
    }

    func deduplicationMetrics() async -> (total: Int, deduplicated: Int) {
        await deduplicator.metricsSnapshot()
    }

    func clearNetworkCache() {
        urlCache.removeAllCachedResponses()
    }

    var currentDiskCacheUsageBytes: Int {
        urlCache.currentDiskUsage
    }

    private static func performWithRetry(
        request: URLRequest,
        session: URLSession,
        urlCache: URLCache,
        maxAttempts: Int
    ) async throws -> Data {
        var attempt = 0
        var lastError: Error = NetworkError.emptyResponse

        while attempt < maxAttempts {
            try Task.checkCancellation()
            attempt += 1
            do {
                let (data, response) = try await session.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse else {
                    if data.isEmpty { throw NetworkError.emptyResponse }
                    return data
                }

                switch httpResponse.statusCode {
                case 200...299:
                    return data
                case 429:
                    let retryHeader = httpResponse.value(forHTTPHeaderField: "Retry-After")
                        ?? httpResponse.value(forHTTPHeaderField: "X-RateLimit-Retry-After")
                    let seconds = parseRetryAfterSeconds(retryHeader)
                    if attempt < maxAttempts {
                        let fallbackWait = attempt * 2
                        let clampedSeconds = min(max(seconds ?? fallbackWait, 1), 6)
                        try await Task.sleep(nanoseconds: UInt64(clampedSeconds) * 1_000_000_000)
                        continue
                    }
                    throw NetworkError.rateLimited(retryAfterSeconds: seconds)
                case 500...599:
                    if attempt < maxAttempts {
                        let backoffMs = UInt64(attempt) * 550_000_000
                        try await Task.sleep(nanoseconds: backoffMs)
                        continue
                    }
                    throw NetworkError.httpError(statusCode: httpResponse.statusCode, message: nil)
                default:
                    let snippet = String(data: data.prefix(240), encoding: .utf8)
                    throw NetworkError.httpError(statusCode: httpResponse.statusCode, message: snippet)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as NetworkError {
                throw error
            } catch let urlError as URLError {
                if urlError.code == .cancelled {
                    throw CancellationError()
                }
                lastError = mapURLError(urlError)
                if request.cachePolicy != .reloadIgnoringLocalCacheData,
                   let cached = urlCache.cachedResponse(for: request),
                   !cached.data.isEmpty {
                    return cached.data
                }
                if attempt < maxAttempts,
                   urlError.code == .timedOut
                    || urlError.code == .networkConnectionLost
                    || urlError.code == .cannotConnectToHost {
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000)
                    continue
                }
                throw mapURLError(urlError)
            } catch {
                lastError = error
                throw error
            }
        }

        throw lastError
    }

    private static func parseRetryAfterSeconds(_ rawHeader: String?) -> Int? {
        guard let raw = rawHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
              let numeric = Int(raw) else {
            return nil
        }
        if numeric > 1_000_000_000 {
            return max(1, numeric - Int(Date().timeIntervalSince1970))
        }
        return max(1, numeric)
    }

    private static func mapURLError(_ error: URLError) -> NetworkError {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .cannotConnectToHost:
            return .noConnection
        case .timedOut:
            return .timeout
        default:
            return .httpError(statusCode: error.errorCode, message: error.localizedDescription)
        }
    }
}
