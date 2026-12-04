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

    private static func body(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var result = Data(), bytes = [UInt8](repeating: 0, count: 1024)
        while result.count < 65536 {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count <= 0 { break }; result.append(contentsOf: bytes.prefix(count))
        }
        return result
    }

    func testCredentialsRemainScopedAcrossRedirects() async throws {
        let destination = URL(string: "https://cdn.example/final")!
        for mode in [TVJavaScriptHTTPContext.Credentials.sameOrigin, .include, .omit] {
            let network = bridge()
            network.cookies.capture(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "page_fixture=only; Path=/; Secure"])!)
            network.cookies.capture(HTTPURLResponse(url: destination, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "cdn_fixture=only; Path=/; Secure"])!)
            StubProtocol.handler.withLock { $0 = { request in
                if request.url?.host == "page.example" {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), mode == .omit ? nil : "page_fixture=only")
                    return .redirect(destination, ["Set-Cookie": "redirect_fixture=only; Path=/; Secure"])
                }
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), mode == .include ? "cdn_fixture=only" : nil)
                for name in ["Authorization", "X-Token", "Video-Parse-Ticket", "Video-Parse-Sign"] { XCTAssertNil(request.value(forHTTPHeaderField: name)) }
                return .response(200, ["Set-Cookie": "final_fixture=only; Path=/; Secure"], Data("ok".utf8))
            } }
            let result = try await network.request(url, headers: ["Authorization": "Bearer fixture-only", "X-Token": "fixture-only", "Video-Parse-Ticket": "fixture-only", "Video-Parse-Sign": "fixture-only"],
                context: TVJavaScriptHTTPContext(pageURL: url, credentials: mode, referrer: url))
            XCTAssertEqual(result.url, destination); XCTAssertTrue(result.redirected)
            XCTAssertEqual(network.cookies.header(for: url).contains("redirect_fixture"), mode != .omit)
            XCTAssertEqual(network.cookies.header(for: destination).contains("final_fixture"), mode == .include)
        }
    }

    func testFetchCredentialsAndXHRWithCredentials() async throws {
        let network = bridge(), destination = URL(string: "https://cdn.example/")!
        network.cookies.capture(HTTPURLResponse(url: destination, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "fixture=only; Path=/; Secure"])!)
        StubProtocol.handler.withLock { $0 = { request in
            let include = ["/include", "/xhr-include"].contains(request.url!.path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), include ? "fixture=only" : nil)
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "HTTP-context-fixture")
            return .response(200, [:], Data("ok".utf8))
        } }
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: """
            for(const credentials of ['same-origin','include','omit'])await (await fetch('https://cdn.example/'+credentials,{credentials})).text();
            for(const include of [false,true])await new Promise((resolve,reject)=>{
              const xhr=new XMLHttpRequest();xhr.open('GET','https://cdn.example/xhr-'+(include?'include':'default'));
              xhr.withCredentials=include;xhr.onload=resolve;xhr.onerror=reject;xhr.send();
            });
            return 'ok';
            """, environment: TVBrowserEnvironment(url: url, userAgent: "HTTP-context-fixture"), network: network)
        XCTAssertEqual(raw, "\"ok\"")
    }

    func testSameOriginCredentialsStayDisabledAfterCrossOriginHop() async throws {
        let network = bridge()
        network.cookies.capture(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "fixture=only; Path=/; Secure"])!)
        StubProtocol.handler.withLock { $0 = { request in
            switch request.url!.path {
            case "/play":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "fixture=only")
                return .redirect(URL(string: "https://cdn.example/out")!, [:])
            case "/out":
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                return .redirect(URL(string: "https://page.example/back")!, [:])
            default:
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                return .response(200, ["Set-Cookie": "must_not_capture=only; Path=/; Secure"], Data("ok".utf8))
            }
        } }
        _ = try await network.request(url, context: TVJavaScriptHTTPContext(pageURL: url, referrer: url))
        XCTAssertFalse(network.cookies.header(for: url).contains("must_not_capture"))
    }

    func testRedirectStatusNormalizesMethodAndPreservesBodyWhenRequired() async throws {
        for status in [301, 302, 303, 307, 308] {
            let keepBody = status == 307 || status == 308
            let payload = Data("synthetic-protobuf-body".utf8)
            StubProtocol.handler.withLock { $0 = { request in
                if request.url?.path == "/play" { return .redirect(URL(string: "https://page.example/final")!, ["Set-Cookie": "redirect_fixture=only; Path=/; Secure"], status: status) }
                XCTAssertEqual(request.httpMethod, keepBody ? "POST" : "GET")
                XCTAssertEqual(TVJavaScriptNetworkTests.body(request), keepBody ? payload : Data())
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), keepBody ? "application/x-protobuf" : nil)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-only")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "redirect_fixture=only")
                return .response(200, [:], Data("ok".utf8))
            } }
            let response = try await bridge().request(url, method: "POST", headers: ["Content-Type": "application/x-protobuf", "Authorization": "Bearer fixture-only"], body: payload)
            XCTAssertEqual(response.url.path, "/final"); XCTAssertTrue(response.redirected)
        }
    }

    func testFetchRedirectPoliciesFailClosed() async throws {
        StubProtocol.handler.withLock { $0 = { request in
            XCTAssertEqual(request.url?.path, "/error", "Neither final target nor manual request may be fetched")
            return .redirect(URL(string: "https://page.example/final")!, [:])
        } }
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: """
            const result=[];
            for(const redirect of ['error','manual']){
              try{await fetch('/'+redirect,{redirect});result.push('bad')}catch{result.push('blocked')}
            }
            return result;
            """, environment: TVBrowserEnvironment(url: url), network: bridge())
        XCTAssertEqual(raw, "[\"blocked\",\"blocked\"]")
    }

    func testReferrerOptionsAndRedirectPolicy() async throws {
        let page = URL(string: "https://page.example/dir/page?fixture=only#not-a-header")!
        StubProtocol.handler.withLock { $0 = { request in
            switch request.url!.path {
            case "/default", "/redirect": XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://page.example/dir/page?fixture=only")
            case "/origin", "/cross": XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://page.example/")
            case "/none", "/empty", "/final", "/downgrade": XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
            default: XCTFail("Unexpected or spoofed referrer request")
            }
            // Do not manufacture a WebKit Origin value without a supported browser request mode.
            XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
            if request.url?.path == "/redirect" { return .redirect(URL(string: "https://page.example/final")!, ["Referrer-Policy": "no-referrer"]) }
            return .response(200, [:], Data("ok".utf8))
        } }
        var policy = TVJavaScriptNetworkPolicy(origins: ["https://page.example:443", "https://cdn.example:443", "http://cdn.example:80"])
        policy.maximumRequests = 16
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: """
            await fetch('/default');await fetch('/none',{referrerPolicy:'no-referrer'});await fetch('/empty',{referrer:''});
            await fetch('/origin',{referrerPolicy:'origin'});await fetch('https://cdn.example/cross');await fetch('http://cdn.example/downgrade');
            let spoofed=false;try{await fetch('/spoofed',{referrer:'https://other.example/page'})}catch{spoofed=true}
            const response=await fetch('/redirect');return {spoofed,url:response.url,redirected:response.redirected};
            """, environment: TVBrowserEnvironment(url: page), network: bridge(policy: policy))
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        XCTAssertEqual(result["spoofed"] as? Bool, true)
        XCTAssertEqual(result["url"] as? String, "https://page.example/final")
        XCTAssertEqual(result["redirected"] as? Bool, true)
    }

    func testAGEReviewedHTTPProfileAndProtocolHeaders() async throws {
        // Reviewed B3.9 source text is data for a hash check; this setter is never executed.
        let reviewed = "(function() {\n\t\t\tvar meta = document.createElement('meta');\n\t\t\tmeta.name = \"referrer\";\n\t\t\tmeta.content = \"no-referrer\";\n\t\t\tdocument.getElementsByTagName('head')[0].appendChild(meta);\n\t\t})();"
        let asset = URL(string: "https://cdn.example/reviewed.js")!
        let policy = TVAGEAdapter.httpPolicy(pageURL: url, assetURL: asset, inlineScripts: [reviewed])
        XCTAssertEqual(policy.documentReferrerPolicy, .noReferrer)
        XCTAssertNil(TVAGEAdapter.httpPolicy(pageURL: url, assetURL: asset, inlineScripts: [reviewed + "/* changed */"]).documentReferrerPolicy)
        StubProtocol.handler.withLock { $0 = { request in
            let same = request.url?.host == "page.example"
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Requested-With"), same ? "XMLHttpRequest" : nil)
            XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "AGE-HTTP-fixture")
            if same {
                for name in ["Content-Type", "Accept"] { XCTAssertEqual(request.value(forHTTPHeaderField: name), "application/x-protobuf") }
                for name in ["Video-Parse-Time", "Video-Parse-Version", "Video-Parse-Sign", "Video-Parse-Ticket"] { XCTAssertEqual(request.value(forHTTPHeaderField: name), "fixture-only") }
            } else { XCTAssertNil(request.value(forHTTPHeaderField: "Video-Parse-Ticket")) }
            return .response(200, ["Content-Type": "application/octet-stream"], Data([1, 2, 3]))
        } }
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: """
            await fetch('/synthetic-rpc',{method:'POST',headers:{'Content-Type':'application/x-protobuf','Accept':'application/x-protobuf',
              'Video-Parse-Time':'fixture-only','Video-Parse-Version':'fixture-only','Video-Parse-Sign':'fixture-only','Video-Parse-Ticket':'fixture-only'},body:new Uint8Array([4,5,6])});
            await fetch('https://cdn.example/asset');return true;
            """, environment: TVBrowserEnvironment(url: url, userAgent: "AGE-HTTP-fixture"), network: bridge(policy: policy))
        XCTAssertEqual(raw, "true")
    }

    func testHttpOnlyCookieMetadataAndScope() async throws {
        let network = bridge()
        StubProtocol.handler.withLock { $0 = { _ in .response(200, ["Set-Cookie": "http_only_fixture=only; Domain=page.example; Path=/private; Secure; HttpOnly; SameSite=Strict"], Data("ok".utf8)) } }
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: "const response=await fetch('/set');return {hidden:!response.headers.has('set-cookie'),cookieAPI:typeof document.cookie};",
            environment: TVBrowserEnvironment(url: url), network: network)
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        XCTAssertEqual(result["hidden"] as? Bool, true)
        XCTAssertEqual(result["cookieAPI"] as? String, "undefined")
        let cookie = try XCTUnwrap(network.cookies.storage.cookies?.first(where: { $0.name == "http_only_fixture" }))
        XCTAssertTrue(cookie.isHTTPOnly); XCTAssertTrue(cookie.isSecure)
        XCTAssertNotNil(cookie.sameSitePolicy, "Metadata preservation is not browser SameSite enforcement")
        XCTAssertTrue(network.cookies.header(for: URL(string: "https://page.example/private/a")!).contains("http_only_fixture"))
        for value in ["https://other.example/private/a", "https://page.example/public", "http://page.example/private/a"] {
            XCTAssertEqual(network.cookies.header(for: URL(string: value)!), "")
        }
        network.cookies.capture(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Set-Cookie": "expired_fixture=only; Expires=Wed, 01 Jan 2020 00:00:00 GMT; Path=/"])!)
        XCTAssertFalse(network.cookies.header(for: url).contains("expired_fixture"))
    }

    func testInitialReferrerReductionCannotBeUndoneByRedirect() async throws {
        let page = URL(string: "https://page.example/private/page?fixture=only#fragment")!
        let origin = "https://page.example/"
        let cases: [(URL, TVJavaScriptHTTPContext.ReferrerPolicy, String?)] = [
            (URL(string: "https://cdn.example/start")!, .strictOriginWhenCrossOrigin, origin),
            (URL(string: "https://page.example/start")!, .origin, origin),
            (URL(string: "https://page.example/start")!, .noReferrer, nil)
        ]
        for (initial, policy, expected) in cases {
            StubProtocol.handler.withLock { $0 = { request in
                XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), expected)
                if request.url?.path == "/start" {
                    // Even a later weaker policy cannot reconstruct information already removed.
                    return .redirect(URL(string: "https://page.example/final")!, ["Referrer-Policy": "unsafe-url"])
                }
                return .response(200, [:], Data("ok".utf8))
            } }
            let result = try await bridge().request(initial, context: TVJavaScriptHTTPContext(pageURL: page, referrer: page, referrerPolicy: policy))
            XCTAssertEqual(result.url.path, "/final")
        }
    }
}
