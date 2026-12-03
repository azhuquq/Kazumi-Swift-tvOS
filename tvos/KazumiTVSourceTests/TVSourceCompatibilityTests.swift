import XCTest
import Foundation
import JavaScriptCore
import os
@testable import KazumiTVMPVProbe

final class TVSourceCompatibilityTests: XCTestCase {
    private let page = URL(string: "https://page.example/play/1")!
    private var plugin: Plugin { Plugin(api: "4", name: "B34-fixture", version: "1", baseUrl: "https://page.example") }

    func testAPIRuleParsingPreservesHeadersAndRequest() throws {
        let config = ApiRequestConfig(method: "POST", url: "https://api.example/lookup", headers: ["X-Test": .string("fixture-only")],
                                     bodyType: .json, body: .object(["q": .string("@keyword")]))
        let request = try ApiRuleStrategy().prepareRequest(config, variables: ["keyword": .string("学生会")])
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["X-Test"], .string("fixture-only"))
        XCTAssertEqual(request.body, .object(["q": .string("学生会")]))
        let result = try ApiRuleStrategy().parseSearch(#"{"data":[{"name":"学生会","id":"17"}]}"#,
            config: ApiSearchConfig(listPath: "$.data[*]", namePath: "$.name", sourcePath: "$.id"))
        XCTAssertEqual(result.items.first?.src, "17")
    }

    func testXPathEpisodeRulesUseExistingStrategy() throws {
        let rule = Plugin(api: "4", name: "fixture", version: "1", baseUrl: "https://page.example",
                          chapterRoads: "//div[@class='road']", chapterResult: "//a")
        let result = try XPathRuleStrategy().parseChapters("<div class='road'><a href='/p/1'>第 1 集</a><a href='/p/2'>第 2 集</a></div>", config: RuleExecutionConfig(plugin: rule))
        XCTAssertEqual(result.roads.first?.data.count, 2)
        XCTAssertEqual(result.roads.first?.data.first, "https://page.example/p/1")
    }

    func testSharedRuleHTTPClientSendsHeadersCookiesAndJSON() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "B34 fixture UA")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://page.example/")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-only")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "fixture=only")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
                return .response(200, ["Content-Type": "application/json"], Data("{\"ok\":true}".utf8))
            }
        }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        let request = PreparedRuleRequest(method: "POST", url: page.absoluteString,
            headers: ["User-Agent": .string("B34 fixture UA"), "Referer": .string("https://page.example/"),
                      "Authorization": .string("Bearer fixture-only"), "Cookie": .string("fixture=only")],
            bodyType: .json, body: .object(["keyword": .string("学生会")]))
        let response = try await RuleHTTPClient(configuration: config).execute(request, config: RuleExecutionConfig(plugin: plugin))
        XCTAssertEqual(response, "{\"ok\":true}")
    }

    func testHLSMP4TSAndSignedNestedURL() throws {
        for suffix in ["m3u8", "mp4", "ts"] {
            let url = URL(string: "https://cdn.example/video.\(suffix)?sig=fixture&part=1")!
            XCTAssertEqual(TVMediaDocument.directMedia(url), url)
        }
        let media = "https://cdn.example/list.m3u8?sig=fixture&expires=123"
        var wrapper = URLComponents(string: "https://parser.example/frame")!
        wrapper.queryItems = [URLQueryItem(name: "url", value: media)]
        XCTAssertEqual(TVMediaDocument.directMedia(wrapper.url!)?.absoluteString, media)
    }

    func testStaticPlayerLiteralsAndNoExecution() throws {
        let art = try TVMediaDocument(text: "<script>new Artplayer({url:'https://cdn.example/list.m3u8?x=1&y=2',customType:{m3u8:play}})</script>", page: page)
        XCTAssertEqual(art.media?.query, "x=1&y=2")
        let dynamic = try TVMediaDocument(text: "<script>new Artplayer({url:fetchSecret()});video.src=window.localStorage.url</script>", page: page)
        XCTAssertNil(dynamic.media)
        let blob = try TVMediaDocument(text: "<video src='blob:https://page.example/uuid'></video>", page: page)
        XCTAssertNil(blob.media)
        let commented = try TVMediaDocument(text: "<script>/* new Artplayer({url:'https://cdn.example/fake.mp4'}) */</script>", page: page)
        XCTAssertNil(commented.media)
        let expression = try TVMediaDocument(text: "<script>new Artplayer({url:'https://cdn.example/fake.mp4'+signature})</script>", page: page)
        XCTAssertNil(expression.media)
        let quoted = try TVMediaDocument(text: #"<script>new Artplayer({"url":"https://cdn.example/real.m3u8"})</script>"#, page: page)
        XCTAssertEqual(quoted.media?.path, "/real.m3u8")
    }

    func testMacCMSPercentBase64AndStaticPageNavigation() throws {
        let nested = "https://parser.example/player.html?episode=1"
        let encoded = nested.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let base64 = Data(encoded.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let doc = try TVMediaDocument(text: "<script>var player_aaaa={\"encrypt\":2,\"url\":\"\(base64)\"};</script>", page: page)
        XCTAssertEqual(doc.nextPage?.absoluteString, nested)
        let json = try TVMediaDocument(text: #"{"data":{"playUrl":"https://cdn.example/video.mp4?sig=fixture"}}"#, page: page)
        XCTAssertEqual(json.media?.host, "cdn.example")
    }

    func testAGEOpaqueProtocolDoesNotAssertWebKitRequirement() throws {
        let doc = try TVMediaDocument(text: "<script>var Ticket='fixture';var Api='/rpc';var Vurl='opaque';var PlayConfig={Url:Vurl};</script>", page: page)
        XCTAssertTrue(doc.hasOpaqueProtocol)
        XCTAssertNil(doc.media)
        let js = JSContext()!
        XCTAssertEqual(js.evaluateScript("JSON.parse('{\"url\":\"ok\"}').url")?.toString(), "ok")
        XCTAssertEqual(js.evaluateScript("[typeof document,typeof fetch,typeof XMLHttpRequest,typeof localStorage,typeof MediaSource].join(',')")?.toString(), "undefined,undefined,undefined,undefined,undefined")
    }

    func testIframeCookieRefererAndHeaders() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                switch request.url!.path {
                case "/play/1": return .response(200, ["Content-Type": "text/html", "Set-Cookie": "fixture_session=one; Path=/; Secure"], Data("<iframe src='/frame'></iframe>".utf8))
                case "/frame":
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "fixture_session=one")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://page.example/play/1")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "B34 fixture UA")
                    return .response(200, ["Content-Type": "text/html"], Data("<video src='/media.mp4'></video>".utf8))
                default: throw URLError(.badURL)
                }
            }
        }
        var rule = plugin; rule.userAgent = "B34 fixture UA"
        let request = try await TVStaticMediaResolver(client: client()).resolve(plugin: rule, raw: page.absoluteString, title: "fixture", episode: "1")
        XCTAssertEqual(request.url.path, "/media.mp4")
        XCTAssertEqual(request.httpHeaders["cookie"], "fixture_session=one")
        XCTAssertEqual(request.httpHeaders["referer"], "https://page.example/frame")
    }

    func testCookiePathAndCrossOriginIsolation() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                if request.url!.host == "page.example" {
                    return .response(200, ["Content-Type": "text/html", "Set-Cookie": "fixture_session=secret-test; Path=/private; Secure"], Data("<iframe src='https://cdn.example/frame'></iframe>".utf8))
                }
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                return .response(200, ["Content-Type": "text/html"], Data("<video src='https://page.example/public.mp4'></video>".utf8))
            }
        }
        let request = try await TVStaticMediaResolver(client: client()).resolve(plugin: plugin, raw: page.absoluteString, title: "fixture", episode: "1")
        XCTAssertNil(request.httpHeaders["cookie"])
    }

    func testRedirectAndExtensionlessMediaMIME() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                if request.url!.host == "page.example" { return .redirect(URL(string: "https://cdn.example/opaque")!, ["Set-Cookie": "fixture_session=one; Path=/; Secure"]) }
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.value(forHTTPHeaderField: "X-Token"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "B34 fixture UA")
                return .response(200, ["Content-Type": "video/mp4"], Data([0, 1, 2]))
            }
        }
        let result = try await client().get(page, plugin: plugin, headers: ["Authorization": "Bearer fixture-only", "X-Token": "fixture-only", "Cookie": "fixture=only", "User-Agent": "B34 fixture UA"])
        XCTAssertTrue(result.isMedia)
        XCTAssertEqual(result.url.host, "cdn.example")
    }

    func testAPIExtensionlessHLSURLRequiresActualMIME() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                if request.url!.path == "/play/1" {
                    return .response(200, ["Content-Type": "application/json"], Data(#"{"url":"https://page.example/opaque?id=fixture"}"#.utf8))
                }
                return .response(200, ["Content-Type": "application/vnd.apple.mpegurl"], Data("#EXTM3U\n#EXTINF:4,\nsegment.ts\n#EXT-X-ENDLIST".utf8))
            }
        }
        let request = try await TVStaticMediaResolver(client: client()).resolve(plugin: plugin, raw: page.absoluteString, title: "fixture", episode: "1")
        XCTAssertEqual(request.url.path, "/opaque")
        XCTAssertEqual(request.url.query, "id=fixture")
    }

    func testSameOriginRedirectCapturesCookieAndKeepsAuthorization() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                if request.url!.path == "/play/1" { return .redirect(URL(string: "https://page.example/final")!, ["Set-Cookie": "fixture_redirect=one; Path=/; Secure"]) }
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-only")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "fixture_redirect=one")
                return .response(200, ["Content-Type": "text/html"], Data("ok".utf8))
            }
        }
        _ = try await client().get(page, plugin: plugin, headers: ["Authorization": "Bearer fixture-only"])
    }

    func testExpiredCookieIsNotHandedToMPV() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                if request.url!.path == "/play/1" {
                    return .response(200, ["Content-Type": "text/html", "Set-Cookie": "fixture_session=one; Path=/; Secure"], Data("<iframe src='/frame'></iframe>".utf8))
                }
                return .response(200, ["Content-Type": "text/html", "Set-Cookie": "fixture_session=gone; Path=/; Max-Age=0; Secure"], Data("<video src='/video.mp4'></video>".utf8))
            }
        }
        let request = try await TVStaticMediaResolver(client: client()).resolve(plugin: plugin, raw: page.absoluteString, title: "fixture", episode: "1")
        XCTAssertNil(request.httpHeaders["cookie"])
    }

    func testRedirectOpaqueBinaryMP4AndDataSrcIframe() async throws {
        StubProtocol.handler.withLock { handler in
            handler = { request in
                switch request.url!.path {
                case "/play/1": return .response(200, ["Content-Type": "text/html"], Data("<iframe src='' data-src='/jump'></iframe>".utf8))
                case "/jump": return .redirect(URL(string: "https://page.example/video.mp4")!, [:])
                default: return .response(200, ["Content-Type": "application/octet-stream"], Data([0, 1]))
                }
            }
        }
        let request = try await TVStaticMediaResolver(client: client()).resolve(plugin: plugin, raw: page.absoluteString, title: "fixture", episode: "1")
        XCTAssertEqual(request.url.path, "/video.mp4")
    }

    func testCaptchaFailureAndPageSizeLimit() async throws {
        StubProtocol.handler.withLock { $0 = { _ in .response(403, ["Content-Type": "text/html"], Data("challenge-platform".utf8)) } }
        do { _ = try await client().get(page, plugin: plugin, headers: [:]); XCTFail("Must report challenge") }
        catch TVMediaError.captchaRequired { }
        StubProtocol.handler.withLock { $0 = { _ in .response(200, ["Content-Type": "text/html"], Data(repeating: 65, count: 2 * 1024 * 1024 + 1)) } }
        do { _ = try await client().get(page, plugin: plugin, headers: [:]); XCTFail("Must bound HTML size") }
        catch TVMediaError.responseTooLarge { }
    }

    func testStaticIframeCycleStops() async throws {
        StubProtocol.handler.withLock { $0 = { _ in .response(200, ["Content-Type": "text/html"], Data("<iframe src='/play/1'></iframe>".utf8)) } }
        do {
            _ = try await TVStaticMediaResolver(client: client()).resolve(plugin: plugin, raw: page.absoluteString, title: "fixture", episode: "1")
            XCTFail("Cycle should fail, not produce a playable URL")
        } catch TVMediaError.navigationLimit { }
    }

    private func client() -> TVMediaPageClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return TVMediaPageClient(configuration: config)
    }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    enum Reply { case response(Int, [String: String], Data), redirect(URL, [String: String], status: Int = 302) }
    static let handler = OSAllocatedUnfairLock<(@Sendable (URLRequest) throws -> Reply)?>(initialState: nil)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let action = Self.handler.withLock({ $0 }) else { throw URLError(.unknown) }
            switch try action(request) {
            case let .response(code, headers, data):
                let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            case let .redirect(url, headers, status):
                let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers.merging(["Location": url.absoluteString]) { _, new in new })!
                var next = request; next.url = url
                client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            }
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
