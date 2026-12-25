import Foundation
import UIKit
import DayDoCore

struct AppStoreAppResult: Identifiable, Hashable, Sendable {
    var id: Int
    var name: String
    var artworkURL: URL
    /// Optional pre-encoded icon used by local UI test stubs (never hits the network).
    var stubBase64: String? = nil
}

/// Small seam for App Store icon lookup and artwork download so UI tests never hit the network.
protocol AppStoreIconSearching: Sendable {
    func search(term: String) async throws -> [AppStoreAppResult]
    func fetchEncodedIcon(for result: AppStoreAppResult) async throws -> String
    func fetchPreviewImage(for result: AppStoreAppResult) async -> UIImage?
}

enum AppStoreIconSearchError: Error, LocalizedError {
    case badResponse
    case invalidImage

    var errorDescription: String? {
        switch self {
        case .badResponse: "搜尋失敗，請再試一次"
        case .invalidImage: "無法處理這個圖示"
        }
    }
}

/// Parses JSON responses from `https://itunes.apple.com/search`.
enum AppStoreSearchResponse {
    private struct Payload: Decodable {
        struct Item: Decodable {
            var trackId: Int?
            var trackName: String?
            var artworkUrl512: String?
            var artworkUrl100: String?
            var artworkUrl60: String?
        }
        var results: [Item]
    }

    /// Supported ISO 3166-1 alpha-2 regions commonly accepted by the App Store Search API;
    /// falls back to `tw` when the device region is missing or unsupported.
    private static let supportedCountries: Set<String> = [
        "tw", "us", "jp", "hk", "sg", "gb", "ca", "au", "de", "fr", "kr", "cn", "mo", "my",
        "nz", "nl", "se", "ch", "es", "it", "br", "mx", "in", "id", "th", "vn", "ph",
    ]

    static func resolvedCountryCode(locale: Locale = .current) -> String {
        let code = locale.region?.identifier.lowercased()
        if let code, supportedCountries.contains(code) {
            return code
        }
        return "tw"
    }

    static func searchURL(term: String, country: String, limit: Int = 12) -> URL? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/search"
        components.queryItems = [
            URLQueryItem(name: "term", value: trimmed),
            URLQueryItem(name: "entity", value: "software"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: country),
        ]
        return components.url
    }

    static func parse(data: Data) throws -> [AppStoreAppResult] {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        var seen = Set<Int>()
        var out: [AppStoreAppResult] = []
        for item in payload.results {
            guard let id = item.trackId,
                  !seen.contains(id),
                  let name = item.trackName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let rawURL = item.artworkUrl512 ?? item.artworkUrl100 ?? item.artworkUrl60,
                  let url = URL(string: rawURL),
                  url.scheme?.lowercased() == "https" else {
                continue
            }
            seen.insert(id)
            out.append(AppStoreAppResult(id: id, name: name, artworkURL: url))
        }
        return out
    }
}

final class LiveAppStoreIconSearch: AppStoreIconSearching, @unchecked Sendable {
    static let shared = LiveAppStoreIconSearch()

    private let session: URLSession
    private let previewCache = NSCache<NSString, UIImage>()

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 32 * 1024 * 1024)
            self.session = URLSession(configuration: config)
        }
        previewCache.countLimit = 120
    }

    func search(term: String) async throws -> [AppStoreAppResult] {
        let country = AppStoreSearchResponse.resolvedCountryCode()
        guard let url = AppStoreSearchResponse.searchURL(term: term, country: country, limit: 12) else {
            return []
        }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AppStoreIconSearchError.badResponse
        }
        return try AppStoreSearchResponse.parse(data: data)
    }

    func fetchEncodedIcon(for result: AppStoreAppResult) async throws -> String {
        if let stub = result.stubBase64 {
            return stub
        }
        let (data, response) = try await session.data(from: result.artworkURL)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AppStoreIconSearchError.badResponse
        }
        let encoded = await Task.detached(priority: .userInitiated) {
            SubscriptionIconCache.encodeSquareJPEG(from: data)
        }.value
        guard let encoded else {
            throw AppStoreIconSearchError.invalidImage
        }
        return encoded
    }

    func fetchPreviewImage(for result: AppStoreAppResult) async -> UIImage? {
        if let stub = result.stubBase64 {
            return await SubscriptionIconCache.shared.decodeImage(base64: stub)
        }
        let key = result.artworkURL.absoluteString as NSString
        if let cached = previewCache.object(forKey: key) {
            return cached
        }
        guard let (data, response) = try? await session.data(from: result.artworkURL),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        let image: UIImage? = await Task.detached(priority: .userInitiated) {
            let side = CGFloat(SubscriptionIconCache.targetPixelSize)
            return UIImage(data: data)?.preparingThumbnail(of: CGSize(width: side, height: side))
        }.value
        if let image {
            previewCache.setObject(image, forKey: key)
        }
        return image
    }
}

/// Canned local App Store results used under `-DayDoDebugStub` and `-DayDoSkipLogin` so UI tests
/// never hit the network.
final class StubAppStoreIconSearch: AppStoreIconSearching, @unchecked Sendable {
    static let shared = StubAppStoreIconSearch()

    private struct Entry: Sendable {
        let id: Int
        let name: String
        let keywords: [String]
        let symbol: String
        let rgb: (CGFloat, CGFloat, CGFloat)
    }

    private let catalog: [Entry] = [
        Entry(id: 1001, name: "音樂串流", keywords: ["音樂", "music", "spotify", "串流"], symbol: "music.note", rgb: (0.12, 0.72, 0.36)),
        Entry(id: 1002, name: "影音平台", keywords: ["影音", "netflix", "video", "youtube", "電影"], symbol: "play.rectangle.fill", rgb: (0.86, 0.16, 0.18)),
        Entry(id: 1003, name: "雲端空間", keywords: ["雲端", "icloud", "cloud", "drive", "dropbox"], symbol: "icloud.fill", rgb: (0.18, 0.54, 0.94)),
        Entry(id: 1004, name: "AI 助理", keywords: ["ai", "gpt", "claude", "助理", "chatgpt"], symbol: "sparkles", rgb: (0.42, 0.34, 0.88)),
        Entry(id: 1005, name: "筆記工具", keywords: ["筆記", "notion", "note", "設計", "figma"], symbol: "doc.text.fill", rgb: (0.20, 0.22, 0.26)),
        Entry(id: 1006, name: "健身課程", keywords: ["健身", "gym", "fitness", "運動"], symbol: "figure.run", rgb: (0.92, 0.48, 0.16)),
    ]

    func search(term: String) async throws -> [AppStoreAppResult] {
        let q = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let matched = catalog.filter { entry in
            entry.name.lowercased().contains(q)
                || entry.keywords.contains(where: { $0.contains(q) || q.contains($0) })
        }
        let chosen = matched.isEmpty ? Array(catalog.prefix(3)) : matched
        return chosen.compactMap { entry in
            guard let b64 = SubscriptionIconCache.makeSymbolIconBase64(symbol: entry.symbol, backgroundRGB: entry.rgb),
                  let url = URL(string: "https://stub.local/icon/\(entry.id)") else {
                return nil
            }
            return AppStoreAppResult(id: entry.id, name: entry.name, artworkURL: url, stubBase64: b64)
        }
    }

    func fetchEncodedIcon(for result: AppStoreAppResult) async throws -> String {
        guard let b64 = result.stubBase64 else {
            throw AppStoreIconSearchError.invalidImage
        }
        return b64
    }

    func fetchPreviewImage(for result: AppStoreAppResult) async -> UIImage? {
        guard let b64 = result.stubBase64 else { return nil }
        return await SubscriptionIconCache.shared.decodeImage(base64: b64)
    }
}

enum AppStoreIconSearchFactory {
    static func makeDefault(arguments: [String] = ProcessInfo.processInfo.arguments) -> any AppStoreIconSearching {
#if DEBUG
        if arguments.contains("-DayDoDebugStub") || arguments.contains("-DayDoSkipLogin") {
            return StubAppStoreIconSearch.shared
        }
#endif
        return LiveAppStoreIconSearch.shared
    }
}
