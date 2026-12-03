/// Authored for the bounded DOM/network facade. Does not pretend to implement MutationObserver.
enum TVCommonParserHooks {
    static let source = #"""
    (()=>{
      if(globalThis.__tv_commonHooksInstalled)return;
      globalThis.__tv_commonHooksInstalled=true;
      const submit=(source,url,proof='')=>{
        try{__tv_observe(JSON.stringify({source,url:String(url),proof}))}catch{}
      };
      const isManifest=text=>typeof text==='string'&&text.trimStart().startsWith('#EXTM3U');
      const text=Response.prototype.text;
      Response.prototype.text=function(...args){
        const promise=text.apply(this,args);
        promise.then(value=>{const evidence=__tv_responseEvidence(this);if(!evidence.xhr&&isManifest(value))submit('response',this.url,evidence.proof)},()=>{});
        return promise;
      };
      const open=XMLHttpRequest.prototype.open,listeners=new WeakMap();
      XMLHttpRequest.prototype.open=function(...args){
        const old=listeners.get(this);if(old)this.removeEventListener('load',old);
        const listener=()=>{
          if(this.responseType!==''&&this.responseType!=='text')return;
          try{if(isManifest(this.responseText))submit('xhr',this.responseURL,__tv_xhrEvidence(this))}catch{}
        };
        listeners.set(this,listener);this.addEventListener('load',listener);
        return open.apply(this,args);
      };
      const inspect=node=>{
        if(!node?.isConnected)return;
        if(node.tagName==='SOURCE'){
          let p=node.parentNode;while(p&&p.tagName!=='VIDEO')p=p.parentNode;if(!p)return;
        }else if(node.tagName!=='VIDEO')return;
        const src=node.getAttribute('src');if(!src)return;
        try{submit('dom',new URL(src,location.href).href)}catch{}
      };
      const scan=node=>{
        inspect(node);
        if(node?.querySelectorAll){for(const video of node.querySelectorAll('video'))inspect(video);for(const source of node.querySelectorAll('source'))inspect(source)}
      };
      // Explicit notifications from our own Node setters/appendChild, not fake MutationObserver records.
      globalThis.__tv_domChanged=scan;
      scan(document);
    })();
    """#
}
