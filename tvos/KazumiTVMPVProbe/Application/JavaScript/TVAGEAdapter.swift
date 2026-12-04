import Foundation
import Fuzi

/// AGE's observed 2026113001 protocol. No jQuery, player UI, DOM shim for a full browser, or remote helper.
/// The provider asset is downloaded on device, integrity-pinned, and never bundled/copied into this repo.
struct TVAGEAdapter: Sendable {
    static let assetSHA256 = "17e4607113d655a299df52fb8d4e3456dd466ccaf74fc32b98f30d43f97bb7a3"

    /// B3.9 reviewed A05 inline referrer setter; inspect data/hash only, never execute arbitrary page JS.
    static func httpPolicy(pageURL: URL, assetURL: URL, inlineScripts: [String]) -> TVJavaScriptNetworkPolicy {
        var policy = TVJavaScriptNetworkPolicy(origins: [TVJavaScriptNetworkPolicy.origin(pageURL), TVJavaScriptNetworkPolicy.origin(assetURL)])
        policy.addSameOriginXHRHeader = true
        if inlineScripts.contains(where: {
            TVPageScriptPolicy.hash($0.trimmingCharacters(in: .whitespacesAndNewlines)) == "0b6a1e58f89b56ac3d49aeca85265a6ac56ad3605523408d14b833f04126f908"
        }) { policy.documentReferrerPolicy = .noReferrer }
        return policy
    }

    enum FailureReason: String, Sendable {
        case wasmInitializationFailed, goRuntimeFailed
        case decryptFunctionMissing, decryptInputInvalid, decryptFunctionFailed
        case decryptReturnedEmpty, decryptReturnedUnexpectedType, decryptReturnedPromise
        case decryptedJSONInvalid, decryptedPayloadInvalid, mediaURLMissing, mediaURLInvalid
        case cryptoFunctionMissing, cryptoFunctionFailed, cryptoReturnedUnexpectedType
        case assetLoadFailed, requestFailed, protobufInvalid, outerDecryptionFailed, providerFailed
        case responseEmpty, responseExpired, responseRejected, responseInvalid
        case mediaRouteUnsupported, mediaURLDecodeFailed
    }

    struct ContractFailure: LocalizedError {
        let reason: FailureReason
        let code: Int
        var errorDescription: String { "AGE 解析失败：\(reason.rawValue)，code=\(code)" }
    }

    struct Resolution: Sendable, Equatable {
        enum Destination: String, Sendable { case media, page }
        let url: URL
        let destination: Destination
        let type: String?
        let player: String?
        let code: Int
    }

    func resolve(page: TVMediaPage, plugin: Plugin, cookies: TVCookieJar) async throws -> Resolution? {
        guard plugin.name == "AGE", page.url.host == "yyds.wuzhoupai.com", page.url.port == 8443 else { return nil }
        let document = try HTMLDocument(string: page.text)
        guard let asset = document.xpath("//script[@src]").compactMap({ $0.attr("src") }).compactMap({ URL(string: $0, relativeTo: page.url)?.absoluteURL })
            .first(where: { $0.scheme == "https" && $0.host == "p3-tt.byteimg.com" && $0.path == "/obj/tos-cn-i-jcdsk5yqko/d4b2785aa89f4a5eaab2f469fefa351b" }) else {
            throw TVJavaScriptError.blocked("AGE reviewed protocol asset not found")
        }
        var fields: [String: String] = [:]
        for name in ["Api", "Ticket", "Ref", "Time", "Version", "Vurl", "Domain"] {
            let pattern = #"\bvar\s+"# + name + #"\s*=\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')\s*;"#
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: page.text, range: NSRange(page.text.startIndex..., in: page.text)),
                  let range = Range(match.range(at: 1), in: page.text) else { throw TVJavaScriptError.blocked("AGE protocol configuration") }
            let literal = String(page.text[range])
            if literal.first == "\"" {
                fields[name] = (try JSONSerialization.jsonObject(with: Data(literal.utf8), options: .fragmentsAllowed)) as? String
            } else {
                let value = String(literal.dropFirst().dropLast()).replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\'", with: "'")
                guard !value.contains("\\") else { throw TVJavaScriptError.blocked("AGE literal escape") }
                fields[name] = value
            }
        }
        guard let rawAPI = fields["Api"], let api = URL(string: rawAPI, relativeTo: page.url)?.absoluteURL,
              TVJavaScriptNetworkPolicy.origin(api) == TVJavaScriptNetworkPolicy.origin(page.url) else {
            throw TVJavaScriptError.blocked("AGE API origin changed")
        }
        fields["Api"] = api.absoluteString; fields["Host"] = page.url.host
        fields["asset"] = asset.absoluteString
        let input = String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
        let ua = PluginCookieStore.shared.userAgent(for: plugin.name) ?? plugin.userAgent
        var environment = TVBrowserEnvironment(url: page.url, html: page.text, userAgent: ua.isEmpty ? "Mozilla/5.0" : ua)
        environment.scriptSHA256 = [asset.absoluteString: Self.assetSHA256]
        environment.timeout = 30
        let policy = Self.httpPolicy(pageURL: page.url, assetURL: asset, inlineScripts: document.xpath("//script[not(@src)]").map(\.stringValue))
        let network = TVJavaScriptNetworkBridge(policy: policy, cookies: cookies)
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: "const config=" + input + ";\n" + Self.adapter, environment: environment, network: network)
        return try Self.resolution(from: raw, relativeTo: page.url)
    }

    static func resolution(from raw: String, relativeTo page: URL) throws -> Resolution {
        let url = try mediaURL(from: raw, relativeTo: page)
        guard let value = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
              let route = (value["route"] as? String).flatMap(Resolution.Destination.init(rawValue:)) else {
            throw ContractFailure(reason: .mediaRouteUnsupported, code: -1)
        }
        return Resolution(url: url, destination: route, type: value["type"] as? String,
                          player: value["player"] as? String, code: value["code"] as? Int ?? -1)
    }

    /// Only fixed categories and bounded scalar diagnostics may reach normal logs or UI errors.
    static func mediaURL(from raw: String, relativeTo page: URL? = nil) throws -> URL {
        guard let value = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else { throw TVJavaScriptError.invalidResult }
        let code = value["code"] as? Int ?? -1
        let stages: Set<String> = ["asset", "wasm", "go-runtime", "crypto", "sign", "rpc", "HTTP", "protobuf", "RPC status", "metadata", "outer-aes", "wasm-aes", "media-json", "media-url", "routing", "page", "media"]
        let stage = (value["stage"] as? String).flatMap { stages.contains($0) ? $0 : nil } ?? "unknown"
        let url = (value["url"] as? String).flatMap { TVMediaDocument.webURL($0, relativeTo: page) }
        let failure = (value["failure"] as? String).flatMap(FailureReason.init(rawValue:)) ??
            (["media", "page"].contains(stage) && url == nil ? .mediaURLInvalid : nil)
        TVTrace.log("AGE", "native-provider", "stage=\(stage) code=\(code) failure=\(failure?.rawValue ?? "none")")
        if let diagnostic = value["diagnostic"] as? [String: Any] {
            let types: Set<String> = ["notCalled", "string", "null", "undefined", "promise", "number", "object", "boolean", "function", "symbol", "bigint"]
            let states: Set<String> = ["notStarted", "starting", "started", "completed", "failed"]
            let type = (diagnostic["returnType"] as? String).flatMap { types.contains($0) ? $0 : nil } ?? "unknown"
            let runtime = (diagnostic["runtimeState"] as? String).flatMap { states.contains($0) ? $0 : nil } ?? "unknown"
            let length = (diagnostic["returnLength"] as? Int).flatMap { (0...8 * 1024 * 1024).contains($0) ? $0 : nil } ?? -1
            TVTrace.log("AGE", "codec-diagnostic", "runtime=\(runtime) type=\(type) null=\(diagnostic["returnedNull"] as? Bool ?? false) undefined=\(diagnostic["returnedUndefined"] as? Bool ?? false) length=\(length) jsonParsed=\(diagnostic["jsonParsed"] as? Bool ?? false)")
        }
        if let failure { throw ContractFailure(reason: failure, code: code) }
        guard let url else {
            throw TVJavaScriptError.providerFailure("AGE", stage, code)
        }
        return url
    }

    // Shared by the real adapter and synthetic XCTest fixtures; no test-only runtime switches.
    static let decryptionContract = #"""
    class AGEContractFault extends Error {
      constructor(reason){super(reason);this.reason=reason;}
    }
    class AGEProtocolContract {
      constructor(){
        this.stage='asset';this.code=-1;
        this.diagnostic={runtimeState:'notStarted',returnType:'notCalled',returnedNull:false,returnedUndefined:false,returnLength:null,jsonParsed:false};
        this.runtimeFailure=new Promise((_,reject)=>{this.rejectRuntime=reject});
      }
      fail(reason){throw new AGEContractFault(reason)}
      startGo(runtime,instance){
        this.stage='go-runtime';this.diagnostic.runtimeState='starting';
        try{
          if(!runtime||typeof runtime.run!=='function')this.fail('goRuntimeFailed');
          const lifetime=runtime.run(instance);
          if(!lifetime||typeof lifetime.then!=='function')this.fail('goRuntimeFailed');
          this.diagnostic.runtimeState='started';
          // Observe the lifetime; do not await it before calling the registered functions.
          Promise.resolve(lifetime).then(
            ()=>{if(this.diagnostic.runtimeState!=='failed')this.diagnostic.runtimeState='completed'},
            ()=>{this.diagnostic.runtimeState='failed';this.rejectRuntime(new AGEContractFault('goRuntimeFailed'))}
          );
        }catch{
          this.diagnostic.runtimeState='failed';this.fail('goRuntimeFailed');
        }
      }
      cryptoString(name,input){
        const fn=globalThis[name];
        if(typeof fn!=='function')this.fail('cryptoFunctionMissing');
        let value;try{value=fn(input)}catch{this.fail('cryptoFunctionFailed')}
        if(value instanceof Promise)Promise.prototype.then.call(value,()=>{},()=>{});
        if(typeof value!=='string')this.fail('cryptoReturnedUnexpectedType');
        return value;
      }
      decryptPayload(clear){
        this.stage='wasm-aes';
        const decrypt=globalThis.hxm_aesdecrypt;
        if(typeof decrypt!=='function')this.fail('decryptFunctionMissing');
        if(typeof clear!=='string')this.fail('decryptInputInvalid');
        // Pass the exact outer-decrypted string. No trim/encoding conversion and no await.
        let decrypted;try{decrypted=decrypt(clear)}catch{this.fail('decryptFunctionFailed')}
        const d=this.diagnostic;
        d.returnedNull=decrypted===null;d.returnedUndefined=decrypted===undefined;
        d.returnType=decrypted===null?'null':typeof decrypted;
        if(decrypted instanceof Promise){
          d.returnType='promise';
          // Consume rejection without adopting the result as an asynchronous decrypt operation.
          Promise.prototype.then.call(decrypted,()=>{},()=>{});
          this.fail('decryptReturnedPromise');
        }
        if(typeof decrypted!=='string')this.fail('decryptReturnedUnexpectedType');
        d.returnLength=decrypted.length;
        if(decrypted.length===0)this.fail('decryptReturnedEmpty');
        this.stage='media-json';
        let info;try{info=JSON.parse(decrypted)}catch{this.fail('decryptedJSONInvalid')}
        d.jsonParsed=true;
        if(info===null||typeof info!=='object'||Array.isArray(info))this.fail('decryptedPayloadInvalid');
        if(!Object.prototype.hasOwnProperty.call(info,'url')||typeof info.url!=='string'||info.url.length===0)this.fail('mediaURLMissing');
        return info;
      }
      async execute(work){
        try{
          const value=await Promise.race([work(),this.runtimeFailure]);
          if(this.diagnostic.runtimeState==='failed')this.fail('goRuntimeFailed');
          return {...value,code:this.code,diagnostic:this.diagnostic};
        }catch(error){
          // A known Go rejection wins over a secondary missing-function/contract symptom.
          const fallback={'asset':'assetLoadFailed','wasm':'wasmInitializationFailed','rpc':'requestFailed','protobuf':'protobufInvalid','outer-aes':'outerDecryptionFailed'};
          const reason=this.diagnostic.runtimeState==='failed'?'goRuntimeFailed':
            error instanceof AGEContractFault?error.reason:fallback[this.stage]||'providerFailed';
          return {stage:this.stage,code:this.code,failure:reason,diagnostic:this.diagnostic};
        }
      }
    }
    """#

    // Identity derives from the same navigator UA that the Native transport receives from the environment.
    // The optional nibble supplier makes all UUID variant cases deterministic in XCTest.
    static let requestIdentity = #"""
    const AGERequestIdentity={
      uuid(nextNibble){
        if(nextNibble===undefined){
          const bytes=crypto.getRandomValues(new Uint8Array(16));let index=0;
          nextNibble=()=>{const offset=index++;return (bytes[offset>>>1]>>((offset&1)===0?4:0))&15};
        }
        return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g,token=>{
          const r=nextNibble();
          if(!Number.isInteger(r)||r<0||r>15)throw new Error('invalid UUID nibble');
          return (token==='x'?r:((r&3)|8)).toString(16);
        });
      },
      flags(userAgent){
        const Isios=/iPad|iPhone|iPod/i.test(userAgent);
        const Iswap=/iPad|iPhone|Android|Linux|iPod|SymbianOS|Windows Phone/i.test(userAgent);
        return {Isios,Iswap,wap:Iswap?'1':'0',ios:Isios?'1':'0'};
      }
    };
    """#

    // Response validation/routing only. The pinned protobuf and existing decrypt/identity remain unchanged.
    static let responseRouting = #"""
    const AGEResponseRouting={
      decode(bytes,age){
        age.stage='protobuf';
        if(!(bytes instanceof Uint8Array)||bytes.byteLength===0)age.fail('responseEmpty');
        let message;try{message=ResponseData.decode(bytes)}catch{age.fail('protobufInvalid')}
        if(message===null||typeof message!=='object'||Array.isArray(message))age.fail('protobufInvalid');
        age.code=Number.isInteger(message.Code)?message.Code:-1;
        // A15 handles Code 7 before inspecting Status; never decrypt or retry this response.
        if(message.Code===7)age.fail('responseExpired');
        if(message.Status!==1)age.fail('responseRejected');
        if(!Number.isInteger(message.Code)||typeof message.Appkey!=='string'||typeof message.Version!=='string'||typeof message.Data!=='string')age.fail('responseInvalid');
        return message;
      },
      route(info,url,isWap,age){
        age.stage='routing';
        let decoded;try{decoded=decodeURIComponent(url)}catch{age.fail('mediaURLDecodeFailed')}
        if(typeof decoded!=='string'||decoded.length===0)age.fail('mediaURLMissing');
        if(info.type==='url')return {stage:'page',route:'page',url:decoded,type:info.type,player:info.player};
        if(info.player==='dplayer'||info.player==='h5'||(info.player==='h5player'&&isWap))
          return {stage:'media',route:'media',url:decoded,type:info.type,player:info.player};
        age.fail('mediaRouteUnsupported');
      }
    };
    """#

    // Independently authored protocol orchestration. Remote signing functions remain in the pinned asset/WASM.
    static let adapter = decryptionContract + "\n" + requestIdentity + "\n" + responseRouting + #"""

    const age=new AGEProtocolContract();
    const note=name=>__tv_codec('stage',{name});
    return await age.execute(async()=>{
      for(const name of ['Api','Ticket','Ref','Time','Version','Vurl','Domain','Host'])globalThis[name]=config[name];
      const identity=AGERequestIdentity.flags(navigator.userAgent);
      globalThis.Isios=identity.Isios;globalThis.Iswap=identity.Iswap;
      await __tv_loadReviewedScript(config.asset);note('asset-loaded');age.stage='wasm';
      if(typeof WebAssembly!=='object')age.fail('wasmInitializationFailed');
      const packed=__tv_codec('unpackWasm',{packed:globalThis.__wp});
      const wasm=Uint8Array.from(atob(packed),c=>c.charCodeAt(0));
      const instance=new WebAssembly.Instance(new WebAssembly.Module(wasm),go.importObject);
      note('wasm-instantiated');age.startGo(go,instance);
      age.stage='crypto';
      if(typeof hxm_encrypt!=='function'||typeof hxm_aesencrypt!=='function')age.fail('cryptoFunctionMissing');
      if(typeof hxm_aesdecrypt!=='function')age.fail('decryptFunctionMissing');
      note('crypto-ready');age.stage='sign';
      const uuid=AGERequestIdentity.uuid();
      const params=age.cryptoString('hxm_aesencrypt',JSON.stringify({url:age.cryptoString('hxm_encrypt',config.Vurl),wap:identity.wap,ios:identity.ios,host:config.Host,referer:config.Ref,time:config.Time})).toUpperCase();
      const signature=age.cryptoString('hxm_aesencrypt',[config.Host,uuid,config.Time,config.Version,params].join(' | ')).toUpperCase();
      const writer=Writer.create();RequestData.encode({Params:params},writer);
      age.stage='rpc';
      const response=await fetch(config.Api+'/report-uuid/'+uuid,{method:'POST',headers:{
        'Content-Type':'application/x-protobuf','Accept':'application/x-protobuf','Video-Parse-Time':config.Time,
        'Video-Parse-Version':config.Version,'Video-Parse-Sign':signature,'Video-Parse-Ticket':config.Ticket},body:writer.finish()});
      note('rpc-http');if(!response.ok){age.code=response.status;return {stage:'HTTP'}};
      age.stage='protobuf';const message=AGEResponseRouting.decode(new Uint8Array(await response.arrayBuffer()),age);note('protobuf-decoded');
      age.stage='metadata';
      const meta=message.Code===10?(document.querySelector('meta[http-equiv="Content-Type"]')?.id||'')+(document.querySelector('meta[name="viewport"]')?.id||''):'';
      const material=__tv_codec('md5',{text:String(message.Code)+(message.Code===10?meta.replace('viewport',''):'')+message.Appkey+message.Version});
      age.stage='outer-aes';const clear=__tv_codec('aesCBC',{hex:message.Data,material});
      const info=age.decryptPayload(clear);
      age.stage='media-url';
      const url=message.Code===10?age.cryptoString('hxm_decrypt',info.url):info.url;
      if(!url)age.fail('mediaURLMissing');
      const result=AGEResponseRouting.route(info,url,Iswap,age);
      note('media-decoded');return result;
    });
    """#
}
