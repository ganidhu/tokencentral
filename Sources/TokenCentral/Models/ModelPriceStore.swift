import Foundation
import Observation

/// The price book the Cost card estimates from: the most recent list fetched from the public pricing
/// source, cached on disk, falling back to the bundled snapshot offline.
@MainActor
@Observable
final class ModelPriceStore {
    static let shared = ModelPriceStore()
    static let refreshInterval: TimeInterval = 24 * 60 * 60

    private(set) var book: ModelPriceBook
    private let cacheURL: URL
    private let http: any HTTPClient
    private let now: () -> Date
    private var fetchedAt: Date?
    private var isFetching = false

    init(
        cacheURL: URL = ModelPriceStore.defaultCacheURL,
        http: any HTTPClient = URLSessionHTTPClient(),
        now: @escaping () -> Date = Date.init
    ) {
        self.cacheURL = cacheURL
        self.http = http
        self.now = now
        let cached = Self.load(from: cacheURL)
        self.book = cached?.book ?? .bundled
        self.fetchedAt = cached?.fetchedAt
    }

    static var defaultCacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        return base.appending(path: "TokenCentral/model-prices.json")
    }

    /// Refreshes at most once a day. A failed fetch keeps the cached or bundled prices.
    func refreshIfNeeded() async {
        guard !isFetching else { return }
        if let fetchedAt, now().timeIntervalSince(fetchedAt) < Self.refreshInterval { return }
        isFetching = true
        defer { isFetching = false }
        do {
            let response = try await http.get(
                ModelPriceBook.remoteURL, headers: ["Accept": "application/json"], timeout: 20
            )
            guard response.isSuccess, let parsed = ModelPriceBook.parseLiteLLM(response.body) else { return }
            let fetchedAt = now()
            book = parsed
            self.fetchedAt = fetchedAt
            save(parsed, fetchedAt: fetchedAt)
        } catch {
            AppLog.warn(.cache, "model prices refresh failed; keeping \(book.prices.count) prices: \(error.logDescription)")
        }
    }

    private struct CacheFile: Codable {
        var fetchedAt: Date
        var book: ModelPriceBook
    }

    private static func load(from url: URL) -> CacheFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CacheFile.self, from: data)
    }

    private func save(_ book: ModelPriceBook, fetchedAt: Date) {
        do {
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(CacheFile(fetchedAt: fetchedAt, book: book)).write(to: cacheURL, options: .atomic)
        } catch {
            AppLog.warn(.cache, "could not save model prices: \(error.logDescription)")
        }
    }
}
