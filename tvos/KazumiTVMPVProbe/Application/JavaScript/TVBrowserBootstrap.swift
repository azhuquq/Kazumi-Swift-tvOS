/// App-authored compatibility helpers, not a browser engine or a third-party injection script.
enum TVBrowserBootstrap {
    static let source = #"""
    (() => {
      'use strict';
      const env = __tv_environment;
      const native = (op, args) => {
        const reply = JSON.parse(__tv_native(op, JSON.stringify(args)));
        if (reply.error) throw new Error(reply.error);
        return reply.value;
      };
      globalThis.window = globalThis; globalThis.self = globalThis;
      globalThis.console = Object.freeze(Object.fromEntries(['log','info','warn','error','debug'].map(k=>[k,(...args)=>native('console',{})])));
      globalThis.atob = text => native('atob',{text:String(text)});
      globalThis.btoa = text => native('btoa',{text:String(text)});
      globalThis.TextEncoder = class { get encoding(){return 'utf-8'} encode(text=''){return new Uint8Array(native('encode',{text:String(text)}))} };
      globalThis.TextDecoder = class {
        constructor(encoding='utf-8',options={}){ if(options.fatal) throw new Error('fatal decoding unsupported'); this.encoding=encoding; }
        decode(value=new Uint8Array(),options={}){if(options.stream)throw new Error('stream decoding unsupported');return native('decode',{encoding:this.encoding,bytes:Array.from(new Uint8Array(value.buffer||value,value.byteOffset||0,value.byteLength))})}
      };
      const enc = value => encodeURIComponent(value).replace(/%20/g,'+');
      const dec = value => decodeURIComponent(value.replace(/\+/g,' '));
      globalThis.URLSearchParams = class {
        constructor(value='') {
          this.items=[];
          if(typeof value==='string') { for(const pair of value.replace(/^\?/,'').split('&').filter(Boolean)){const i=pair.indexOf('=');this.append(dec(i<0?pair:pair.slice(0,i)),dec(i<0?'':pair.slice(i+1)))} }
          else if(value instanceof URLSearchParams) this.items=value.items.map(v=>v.slice());
          else if(Array.isArray(value)) {for(const [k,v] of value)this.append(k,v)}
          else for(const [k,v] of Object.entries(value))this.append(k,v);
        }
        append(k,v){if(this.items.length>=1024)throw new Error('query limit');this.items.push([String(k),String(v)]);this.changed?.()}
        get(k){return this.items.find(v=>v[0]===String(k))?.[1]??null}
        getAll(k){return this.items.filter(v=>v[0]===String(k)).map(v=>v[1])}
        has(k){return this.items.some(v=>v[0]===String(k))}
        set(k,v){this.delete(k);this.append(k,v)}
        delete(k){this.items=this.items.filter(v=>v[0]!==String(k));this.changed?.()}
        toString(){return this.items.map(([k,v])=>enc(k)+'='+enc(v)).join('&')}
        entries(){return this.items[Symbol.iterator]()}
        [Symbol.iterator](){return this.entries()}
        forEach(fn){for(const [k,v] of this.items)fn(v,k,this)}
      };
      globalThis.URL = class {
        constructor(value,base){Object.assign(this,native('url',{value:String(value),base:base===undefined?undefined:String(base)}));this.searchParams=new URLSearchParams(this.search);this.searchParams.changed=()=>{this.search=this.searchParams.toString();this.search=this.search?'?'+this.search:'';this.href=this.origin+this.pathname+this.search+this.hash}}
        toString(){return this.href} toJSON(){return this.href}
      };
      globalThis.location = new URL(env.url);
      globalThis.navigator = Object.freeze({userAgent:env.userAgent,platform:'AppleTV',language:'zh-TW',languages:['zh-TW','en']});
      globalThis.performance=Object.freeze({now:()=>native('now',{})});
      globalThis.crypto=Object.freeze({getRandomValues:array=>{if(!(array instanceof Uint8Array))throw new Error('only Uint8Array random values supported');array.set(native('random',{count:array.length}));return array}});
      const storage = new Map(); let storageBytes=0;
      globalThis.localStorage = Object.freeze({
        get length(){return storage.size}, key:i=>Array.from(storage.keys())[i]??null,
        getItem:k=>storage.get(String(k))??null,
        setItem:(k,v)=>{k=String(k);v=String(v);const next=storageBytes+2*(k.length+v.length)-2*(storage.has(k)?k.length+storage.get(k).length:0);if(next>65536)throw new Error('storage quota');storageBytes=next;storage.set(k,v)},
        removeItem:k=>{k=String(k);if(storage.has(k)){storageBytes-=2*(k.length+storage.get(k).length);storage.delete(k)}},
        clear:()=>{storage.clear();storageBytes=0}
      });
      // Deliberately session-scoped and discarded with this VM; never a browser login store.
      globalThis.sessionStorage=localStorage;
      globalThis.Headers = class {
        constructor(value={}){this.map=new Map();if(value instanceof Headers)value=value.entries();if(value&&typeof value[Symbol.iterator]==='function'&&typeof value!=='string'){for(const [k,v] of value)this.set(k,v)}else for(const [k,v] of Object.entries(value))this.set(k,v)}
        set(k,v){k=String(k).toLowerCase();v=String(v);if(/[\r\n]/.test(k+v))throw new Error('invalid header');this.map.set(k,v)}
        append(k,v){this.set(k,this.has(k)?this.get(k)+', '+v:v)}
        get(k){return this.map.get(String(k).toLowerCase())??null} has(k){return this.map.has(String(k).toLowerCase())} delete(k){this.map.delete(String(k).toLowerCase())}
        entries(){return this.map.entries()} [Symbol.iterator](){return this.entries()} forEach(fn){for(const [k,v]of this.map)fn(v,k,this)}
      };
      class Events {
        constructor(){this.listeners=new Map()}
        addEventListener(name,fn,options={}){const list=this.listeners.get(name)||[];if(list.length>=32)throw new Error('listener limit');list.push({fn,once:options.once===true});this.listeners.set(name,list)}
        removeEventListener(name,fn){this.listeners.set(name,(this.listeners.get(name)||[]).filter(v=>v.fn!==fn))}
        dispatchEvent(event){event.target??=this;for(const record of [...(this.listeners.get(event.type)||[])]){record.fn.call(this,event);if(record.once)this.removeEventListener(event.type,record.fn)}this['on'+event.type]?.call(this,event);return true}
      }
      globalThis.Event=class{constructor(type){this.type=type}};
      globalThis.AbortController=class{constructor(){this.signal=new Events();this.signal.aborted=false}abort(){if(!this.signal.aborted){this.signal.aborted=true;this.signal.dispatchEvent(new Event('abort'))}}};
      let serial=0; const requests=new Map(),timers=new Map();
      const bytesToBase64=bytes=>{let s='';for(let i=0;i<bytes.length;i+=8192)s+=String.fromCharCode(...bytes.subarray(i,i+8192));return btoa(s)};
      const bodyBytes=body=>body==null?undefined:typeof body==='string'?new TextEncoder().encode(body):body instanceof ArrayBuffer?new Uint8Array(body):ArrayBuffer.isView(body)?new Uint8Array(body.buffer,body.byteOffset,body.byteLength):body instanceof URLSearchParams?new TextEncoder().encode(body.toString()):(()=>{throw new Error('unsupported request body')})();
      const responseProof=new WeakMap(),xhrProof=new WeakMap(),xhrBodies=new WeakSet();
      globalThis.__tv_responseEvidence=response=>({proof:responseProof.get(response)||'',xhr:xhrBodies.has(response)});
      globalThis.__tv_xhrEvidence=xhr=>xhrProof.get(xhr)||'';
      globalThis.Response=class{
        constructor(bytes,meta={}){this._bytes=bytes;this.status=meta.status??200;this.url=meta.url??'';this.headers=new Headers(meta.headers);this.ok=this.status>=200&&this.status<300;this.bodyUsed=false;this.redirected=meta.redirected===true}
        _take(){if(this.bodyUsed)throw new Error('body already used');this.bodyUsed=true;return this._bytes.slice()}
        async arrayBuffer(){return this._take().buffer} async text(){return new TextDecoder().decode(this._take())} async json(){return JSON.parse(new TextDecoder().decode(this._take()))}
      };
      const send=(input,options={},script=false)=>new Promise((resolve,reject)=>{
        if(requests.size>=8||serial>=128)return reject(new Error('request limit'));
        if(options.signal?.aborted)return reject(new Error('AbortError'));
        const id=++serial,url=new URL(String(input),location.href).href;
        const abort=()=>{if(requests.delete(id)){__tv_request(JSON.stringify({id,cancel:true}));reject(new Error('AbortError'))}};
        const finish=(value,error)=>{options.signal?.removeEventListener('abort',abort);error?reject(error):resolve(value)};
        requests.set(id,finish); options.signal?.addEventListener('abort',abort,{once:true});
        const bytes=bodyBytes(options.body);
        __tv_request(JSON.stringify({id,url,method:options.method||'GET',headers:Object.fromEntries(new Headers(options.headers)),body:bytes?bytesToBase64(bytes):undefined,credentials:options.credentials??'same-origin',redirect:options.redirect??'follow',referrer:options.referrer,referrerPolicy:options.referrerPolicy,script}));
      });
      globalThis.fetch=(input,options={})=>send(input,options);
      globalThis.__tv_loadReviewedScript=input=>send(input,{},true);
      globalThis.__tv_codec=(operation,input)=>native(operation,input);
      globalThis.__tv_reply=(id,json)=>{
        const finish=requests.get(id);if(!finish)return;requests.delete(id);
        const value=JSON.parse(json);if(value.error)return finish(null,new Error(value.error));
        const s=atob(value.body);const bytes=Uint8Array.from(s,c=>c.charCodeAt(0));const response=new Response(bytes,value);if(value.proof)responseProof.set(response,value.proof);finish(response);
      };
      globalThis.setTimeout=(fn,delay=0,...args)=>{if(typeof fn!=='function')throw new Error('string timers disabled');if(timers.size>=32)throw new Error('timer limit');const id=++serial;timers.set(id,()=>fn(...args));__tv_timer(id,Number(delay)||0);return id};
      globalThis.clearTimeout=id=>timers.delete(id);
      globalThis.__tv_fireTimer=id=>{const fn=timers.get(id);timers.delete(id);fn?.()};
      globalThis.XMLHttpRequest=class extends Events{
        constructor(){super();this.readyState=0;this.status=0;this.responseType='';this.response=null;this.responseText='';this.timeout=0;this.withCredentials=false;this.headers=new Headers()}
        open(method,url,async=true){if(!async)throw new Error('synchronous XHR unsupported');this.method=method;this.url=url;this.readyState=1;this.dispatchEvent(new Event('readystatechange'))}
        setRequestHeader(k,v){this.headers.append(k,v)} getResponseHeader(k){return this.responseHeaders?.get(k)??null}
        getAllResponseHeaders(){return this.responseHeaders?Array.from(this.responseHeaders).map(([k,v])=>k+': '+v).join('\r\n'):''}
        send(body=null){
          this.controller=new AbortController();let timedOut=false;
          const timer=this.timeout>0?setTimeout(()=>{timedOut=true;this.controller.abort()},this.timeout):null;
          fetch(this.url,{method:this.method,headers:this.headers,body,credentials:this.withCredentials?'include':'same-origin',signal:this.controller.signal}).then(async response=>{
            xhrBodies.add(response);xhrProof.set(this,responseProof.get(response)||'');
            clearTimeout(timer);this.status=response.status;this.responseURL=response.url;this.responseHeaders=response.headers;this.readyState=2;this.dispatchEvent(new Event('readystatechange'));
            if(this.responseType==='arraybuffer')this.response=await response.arrayBuffer();else if(this.responseType==='json')this.response=await response.json();else if(this.responseType===''||this.responseType==='text')this.response=this.responseText=await response.text();else throw new Error('XHR responseType unsupported');
            this.readyState=4;this.dispatchEvent(new Event('readystatechange'));this.dispatchEvent(new Event('load'));this.dispatchEvent(new Event('loadend'));
          }).catch(()=>{clearTimeout(timer);this.readyState=4;this.dispatchEvent(new Event('readystatechange'));this.dispatchEvent(new Event(timedOut?'timeout':this.controller.signal.aborted?'abort':'error'));this.dispatchEvent(new Event('loadend'))});
        }
        abort(){this.controller?.abort()}
      };
      const windowEvents=new Events();globalThis.addEventListener=windowEvents.addEventListener.bind(windowEvents);globalThis.removeEventListener=windowEvents.removeEventListener.bind(windowEvents);globalThis.dispatchEvent=windowEvents.dispatchEvent.bind(windowEvents);
      let nodeCount=0;const candidates=[];
      const record=value=>{if(candidates.length<32&&typeof value==='string'){try{candidates.push(new URL(value,location.href).href)}catch{}}};
      const matches=(node,selector)=>{
        if(!/^(?:[a-zA-Z][\w-]*|\*)?(?:#[\w-]+|\.[\w-]+|\[[\w-]+(?:=(?:"[^"]*"|'[^']*'|[\w-]+))?\])*$/.test(selector))throw new Error('unsupported selector');
        const tag=selector.match(/^[\w*-]+/);if(tag&&tag[0]!=='*'&&node.tagName!==tag[0].toUpperCase())return false;
        for(const part of selector.matchAll(/([#.])([\w-]+)|\[([\w-]+)(?:=(?:"([^"]*)"|'([^']*)'|([\w-]+)))?\]/g)){
          if(part[1]==='#'&&node.id!==part[2])return false;
          if(part[1]==='.'&&!node.className.split(/\s+/).includes(part[2]))return false;
          if(part[3]&&(!node.hasAttribute(part[3])||(part[4]??part[5]??part[6])!==undefined&&node.getAttribute(part[3])!==(part[4]??part[5]??part[6])))return false;
        }return true;
      };
      class Node extends Events{
        constructor(tag='div',attrs={},text=''){super();if(++nodeCount>1024)throw new Error('DOM node limit');this.tagName=tag.toUpperCase();this.attributes={...attrs};this.children=[];this.parentNode=null;this.textContent=text;this.style={}}
        get id(){return this.getAttribute('id')||''} set id(v){this.setAttribute('id',v)} get className(){return this.getAttribute('class')||''} set className(v){this.setAttribute('class',v)}
        get src(){const raw=this.getAttribute('src');if(!raw)return '';try{return new URL(raw,location.href).href}catch{return raw}} set src(v){this.setAttribute('src',v);if(this.tagName==='VIDEO'||this.tagName==='SOURCE'||this.tagName==='IFRAME')record(this.src)}
        get href(){return this.getAttribute('href')?new URL(this.getAttribute('href'),location.href).href:''}set href(v){this.setAttribute('href',v)}
        setAttribute(k,v){this.attributes[String(k)]=String(v);if(String(k)==='src')globalThis.__tv_domChanged?.(this)} getAttribute(k){return this.attributes[String(k)]??null} hasAttribute(k){return this.getAttribute(k)!==null} removeAttribute(k){delete this.attributes[String(k)]}
        get isConnected(){for(let p=this;p;p=p.parentNode)if(p.tagName==='DOCUMENT')return true;return false}
        appendChild(node){for(let p=this;p;p=p.parentNode)if(p===node)throw new Error('DOM cycle');node.parentNode?.removeChild(node);this.children.push(node);node.parentNode=this;
          if(node.tagName==='SCRIPT'&&node.src){send(node.src,{},true).then(()=>node.dispatchEvent(new Event('load')),()=>node.dispatchEvent(new Event('error')))}
          if(['VIDEO','SOURCE','IFRAME'].includes(node.tagName)&&node.src)record(node.src);globalThis.__tv_domChanged?.(node);return node}
        removeChild(node){const i=this.children.indexOf(node);if(i<0)throw new Error('not a child');this.children.splice(i,1);node.parentNode=null;return node}
        remove(){this.parentNode?.removeChild(this)}
        querySelectorAll(selector){const tokens=selector.trim().split(/\s+(?=(?:[^"']|"[^"]*"|'[^']*')*$)/);if(tokens.length>8)throw new Error('selector depth');const out=[];
          const walk=node=>{for(const child of node.children){if(matches(child,tokens[tokens.length-1])){let parent=child.parentNode,i=tokens.length-2;while(i>=0&&parent){if(matches(parent,tokens[i]))i--;parent=parent.parentNode}if(i<0)out.push(child)}walk(child)}};walk(this);return out}
        querySelector(selector){return this.querySelectorAll(selector)[0]??null}
      }
      const build=data=>{const node=new Node(data.tag,data.attrs,data.text);for(const child of data.children||[]){const item=build(child);node.children.push(item);item.parentNode=node}return node};
      const root=build(env.dom),document=new Node('document');document.children=[root];root.parentNode=document;
      document.documentElement=root;document.head=document.querySelector('head')||new Node('head');document.body=document.querySelector('body')||new Node('body');
      if(!document.head.parentNode)root.appendChild(document.head);if(!document.body.parentNode)root.appendChild(document.body);
      document.createElement=tag=>new Node(String(tag));document.getElementById=id=>document.querySelector('#'+String(id));document.readyState='loading';document.URL=location.href;document.referrer='';document.domain=location.hostname;
      globalThis.document=document;
      globalThis.__tv_mediaCandidates=candidates;
      globalThis.__tv_extractMedia=value=>record(String(value));
      // No automatic execution of inline scripts or arbitrary remote script assets.
      let ready=false;globalThis.__tv_documentReady=()=>{if(ready)return;ready=true;document.readyState='interactive';document.dispatchEvent(new Event('DOMContentLoaded'));windowEvents.dispatchEvent(new Event('DOMContentLoaded'));document.readyState='complete';windowEvents.dispatchEvent(new Event('load'))};
      if(!env.manualDocumentLifecycle)setTimeout(__tv_documentReady,0);
      delete globalThis.__tv_environment;
    })();
    """#
}
