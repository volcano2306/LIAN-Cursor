// Node 22+. Use Chromium with the Extensions.triggerAction DevTools command.
// An optional --official <directory> serves an external PhotoSwipe test fixture from localhost.
const assert = require('node:assert/strict');
const {spawn} = require('node:child_process');
const fs = require('node:fs');
const {createHash} = require('node:crypto');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const {setTimeout: pause} = require('node:timers/promises');

const args = process.argv.slice(2);
function option(name) { const n=args.indexOf('--'+name); return n < 0 ? undefined : args[n+1]; }
const chrome = option('browser') || process.env.CHROME_PATH || 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe';
const extension = path.resolve(__dirname, '../src/browser');
const official = option('official');
const baseline = args.includes('--baseline');
const testOrigin = args.includes('--test-origin');
const dpi = Number(option('dpr') || 1);
assert.ok(dpi>=0.75 && dpi<=4,'Invalid test DPR');
const report = {baseline, activationMethod:testOrigin?'predeclared test origin':'real extension popup',
  fixture:official?'PhotoSwipe':'zoom-viewer', samples:[]};
const handFiles={grab:'Grab.png',grabbing:'Grabbing.png'};
const verifiedResources=new Map();
report.decodedHands={};
const media = '<svg xmlns="http://www.w3.org/2000/svg" width="1800" height="1200"><defs><pattern id="p" width="180" height="150" patternUnits="userSpaceOnUse"><rect width="180" height="150" fill="#e2e8ed"/><path d="M0 145 74 34 180 120V150H0Z" fill="#433455"/><circle cx="128" cy="40" r="24" fill="#f2ac35"/></pattern></defs><rect width="100%" height="100%" fill="url(#p)"/></svg>';
const server = http.createServer((req,res)=>{
  const entries={'/':['text/html',path.join(__dirname,'browser-pan-fixture.html')]};
  if(official){
    entries['/']=['text/html',path.join(official,'photoswipe-pan.html')];
    for(const f of ['photoswipe.esm.js','photoswipe.css'])
      entries['/'+f]=[f.endsWith('.css')?'text/css':'text/javascript',path.join(official,'package','dist',f)];
  }
  if(req.url==='/large.svg'||req.url==='/small.svg'){
    res.writeHead(200,{'Content-Type':'image/svg+xml'});
    res.end(req.url==='/large.svg'?media:'<svg xmlns="http://www.w3.org/2000/svg" width="12" height="12"><circle cx="6" cy="6" r="4"/></svg>');
    return;
  }
  const entry=entries[req.url.split('?')[0]];
  if(!entry){res.writeHead(404);res.end();return;}
  if(entry[0]==='text/html')res.setHeader('Content-Security-Policy',"img-src 'self'; object-src 'none'");
  res.writeHead(200,{'Content-Type':entry[0]});res.end(fs.readFileSync(entry[1]));
});

async function until(fn, timeout=5000) {
  const start=Date.now();
  while(Date.now()-start<timeout){const found=await fn();if(found)return found;await pause(70);}
  throw Error('Timed out awaiting '+fn.toString().slice(0,100));
}

// Evaluated in the test page. Follow the hit through same-origin frames and open shadow roots.
function samplePointer(x,y) {
  let hit=document.elementFromPoint(x,y);
  while(hit) {
    if(hit.tagName==='IFRAME' && hit.contentDocument) {
      const box=hit.getBoundingClientRect();
      x-=box.x+hit.clientLeft;
      y-=box.y+hit.clientTop;
      hit=hit.contentDocument.elementFromPoint(x,y);
      continue;
    }
    const shadow=hit.shadowRoot?.elementFromPoint(x,y);
    if(!shadow || shadow===hit)break;
    hit=shadow;
  }
  const cursor=getComputedStyle(hit).cursor;
  return {target:hit.id||hit.tagName,role:cursor.slice(cursor.lastIndexOf(',')+1).trim(),
    themed:cursor.includes('data:image/png')||cursor.includes('chrome-extension://'),
    resource:cursor.match(/url\(["']?(chrome-extension:\/\/[^"')\s]+)/)?.[1]};
}

// Check the resource in the page's own world, under its real img-src policy.
async function decodeHand(src) {
  const img=new Image();
  img.src=src;
  await img.decode();
  const response=await fetch(src);
  if(!response.ok)throw Error('Could not read the cursor resource: '+response.status);
  const digest=await crypto.subtle.digest('SHA-256',await response.arrayBuffer());
  const sha256=Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('');
  return {width:img.naturalWidth,height:img.naturalHeight,sha256};
}
async function run(){
  await new Promise(ok=>server.listen(0,'127.0.0.1',ok));
  const profile=fs.mkdtempSync(path.join(os.tmpdir(),'lian-pan-'));
  const flags=['--headless=new','--remote-debugging-pipe','--enable-unsafe-extension-debugging',
    '--disable-background-networking','--no-first-run','--no-default-browser-check','--disable-gpu','--disable-sync',
    '--force-device-scale-factor='+dpi,'--window-size=1040,820','--user-data-dir='+profile];
  if(testOrigin && !baseline){
    const testCopy=path.join(profile,'qa-extension');
    fs.cpSync(extension,testCopy,{recursive:true});
    const manifest=JSON.parse(fs.readFileSync(path.join(testCopy,'manifest.json'),'utf8'));
    manifest.content_scripts=[{matches:['http://127.0.0.1/*'],js:['hands.js','images.js'],run_at:'document_start'}];
    fs.writeFileSync(path.join(testCopy,'manifest.json'),JSON.stringify(manifest));
    flags.push('--load-extension='+testCopy);
  }
  const child=spawn(chrome,[...flags,'about:blank'],{windowsHide:true,stdio:['ignore','ignore','ignore','pipe','pipe']});
  const pending=new Map();let id=0,buffer=Buffer.alloc(0),session;
  child.stdio[4].on('data',bytes=>{
    buffer=Buffer.concat([buffer,bytes]);let at;
    while((at=buffer.indexOf(0))>=0){
      const part=buffer.subarray(0,at);buffer=buffer.subarray(at+1);
      if(!part.length)continue;
      const message=JSON.parse(part.toString());const cb=pending.get(message.id);
      if(cb){pending.delete(message.id);cb(message);}
    }
  });
  const call=(method,params={},sid)=>new Promise((ok,fail)=>{
    const key=++id;
    const timer=setTimeout(()=>{pending.delete(key);fail(Error('Timed out: '+method));},7000);
    pending.set(key,m=>{clearTimeout(timer);if(m.error)fail(Error(method+': '+m.error.message));else ok(m.result);});
    child.stdio[3].write(JSON.stringify({id:key,method,params,sessionId:sid})+'\0');
  });
  const cmd=(method,params)=>call(method,params,session);
  const ev=async(expression,sid=session)=>{
    const result=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},sid);
    if(result.exceptionDetails)throw Error(result.result.description);return result.result.value;
  };
  const mouse=async(type,p,held=false,sid=session)=>{
    await call('Input.dispatchMouseEvent',{type,...p,button:type==='mouseMoved'?(held?'left':'none'):'left',
      buttons:held?1:0,clickCount:type==='mouseMoved'?0:1},sid);
  };
  const press=p=>mouse('mousePressed',p,true),release=p=>mouse('mouseReleased',p);
  const move=(p,held)=>mouse('mouseMoved',p,held);
  const click=async p=>{await move(p);await press(p);await release(p);};
  const esc=async()=>{for(const type of ['keyDown','keyUp'])await cmd('Input.dispatchKeyEvent',{type,key:'Escape',code:'Escape',windowsVirtualKeyCode:27});};
  const center=selector=>ev("(()=>{const r=document.querySelector("+JSON.stringify(selector)+").getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}})()");
  const position=(x,y)=>({x,y});
  async function cursor(stage,pt,role,theme=!baseline&&['grab','grabbing'].includes(role)){
    await pause(145);
    const state=await ev('('+samplePointer.toString()+')('+pt.x+','+pt.y+')');
    const resource=state.resource;
    delete state.resource;
    state.artwork=resource?new URL(resource).pathname.slice(1):null;
    report.samples.push({stage,...state});
    assert.equal(state.role,role,stage+': '+JSON.stringify(state));
    assert.equal(state.themed,theme,stage+': '+JSON.stringify(state));
    if(theme){
      const filename=handFiles[role];
      assert.equal(state.artwork,filename,stage+': unexpected hand resource');
      if(!verifiedResources.has(resource)){
        const result=await ev('('+decodeHand.toString()+')('+JSON.stringify(resource)+')');
        const sha256=createHash('sha256').update(fs.readFileSync(path.join(extension,filename))).digest('hex');
        assert.deepEqual(result,{width:80,height:80,sha256},stage+': cursor image differs from the shipped PNG');
        verifiedResources.set(resource,result);report.decodedHands[filename]=result;
      }
    }
    return state;
  }
  try{
    report.browser=(await call('Browser.getVersion')).product;
    const installed=baseline || testOrigin ? null : await call('Extensions.loadUnpacked',{path:extension});
    const target=(await call('Target.createTarget',{url:'about:blank'})).targetId;
    session=(await call('Target.attachToTarget',{targetId:target,flatten:true})).sessionId;
    const url='http://127.0.0.1:'+server.address().port+'/';
    await cmd('Page.enable');
    await cmd('Page.addScriptToEvaluateOnNewDocument',{source:`if(self===top)window.panBlockedImages=[];
      document.addEventListener('securitypolicyviolation',e=>{if(e.effectiveDirective==='img-src'){
        try{top.panBlockedImages.push({uri:e.blockedURI,policy:e.originalPolicy})}catch{} }});`});
    await cmd('Page.navigate',{url});
    await until(()=>ev("document.readyState==='complete' && !!document.body"));
    if(installed){
      const tabs=(await call('Target.getTargets',{filter:[{type:'tab'},{exclude:true}]})).targetInfos;
      const tab=tabs.find(t=>t.url===url);
      await call('Extensions.triggerAction',{id:installed.id,targetId:tab.targetId});
      const popTarget=await until(async()=>(await call('Target.getTargets')).targetInfos.find(t=>t.url==='chrome-extension://'+installed.id+'/popup.html'));
      const pop=(await call('Target.attachToTarget',{targetId:popTarget.targetId,flatten:true})).sessionId;
      const pt=await until(()=>ev("(()=>{const b=document.querySelector('#page');if(!b||b.disabled)return;const r=b.getBoundingClientRect();return{x:r.x+r.width/2,y:r.y+r.height/2}})()",pop));
      await mouse('mousePressed',pt,true,pop);await mouse('mouseReleased',pt,false,pop);
      report.activation=await until(()=>ev("document.querySelector('#status')?.textContent",pop));
      await cmd('Page.bringToFront');
    }
    report.devicePixelRatio=await ev('devicePixelRatio');
    assert.equal(report.devicePixelRatio,dpi);
    const snapshot=async suffix=>{
      if(!option('screenshot'))return;
      const filename=path.parse(option('screenshot'));
      const image=await cmd('Page.captureScreenshot',{format:'png'});
      fs.writeFileSync(path.join(filename.dir,filename.name+suffix+'.png'),Buffer.from(image.data,'base64'));
    };
    if(official){
      await click(await center('#open'));
      await until(()=>ev("!!window.viewer?.currSlide?.content?.element?.complete && document.querySelector('.pswp--click-to-zoom')!==null"));
      const pt=await ev("({x:Math.round(innerWidth*.46),y:Math.round(innerHeight*.44)})");
      await move(pt);await cursor('before-zoom',pt,'zoom-in');
      await click(pt);await until(()=>ev("document.querySelector('.pswp--zoomed-in')!==null"));
      await cursor('zoom-same-pointer',pt,'grab');
      await snapshot('-zoomed');
      const old=await ev("({x:viewer.currSlide.pan.x,y:viewer.currSlide.pan.y,zoom:viewer.currSlide.currZoomLevel})");
      await press(pt);await cursor('held',pt,'grabbing');
      const dest=position(pt.x+88,pt.y+43);
      await move(position(pt.x+16,pt.y+9),true);await pause(70);await move(dest,true);
      await cursor('pan',dest,'grabbing');await snapshot('-held');await release(dest);
      await cursor('released',dest,'grab');
      const now=await ev("({x:viewer.currSlide.pan.x,y:viewer.currSlide.pan.y,zoom:viewer.currSlide.currZoomLevel})");
      report.pan={from:old,to:now};assert.ok(Math.abs(old.x-now.x)>35&&Math.abs(old.y-now.y)>12,'Official viewer did not pan');
      report.dragStarts=await ev("dragStarts");assert.equal(report.dragStarts,0);
      await click(dest);await until(()=>ev("!document.querySelector('.pswp--zoomed-in')"));
      await cursor('zoom-out-same-pointer',dest,'zoom-in');
    }else{
      for(const box of ['photo','drawing','vector','shadow']){
        const pt=await center('#'+box), dest=position(pt.x+51,pt.y+26);
        await move(pt);await cursor(box+' before zoom',pt,'zoom-in');
        await click(pt);await cursor(box+' zoomed',pt,'grab');
        await press(pt);await cursor(box+' held',pt,'grabbing');
        await move(dest,true);await cursor(box+' moving',dest,'grabbing');await release(dest);
        await cursor(box+' released',dest,'grab');
        assert.equal(await ev("document.getElementById("+JSON.stringify(box)+").dataset.pan"),"51,26");
        await esc();await cursor(box+' zoom closed',dest,'zoom-in');
      }
      const pt=await center('#photo');await click(pt);await press(pt);
      await move(position(pt.x+145,pt.y),true);await release(position(pt.x+145,pt.y));await move(pt);
      await cursor('release outside',pt,'grab');
      await press(pt);await esc();await release(pt);await cursor('cancel',pt,'zoom-in');
      await ev("document.querySelector('#photo').classList.add('zoom')");
      await cursor('stationary class change',pt,'grab');
      await ev("document.querySelector('#photo').classList.remove('zoom')");
      await cursor('stationary class removal',pt,'zoom-in');
      await ev("const custom=document.querySelector('#photo img');custom.style.transform='none';custom.style.cursor=\"url('/small.svg') 3 3, grab\"");
      await cursor('site-defined cursor',pt,'grab',false);
      assert.ok((await ev("getComputedStyle(document.querySelector('#photo img')).cursor")).includes('/small.svg'));
      await ev("custom.style.setProperty('cursor','grab','important')");
      await cursor('inline important grab',pt,'grab');
      await move(await center('#link'));await pause(110);
      assert.deepEqual(await ev("[custom.style.getPropertyValue('cursor'),custom.style.getPropertyPriority('cursor')]"),['grab','important']);
      await ev("custom.style.removeProperty('cursor')");
      await ev("addFrame()");
      await until(()=>ev("!!document.querySelector('#nested')?.contentDocument?.querySelector('canvas')"));
      const nested=await center('#nested');await move(nested);await cursor('same-origin frame',nested,'grab');
      await press(nested);await cursor('same-origin frame held',nested,'grabbing');await release(nested);
      await cursor('same-origin frame released',nested,'grab');
      await click(await center('#full'));await until(()=>ev("document.fullscreenElement?.id==='drawing'"));
      const full=position(95,70);await move(full);await cursor('fullscreen before zoom',full,'zoom-in');
      await click(full);await cursor('fullscreen zoomed',full,'grab');
      await press(full);await cursor('fullscreen held',full,'grabbing');await release(full);await cursor('fullscreen released',full,'grab');
      await ev("document.exitFullscreen()");
      report.dragStarts=await ev("logEvents.filter(e=>e.type==='dragstart').length");assert.equal(report.dragStarts,0);
      const link=await center('#link');await move(link);await cursor('link',link,'pointer',false);
      const pic=await center('#ordinary'),dest=await center('#drop');await move(pic);await cursor('ordinary image',pic,'auto',false);
      await press(pic);await move(position(pic.x+4,pic.y),true);await move(position(pic.x+22,pic.y+4),true);await pause(65);
      await move(position(dest.x-8,dest.y),true);await move(dest,true);await release(dest);
      report.nativeDrop=await until(()=>ev("window.dropData"));
      assert.equal(report.nativeDrop.id,'native-image');assert.equal(report.nativeDrop.trusted,true);assert.equal(report.nativeDrop.uri,url+'large.svg');
    }
    await snapshot('');
    report.blockedImages=await ev('window.panBlockedImages');
    assert.deepEqual(report.blockedImages,[],'The page blocked an image under its img-src policy');
    assert.equal(Object.keys(report.decodedHands).length,baseline?0:2);
  }finally{
    if(session&&!report.blockedImages){
      try { report.blockedImages=await ev('window.panBlockedImages'); } catch {}
    }
    try{await call('Browser.close');}catch{}
    if(child.exitCode===null&&!child.killed)child.kill();server.close();
    const target=path.resolve(profile);
    if(path.dirname(target)===path.resolve(os.tmpdir())&&/^lian-pan-[\w-]+$/.test(path.basename(target))){
      await pause(250);try{fs.rmSync(target,{recursive:true,force:true,maxRetries:4,retryDelay:150});}catch{}
    }
  }
}
run().catch(e=>{report.error=e.message;process.exitCode=1;}).finally(()=>{
  if(option('out'))fs.writeFileSync(option('out'),JSON.stringify(report,null,2)+'\n');
  console.log(JSON.stringify({browser:report.browser,fixture:report.fixture,states:report.samples.length,pan:report.pan,nativeDrop:!!report.nativeDrop,error:report.error}));
});
