import XCTest
@testable import KazumiTVMPVProbe

final class TVCommonParserTests: XCTestCase {
    private let page = URL(string: "https://page.example/play")!
    private let media = URL(string: "https://cdn.example/opaque?id=fixture")!
    private let manifest = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\nsegment.ts\n#EXT-X-ENDLIST\n"
    private func config() -> URLSessionConfiguration {
        let value = URLSessionConfiguration.ephemeral; value.protocolClasses = [StubProtocol.self]; return value
    }
    private func network() -> TVJavaScriptNetworkBridge {
        TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: ["https://page.example:443", "https://cdn.example:443"]), configuration: config())
    }
    private func installNetwork(body: String? = nil, mime: String = "application/vnd.apple.mpegurl") {
        let data = Data((body ?? manifest).utf8), media = media
        StubProtocol.handler.withLock { handler in handler = { request in
            if request.url!.path == "/playlist" { return .redirect(media, [:]) }
            return .response(200, ["Content-Type": mime, "Set-Cookie": "media_fixture=only; Path=/; Secure"], data)
        } }
    }
    private func policy(_ inline: [String], external: [String: String] = [:]) -> TVPageScriptPolicy {
        TVPageScriptPolicy(inlineSHA256: Set(inline.map(TVPageScriptPolicy.hash)), externalSHA256: external,
            pageOrigins: ["https://page.example:443"], networkOrigins: ["https://cdn.example:443"], timeout: 2)
    }

    func testResponseTextPreservesBodyAndSubmitsRedirectURL() async throws {
        installNetwork()
        let session = TVMediaObservationSink().begin(page: page)
        let result = try await TVJavaScriptRuntime().evaluate(adapter: "const response=await fetch('/playlist');const text=await response.text();return {text,used:response.bodyUsed};",
            environment: TVBrowserEnvironment(url: page), network: network(), observation: session)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
        XCTAssertEqual(object["text"] as? String, manifest); XCTAssertEqual(object["used"] as? Bool, true)
        let candidate = try XCTUnwrap(session.firstCandidate)
        XCTAssertEqual(candidate.url, media); XCTAssertEqual(candidate.source, .response)
        XCTAssertEqual(candidate.frameOrigin, "https://page.example:443"); XCTAssertEqual(candidate.pageOrigin, "https://page.example:443")
        XCTAssertEqual(candidate.sessionID, session.id); XCTAssertEqual(candidate.generationID, session.generation)
        XCTAssertEqual(candidate.httpStatus, 200); XCTAssertEqual(candidate.mimeType, "application/vnd.apple.mpegurl"); XCTAssertEqual(candidate.format, .hls)
    }

    func testOrdinaryTextAndRejectedBodyAreNotMedia() async throws {
        installNetwork(body: "ordinary text", mime: "text/plain")
        let session = TVMediaObservationSink().begin(page: page)
        let value = try await TVJavaScriptRuntime().evaluate(adapter: "return await (await fetch('/playlist')).text()", environment: TVBrowserEnvironment(url: page), network: network(), observation: session)
        XCTAssertEqual(value, "\"ordinary text\""); XCTAssertNil(session.firstCandidate)
        let rejected = try await TVJavaScriptRuntime().evaluate(adapter: "const response=await fetch('/playlist');await response.text();try{await response.text();return 'bad'}catch{return 'rejected'}", environment: TVBrowserEnvironment(url: page), network: network(), observation: session)
        XCTAssertEqual(rejected, "\"rejected\""); XCTAssertNil(session.firstCandidate)
    }

    func testXHRTextUsesResponseURLAndBinaryDoesNotParse() async throws {
        installNetwork()
        let owner = TVMediaObservationSink(), session = owner.begin(page: page)
        let code = "return await new Promise((resolve,reject)=>{const xhr=new XMLHttpRequest();xhr.open('GET','/playlist');xhr.onload=()=>resolve(xhr.responseText);xhr.onerror=reject;xhr.send()});"
        _ = try await TVJavaScriptRuntime().evaluate(adapter: code, environment: TVBrowserEnvironment(url: page), network: network(), observation: session)
        XCTAssertEqual(session.firstCandidate?.source, .xhr); XCTAssertEqual(session.firstCandidate?.url, media)
        let binary = owner.begin(page: page)
        let result = try await TVJavaScriptRuntime().evaluate(adapter: "return await new Promise((resolve,reject)=>{const xhr=new XMLHttpRequest();xhr.open('GET','/playlist');xhr.responseType='arraybuffer';xhr.onload=()=>resolve(xhr.response.byteLength);xhr.onerror=reject;xhr.send()});",
            environment: TVBrowserEnvironment(url: page), network: network(), observation: binary)
        XCTAssertEqual(Int(result), manifest.utf8.count); XCTAssertNil(binary.firstCandidate)
    }

    func testDOMInitialScanAndExplicitSourceUpdates() async throws {
        let owner = TVMediaObservationSink(), initial = owner.begin(page: page)
        var environment = TVBrowserEnvironment(url: page); environment.html = "<video><source src='https://cdn.example/movie.mp4'></video>"
        let value = try await TVJavaScriptRuntime().evaluate(adapter: "return typeof MutationObserver", environment: environment, network: network(), observation: initial)
        XCTAssertEqual(value, "\"undefined\"", "Do not fabricate a MutationObserver implementation")
        XCTAssertEqual(initial.firstCandidate?.source, .dom); XCTAssertEqual(initial.firstCandidate?.url.path, "/movie.mp4")
        let updated = owner.begin(page: page)
        _ = try await TVJavaScriptRuntime().evaluate(adapter: "const video=document.createElement('video');const source=document.createElement('source');video.appendChild(source);document.body.appendChild(video);source.setAttribute('src','https://cdn.example/changed.m3u8');return true",
            environment: TVBrowserEnvironment(url: page), network: network(), observation: updated)
        XCTAssertEqual(updated.firstCandidate?.url.path, "/changed.m3u8")
        let video = owner.begin(page: page)
        _ = try await TVJavaScriptRuntime().evaluate(adapter: "const video=document.createElement('video');video.src='blob:https://page.example/fixture';document.body.appendChild(video);video.src='https://cdn.example/video.mp4';return true",
            environment: TVBrowserEnvironment(url: page), network: network(), observation: video)
        XCTAssertEqual(video.firstCandidate?.url.path, "/video.mp4")
    }

    func testNativeValidationDuplicateAndStaleGeneration() throws {
        let owner = TVMediaObservationSink(), old = owner.begin(page: page), oldFrame = old.frame(page)
        let response = TVJavaScriptNetworkResponse(data: Data(manifest.utf8), url: media, status: 200, headers: ["content-type": "application/vnd.apple.mpegurl"])
        let proof = try XCTUnwrap(oldFrame.register(response))
        func payload(_ url: String, _ source: String = "response", _ proof: UUID? = nil) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: ["source": source, "url": url, "proof": proof?.uuidString ?? ""]), as: UTF8.self)
        }
        let current = owner.begin(page: page), frame = current.frame(page)
        XCTAssertFalse(oldFrame.submit(try payload(media.absoluteString, "response", proof)))
        XCTAssertFalse(frame.submit(try payload(media.absoluteString, "response", proof)))
        XCTAssertNil(current.firstCandidate)
        for raw in ["blob:https://page.example/x", "data:video/mp4,fixture", "https://ads.example/ad.mp4", "https://page.example/file.json"] {
            XCTAssertFalse(frame.submit(try payload(raw, "dom")))
        }
        let bad = try XCTUnwrap(frame.register(TVJavaScriptNetworkResponse(data: Data(manifest.utf8), url: media, status: 200, headers: ["content-type": "application/x-protobuf"])))
        XCTAssertFalse(frame.submit(try payload(media.absoluteString, "response", bad)))
        let token = try XCTUnwrap(frame.register(response))
        XCTAssertFalse(frame.submit(try payload("https://cdn.example/forged.m3u8", "response", token)))
        XCTAssertTrue(frame.submit(try payload(media.absoluteString, "response", token)))
        XCTAssertFalse(frame.submit(try payload(media.absoluteString, "xhr", token)))
        XCTAssertEqual(current.firstCandidate?.generationID, current.generation)
        current.cancel(); XCTAssertFalse(frame.submit(try payload(media.absoluteString, "response", token)))
    }

    func testReviewedPageScriptOrderBeforeDOMContentLoaded() async throws {
        let first = "globalThis.order=['inline'];"
        let external = "order.push('external');"
        let last = "document.addEventListener('DOMContentLoaded',()=>{if(order.join(',')!=='inline,external')throw new Error('order');fetch('/playlist').then(response=>response.text())});"
        let body = Data(manifest.utf8), asset = Data(external.utf8)
        StubProtocol.handler.withLock { handler in handler = { request in
            request.url!.path == "/helper.js" ? .response(200, ["Content-Type": "text/javascript"], asset) : .response(200, ["Content-Type": "application/vnd.apple.mpegurl"], body)
        } }
        var environment = TVBrowserEnvironment(url: page)
        environment.html = "<script>\(first)</script><script src='/helper.js'></script><script>\(last)</script>"
        let session = TVMediaObservationSink().begin(page: page)
        let candidate = try await TVJavaScriptRuntime().observePage(environment: environment, policy: policy([first,last], external: ["https://page.example/helper.js": TVPageScriptPolicy.hash(external)]), network: network(), session: session)
        XCTAssertEqual(candidate.source, .response); XCTAssertEqual(candidate.url.path, "/playlist")
        environment.html = "<script>unreviewed()</script>"
        XCTAssertThrowsError(try TVPageScriptLoader(environment: environment, policy: policy([])))
    }

    func testNativeSourceResolverActuallyConsumesHLSCandidateAndHeaders() async throws {
        // This fixture intentionally accepts the CDN's Set-Cookie after a cross-origin redirect.
        let code = "fetch('/playlist',{credentials:'include'}).then(response=>response.text());"
        let html = Data("<html><body><script>\(code)</script></body></html>".utf8), body = Data(manifest.utf8), media = media
        StubProtocol.handler.withLock { handler in handler = { request in
            switch request.url!.path {
            case "/play": return .response(200, ["Content-Type": "text/html"], html)
            case "/playlist": return .redirect(media, [:])
            default: return .response(200, ["Content-Type": "application/vnd.apple.mpegurl", "Set-Cookie": "media_fixture=only; Path=/; Secure"], body)
            }
        } }
        let owner = TVMediaObservationSink()
        let resolver = TVSourceResolver(configuration: { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubProtocol.self]; return c }, pageScripts: ["CommonFixture": policy([code])], mediaSink: owner)
        let plugin = Plugin(api: "5", name: "CommonFixture", version: "1", userAgent: "B37 fixture", baseUrl: "https://page.example")
        let request = try await resolver.resolve(plugin: plugin, raw: page.absoluteString, title: "Fixture", episode: "01")
        XCTAssertEqual(request.url, media); XCTAssertEqual(request.httpHeaders["user-agent"], "B37 fixture")
        XCTAssertEqual(request.httpHeaders["referer"], page.absoluteString); XCTAssertEqual(request.httpHeaders["cookie"], "media_fixture=only")
        XCTAssertEqual(owner.consumedCount, 1)
        print("B37_RESOLVER consumed=1 source=response format=hls headers-preserved=true")
    }

    func testAGEPageRouteLoadsIframeBeforeConsumingHLSCandidate() async throws {
        let frame = URL(string: "https://frame.example/player.m3u8?url=https%3A%2F%2Fwrong.example%2Ffake.m3u8")!
        let code = "fetch('https://cdn.example/opaque?id=fixture').then(response=>response.text());"
        let body = Data(manifest.utf8), target = media
        let frameHTML = Data("<html><body><script>\(code)</script></body></html>".utf8)
        StubProtocol.handler.withLock { $0 = { request in
            switch request.url?.host {
            case "page.example": return .response(200, ["Content-Type": "text/html"], Data("<html><body>protocol fixture</body></html>".utf8))
            case "frame.example":
                XCTAssertEqual(request.url, frame)
                return .response(200, ["Content-Type": "text/html"], frameHTML)
            case "cdn.example": return .response(200, ["Content-Type": "application/vnd.apple.mpegurl"], body)
            default: XCTFail("Iframe query must not become the media target"); throw URLError(.badURL)
            }
        } }
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: ["stage": "page", "route": "page", "url": frame.absoluteString, "type": "url", "player": "unknown", "code": 6]), as: UTF8.self)
        let route = try TVAGEAdapter.resolution(from: raw, relativeTo: page)
        let owner = TVMediaObservationSink()
        let reviewed = TVPageScriptPolicy(inlineSHA256: [TVPageScriptPolicy.hash(code)], pageOrigins: ["https://frame.example:443"], networkOrigins: ["https://cdn.example:443"], timeout: 2)
        let resolver = TVSourceResolver(configuration: { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubProtocol.self]; return c },
            pageScripts: ["AGE": reviewed], mediaSink: owner, ageProvider: { _, _, _ in route })
        let plugin = Plugin(api: "5", name: "AGE", version: "1.6", userAgent: "AGE-routing-fixture", baseUrl: "https://page.example")
        let request = try await resolver.resolve(plugin: plugin, raw: page.absoluteString, title: "Fixture", episode: "01")
        XCTAssertEqual(request.url, target); XCTAssertEqual(request.httpHeaders["referer"], frame.absoluteString)
        XCTAssertEqual(request.httpHeaders["user-agent"], "AGE-routing-fixture")
        XCTAssertEqual(owner.consumedCount, 1, "Resolver must consume the real HLS response candidate, not iframe.src")
    }

    func testAGEExtensionlessMediaRouteKeepsURLAndRequiresMediaMIME() async throws {
        let target = URL(string: "https://cdn.example/opaque?url=https%3A%2F%2Fwrong.example%2Ffake.m3u8")!
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: ["stage": "media", "route": "media", "url": target.absoluteString, "type": "hls", "player": "h5", "code": 6]), as: UTF8.self)
        let route = try TVAGEAdapter.resolution(from: raw, relativeTo: page)
        let referer = page.absoluteString
        for isMedia in [true, false] {
            StubProtocol.handler.withLock { $0 = { request in
                if request.url?.host == "page.example" { return .response(200, ["Content-Type": "text/html"], Data("<html><body>protocol fixture</body></html>".utf8)) }
                XCTAssertEqual(request.url, target, "Do not unwrap the protocol URL's nested query")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), referer)
                return .response(200, ["Content-Type": isMedia ? "application/vnd.apple.mpegurl" : "text/html", "Set-Cookie": "route_fixture=only; Path=/; Secure"], Data("fixture".utf8))
            } }
            let resolver = TVSourceResolver(configuration: { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [StubProtocol.self]; return c },
                ageProvider: { _, _, _ in route })
            let plugin = Plugin(api: "5", name: "AGE", version: "1.6", userAgent: "AGE-routing-fixture", baseUrl: "https://page.example")
            if isMedia {
                let request = try await resolver.resolve(plugin: plugin, raw: page.absoluteString, title: "Fixture", episode: "01")
                XCTAssertEqual(request.url, target); XCTAssertEqual(request.httpHeaders["cookie"], "route_fixture=only")
            } else {
                do { _ = try await resolver.resolve(plugin: plugin, raw: page.absoluteString, title: "Fixture", episode: "01"); XCTFail("HTML is not protocol media") }
                catch TVMediaError.mediaMissing { }
            }
        }
    }
}
