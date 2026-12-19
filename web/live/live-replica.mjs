import * as Y from 'yjs';

function encode(bytes) {
  let binary='';
  for(let i=0;i<bytes.length;i+=8192)binary+=String.fromCharCode(...bytes.subarray(i,i+8192));
  return btoa(binary);
}
const decode=data=>Uint8Array.from(atob(data),char=>char.charCodeAt(0));
const local=Symbol('typed');
const splitPair=(s,n)=>n>0 && n<s.length && /[\uD800-\uDBFF]/.test(s[n-1]) && /[\uDC00-\uDFFF]/.test(s[n]);

// Axiom uses a textarea. Preserve unrelated Yjs items around the change,
// including the untouched half of a paragraph edited in a second window.
export function difference(before,after) {
  const length=Math.min(before.length,after.length);
  let start=0,end=0;
  while(start<length && before[start]===after[start])start++;
  if(splitPair(before,start)||splitPair(after,start))start--;
  while(end<length-start && before[before.length-1-end]===after[after.length-1-end])end++;
  if(splitPair(before,before.length-end)||splitPair(after,after.length-end))end--;
  return {start,remove:before.length-start-end,insert:after.slice(start,after.length-end)};
}

export class LiveReplica {
  doc=new Y.Doc();
  text=this.doc.getText('source');
  pending=[];
  peers=[];
  revision=0;
  clientId=crypto.randomUUID();
  constructor(documentId){
    this.documentId=documentId;
    this.history=new Y.UndoManager(this.text,{trackedOrigins:new Set([local])});
    this.doc.on('update',(update,origin)=>{
      if(origin===local || origin===this.history)this.pending.push(update);
    });
  }
  get value(){return this.text.toString();}
  edit(value){
    if(value===this.value)return;
    const {start,remove,insert}=difference(this.value,value);
    this.doc.transact(()=>{
      if(remove)this.text.delete(start,remove);
      if(insert)this.text.insert(start,insert);
    },local);
  }
  position(offset,assoc=0){
    const pos=Y.createRelativePositionFromTypeIndex(this.text,offset,assoc);
    return encode(Y.encodeRelativePosition(pos));
  }
  index(data){
    const pos=Y.decodeRelativePosition(decode(data));
    const point=Y.createAbsolutePositionFromRelativePosition(pos,this.doc,false);
    return point?.type===this.text?point.index:null;
  }
  selection(anchor,head){
    return {anchor:this.position(anchor,anchor>head?-1:0),head:this.position(head,head>anchor?-1:0)};
  }
  resolve(selection){
    const anchor=this.index(selection.anchor),head=this.index(selection.head);
    return anchor==null||head==null?null:{anchor,head};
  }
  visiblePeers(){
    return this.peers.flatMap(peer=>{
      const point=this.resolve(peer);
      return point?[{...peer,...point}]:[];
    });
  }
  // Only one request is in flight. New local edits may arrive before it returns.
  request(cursor){
    const count=this.pending.length;
    const args={documentId:this.documentId,clientId:this.clientId,revision:this.revision};
    if(count)args.update=encode(Y.mergeUpdates(this.pending));
    if(cursor!==undefined)args.cursor=cursor;
    return {count,args,action:count||cursor!==undefined?'sync':'pull'};
  }
  accept(reply,count=0){
    if(reply.documentId!==this.documentId||!Number.isSafeInteger(reply.revision)||
       reply.revision<this.revision||(!reply.state && (this.revision!==reply.revision || count || !this.revision))) {
      throw Error('Cannot verify this live update.');
    }
    if(reply.state)Y.applyUpdate(this.doc,decode(reply.state));
    this.pending.splice(0,count);
    this.revision=reply.revision;
    this.peers=reply.peers??[];
  }
  destroy(){this.history.destroy();this.doc.destroy();}
}
