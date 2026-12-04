import XCTest
import CryptoKit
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

    // These fixtures exercise the production contract, not provider encryption or a live AGE endpoint.
    private func ageContract(setup: String, work: String) async throws -> String {
        try await TVJavaScriptRuntime().evaluate(adapter: TVAGEAdapter.decryptionContract + "\n" + setup + """

            const age=new AGEProtocolContract();age.code=6;
            return await age.execute(async()=>{\(work)});
            """, environment: TVBrowserEnvironment(url: page), network: network())
    }

    private func assertAGEFailure(_ raw: String, _ reason: TVAGEAdapter.FailureReason,
                                  type: String? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any], file: file, line: line)
        XCTAssertEqual(object["failure"] as? String, reason.rawValue, file: file, line: line)
        if let type {
            let diagnostic = try XCTUnwrap(object["diagnostic"] as? [String: Any], file: file, line: line)
            XCTAssertEqual(diagnostic["returnType"] as? String, type, file: file, line: line)
        }
        do {
            _ = try TVAGEAdapter.mediaURL(from: raw)
            XCTFail("Native must consume the contract failure", file: file, line: line)
        } catch let error as TVAGEAdapter.ContractFailure {
            XCTAssertEqual(error.reason, reason, file: file, line: line)
            XCTAssertFalse(error.localizedDescription.contains("private-fixture-marker"), file: file, line: line)
        }
        XCTAssertFalse(raw.contains("private-fixture-marker"), "Exception content must never cross the diagnostic boundary", file: file, line: line)
    }

    func testAGEDecryptPreservesExactInputAndCallsOnlyOnce() async throws {
        let raw = try await ageContract(setup: #"""
            const input=' \nAb+/=%2F\u0000 ';
            let calls=0;
            globalThis.hxm_aesdecrypt=function(value){
              'use strict';
              calls++;if(value!==input||this!==undefined)throw new Error('private-fixture-marker');
              return JSON.stringify({url:'https://media.example/fixture.m3u8',type:'hls',player:'h5'});
            };
            """#, work: """
            const info=age.decryptPayload(input);
            if(calls!==1)throw new Error('private-fixture-marker');
            return {stage:'media',url:info.url};
            """)
        XCTAssertEqual(try TVAGEAdapter.mediaURL(from: raw).absoluteString, "https://media.example/fixture.m3u8")
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        let diagnostic = try XCTUnwrap(value["diagnostic"] as? [String: Any])
        XCTAssertEqual(diagnostic["jsonParsed"] as? Bool, true)
        XCTAssertEqual(diagnostic["returnType"] as? String, "string")
    }

    func testAGEDecryptReturnTypeClassification() async throws {
        let fixtures: [(String, TVAGEAdapter.FailureReason, String)] = [
            ("''", .decryptReturnedEmpty, "string"),
            ("null", .decryptReturnedUnexpectedType, "null"),
            ("undefined", .decryptReturnedUnexpectedType, "undefined"),
            ("Promise.resolve('{}')", .decryptReturnedPromise, "promise"),
            ("Promise.reject(new Error('private-fixture-marker'))", .decryptReturnedPromise, "promise"),
            ("42", .decryptReturnedUnexpectedType, "number"),
            ("{}", .decryptReturnedUnexpectedType, "object"),
            ("new String('{}')", .decryptReturnedUnexpectedType, "object")
        ]
        for (expression, reason, type) in fixtures {
            let raw = try await ageContract(setup: "globalThis.hxm_aesdecrypt=()=> (\(expression));",
                work: "return age.decryptPayload('synthetic-input');")
            try assertAGEFailure(raw, reason, type: type)
            let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            let diagnostic = try XCTUnwrap(value["diagnostic"] as? [String: Any])
            XCTAssertEqual(diagnostic["returnedNull"] as? Bool, type == "null")
            XCTAssertEqual(diagnostic["returnedUndefined"] as? Bool, type == "undefined")
        }
    }

    func testAGEDecryptFunctionAndInputFailures() async throws {
        for setup in ["delete globalThis.hxm_aesdecrypt;", "globalThis.hxm_aesdecrypt=42;"] {
            let raw = try await ageContract(setup: setup, work: "return age.decryptPayload('synthetic-input');")
            try assertAGEFailure(raw, .decryptFunctionMissing)
        }
        let thrown = try await ageContract(setup: "globalThis.hxm_aesdecrypt=()=>{throw new Error('private-fixture-marker')};",
            work: "return age.decryptPayload('synthetic-input');")
        try assertAGEFailure(thrown, .decryptFunctionFailed)
        for input in ["null", "undefined", "42", "{}", "new String('synthetic-input')"] {
            let raw = try await ageContract(setup: "globalThis.hxm_aesdecrypt=()=>{throw new Error('must not be called')};",
                work: "return age.decryptPayload(\(input));")
            try assertAGEFailure(raw, .decryptInputInvalid)
        }
    }

    func testAGEJSONAndPayloadFailuresAreSeparate() async throws {
        let invalidJSON = try await ageContract(setup: "globalThis.hxm_aesdecrypt=()=> 'not JSON private-fixture-marker';",
            work: "return age.decryptPayload('synthetic-input');")
        try assertAGEFailure(invalidJSON, .decryptedJSONInvalid, type: "string")
        for expression in ["null", "[]", "42", "'text'", "false"] {
            let raw = try await ageContract(setup: "globalThis.hxm_aesdecrypt=()=>JSON.stringify(\(expression));",
                work: "return age.decryptPayload('synthetic-input');")
            try assertAGEFailure(raw, .decryptedPayloadInvalid)
        }
        for expression in ["{}", "{url:''}", "{url:null}", "{url:42}", "{url:{}}"] {
            let raw = try await ageContract(setup: "globalThis.hxm_aesdecrypt=()=>JSON.stringify(\(expression));",
                work: "return age.decryptPayload('synthetic-input');")
            try assertAGEFailure(raw, .mediaURLMissing)
        }
    }

    func testAGEGoRejectionInterruptsPendingWorkWithoutAwaitingLifetime() async throws {
        for run in ["throw new Error('private-fixture-marker');",
                    "return Promise.reject(new Error('private-fixture-marker'));",
                    "return Promise.resolve().then(()=>{throw new Error('private-fixture-marker')});"] {
            let raw = try await ageContract(setup: "const runtime={run(){\(run)}};", work: """
                age.startGo(runtime,{});
                return await new Promise(()=>{});
                """)
            try assertAGEFailure(raw, .goRuntimeFailed)
            let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            let diagnostic = try XCTUnwrap(value["diagnostic"] as? [String: Any])
            XCTAssertEqual(diagnostic["runtimeState"] as? String, "failed")
        }
    }

    func testAGEGoRejectionIsNotMisreportedAsMissingFunction() async throws {
        let raw = try await ageContract(setup: "const runtime={run(){return Promise.reject(new Error('private-fixture-marker'))}};",
            work: "age.startGo(runtime,{});return age.decryptPayload('synthetic-input');")
        try assertAGEFailure(raw, .goRuntimeFailed)
    }

    private func ageProtocolFixture(wasm: String = "AGFzbQEAAAA=", expectedMaterial: String = "6syntheticfixture") -> String {
        // Empty local WASM module + mocked codec/protobuf/network boundaries. No AGE asset is executed.
        #"""
        const config={Api:'https://page.example',Ticket:'synthetic',Ref:'synthetic',Time:'synthetic',Version:'synthetic',Vurl:'synthetic',Domain:'page.example',Host:'page.example',asset:'https://page.example/fixture.js'};
        const calls={encrypt:0,aesEncrypt:0,aesDecrypt:0,fetch:0,order:[]};
        const go={importObject:{},run(){
          calls.order.push('go');
          globalThis.hxm_encrypt=()=>{calls.encrypt++;return 'synthetic'};
          globalThis.hxm_aesencrypt=()=>{calls.aesEncrypt++;return 'synthetic'};
          globalThis.hxm_aesdecrypt=input=>{
            calls.aesDecrypt++;if(input!==' raw synthetic input ')throw new Error('private-fixture-marker');
            return JSON.stringify({url:'https://media.example/fixture.m3u8',type:'hls',player:'h5'});
          };
          globalThis.hxm_decrypt=()=>{throw new Error('Code 6 must not call URL decryption')};
          return new Promise(()=>{});
        }};
        const __tv_loadReviewedScript=async()=>{calls.order.push('asset')};
        const __tv_codec=(op,args)=>{
          if(op==='unpackWasm')return '\#(wasm)';
          if(op==='stage')return true;
          if(op==='md5'){if(args.text!=='\#(expectedMaterial)')throw new Error('material changed');return 'synthetic-material-not-a-key'};
          if(op==='aesCBC')return ' raw synthetic input ';
          throw new Error('unexpected fixture codec operation');
        };
        const Writer={create:()=>({finish:()=>new Uint8Array([0])})};
        const RequestData={encode:()=>{}};
        const ResponseData={decode:()=>({Status:1,Code:6,Appkey:'synthetic',Version:'fixture',Data:'synthetic-wire'})};
        const fetch=async()=>{calls.fetch++;calls.order.push('fetch');return {ok:true,arrayBuffer:async()=>new Uint8Array([0]).buffer}};
        """#
    }

    func testAGENormalCode6ProductionOrchestrationWithSyntheticBoundaries() async throws {
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: ageProtocolFixture() + "\nconst result=await (async()=>{\n" + TVAGEAdapter.adapter + "\n})();return {result,calls};",
            environment: TVBrowserEnvironment(url: page), network: network())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        let result = try XCTUnwrap(object["result"] as? [String: Any])
        XCTAssertNil(result["failure"]); XCTAssertEqual(result["code"] as? Int, 6)
        let resultJSON = String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)
        XCTAssertEqual(try TVAGEAdapter.mediaURL(from: resultJSON).absoluteString, "https://media.example/fixture.m3u8")
        let calls = try XCTUnwrap(object["calls"] as? [String: Any])
        XCTAssertEqual(calls["encrypt"] as? Int, 1)
        XCTAssertEqual(calls["aesEncrypt"] as? Int, 2, "Only Params and Sign; no diagnostic round-trip")
        XCTAssertEqual(calls["aesDecrypt"] as? Int, 1)
        XCTAssertEqual(calls["fetch"] as? Int, 1)
        XCTAssertEqual(calls["order"] as? [String], ["asset", "go", "fetch"])
    }

    func testAGEWasmInstantiationFailureUsesContractClassification() async throws {
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: ageProtocolFixture(wasm: "AA==") + "\n" + TVAGEAdapter.adapter,
            environment: TVBrowserEnvironment(url: page), network: network())
        try assertAGEFailure(raw, .wasmInitializationFailed)
    }

    func testAGECryptoRejectsWrongReturnTypesWithoutStringCoercion() async throws {
        let raw = try await ageContract(setup: "globalThis.hxm_aesencrypt=()=>({toString(){throw new Error('private-fixture-marker')}});",
            work: "return age.cryptoString('hxm_aesencrypt','synthetic-input');")
        try assertAGEFailure(raw, .cryptoReturnedUnexpectedType)
    }

    func testAGENativeDiagnosticBoundaryDoesNotReflectUntrustedText() throws {
        let raw = #"{"stage":"private-fixture-marker","failure":"private-fixture-marker","diagnostic":{"returnType":"private-fixture-marker","runtimeState":"private-fixture-marker"}}"#
        do { _ = try TVAGEAdapter.mediaURL(from: raw); XCTFail("No media URL") }
        catch { XCTAssertFalse(error.localizedDescription.contains("private-fixture-marker")) }
        do { _ = try TVAGEAdapter.mediaURL(from: "private-fixture-marker"); XCTFail("Not JSON") }
        catch { XCTAssertFalse(error.localizedDescription.contains("private-fixture-marker")) }
        let invalidURL = #"{"stage":"media","code":6,"url":"blob:https://page.example/private-fixture-marker"}"#
        XCTAssertThrowsError(try TVAGEAdapter.mediaURL(from: invalidURL)) { error in
            XCTAssertEqual((error as? TVAGEAdapter.ContractFailure)?.reason, .mediaURLInvalid)
            XCTAssertFalse(error.localizedDescription.contains("private-fixture-marker"))
        }
    }

    private func assertAGEUUID(_ uuid: String, variant: Character? = nil,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(uuid.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", options: .regularExpression), file: file, line: line)
        XCTAssertEqual(uuid.count, 36, file: file, line: line)
        XCTAssertEqual(uuid, uuid.lowercased(), file: file, line: line)
        let characters = Array(uuid)
        guard characters.count == 36 else { return }
        XCTAssertEqual(characters[14], "4", file: file, line: line)
        XCTAssertEqual(characters.enumerated().filter { $0.element == "-" }.map(\.offset), [8, 13, 18, 23], file: file, line: line)
        if let variant { XCTAssertEqual(characters[19], variant, file: file, line: line) }
    }

    func testAGEUUIDAllVariantNibbleBoundaries() async throws {
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: TVAGEAdapter.requestIdentity + """

            return Array.from({length:16},(_,r)=>AGERequestIdentity.uuid(()=>r));
            """, environment: TVBrowserEnvironment(url: page), network: network())
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String])
        XCTAssertEqual(values.count, 16)
        let variants = Array("89ab")
        for (r, uuid) in values.enumerated() { assertAGEUUID(uuid, variant: variants[r & 3]) }
        XCTAssertEqual(values.first, "00000000-0000-4000-8000-000000000000")
        XCTAssertEqual(values.last, "ffffffff-ffff-4fff-bfff-ffffffffffff")
    }

    func testAGEUUIDFormatUsesOriginalNibbleOrder() async throws {
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: TVAGEAdapter.requestIdentity + """

            let count=0;const uuid=AGERequestIdentity.uuid(()=>count++&15);
            return {uuid,count};
            """, environment: TVBrowserEnvironment(url: page), network: network())
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        let uuid = try XCTUnwrap(value["uuid"] as? String)
        XCTAssertEqual(uuid, "01234567-89ab-4cde-b012-3456789abcde")
        XCTAssertEqual(value["count"] as? Int, 31, "Fixed version and hyphens consume no random nibble")
        assertAGEUUID(uuid, variant: "b")
    }

    func testAGEUUIDDefaultSecureSourceShape() async throws {
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: TVAGEAdapter.requestIdentity + "\nreturn AGERequestIdentity.uuid();",
            environment: TVBrowserEnvironment(url: page), network: network())
        let uuid = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed) as? String)
        assertAGEUUID(uuid) // Shape only; exhaustive variant proof is the injected-nibble test above.
    }

    private var identityUserAgents: [(name: String, ua: String, ios: Bool, wap: Bool)] {
        [
            ("macOS", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.5 Safari/605.1.15", false, false),
            ("Windows", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/141.0.0.0 Safari/537.36", false, false),
            ("iPhone", "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", true, true),
            ("iPad", "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", true, true),
            ("Android", "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/130.0.0.0 Mobile Safari/537.36", false, true),
            ("Linux desktop", "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36", false, true),
            ("iPad desktop UA", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15) AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15", false, false),
            ("iPod case insensitive", "Mozilla/5.0 (ipod; CPU OS 18_0 like Mac OS X)", true, true),
            ("Windows Phone", "Mozilla/5.0 (Windows Phone 10.0)", false, true),
            ("SymbianOS", "Mozilla/5.0 (SymbianOS/9.4)", false, true)
        ]
    }

    func testAGEUAFlagsMatchOriginalPageRules() async throws {
        for fixture in identityUserAgents {
            let raw = try await TVJavaScriptRuntime().evaluate(adapter: TVAGEAdapter.requestIdentity + "\nreturn AGERequestIdentity.flags(navigator.userAgent);",
                environment: TVBrowserEnvironment(url: page, userAgent: fixture.ua), network: network())
            let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            XCTAssertEqual(value["Isios"] as? Bool, fixture.ios, fixture.name)
            XCTAssertEqual(value["Iswap"] as? Bool, fixture.wap, fixture.name)
            XCTAssertEqual(value["ios"] as? String, fixture.ios ? "1" : "0", fixture.name)
            XCTAssertEqual(value["wap"] as? String, fixture.wap ? "1" : "0", fixture.name)
        }
    }

    func testAGEProductionRequestIdentityJSONAndSignOrder() async throws {
        for fixture in identityUserAgents {
            let capture = """
                const start=go.run;
                go.run=function(...args){
                  const lifetime=start.apply(this,args),encrypt=globalThis.hxm_aesencrypt;
                  calls.identityInputs=[];
                  globalThis.hxm_aesencrypt=input=>{calls.identityInputs.push(input);return encrypt(input)};
                  return lifetime;
                };
                """
            let adapter = ageProtocolFixture() + "\n" + capture + "\nconst result=await (async()=>{\n" + TVAGEAdapter.adapter + """

                })();
                const payload=JSON.parse(calls.identityInputs[0]);
                return {result,inputs:calls.identityInputs,keys:Object.keys(payload),valueTypes:Object.values(payload).map(v=>typeof v),Isios,Iswap,userAgent:navigator.userAgent};
                """
            let raw = try await TVJavaScriptRuntime().evaluate(adapter: adapter,
                environment: TVBrowserEnvironment(url: page, userAgent: fixture.ua), network: network())
            let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            let result = try XCTUnwrap(value["result"] as? [String: Any])
            XCTAssertNil(result["failure"], fixture.name)
            XCTAssertEqual(value["userAgent"] as? String, fixture.ua)
            XCTAssertEqual(value["Isios"] as? Bool, fixture.ios)
            XCTAssertEqual(value["Iswap"] as? Bool, fixture.wap)
            XCTAssertEqual(value["keys"] as? [String], ["url", "wap", "ios", "host", "referer", "time"])
            XCTAssertEqual(value["valueTypes"] as? [String], Array(repeating: "string", count: 6))
            let inputs = try XCTUnwrap(value["inputs"] as? [String])
            XCTAssertEqual(inputs.count, 2)
            guard inputs.count == 2 else { continue }
            let wap = fixture.wap ? "1" : "0", ios = fixture.ios ? "1" : "0"
            XCTAssertEqual(inputs[0], #"{"url":"synthetic","wap":"\#(wap)","ios":"\#(ios)","host":"page.example","referer":"synthetic","time":"synthetic"}"#)
            let parts = inputs[1].components(separatedBy: " | ")
            XCTAssertEqual(parts.count, 5)
            guard parts.count == 5 else { continue }
            assertAGEUUID(parts[1])
            XCTAssertEqual(inputs[1], "page.example | \(parts[1]) | synthetic | synthetic | SYNTHETIC", "Host / uuid / Time / Version / uppercase Params order")
        }
    }

    func testAGEFlagsUseActualTransportUserAgent() async throws {
        for fixture in identityUserAgents {
            let expectedUA = fixture.ua
            StubProtocol.handler.withLock { handler in handler = { request in
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), expectedUA)
                let data = try JSONSerialization.data(withJSONObject: ["transportUA": request.value(forHTTPHeaderField: "User-Agent") ?? ""])
                return .response(200, ["Content-Type": "application/json"], data)
            } }
            let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [StubProtocol.self]
            let bridge = TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: [TVJavaScriptNetworkPolicy.origin(page)]), configuration: configuration)
            let raw = try await TVJavaScriptRuntime().evaluate(adapter: TVAGEAdapter.requestIdentity + """

                const flags=AGERequestIdentity.flags(navigator.userAgent);
                const response=await (await fetch('/identity-fixture')).json();
                return {flags,transportUA:response.transportUA,navigatorUA:navigator.userAgent};
                """, environment: TVBrowserEnvironment(url: page, userAgent: fixture.ua), network: bridge)
            let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            XCTAssertEqual(value["transportUA"] as? String, expectedUA)
            XCTAssertEqual(value["navigatorUA"] as? String, expectedUA)
            let flags = try XCTUnwrap(value["flags"] as? [String: Any])
            XCTAssertEqual(flags["Isios"] as? Bool, fixture.ios)
            XCTAssertEqual(flags["Iswap"] as? Bool, fixture.wap)
        }
    }

    func testAGEReviewedProtobufDecoderAndResponseValidation() async throws {
        // Optional local research asset: no download, bundling or execution of its WASM/bootstrap.
        let asset = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".validation/b3-9/A14-decoded.js")
        guard FileManager.default.isReadableFile(atPath: asset.path) else {
            throw XCTSkip("Reviewed local A14 snapshot absent; standalone routing fixtures remain available")
        }
        let data = try Data(contentsOf: asset)
        XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), TVAGEAdapter.assetSHA256)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == TVAGEAdapter.assetSHA256 else { return }
        let source = String(decoding: data, as: UTF8.self)
        let start = try XCTUnwrap(source.range(of: "const RequestData = {"))
        let codec = String(source[start.lowerBound...])
        XCTAssertFalse(codec.contains("WebAssembly")); XCTAssertFalse(codec.contains("__wp"))
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: codec + "\n" + TVAGEAdapter.decryptionContract + "\n" + TVAGEAdapter.responseRouting + """

            const bytes=new Uint8Array([8,1,18,1,97,26,1,118,32,6,42,2,97,97]);
            const age=new AGEProtocolContract();const message=AGEResponseRouting.decode(bytes,age);
            const failures=[];
            for(const bad of [[],[10,0],[18,2,97],[34,0]]){
              const test=new AGEProtocolContract();const result=await test.execute(async()=>AGEResponseRouting.decode(new Uint8Array(bad),test));
              failures.push(result.failure);
            }
            const missing=new AGEProtocolContract();const missingResult=await missing.execute(async()=>AGEResponseRouting.decode(new Uint8Array([8,1,32,6,42,0]),missing));
            return {message,failures,missing:missingResult.failure,
              defaults:Object.keys(ResponseData.decode(new Uint8Array())).length,
              request:Array.from(RequestData.encode({Params:'AA'},Writer.create()).finish())};
            """, environment: TVBrowserEnvironment(url: page), network: network())
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        let message = try XCTUnwrap(value["message"] as? [String: Any])
        XCTAssertEqual(message["Status"] as? Int, 1); XCTAssertEqual(message["Code"] as? Int, 6)
        XCTAssertEqual(message["Appkey"] as? String, "a"); XCTAssertEqual(message["Version"] as? String, "v")
        XCTAssertEqual(message["Data"] as? String, "aa")
        XCTAssertEqual(value["request"] as? [Int], [10, 2, 65, 65])
        XCTAssertEqual(value["failures"] as? [String], ["responseEmpty", "protobufInvalid", "protobufInvalid", "protobufInvalid"])
        XCTAssertEqual(value["missing"] as? String, "responseInvalid"); XCTAssertEqual(value["defaults"] as? Int, 0)
    }

    private func routedAGEFixture(setup: String = "", expectedMaterial: String = "6syntheticfixture",
                                  html: String = "", ua: String = "Fixture Desktop") async throws -> [String: Any] {
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: ageProtocolFixture(expectedMaterial: expectedMaterial) + "\n" + setup +
            "\nconst result=await (async()=>{\n" + TVAGEAdapter.adapter + "\n})();return {result,calls};",
            environment: TVBrowserEnvironment(url: page, html: html, userAgent: ua), network: network())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
    }

    func testAGECode7StopsBeforeStatusAndDecryption() async throws {
        for status in [0, 1] {
            let value = try await routedAGEFixture(setup: "ResponseData.decode=()=>({Status:\(status),Code:7});")
            let result = try XCTUnwrap(value["result"] as? [String: Any])
            XCTAssertEqual(result["failure"] as? String, "responseExpired"); XCTAssertEqual(result["code"] as? Int, 7)
            let calls = try XCTUnwrap(value["calls"] as? [String: Any])
            XCTAssertEqual(calls["aesDecrypt"] as? Int, 0); XCTAssertEqual(calls["fetch"] as? Int, 1)
        }
    }

    func testAGECode6FailureAndMissingResponseFields() async throws {
        let failure = try await routedAGEFixture(setup: """
            const start=go.run;go.run=function(...args){const p=start.apply(this,args);globalThis.hxm_aesdecrypt=()=>{calls.aesDecrypt++;return ''};return p};
            """)
        let result = try XCTUnwrap(failure["result"] as? [String: Any])
        XCTAssertEqual(result["failure"] as? String, "decryptReturnedEmpty")
        for expression in ["{Status:1,Code:6}", "{Status:1,Code:'6',Appkey:'synthetic',Version:'fixture',Data:'wire'}", "{Status:1,Code:6,Appkey:'synthetic',Version:'fixture',Data:42}"] {
            let value = try await routedAGEFixture(setup: "ResponseData.decode=()=> (\(expression));")
            let result = try XCTUnwrap(value["result"] as? [String: Any])
            XCTAssertEqual(result["failure"] as? String, "responseInvalid")
        }
        let rejected = try await routedAGEFixture(setup: "ResponseData.decode=()=>({Status:0,Code:6});")
        XCTAssertEqual((rejected["result"] as? [String: Any])?["failure"] as? String, "responseRejected")
    }

    func testAGECode10ExtraURLDecryptionAndEmptyGuard() async throws {
        for empty in [false, true] {
            let value = try await routedAGEFixture(setup: """
                ResponseData.decode=()=>({Status:1,Code:10,Appkey:'synthetic',Version:'fixture',Data:'wire'});
                const start=go.run;go.run=function(...args){
                  const lifetime=start.apply(this,args);
                  globalThis.hxm_decrypt=input=>{calls.urlDecrypt=(calls.urlDecrypt||0)+1;return \(empty ? "''" : "encodeURIComponent('https://media.example/extra.mp4')")};
                  return lifetime;
                };
                """, expectedMaterial: "10firstsecondsyntheticfixture",
                html: "<html><head><meta http-equiv='Content-Type' id='first'><meta name='viewport' id='viewportsecond'></head></html>")
            let result = try XCTUnwrap(value["result"] as? [String: Any])
            let calls = try XCTUnwrap(value["calls"] as? [String: Any])
            XCTAssertEqual(calls["urlDecrypt"] as? Int, 1); XCTAssertEqual(calls["fetch"] as? Int, 1)
            if empty { XCTAssertEqual(result["failure"] as? String, "mediaURLMissing") }
            else {
                XCTAssertNil(result["failure"]); XCTAssertEqual(result["route"] as? String, "media")
                XCTAssertEqual(result["url"] as? String, "https://media.example/extra.mp4")
            }
        }
    }

    func testAGETypeAndPlayerRoutingPreservesPageSemantics() async throws {
        let cases: [(String, String, Bool, String?)] = [
            ("url", "unknown", false, "page"), ("hls", "dplayer", false, "media"),
            ("m3u8", "h5", false, "media"), ("mp4", "h5player", true, "media"),
            ("mp4", "h5player", false, nil), ("mp4", "ckplayer", false, nil),
            ("mp4", "ckplayer", true, nil), ("hls", "unknown", true, nil)
        ]
        for (type, player, wap, route) in cases {
            let raw = try await TVJavaScriptRuntime().evaluate(adapter: TVAGEAdapter.decryptionContract + "\n" + TVAGEAdapter.responseRouting + """

                const age=new AGEProtocolContract();age.code=6;
                return await age.execute(async()=>AGEResponseRouting.route({type:'\(type)',player:'\(player)'},'/wrapper.m3u8?url=https%3A%2F%2Fwrong.example%2Fmovie.m3u8',\(wap),age));
                """, environment: TVBrowserEnvironment(url: page), network: network())
            if let route {
                let value = try TVAGEAdapter.resolution(from: raw, relativeTo: page)
                XCTAssertEqual(value.destination.rawValue, route); XCTAssertEqual(value.type, type); XCTAssertEqual(value.player, player)
                XCTAssertEqual(value.url.host, page.host, "Do not unwrap iframe query or treat its suffix as media")
            } else { try assertAGEFailure(raw, .mediaRouteUnsupported) }
        }
    }
}
