// Authentication stays in the private site. A one-document message port
// transfers Yjs packets after approval, never cookies or filesystem access.
const failure=message=>Object.assign(new Error(message),{user:true});
const uuid=/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i;
export function target(value) {
  let url;
  try {url=new URL(value);} catch { return null; }
  const site=url.protocol==='https:' && url.hostname.endsWith('.chatgpt.site') && !url.port;
  const local=url.protocol==='http:' && ['localhost','127.0.0.1'].includes(url.hostname);
  if((!site && !local)||url.username||url.password||url.pathname!=='/')return null;
  const id=url.searchParams.get('live');
  if(id===null ? url.search || url.hash : !uuid.test(id) || url.searchParams.size!==1)return null;
  return {origin:url.origin,id};
}

export function askForSite(join) {
  const dialog=document.getElementById('live-dialog');
  dialog.querySelector('form').reset();
  const input=dialog.querySelector('input'), note=dialog.querySelector('p'), error=dialog.querySelector('[role=alert]');
  const submit=dialog.querySelector('[type=submit]'), initial=note.textContent;
  input.oninput=()=>{
    error.hidden=true;
    const picked=target(input.value);
    submit.textContent=!picked?'Connect':picked.id?'Join document':'Create live copy';
    note.textContent=!picked?initial:picked.id?'Join the document on '+picked.origin+'. Your open file stays local.':
      'Send the open file to '+picked.origin+' as a new private live document.';
  };
  dialog.querySelector('button').onclick=()=>dialog.close();
  dialog.querySelector('form').onsubmit=event=>{
    event.preventDefault();
    const picked=target(input.value);
    if(!picked){
      error.textContent='Use the private Axiom site address or a link from Copy link.';
      error.hidden=false;
      return;
    }
    dialog.close();
    join(picked.origin,picked.id);
  };
  dialog.onclose=()=>{
    input.value='';
    input.oninput();
  };
  input.oninput();
  dialog.showModal();
}

export function connect(origin,id) {
  const address=documentId=>origin+'/?live='+encodeURIComponent(documentId);
  const popup=window.open(origin+'/live-connect#'+(id||'new'),'_blank','popup,width=470,height=345');
  if(!popup)throw failure('Allow the sign-in window to connect to your private site.');
  let port,sequence=0,closed=false,resolveReady,rejectReady;
  const ready=new Promise((resolve,reject)=>{resolveReady=resolve;rejectReady=reject;});
  const pending=new Map();
  function close(message='The private connection was closed.') {
    if(closed)return;
    closed=true;
    window.removeEventListener('message',approved);
    window.removeEventListener('pagehide',closePage);
    clearInterval(probe);clearTimeout(timeout);
    popup.close();port?.close();
    const error=failure(message);
    rejectReady(error);
    for(const item of pending.values())item.reject(error);
    pending.clear();
  }
  const closePage=()=>close();
  function approved(event) {
    if(event.source!==popup || event.origin!==origin || event.data?.type!=='axiom-live-approved' ||
       event.data.id!==id || !event.ports[0])return;
    window.removeEventListener('message',approved);
    clearTimeout(timeout);
    port=event.ports[0];
    port.onmessage=({data})=>{
      const item=pending.get(data.sequence);
      if(!item)return;
      pending.delete(data.sequence);
      if(data.error)item.reject(failure(data.error));else item.resolve(data.result);
    };
    resolveReady();
  }
  const probe=setInterval(()=>{
    if(popup.closed)return close();
    if(!port)popup.postMessage({type:'axiom-live-request',id},origin);
  },350);
  const timeout=setTimeout(()=>close('Approve access in the private site and try again.'),120000);
  window.addEventListener('message',approved);
  window.addEventListener('pagehide',closePage);
  async function call(action,args) {
    await ready;
    if(closed)throw failure('Click the connection status to reconnect.');
    const number=++sequence;
    let timer;
    try {
      return await new Promise((resolve,reject)=>{
        pending.set(number,{resolve,reject});
        timer=setTimeout(()=>reject(failure('The site took too long to respond.')),19000);
        port.postMessage({sequence:number,action,args});
      });
    } finally {clearTimeout(timer);pending.delete(number);}
  }
  return {address,origin,ready,call,close,get closed(){return closed;}};
}
