import Foundation

/// One entry of `GET /repos/{owner}/{repo}/releases`, reduced to the fields the updater needs.
package struct GitHubRelease: Decodable, Sendable, Equatable {
    package let tagName: String
    package let draft: Bool
    package let prerelease: Bool
    package let body: String?
    package let htmlUrl: URL?
    package let assets: [GitHubAsset]

    package init(tagName: String, draft: Bool = false, prerelease: Bool = false, body: String? = nil,
                htmlUrl: URL? = nil, assets: [GitHubAsset]) {
        self.tagName = tagName
        self.draft = draft
        self.prerelease = prerelease
        self.body = body
        self.htmlUrl = htmlUrl
        self.assets = assets
    }
}

package struct GitHubAsset: Decodable, Sendable, Equatable {
    package let name: String
    package let browserDownloadUrl: URL
    package let size: Int
    /// `"sha256:<hex>"`. GitHub fills this in for every asset uploaded since mid-2025.
    package let digest: String?

    package init(name: String, browserDownloadUrl: URL, size: Int, digest: String?) {
        self.name = name
        self.browserDownloadUrl = browserDownloadUrl
        self.size = size
        self.digest = digest
    }
}

/// Reads the release list of a package repository through the GitHub REST API.
package struct GitHubReleaseClient: Sendable {
    package static let pageSize = 100

    package let configuration: UpdaterConfiguration
    private let token: String?
    private let session: URLSession
    private let pins: RepositoryPins?

    /// - Parameter token: Optional GitHub token, only for tools such as `updater-doctor`.
    ///   Never ship a token inside an app.
    /// - Parameter pins: Where the repository ID seen on first use is remembered. nil skips the check.
    package init(configuration: UpdaterConfiguration, token: String? = nil, session: URLSession = .shared,
                 pins: RepositoryPins? = nil) {
        self.configuration = configuration
        self.token = token
        self.session = session
        self.pins = pins
    }

    package func allReleases() async throws -> [GitHubRelease] {
        let config = try configuration.validated()
        if let pins { try pins.verify(repository: config.repository, id: try await fetchRepositoryID()) }
        return try await Self.paginate(maxPages: config.maxPages, pageSize: Self.pageSize) { page, size in
            try await fetchPage(page, pageSize: size)
        }
    }

    /// Calls `fetch` for page 1, 2, … until a page comes back shorter than `pageSize` or `maxPages` is reached.
    static func paginate(maxPages: Int, pageSize: Int,
                         fetch: (_ page: Int, _ pageSize: Int) async throws -> [GitHubRelease]) async throws -> [GitHubRelease] {
        var all: [GitHubRelease] = []
        for page in 1...maxPages {
            let batch = try await fetch(page, pageSize)
            all += batch
            if batch.count < pageSize { break }
        }
        return all
    }

    func fetchPage(_ page: Int, pageSize: Int) async throws -> [GitHubRelease] {
        let url = URL(string: "https://api.github.com/repos/\(configuration.repository)/releases?per_page=\(pageSize)&page=\(page)")!
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([GitHubRelease].self, from: try await get(url))
    }

    func fetchRepositoryID() async throws -> Int {
        let url = URL(string: "https://api.github.com/repos/\(configuration.repository)")!
        struct Repository: Decodable { let id: Int }
        let data = try await get(url)
        let id: Int
        do {
            id = try JSONDecoder().decode(Repository.self, from: data).id
        } catch {
            throw UpdaterError.untrustedURL("\(url.absoluteString) did not return a repository ID: \(error.localizedDescription)")
        }
        guard id > 0 else { throw UpdaterError.untrustedURL("\(url.absoluteString) returned repository ID \(id)") }
        return id
    }

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("GitHubReleaseUpdater", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdaterError.http(status: -1, url: url.absoluteString) }
        if let limited = Self.rateLimit(http) { throw limited }
        guard http.statusCode == 200 else { throw UpdaterError.http(status: http.statusCode, url: url.absoluteString) }
        return data
    }

    static func rateLimit(_ response: HTTPURLResponse, now: Date = Date()) -> UpdaterError? {
        let exhausted = response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
        guard response.statusCode == 429 || (response.statusCode == 403 && (exhausted || retryAfter != nil)) else { return nil }
        if let retryAfter { return .rateLimited(resetsAt: now.addingTimeInterval(retryAfter)) }
        let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(TimeInterval.init)
        return .rateLimited(resetsAt: reset.map(Date.init(timeIntervalSince1970:)))
    }
}

/// Remembers the repository ID seen on the first check and refuses a different ID later.
package struct RepositoryPins: @unchecked Sendable {
    private let defaults: UserDefaults

    package init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func verify(repository: String, id: Int) throws {
        let key = Self.key(for: repository)
        guard let stored = defaults.object(forKey: key) else {
            defaults.set(id, forKey: key)
            return
        }
        guard let pinned = stored as? Int else {
            throw UpdaterError.untrustedURL("the remembered ID of github.com/\(repository) is unreadable; remove the \(key) default to pin it again")
        }
        guard pinned == id else {
            throw UpdaterError.untrustedURL("github.com/\(repository) is now repository ID \(id), but it was \(pinned) when this app first checked for updates; refusing updates from a different repository")
        }
    }

    /// GitHub owner and repository names are case-insensitive.
    static func key(for repository: String) -> String {
        "GitHubReleaseUpdater.repositoryID." + repository.lowercased()
    }
}
