import Foundation

protocol HTTPClientProtocol {
    func send<T: Decodable>(_ endpoint: Endpoint, decoder: JSONDecoder) async throws -> T
    func fetchData(from url: URL, useCache: Bool) async throws -> Data
}

final class HTTPClient: HTTPClientProtocol {
    static let shared = HTTPClient()

    private let session: URLSession
    let urlCache: URLCache

    init(
        memoryCapacity: Int = 40 * 1024 * 1024,
        diskCapacity: Int = 200 * 1024 * 1024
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

        let config = URLSessionConfiguration.default
        config.urlCache = cache
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 22
        config.timeoutIntervalForResource = 45
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = [
            "User-Agent": "MangaFlow/1.0 (iOS; Native SwiftUI Reader)"
        ]
        self.session = URLSession(configuration: config)
    }

    func send<T: Decodable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder = JSONDecoder()
    ) async throws -> T {
        let request = try endpoint.makeURLRequest()
        let data = try await performWithRetry(request: request, maxAttempts: 3)

        do {
            return try decoder.decode(T.self, from: data)
        } catch let decodingError {
            throw NetworkError.decodingFailed(decodingError.localizedDescription)
        }
    }

    func fetchData(from url: URL, useCache: Bool = true) async throws -> Data {
        var request = URLRequest(
            url: url,
            cachePolicy: useCache ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        request.setValue("MangaFlow/1.0 (iOS; Native SwiftUI Reader)", forHTTPHeaderField: "User-Agent")
        return try await performWithRetry(request: request, maxAttempts: 3)
    }

    func clearNetworkCache() {
        urlCache.removeAllCachedResponses()
    }

    var currentDiskCacheUsageBytes: Int {
        urlCache.currentDiskUsage
    }

    private func performWithRetry(request: URLRequest, maxAttempts: Int) async throws -> Data {
        var attempt = 0
        var lastError: Error = NetworkError.emptyResponse

        while attempt < maxAttempts {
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
                        let clampedSeconds = min(max(seconds ?? fallbackWait, 1), 8)
                        try await Task.sleep(nanoseconds: UInt64(clampedSeconds) * 1_000_000_000)
                        continue
                    }
                    throw NetworkError.rateLimited(retryAfterSeconds: seconds)
                case 500...599:
                    if attempt < maxAttempts {
                        let backoffMs = UInt64(attempt) * 700_000_000
                        try await Task.sleep(nanoseconds: backoffMs)
                        continue
                    }
                    throw NetworkError.httpError(statusCode: httpResponse.statusCode, message: nil)
                default:
                    if let cached = urlCache.cachedResponse(for: request), !cached.data.isEmpty, httpResponse.statusCode >= 500 {
                        return cached.data
                    }
                    let snippet = String(data: data.prefix(240), encoding: .utf8)
                    throw NetworkError.httpError(statusCode: httpResponse.statusCode, message: snippet)
                }
            } catch let error as NetworkError {
                throw error
            } catch let urlError as URLError {
                lastError = mapURLError(urlError)
                if request.cachePolicy != .reloadIgnoringLocalCacheData,
                   let cached = urlCache.cachedResponse(for: request),
                   !cached.data.isEmpty {
                    return cached.data
                }
                if attempt < maxAttempts, urlError.code == .timedOut || urlError.code == .networkConnectionLost {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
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

    private func parseRetryAfterSeconds(_ rawHeader: String?) -> Int? {
        guard let raw = rawHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
              let numeric = Int(raw) else {
            return nil
        }
        // MangaDex X-RateLimit-Retry-After returns a Unix epoch timestamp (> 1_000_000_000)
        if numeric > 1_000_000_000 {
            return max(1, numeric - Int(Date().timeIntervalSince1970))
        }
        return max(1, numeric)
    }

    private func mapURLError(_ error: URLError) -> NetworkError {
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
