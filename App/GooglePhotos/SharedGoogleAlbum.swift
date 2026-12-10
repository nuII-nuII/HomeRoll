import Foundation
import CoreFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct SharedGoogleMedia: Sendable {
    let id: String
    let baseURL: URL
    let date: Date?
    let ratio: Double
    let isVideo: Bool
    let durationMs: Int?

    func imageURL(maxDimension: Int) -> URL {
        // The parser accepts only unsized CDN URLs with a plain path.
        URL(string: "\(baseURL.absoluteString)=w\(maxDimension)-h\(maxDimension)") ?? baseURL
    }

    var videoURL: URL? { isVideo ? URL(string: "\(baseURL.absoluteString)=dv") : nil }
}

struct SharedGoogleAlbum: Sendable {
    let items: [SharedGoogleMedia]
    let hasMore: Bool
    let skippedItems: Int

    enum ReadError: LocalizedError {
        case invalidLink, inaccessible, formatChanged

        var errorDescription: String? {
            switch self {
            case .invalidLink: "Enter a Google Photos shared album link."
            case .inaccessible: "This album could not be opened. Check that its link opens in a private browser window."
            case .formatChanged: "This album could not be read. Google may have changed its sharing page."
            }
        }
    }

    static func shareURL(_ input: String) -> URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let parts = safeComponents(url), parts.fragment == nil else { return nil }
        let segments = parts.percentEncodedPath.split(separator: "/")
        switch parts.host {
        case "photos.app.goo.gl":
            return segments.count == 1 && isIdentifier(segments[0]) ? url : nil
        case "photos.google.com":
            guard segments.count == 2, segments[0] == "share", isIdentifier(segments[1]),
                  let key = parts.queryItems?.first(where: { $0.name == "key" })?.value,
                  isIdentifier(key[...]) else { return nil }
            return url
        default: return nil
        }
    }

    static func mediaURLIsAllowed(_ url: URL) -> Bool {
        guard let parts = safeComponents(url) else { return false }
        return parts.host == "lh3.googleusercontent.com" && parts.query == nil && parts.fragment == nil
    }

    private static func safeComponents(_ url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        return parts
    }

    private static func isIdentifier(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { byte in
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 95
        }
    }

    static func load(_ input: String) async throws -> SharedGoogleAlbum {
        guard let url = shareURL(input) else { throw ReadError.invalidLink }
        var request = URLRequest(url: url)
        // Short links may otherwise return a deep-link interstitial.
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await SharedGoogleNetwork.album.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url, finalURL.host == "photos.google.com",
              shareURL(finalURL.absoluteString) != nil else { throw ReadError.inaccessible }
        guard let html = String(data: data, encoding: .utf8) else { throw ReadError.formatChanged }
        return try parse(html)
    }

    // Read the JSON array embedded in the page. The callback wrapper itself is JavaScript.
    static func parse(_ html: String) throws -> SharedGoogleAlbum {
        let pattern = #"(?s)AF_initDataCallback\(\s*\{\s*key:\s*['"]ds:1['"][^{}]*?\bdata:\s*(\[.*?)\s*,\s*sideChannel:\s*\{\s*\}\s*\}\s*\);"#
        let regex = try NSRegularExpression(pattern: pattern)
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(match.range(at: 1), in: html),
                  let payload = try? JSONSerialization.jsonObject(with: Data(html[range].utf8)) as? [Any],
                  payload.count >= 3, let rows = payload[1] as? [Any], !rows.isEmpty else { continue }

            let parsed = rows.compactMap(parseMedia)
            guard !parsed.isEmpty else { continue }
            var seen = Set<String>()
            let items = parsed.filter { seen.insert($0.id).inserted }
                .sorted { (left, right) in
                    let lhs = left.date ?? .distantPast
                    let rhs = right.date ?? .distantPast
                    return lhs == rhs ? left.id < right.id : lhs < rhs
                }
            let cursor = payload[2] as? String
            return SharedGoogleAlbum(items: items, hasMore: cursor?.isEmpty == false, skippedItems: rows.count - parsed.count)
        }
        throw ReadError.formatChanged
    }

    private static func parseMedia(_ row: Any) -> SharedGoogleMedia? {
        guard let fields = row as? [Any], fields.count >= 3,
              let id = fields[0] as? String, id.hasPrefix("AF1Qip"), isIdentifier(id[...]),
              let shape = fields[1] as? [Any], shape.count >= 3,
              let link = shape[0] as? String, let url = URL(string: link), mediaURLIsAllowed(url),
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return nil }

        let parts = path.split(separator: "/")
        guard (parts.count == 1 || (parts.count == 2 && parts[0] == "pw")),
              parts.allSatisfy(isIdentifier), !path.hasSuffix("/") else { return nil }

        let width = number(shape[1]) ?? 0
        let height = number(shape[2]) ?? 0
        let ratio = width > 0 && height > 0 ? min(100, max(0.01, width / height)) : 1
        let timestamp = number(fields[2]).flatMap { abs($0) <= 253_402_300_799_000 ? $0 : nil }
        let date = timestamp.map { Date(timeIntervalSince1970: $0 / 1000) }
        let metadata = fields.count > 9 ? fields[9] as? [String: Any] : nil
        let video = metadata?["76647426"] as? [Any]
        let duration = video?.first.flatMap(number).flatMap { $0 > 0 && $0 < 86_400_000 ? Int($0) : nil }
        return SharedGoogleMedia(id: id, baseURL: url, date: date, ratio: ratio, isVideo: video != nil, durationMs: duration)
    }

    private static func number(_ value: Any) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }
}

final class SharedGoogleNetwork: NSObject, URLSessionTaskDelegate, Sendable {
    static let album = makeSession(media: false)
    static let media = makeSession(media: true)

    private let isMedia: Bool

    private init(media: Bool) { isMedia = media }

    private static func makeSession(media: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 35
        return URLSession(configuration: configuration, delegate: SharedGoogleNetwork(media: media), delegateQueue: nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let allowed = request.url.map { url in
            isMedia ? SharedGoogleAlbum.mediaURLIsAllowed(url) : SharedGoogleAlbum.shareURL(url.absoluteString) != nil
        } ?? false
        completionHandler(allowed ? request : nil)
    }
}
