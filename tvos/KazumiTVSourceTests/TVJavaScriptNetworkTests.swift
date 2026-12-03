import XCTest
import CryptoKit
@testable import KazumiTVMPVProbe

final class TVJavaScriptNetworkTests: XCTestCase {
    private let url = URL(string: "https://page.example/play")!
    private func bridge(policy: TVJavaScriptNetworkPolicy? = nil) -> TVJavaScriptNetworkBridge {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        return TVJavaScriptNetworkBridge(policy: policy ?? TVJavaScriptNetworkPolicy(origins: ["https://page.example:443", "https://cdn.example:443"]), configuration: config)
    }

    func testFetchJSONAndXHRBinaryPOST() async throws {
        StubProtocol.handler.withLock { handler in handler = { request in
            if request.httpMethod == "POST" {
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Fixture"), "only")
                return .response(200, ["Content-Type": "application/octet-stream"], Data([1,2,255]))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "B35 UA")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://page.example/play")
            return .response(200, ["Content-Type": "application/json", "X-Fixture": "yes"], Data("{\"text\":\"中文\"}".utf8))
        } }
        let value = try await TVJavaScriptRuntime().evaluate(adapter: """
            const response=await fetch('/api');const object=await response.json();
            const binary=await new Promise((resolve,reject)=>{const xhr=new XMLHttpRequest();xhr.open('POST','/binary');xhr.responseType='arraybuffer';xhr.setRequestHeader('X-Fixture','only');xhr.onload=()=>resolve(Array.from(new Uint8Array(xhr.response)));xhr.onerror=reject;xhr.send(new Uint8Array([4,5,6]));});
            return {text:object.text,header:response.headers.get('X-Fixture'),binary};
            """, environment: TVBrowserEnvironment(url: url, userAgent: "B35 UA"), network: bridge())
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any])
        XCTAssertEqual(result["text"] as? String, "中文")
        XCTAssertEqual(result["header"] as? String, "yes")
        XCTAssertEqual(result["binary"] as? [Int], [1,2,255])
    }

    func testRedirectCookieAndSensitiveHeaders() async throws {
        StubProtocol.handler.withLock { handler in handler = { request in
            if request.url!.path == "/play" { return .redirect(URL(string: "https://page.example/private/next")!, ["Set-Cookie": "fixture=one; Secure; Path=/private"]) }
            if request.url!.host == "page.example" {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "fixture=one")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-only")
                return .redirect(URL(string: "https://cdn.example/result")!, [:])
            }
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie")); XCTAssertNil(request.value(forHTTPHeaderField: "Authorization")); XCTAssertNil(request.value(forHTTPHeaderField: "X-Token"))
            return .response(200, ["Content-Type": "text/plain"], Data("ok".utf8))
        } }
        let network = bridge()
        let result = try await network.request(url, headers: ["Authorization": "Bearer fixture-only", "X-Token": "fixture-only"])
        XCTAssertEqual(result.text, "ok")
        XCTAssertEqual(network.cookies.header(for: URL(string: "https://page.example/private/video")!), "fixture=one")
        XCTAssertEqual(network.cookies.header(for: URL(string: "https://page.example/public")!), "")
        XCTAssertEqual(network.cookies.header(for: URL(string: "http://page.example/private/video")!), "")
    }

    func testCookieDomainExpiryAndIsolation() async throws {
        let jar = TVCookieJar()
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "fixture=one; Path=/; Domain=page.example; Secure"])!
        jar.capture(response)
        XCTAssertEqual(jar.header(for: URL(string: "https://sub.page.example/a")!), "fixture=one")
        XCTAssertEqual(jar.header(for: URL(string: "https://other.example/a")!), "")
        XCTAssertEqual(TVCookieJar().header(for: url), "")
        jar.capture(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "fixture=gone; Path=/; Domain=page.example; Max-Age=0"])!)
        XCTAssertEqual(jar.header(for: url), "")
    }

    func testProtocolOriginBodyAndRequestLimits() async throws {
        StubProtocol.handler.withLock { $0 = { _ in .response(200, [:], Data(repeating: 1, count: 17)) } }
        var policy = TVJavaScriptNetworkPolicy(origins: ["https://page.example:443"]); policy.maximumResponseBytes = 16; policy.maximumRequests = 1
        let network = bridge(policy: policy)
        do { _ = try await network.request(URL(string: "file:///tmp/fixture")!); XCTFail("file denied") } catch TVJavaScriptError.blocked { }
        do { _ = try await network.request(URL(string: "https://other.example/")!); XCTFail("origin denied") } catch TVJavaScriptError.blocked { }
        do { _ = try await network.request(url); XCTFail("response bound") } catch TVJavaScriptError.limit { }
        do { _ = try await network.request(url); XCTFail("request count") } catch TVJavaScriptError.limit { }
    }

    func testPinnedScriptAndDeniedDynamicScript() async throws {
        let value = try await TVJavaScriptRuntime().evaluate(adapter: """
            return await new Promise(resolve=>{const script=document.createElement('script');script.src='/unknown.js';script.onload=()=>resolve('bad');script.onerror=()=>resolve('blocked');document.head.appendChild(script)});
            """, environment: TVBrowserEnvironment(url: url), network: bridge())
        XCTAssertEqual(value, "\"blocked\"")
        let code = Data("globalThis.fixtureValue='fixture-only';".utf8)
        StubProtocol.handler.withLock { $0 = { _ in .response(200, ["Content-Type": "text/javascript"], code) } }
        var environment = TVBrowserEnvironment(url: url)
        environment.scriptSHA256 = ["https://page.example/reviewed.js": SHA256.hash(data: code).map { String(format: "%02x", $0) }.joined()]
        let pinned = try await TVJavaScriptRuntime().evaluate(adapter: "await __tv_loadReviewedScript('/reviewed.js');return globalThis.fixtureValue", environment: environment, network: bridge())
        XCTAssertEqual(pinned, "\"fixture-only\"")
        environment.scriptSHA256 = ["https://page.example/reviewed.js": String(repeating: "0", count: 64)]
        let tamper = try await TVJavaScriptRuntime().evaluate(adapter: "try{await __tv_loadReviewedScript('/reviewed.js');return 'bad'}catch{return typeof globalThis.fixtureValue}", environment: environment, network: bridge())
        XCTAssertEqual(tamper, "\"undefined\"")
    }

    func testCrossOrigin307DoesNotReplayPOST() async throws {
        StubProtocol.handler.withLock { $0 = { request in
            XCTAssertEqual(request.url?.host, "page.example", "Cross-origin body must never arrive")
            return .redirect(URL(string: "https://cdn.example/receive")!, [:], status: 307)
        } }
        do { _ = try await bridge().request(url, method: "POST", body: Data("fixture-only".utf8)); XCTFail("Must stop redirect") }
        catch { XCTAssertTrue(error is URLError) }
    }

    func testFetchAbortAndXHRPolicyFailure() async throws {
        let aborted = try await TVJavaScriptRuntime().evaluate(adapter: "const controller=new AbortController();controller.abort();try{await fetch('/api',{signal:controller.signal});return 'bad'}catch{return 'aborted'}", environment: TVBrowserEnvironment(url: url), network: bridge())
        XCTAssertEqual(aborted, "\"aborted\"")
        let value = try await TVJavaScriptRuntime().evaluate(adapter: "return await new Promise(resolve=>{const xhr=new XMLHttpRequest();xhr.open('GET','https://denied.example/');xhr.onerror=()=>resolve('denied');xhr.send()})", environment: TVBrowserEnvironment(url: url), network: bridge())
        XCTAssertEqual(value, "\"denied\"")
    }

    func testBoundedJavaScriptMediaExpressions() async throws {
        let media = "https://cdn.example/actual.m3u8?fixture=only"
        let encoded = Data(media.utf8).base64EncodedString()
        let html = "<script>const token='\(encoded)'; const decoded=atob(token);new Artplayer({url:decoded});</script>"
        let result = try await TVJavaScriptMediaExtractor().extract(html: html, page: url, userAgent: "fixture", network: bridge())
        XCTAssertEqual(result?.absoluteString, media)
        let hostile = "<script>const x=globalThis.constructor.constructor('return process')();new Artplayer({url:x});</script>"
        let rejected = try await TVJavaScriptMediaExtractor().extract(html: hostile, page: url, userAgent: "fixture", network: bridge())
        XCTAssertNil(rejected)
    }
}
