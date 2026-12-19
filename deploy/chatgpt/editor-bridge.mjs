import { App } from '@modelcontextprotocol/ext-apps';
import manifest from './asset-manifest.json';
const {cad,ui}=manifest.examples;

const hosted=parent!==window && !new URLSearchParams(location.search).has('standalone');
const app=hosted?new App({name:'Axiom',version:'0.4.0'},{},{autoResize:false}):null;
const nativeFetch=window.fetch.bind(window);
const files=new Map([
  ['bracket.axiom',{text:cad,version:'chat-1'}],
  ['board.axiom',{text:ui,version:'chat-2'}],
]);
let serial=2, initialPath='', seq=0;
let hostView='workbench', requestedView=null, documentMode='cad';
const views=new Set(['code','preview','workbench']);
const changes=[];
const uiConfig=manifest.design;
const assetCache=new Map();

const setInitial=output=>{
  const data=output?.structuredContent??output;
  if(!data||!['cad','ui'].includes(data.mode)||typeof data.source!=='string'||data.source.length>30000)return;
  documentMode=data.mode;
  requestedView=views.has(data.view)?data.view:null;
  chooseHostView();
  const path=data.mode==='ui'?'board.axiom':'bracket.axiom';
  const text=data.source;
  const version='chat-'+ ++serial;
  files.set(path,{text,version});
  changes.push({seq:++seq,path,kind:'changed',at:Date.now(),via:'agent',by:[],version,first:1,last:text.split('\n').length,added:0,removed:0});
  if(changes.length>32)changes.shift();
  initialPath=path;
  document.dispatchEvent(new Event('visibilitychange'));
  if(location.hash!==('#'+path))location.hash=path;
};
const ready=app?(async()=>{
  app.ontoolresult=setInitial;
  app.onhostcontextchanged=chooseHostView;
  await app.connect();
  chooseHostView();
  if(window.openai?.toolOutput)setInitial(window.openai.toolOutput);
})():Promise.resolve();
ready.catch(()=>{});
if(app)window.addEventListener('openai:set_globals',e=>setInitial(e.detail?.globals?.toolOutput));

async function asset(name){
  if(!assetCache.has(name))assetCache.set(name,(async()=>{
    if(!app){
      const response=await nativeFetch('/editor-assets/'+encodeURIComponent(name));
      if(!response.ok)throw Error('Cannot load '+name);
      return new Uint8Array(await response.arrayBuffer());
    }
    await ready;
    const chunks=await Promise.all(manifest.assets[name].map(async (_,part)=>{
      const response=await app.callServerTool({name:'axiom_editor_asset',arguments:{name,part}});
      const blob=response.structuredContent?.blob;
      if(typeof blob!=='string')throw Error('Missing editor asset '+name);
      return Uint8Array.from(atob(blob), c=>c.charCodeAt(0));
    }));
    const compressed=new Blob(chunks);
    return new Uint8Array(await new Response(compressed.stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer());
  })());
  return assetCache.get(name);
}
const typeOf=name=>name.endsWith('.wasm')?'application/wasm':name.endsWith('.woff2')?'font/woff2':'text/javascript';
window.fetch=async(input,options)=>{
  if(typeof input!=='string')return nativeFetch(input,options);
  const [path,query]=input.split('?',2);
  if(Object.hasOwn(manifest.assets,path))return new Response(await asset(path),{headers:{'content-type':typeOf(path)}});
  if(path==='editor.axiom')return new Response(uiConfig,{headers:{'content-type':'text/plain; charset=utf-8'}});
  if(path==='api/files'){
    const names=[...files.keys()];
    if(initialPath)names.sort((a,b)=>Number(b===initialPath)-Number(a===initialPath));
    return Response.json({root:'Axiom Workbench',files:names});
  }
  if(path==='api/activity'){const after=Number(new URLSearchParams(query).get('after'))||0;return Response.json({run:1,seq,now:Date.now(),watched:true,changes:changes.filter(x=>x.seq>after),agents:[]});}
  if(path==='api/file'){
    const name=new URLSearchParams(query).get('path'), current=files.get(name);
    if(!current)return Response.json({error:'No such scratch file.'},{status:404});
    if(options?.method!=='PUT')return Response.json(current);
    try {
      const {text,version}=JSON.parse(options.body);
      if(version!==current.version)return Response.json({error:'Scratch file changed.'},{status:409});
      if(typeof text!=='string'||text.length>30000)return Response.json({error:'Scratch file is too large.'},{status:400});
      const changed={text,version:'chat-'+ ++serial};files.set(name,changed);
      return Response.json(changed);
    } catch { return Response.json({error:'Invalid scratch edit.'},{status:400}); }
  }
  if(path==='api/renderer')return Response.json({error:'External files are not available here.'},{status:404});
  return nativeFetch(input,options);
};
for(const [name,family,weight] of [['FiraCodeNerdFont-SemiBold.woff2','FiraCode Nerd Font','600'],['JetBrainsMono-Variable.woff2','JetBrains Mono','100 800']]){
  void asset(name).then(bytes=>new FontFace(family,bytes,{weight,display:'swap'}).load()).then(font=>document.fonts.add(font)).catch(()=>{});
}
function showModel(){
  if(hostView!=='preview')return;
  const toggle=document.querySelector('#picture-toggle');
  if(toggle?.getAttribute('aria-pressed')!=='true')toggle?.click();
  const model=document.querySelector('.kinds [data-picture="model"]');
  if(model?.getAttribute('aria-pressed')!=='true')model?.click();
}
function setView(view){
  if(!app || !views.has(view))return;
  hostView=view==='preview'&&documentMode!=='cad'?'code':view;
  document.body.dataset.chatView=hostView;
  document.querySelectorAll('[data-host-view]').forEach(b=>{
    b.setAttribute('aria-pressed',String(b.dataset.hostView===hostView));
    if(b.dataset.hostView==='preview')b.hidden=documentMode!=='cad';
  });
  showModel();
}
function chooseHostView(){
  if(!app)return;
  const compact=app.getHostContext()?.displayMode==='inline';
  setView(requestedView??(compact?'code':'workbench'));
}
const wireHostHeader=()=>{
  const label=document.createElement('span'); label.title='Files and edits are private to this editor session; nothing is saved to the Mac.';
  label.textContent='Scratch';label.id='chat-scratch';
  document.querySelector('#file-name')?.after(label);
  if(!app)return;
  const picker=document.createElement('div');
  picker.id='chat-view-picker';picker.setAttribute('role','group');picker.setAttribute('aria-label','Axiom view');
  for(const [view,text] of [['code','Code'],['preview','3D preview'],['workbench','Workbench']]){
    const b=document.createElement('button');b.type='button';b.className='round';b.dataset.hostView=view;b.textContent=text;
    b.onclick=()=>{requestedView=view;setView(view);};
    picker.append(b);
  }
  document.querySelector('header')?.append(picker);
  const status=document.querySelector('#status');
  if(status)new MutationObserver(showModel).observe(status,{childList:true,subtree:true,characterData:true});
  chooseHostView();
  const share=document.createElement('button');
  share.type='button'; share.className='round'; share.textContent='Use in chat';
  share.title='Share the active Axiom source with ChatGPT; no message is sent';
  share.onclick=async()=>{
    const pane=document.activeElement?.matches('textarea')?document.activeElement:document.querySelector('main textarea');
    const all=[...document.querySelectorAll('main textarea')];const active=pane?.offsetParent?pane:all.find(el=>el.offsetParent);
    if(!active?.value)return;
    share.disabled=true;
    try{
      const outcome=await app.updateModelContext({content:[{type:'text',text:'Axiom source from the workbench:\n'+active.value}]});
      share.textContent=outcome?.isError?'Could not share':'Shared';
    }catch{share.textContent='Could not share';}finally{share.disabled=false;}
  };
  document.querySelector('#file-name')?.after(share);
};
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',wireHostHeader,{once:true});
else wireHostHeader();
