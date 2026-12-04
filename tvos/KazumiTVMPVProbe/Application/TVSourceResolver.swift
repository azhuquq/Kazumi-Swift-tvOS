import Foundation

/// All resolution is on this Apple TV. Real URLs, headers and cookies go exclusively to MPV.
struct TVSourceResolver: Sendable {
    typealias AGEProvider = @Sendable (TVMediaPage, Plugin, TVCookieJar) async throws -> TVAGEAdapter.Resolution?
    let configuration: @Sendable () -> URLSessionConfiguration
    let pageScripts: [String: TVPageScriptPolicy]
    let mediaSink: TVMediaObservationSink
    let ageProvider: AGEProvider

    init(configuration: @escaping @Sendable () -> URLSessionConfiguration = { .ephemeral },
         pageScripts: [String: TVPageScriptPolicy] = [:], mediaSink: TVMediaObservationSink = TVMediaObservationSink(),
         ageProvider: @escaping AGEProvider = { try await TVAGEAdapter().resolve(page: $0, plugin: $1, cookies: $2) }) {
        self.configuration = configuration; self.pageScripts = pageScripts; self.mediaSink = mediaSink
        self.ageProvider = ageProvider
    }

    func resolve(plugin original: Plugin, raw: String, title: String, episode: String) async throws -> TVPlaybackRequest {
        guard let page = TVMediaDocument.webURL(EpisodeURL.normalize(baseUrl: original.baseUrl, raw: raw)) else { throw TVMediaError.invalidURL }
        let session = mediaSink.begin(page: page)
        defer { session.cancel() }
        return try await withTaskCancellationHandler {
            let request = try await resolveInSession(plugin: original, raw: raw, title: title, episode: episode, session: session)
            try Task.checkCancellation()
            guard session.isActive else { throw CancellationError() }
            return request
        } onCancel: { session.cancel() }
    }

    private func resolveInSession(plugin original: Plugin, raw: String, title: String, episode: String,
                                  session: TVMediaObservationSession) async throws -> TVPlaybackRequest {
        var plugin = original
        // Keep one UA across static pages, the provider RPC, and final MPV handoff.
        plugin.userAgent = PluginCookieStore.shared.userAgent(for: plugin.name) ?? plugin.buildHttpHeaders()["user-agent"] ?? "KazumiTV"
        let cookies = TVCookieJar()
        let client = TVMediaPageClient(configuration: configuration(), jar: cookies)
        do {
            return try await TVStaticMediaResolver(client: client).resolve(plugin: plugin, raw: raw, title: title, episode: episode)
        } catch is CancellationError { throw CancellationError() }
        catch TVMediaError.http(let status) { throw TVMediaError.http(status) }
        catch TVMediaError.loginRequired { throw TVMediaError.loginRequired }
        catch TVMediaError.captchaRequired { throw TVMediaError.captchaRequired }
        catch TVMediaError.responseTooLarge { throw TVMediaError.responseTooLarge }
        catch TVMediaError.navigationLimit { throw TVMediaError.navigationLimit }
        catch TVMediaError.mediaMissing { }
        catch TVMediaError.opaquePlayerProtocol { }
        catch TVMediaError.javaScriptRequired { }
        catch { throw error }
        guard var page = TVMediaDocument.webURL(EpisodeURL.normalize(baseUrl: plugin.baseUrl, raw: raw)) else { throw TVMediaError.invalidURL }
        let fields = plugin.buildHttpHeaders()
        let ua = PluginCookieStore.shared.userAgent(for: plugin.name) ?? fields["user-agent"] ?? "KazumiTV"
        var parent = URL(string: plugin.baseUrl) ?? page
        var visited = Set<URL>()
        var explicitPage = false
        for _ in 0..<6 {
            try Task.checkCancellation()
            guard visited.insert(page).inserted else { throw TVMediaError.navigationLimit }
            var headers = fields
            if headers["referer"] == nil { headers["referer"] = parent.absoluteString }
            let response = try await client.get(page, plugin: plugin, headers: headers, allowExtensionHeuristic: !explicitPage)
            explicitPage = false
            if visited.count == 1 { session.didNavigateRoot(to: response.url) }
            if response.isMedia { return playback(response.url, parent: parent, headers: fields, cookies: cookies, title: title, episode: episode) }
            let network = TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: [TVJavaScriptNetworkPolicy.origin(response.url)]), cookies: cookies)
            if let policy = pageScripts[plugin.name], policy.pageOrigins.contains(TVJavaScriptNetworkPolicy.origin(response.url)) {
                let commonNetwork = TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: policy.networkOrigins.union(policy.pageOrigins)),
                    cookies: cookies, configuration: configuration())
                let environment = TVBrowserEnvironment(url: response.url, html: response.text, userAgent: ua, headers: fields)
                _ = try await TVJavaScriptRuntime().observePage(environment: environment, policy: policy, network: commonNetwork, session: session)
                guard let candidate = session.consumeFirst() else { throw CancellationError() }
                return playback(candidate.url, parent: response.url, headers: fields, cookies: cookies, title: title, episode: episode)
            }
            if let age = try await ageProvider(response, plugin, cookies) {
                TVTrace.log(plugin.name, "provider-route", "destination=\(age.destination.rawValue) code=\(age.code)")
                if age.destination == .page {
                    parent = response.url; page = age.url; explicitPage = true; continue
                }
                // The protocol says media: preserve its URL, never unwrap a nested query as another source.
                if TVMediaDocument.directMedia(age.url) == age.url {
                    return playback(age.url, parent: response.url, headers: fields, cookies: cookies, title: title, episode: episode)
                }
                // Extensionless protocol media still needs an actual HTTP media MIME response.
                var mediaHeaders = fields
                if mediaHeaders["referer"] == nil { mediaHeaders["referer"] = response.url.absoluteString }
                let media = try await client.get(age.url, plugin: plugin, headers: mediaHeaders, allowExtensionHeuristic: false)
                guard media.isMedia else { throw TVMediaError.mediaMissing }
                return playback(media.url, parent: response.url, headers: fields, cookies: cookies, title: title, episode: episode)
            }
            var provider = try await TVSoraniAdapter().resolve(page: response, plugin: plugin, cookies: cookies)
            if provider == nil { provider = try await TVXfdmNextAdapter().resolve(page: response, plugin: plugin, cookies: cookies) }
            if let provider {
                if let media = TVMediaDocument.directMedia(provider) { return playback(media, parent: response.url, headers: fields, cookies: cookies, title: title, episode: episode) }
                // A provider may return another HTML player; never hand that to MPV as success.
                parent = response.url; page = provider; continue
            }
            if let media = try await TVJavaScriptMediaExtractor().extract(html: response.text, page: response.url, userAgent: ua, network: network) {
                TVTrace.log(plugin.name, "js-data", "mediaExists=true host=\(media.host ?? "unknown")")
                return playback(media, parent: response.url, headers: fields, cookies: cookies, title: title, episode: episode)
            }
            let document = try TVMediaDocument(text: response.text, page: response.url)
            if let media = document.media { return playback(media, parent: response.url, headers: fields, cookies: cookies, title: title, episode: episode) }
            guard let next = document.nextPage else { throw TVMediaError.mediaMissing }
            parent = response.url; page = next
        }
        throw TVMediaError.navigationLimit
    }

    private func playback(_ media: URL, parent: URL, headers: [String: String], cookies: TVCookieJar, title: String, episode: String) -> TVPlaybackRequest {
        var headers = headers
        if headers["referer"] == nil { headers["referer"] = parent.absoluteString }
        let cookie = cookies.header(for: media)
        if !cookie.isEmpty { headers["cookie"] = cookie }
        return TVPlaybackRequest(url: media, httpHeaders: headers, title: title, episodeName: episode)
    }
}
