import Foundation

enum JournalVersion {
    static var number: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static var display: String {
        guard let number else { return "开发版" }
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            return "版本 " + number
        }
        return "版本 \(number) (\(build))"
    }
}

// iOS is distributed as source. Inspect the public release redirect without
// downloading a page, requesting credentials or fetching the Mac installer.
struct SourceRelease {
    private static let repository = "https://github.com/crazywoola/banana-journal"
    let number: String
    var source: URL { URL(string: Self.repository + "/tree/v" + number)! }

    init?(response: URLResponse) {
        let prefix = Self.repository + "/releases/tag/v"
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let url = http.url?.absoluteString, url.hasPrefix(prefix) else { return nil }
        let version = String(url.dropFirst(prefix.count))
        guard version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil else { return nil }
        number = version
    }

    func isNewer(than installed: String) -> Bool {
        number.compare(installed, options: .numeric) == .orderedDescending
    }

    static func latest() async throws -> Self {
        let url = URL(string: repository + "/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request)
        guard let release = Self(response: response) else { throw URLError(.badServerResponse) }
        return release
    }
}
