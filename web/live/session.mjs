import {LiveReplica} from './live-replica.mjs';
import {createLiveCaret} from './live-caret.mjs';

const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const userError=message=>Object.assign(new Error(message),{user:true});
const messageOf=e=>e.user?e.message:'The connection was interrupted.';
import {mayEdit, mayLeave, visible} from '../src/live-policy.ts';
import {askForSite, connect} from './connection.mjs';

function follow({replica,editor,call,report,peersChanged}){
  const input=editor.input;
  const overlay=createLiveCaret(input);
  let composing=false, requestActive=false, lastCursor='null', lastSeen=0, timer, errors=0;
  let lastAck=Date.now(), lastInput=0, disposed=false;
  const state=()=>({
    document:replica.documentId,shown:editor.shown,connecting:false,composing,pending:replica.pending.length>0,
  });
  const controller=new AbortController();
  const watch=(target,event,handler)=>target.addEventListener(event,handler,{signal:controller.signal});
  const currentSelection=()=>{
    const [start,end]=[input.selectionStart,input.selectionEnd];
    return input.selectionDirection==='backward'?replica.selection(end,start):replica.selection(start,end);
  };
  const schedule=ms=>{
    if(disposed || requestActive || composing)return;
    clearTimeout(timer);
    timer=setTimeout(refresh,ms);
  };
  const redraw=(selection)=>{
    const value=replica.value;
    if(input.value===value)return;
    input.value=value;
    const point=replica.resolve(selection);
    if(point){
      const {anchor,head}=point;
      input.setSelectionRange(Math.min(anchor,head),Math.max(anchor,head),anchor>head?'backward':'forward');
    }
    editor.redraw();
  };
  const paint=()=>{
    const peers=visible(state())?replica.visiblePeers():[];
    overlay.show(peers);
    peersChanged(peers);
  };
  function changed(){
    if(disposed || !mayEdit(state()))return;
    replica.edit(input.value);
    lastInput=Date.now();
    paint();
    if(replica.pending.length)report('Saving…','pending');
    schedule(110);
  }
  function history(redo){
    const point=currentSelection();
    if(redo)replica.history.redo();else replica.history.undo();
    redraw(point);
    changed();
  }
  function cursorChange(){
    if(document.activeElement===input && !composing)schedule(135);
  }
  async function refresh(){
    if(requestActive || disposed || composing)return;
    if(document.hidden && !replica.pending.length && lastCursor==='null')return;
    requestActive=true;
    let delay=900;
    try{
      const active=visible(state()) && document.activeElement===input && !document.hidden;
      const cursor=active?currentSelection():null;
      const key=JSON.stringify(cursor);
      const updateCursor=key!==lastCursor || (active && Date.now()-lastSeen>12000);
      const packet=replica.request(updateCursor?cursor:undefined);
      const reply=await call(packet.action,packet.args);
      // Do not replace the editable text beneath an IME composition.
      while(composing&&!disposed)await pause(65);
      if(disposed)return;
      // Only actual edit events can enter the shared document. Never infer an
      // edit from the value of a textarea that was just reused by navigation.
      const savedBeforeMerge=visible(state())?currentSelection():null;
      replica.accept(reply,packet.count);
      if(savedBeforeMerge)redraw(savedBeforeMerge);
      if(updateCursor){lastCursor=key;lastSeen=Date.now();}
      errors=0;
      lastAck=Date.now();
      paint();
      if(replica.pending.length){
        report('Saving…','pending');
        delay=30;
      }else{
        report('Live','live','Private live document · revision '+replica.revision);
        delay=document.hidden?8000:Date.now()-lastInput<15000 || replica.peers.length?640:1250;
      }
    }catch(error){
      ++errors;
      delay=Math.min(20000,1000*2**Math.min(5,errors));
      if(Date.now()-lastAck>30000){overlay.show([]);peersChanged([]);}
      report(replica.pending.length?'Unsynced':'Reconnecting…','error',messageOf(error)+' Click to retry.');
    }finally{
      requestActive=false;
      schedule(delay);
    }
  }
  watch(input,'input',changed);
  watch(input,'compositionstart',()=>{composing=visible(state());});
  watch(input,'compositionend',()=>{if(composing){composing=false;changed();}});
  watch(input,'select',cursorChange);
  watch(document,'selectionchange',cursorChange);
  watch(input,'focus',cursorChange);
  watch(input,'blur',()=>schedule(80));
  watch(document,'visibilitychange',()=>schedule(10));
  watch(window,'online',()=>schedule(10));
  watch(window,'beforeunload',event=>{
    if(replica.pending.length){event.preventDefault();event.returnValue='';}
  });
  watch(input,'keydown',e=>{
    if(mayEdit(state()) && (e.ctrlKey||e.metaKey) && !e.altKey && ['z','y'].includes(e.key.toLowerCase())){
      e.preventDefault();
      history(e.shiftKey||e.key.toLowerCase()==='y');
    }
  });
  watch(input,'beforeinput',e=>{
    if(mayEdit(state()) && (e.inputType==='historyUndo'||e.inputType==='historyRedo')){
      e.preventDefault();history(e.inputType==='historyRedo');
    }
  });
  paint();
  schedule(0);
  return {
    refresh:()=>schedule(0),
    get canLeave(){return mayLeave(state());},
    switchView(){
      composing=false;
      if(visible(state()))redraw(currentSelection());
      paint();
      schedule(0);
    },
    destroy(){
      disposed=true;clearTimeout(timer);controller.abort();overlay.destroy();replica.destroy();
    },
  };
}

// The host supplies authenticated requests and optional chat controls. It never
// receives an editor instance, installs input handlers or mutates app.js.
export function mountLive(editor, actions, host) {
  const controls=document.getElementById('live-actions');
  if(actions!==controls)actions.append(controls);
  function button(id,title) {
    const control=controls.querySelector('#live-'+id);
    control.title=title;
    return control;
  }
  const start=button('start','Collaborate on a private Axiom document');
  if(host)start.textContent='Start live';
  const status=button('state','Opening a private live document');
  status.setAttribute('aria-live','polite');
  const jump=button('peer','Show collaborator cursor');
  const link=button('link','Copy the private document link');
  const leave=button('leave','Disconnect from the live document');
  const back=button('back','Show the live document');
  let session, opening = false, peer, transport = host, reservation = 0;
  function report(message,state,title=message) {
    status.textContent=message;
    status.dataset.state=state;
    status.title=title;
    status.setAttribute('aria-label', message+' · '+title);
    leave.disabled=!!session && !session.connection.canLeave;
  }
  function update() {
    const active=!!editor.shown;
    start.hidden=opening || !!session;
    status.hidden=!opening && !session;
    link.hidden=leave.hidden=!session;
    back.hidden=!session || active;
    jump.hidden=!active || !peer;
  }
  function peersChanged(peers) {
    peer=peers.find(p=>p.kind==='agent')??peers[0];
    if(peer && session) {
      const line=session.replica.value.slice(0,peer.head).split('\n').length;
      jump.textContent=peer.name+' · '+line;
      jump.title='Go to '+peer.name+' on line '+line;
    }
    jump.hidden=!editor.shown || !peer;
  }
  jump.onclick=()=>{
    if(!peer)return;
    host?.showCode();
    requestAnimationFrame(()=>{if(peer && editor.shown)editor.reveal(peer.head);});
  };
  link.onclick=async()=>{
    const url=transport.address(session.replica.documentId);
    try {
      await navigator.clipboard.writeText(url);
      link.textContent='Copied';
      setTimeout(()=>link.textContent='Copy link',1800);
    } catch {
      const display=document.createElement('input');
      display.value=url; display.readOnly=true; display.setAttribute('aria-label','Private live link');
      display.onblur=()=>display.remove();
      link.after(display); display.focus(); display.select();
    }
  };
  const call=(action,args)=>transport.call(action,args);
  function switchView() {
    session?.connection.switchView();
    update();
    host?.show(editor.shown,session?.mode,api.info());
  }
  async function join(id, site) {
    if(opening || session)return;
    const ticket=++reservation;
    opening=true; update();
    report('Connecting…','pending','Cancel connection');
    const source=editor.input.value, file=editor.file, generation=editor.generation;
    let replica;
    try {
      if(!id && !editor.shareable)throw userError('Choose nested Axiom code to start sharing.');
      if(site) {
        transport=connect(site,id);
        await transport.ready;
      }
      if(ticket!==reservation)return;
      if(!id){
        if(editor.generation!==generation || editor.input.value!==source || editor.file!==file)
          throw userError('The file changed. Start again to share the new text.');
        const created=await call('open',{source,mode:host?.mode()??editor.mode});
        id=created.documentId;
      }
      if(ticket!==reservation)return;
      if(!/^[\da-f-]{36}$/i.test(id))throw userError('Invalid live document ID.');
      replica=new LiveReplica(id);
      const first=await call('pull',replica.request().args);
      replica.accept(first);
      if(ticket!==reservation){replica.destroy();return;}
      const connection=follow({replica,editor,call,report,peersChanged});
      session={replica,connection,mode:first.mode};
      report('Live','live','Private document · revision '+replica.revision);
      // A late connection must not replace a file chosen in the meantime.
      if(editor.generation===generation)await editor.show(id, replica.value);
      if(!editor.shown)switchView();
    } catch(error) {
      if(!session)replica?.destroy();
      if(ticket!==reservation)return;
      if(!session)transport?.close?.();
      editor.error(messageOf(error));
    } finally {
      if(ticket===reservation){opening=false; update();}
    }
  }
  async function leaveSession(){
    if(!session)return;
    if(!session.connection.canLeave){
      editor.error('Wait for your changes to sync before leaving.');
      session.connection.refresh();
      return;
    }
    const restore=!!editor.shown;
    session.connection.destroy();
    session=peer=undefined;
    transport.close?.();
    transport=host;
    update();
    if(restore)await editor.restore();
    else switchView();
  }
  leave.onclick=leaveSession;
  back.onclick=()=>editor.show(session.replica.documentId,session.replica.value).catch(e=>editor.error(messageOf(e)));
  status.onclick=async()=>{
    if(!session) {
      ++reservation; opening=false;
      transport?.close?.(); update();
    } else {
      if(!host && transport.closed) {
        transport=connect(transport.origin,session.replica.documentId);
        try {await transport.ready;} catch(e){editor.error(messageOf(e));return;}
      }
      session?.connection.refresh();
    }
  };
  start.onclick=()=>host ? join() : askForSite((origin,id)=>join(id,origin));
  const api={
    join, switchView, leave:leaveSession,
    get busy(){return opening || !!session && !session.connection.canLeave;},
    get active(){return opening || !!session;},
    info:()=>editor.shown && session ? 'Live Axiom document '+editor.shown+' · revision '+session.replica.revision+
      '. Use axiom_live_read before editing this document with axiom_live_edit.' : '',
  };
  update();
  host?.ready(api);
  return api;
}

export {LiveReplica, difference} from "./live-replica.mjs";
