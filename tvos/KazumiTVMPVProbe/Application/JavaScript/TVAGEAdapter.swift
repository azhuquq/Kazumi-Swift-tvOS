import Foundation
import Fuzi

/// AGE's observed 2026113001 protocol. No jQuery, player UI, DOM shim for a full browser, or remote helper.
/// The provider asset is downloaded on device, integrity-pinned, and never bundled/copied into this repo.
struct TVAGEAdapter: Sendable {
    static let assetSHA256 = "17e4607113d655a299df52fb8d4e3456dd466ccaf74fc32b98f30d43f97bb7a3"

    func resolve(page: TVMediaPage, plugin: Plugin, cookies: TVCookieJar) async throws -> URL? {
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
        let network = TVJavaScriptNetworkBridge(policy: TVJavaScriptNetworkPolicy(origins: [TVJavaScriptNetworkPolicy.origin(page.url), TVJavaScriptNetworkPolicy.origin(asset)]), cookies: cookies)
        let raw = try await TVJavaScriptRuntime().evaluate(adapter: "const config=" + input + ";\n" + Self.adapter, environment: environment, network: network)
        guard let value = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { throw TVJavaScriptError.invalidResult }
        let stage = value["stage"] as? String ?? "unknown"
        let code = value["code"] as? Int ?? -1
        TVTrace.log(plugin.name, "native-provider", "stage=\(stage) code=\(code)")
        if let diagnostic = value["diagnostic"] as? [String: Any] {
            // Only types, lengths and fixed-fixture equality; never decrypted content or secret inputs.
            TVTrace.log(plugin.name, "codec-diagnostic", "string=\(diagnostic["string"] as? Bool ?? false) length=\(diagnostic["length"] as? Int ?? -1) jsonShape=\(diagnostic["jsonShape"] as? Bool ?? false) roundTrip=\(diagnostic["roundTrip"] as? Bool ?? false) outerLength=\(diagnostic["outerLength"] as? Int ?? -1) outerHex=\(diagnostic["outerHex"] as? Bool ?? false) outerWhitespace=\(diagnostic["outerWhitespace"] as? Bool ?? false)")
        }
        guard let url = (value["url"] as? String).flatMap({ TVMediaDocument.webURL($0) }) else {
            throw TVJavaScriptError.providerFailure("AGE", stage, code)
        }
        return url
    }

    // Independently authored protocol orchestration. Remote signing functions remain in the pinned asset/WASM.
    private static let adapter = #"""
    let stage='asset',responseCode=-1,diagnostic;
    const note=name=>__tv_codec('stage',{name});
    try {
      for(const name of ['Api','Ticket','Ref','Time','Version','Vurl','Domain','Host'])globalThis[name]=config[name];
      globalThis.Isios=false;globalThis.Iswap=false;
      await __tv_loadReviewedScript(config.asset);note('asset-loaded');stage='wasm';
      if(typeof WebAssembly!=='object')return {stage:'WebAssembly unsupported'};
      const packed=__tv_codec('unpackWasm',{packed:globalThis.__wp});
      const wasm=Uint8Array.from(atob(packed),c=>c.charCodeAt(0));
      const instance=new WebAssembly.Instance(new WebAssembly.Module(wasm),go.importObject);
      note('wasm-instantiated');stage='crypto';
      go.run(instance).catch(()=>{});
      if(typeof hxm_encrypt!=='function'||typeof hxm_aesencrypt!=='function'||typeof hxm_aesdecrypt!=='function')return {stage:'crypto exports missing'};
      note('crypto-ready');stage='sign';
      const id=Array.from(crypto.getRandomValues(new Uint8Array(16)),v=>v.toString(16).padStart(2,'0')).join('');
      const uuid=id.slice(0,8)+'-'+id.slice(8,12)+'-4'+id.slice(13,16)+'-a'+id.slice(17,20)+'-'+id.slice(20);
      const params=String(hxm_aesencrypt(JSON.stringify({url:hxm_encrypt(config.Vurl),wap:'0',ios:'0',host:config.Host,referer:config.Ref,time:config.Time}))).toUpperCase();
      const signature=String(hxm_aesencrypt([config.Host,uuid,config.Time,config.Version,params].join(' | '))).toUpperCase();
      const writer=Writer.create();RequestData.encode({Params:params},writer);
      stage='rpc';
      const response=await fetch(config.Api+'/report-uuid/'+uuid,{method:'POST',headers:{
        'Content-Type':'application/x-protobuf','Accept':'application/x-protobuf','Video-Parse-Time':config.Time,
        'Video-Parse-Version':config.Version,'Video-Parse-Sign':signature,'Video-Parse-Ticket':config.Ticket},body:writer.finish()});
      note('rpc-http');if(!response.ok)return {stage:'HTTP',code:response.status};
      stage='protobuf';const message=ResponseData.decode(new Uint8Array(await response.arrayBuffer()));responseCode=message.Code??0;note('protobuf-decoded');
      if(message.Status!==1)return {stage:'RPC status',code:message.Code};
      stage='metadata';
      const meta=message.Code===10?(document.querySelector('meta[http-equiv="Content-Type"]')?.id||'')+(document.querySelector('meta[name="viewport"]')?.id||''):'';
      const material=__tv_codec('md5',{text:String(message.Code)+(message.Code===10?meta.replace('viewport',''):'')+message.Appkey+message.Version});
      stage='outer-aes';const clear=__tv_codec('aesCBC',{hex:message.Data,material});
      stage='wasm-aes';const decrypted=hxm_aesdecrypt(clear);
      stage='media-json';
      diagnostic={string:typeof decrypted==='string',length:typeof decrypted==='string'?decrypted.length:-1,jsonShape:typeof decrypted==='string'&&decrypted.trim().startsWith('{'),roundTrip:hxm_aesdecrypt(hxm_aesencrypt('{"fixture":"only"}'))==='{\"fixture\":\"only\"}',outerLength:clear.length,outerHex:/^[0-9a-fA-F]+$/.test(clear),outerWhitespace:/\s/.test(clear)};
      const info=JSON.parse(decrypted);
      stage='media-url';
      const url=decodeURIComponent(message.Code===10?hxm_decrypt(info.url):info.url);
      note('media-decoded');return {stage:'media',url,type:info.type};
    } catch { return {stage,code:responseCode,diagnostic}; }
    """#
}
