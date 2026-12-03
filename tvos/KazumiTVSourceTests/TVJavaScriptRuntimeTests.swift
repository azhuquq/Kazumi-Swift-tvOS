import XCTest
@testable import KazumiTVMPVProbe

final class TVJavaScriptRuntimeTests: XCTestCase {
    private let page = URL(string: "https://page.example/dir/play?x=1")!
    private func network() -> TVJavaScriptNetworkBridge {
        TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: [TVJavaScriptNetworkPolicy.origin(page)]))
    }
    func testPublicRuntimeCapabilities() async throws {
        let value = try await TVJavaScriptRuntime().evaluate(adapter: """
            return {promise:typeof Promise,webAssembly:typeof WebAssembly,
              instantiate:typeof WebAssembly==='object'?typeof WebAssembly.instantiate:'undefined',
              worker:typeof Worker,mediaSource:typeof MediaSource,webSocket:typeof WebSocket,
              indexedDB:typeof indexedDB,rtc:typeof RTCPeerConnection,serviceWorker:typeof navigator.serviceWorker,
              eme:typeof navigator.requestMediaKeySystemAccess,blob:typeof Blob,createObjectURL:typeof URL.createObjectURL};
            """, environment: TVBrowserEnvironment(url: page), network: network())
        print("B35_CAPABILITIES " + value)
        XCTAssertTrue(value.contains("\"promise\":\"function\""))
        let wasm = try await TVJavaScriptRuntime().evaluate(adapter: "return typeof new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array([0,97,115,109,1,0,0,0]))).exports", environment: TVBrowserEnvironment(url: page), network: network())
        XCTAssertEqual(wasm, "\"object\"")
    }
    func testAsyncBrowserHelpersAndDOM() async throws {
        var environment = TVBrowserEnvironment(url: page)
        environment.html = "<html><body><div id='player' class='target'>hello</div></body></html>"
        let value = try await TVJavaScriptRuntime().evaluate(adapter: """
            await new Promise(resolve=>document.addEventListener('DOMContentLoaded',resolve,{once:true}));
            const node=document.createElement('iframe'); node.src='../movie.mp4';
            document.querySelector('#player').appendChild(node);
            const found=document.querySelector('div.target iframe').src;
            node.remove(); localStorage.setItem('test','local');
            const url=new URL('../playlist',location.href); url.searchParams.set('q','a b');
            return {found,removed:document.querySelectorAll('iframe').length,storage:localStorage.getItem('test'),
              text:new TextDecoder().decode(new TextEncoder().encode('中文')),
              base64:atob(btoa('fixture')),query:new URLSearchParams('q=a+b').get('q'),url:url.href};
            """, environment: environment, network: network())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any])
        XCTAssertEqual(object["found"] as? String, "https://page.example/movie.mp4")
        XCTAssertEqual(object["removed"] as? Int, 0)
        XCTAssertEqual(object["text"] as? String, "中文")
        XCTAssertEqual(object["base64"] as? String, "fixture")
        XCTAssertEqual(object["query"] as? String, "a b")
    }
    func testContextIsolationAndException() async throws {
        _ = try await TVJavaScriptRuntime().evaluate(adapter: "localStorage.setItem('secret','fixture-only'); return true", environment: TVBrowserEnvironment(url: page), network: network())
        let value = try await TVJavaScriptRuntime().evaluate(adapter: "return localStorage.getItem('secret')", environment: TVBrowserEnvironment(url: page), network: network())
        XCTAssertEqual(value, "null")
        do {
            _ = try await TVJavaScriptRuntime().evaluate(adapter: "throw new Error('fixture-only')", environment: TVBrowserEnvironment(url: page), network: network())
            XCTFail("Must propagate exception")
        } catch TVJavaScriptError.exception { }
    }
    func testTimeoutAndCancellation() async throws {
        var environment = TVBrowserEnvironment(url: page); environment.timeout = 0.1
        do {
            _ = try await TVJavaScriptRuntime().evaluate(adapter: "return new Promise(()=>{})", environment: environment, network: network())
            XCTFail("Pending promise must expire")
        } catch TVJavaScriptError.timeout { }
        let environmentCopy = TVBrowserEnvironment(url: page)
        let bridge = network()
        let task = Task { try await TVJavaScriptRuntime().evaluate(adapter: "await new Promise(resolve=>setTimeout(resolve,10000));return true", environment: environmentCopy, network: bridge) }
        task.cancel()
        do { _ = try await task.value; XCTFail("Must cancel") } catch is CancellationError { }
    }
    func testUnreviewedScriptFailsClosed() {
        XCTAssertThrowsError(try TVJavaScriptRuntime().evaluateRemoteScript("while(true){}"))
    }

    func testNativeCryptoAndCompression() async throws {
        let fixture = "a617edac36e1a862c230782033ecd1f8758568eb7950d129007a5bf9dcc24c5f"
        XCTAssertEqual(try TVJavaScriptDataCodec.decrypt(hex: fixture, material: "0123456789abcdef0123456789abcdef"), "{\"fixture\":\"only\"}")
        let hash = try await TVJavaScriptRuntime().evaluate(adapter: "return __tv_codec('md5',{text:'abc'})", environment: TVBrowserEnvironment(url: page), network: network())
        XCTAssertEqual(hash, "\"900150983cd24fb0d6963f7d28e17f72\"")
        XCTAssertThrowsError(try TVJavaScriptDataCodec.unpackWasm("bad"))
        XCTAssertThrowsError(try TVJavaScriptDataCodec.decrypt(hex: "bad", material: "bad"))
    }

    func testActiveCancellation() async throws {
        let page = page, bridge = network()
        let task = Task { try await TVJavaScriptRuntime().evaluate(adapter: "await new Promise(resolve=>setTimeout(resolve,10000));return 'bad'", environment: TVBrowserEnvironment(url: page), network: bridge) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do { _ = try await task.value; XCTFail("Active context must cancel") } catch is CancellationError { }
    }
}
