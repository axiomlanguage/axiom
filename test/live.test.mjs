import test from 'node:test';
import assert from 'node:assert/strict';
import * as Y from 'yjs';
import {LiveReplica, difference} from '../web/live/live-replica.mjs';
import {target} from '../web/live/connection.mjs';
import {mayEdit, mayLeave, keepPlayground, visible} from '../web/src/live-policy.ts';

test('no local view can send edits or receive a remote cursor',()=>{
  for(const document of ['','one'])for(const shown of ['','one','other'])
    for(const connecting of [true,false])for(const composing of [true,false])for(const pending of [true,false]){
      const state={document,shown,connecting,composing,pending};
      const current=document==='one' && shown==='one' && !connecting;
      assert.equal(visible(state),current);
      assert.equal(mayEdit(state),current && !composing);
      assert.equal(mayLeave(state),!pending && !connecting && !composing);
      assert.equal(keepPlayground(shown),!shown);
    }
});

test('only explicit site addresses can create live documents',()=>{
  const origin='https://example.chatgpt.site',id=crypto.randomUUID();
  assert.deepEqual(target(origin),{origin,id:null});
  assert.deepEqual(target(origin+'/?live='+id+'#live-file.axiom'),{origin,id});
  for(const bad of ['http://example.chatgpt.site',origin+'.invalid',origin+'/?live=',
    origin+'/?bad=1',origin+'/?live='+id+'&live='+id,origin+'/other',origin+'/#play=abc',
    'https://user@example.chatgpt.site','file:///tmp/1','https://chatgpt.site@invalid.test']){
    assert.equal(target(bad),null,bad);
  }
});

test('delayed acknowledgments preserve newer edits, relative selections, unicode and local undo',t=>{
  const server=new Y.Doc(),client=new LiveReplica('one');
  t.after(()=>{client.destroy();server.destroy();});
  const text=server.getText('source');
  const snapshot=revision=>({documentId:'one',revision,state:Buffer.from(Y.encodeStateAsUpdate(server)).toString('base64')});
  text.insert(0,'a 💚 b');
  client.accept(snapshot(1));
  client.edit('a 💙 b');
  const packet=client.request();
  Y.applyUpdate(server,Buffer.from(packet.args.update,'base64'));
  const ack=snapshot(2);
  client.history.stopCapturing();
  client.edit('a 💙 b!');
  const selection=client.selection(2,4);
  client.accept(ack,packet.count);
  assert.equal(client.pending.length,1);
  assert.throws(()=>client.accept({...ack,documentId:'other'},1));
  assert.equal(client.pending.length,1);
  text.insert(0,'new ');
  client.accept(snapshot(3));
  assert.equal(client.value,'new a 💙 b!');
  assert.deepEqual(client.resolve(selection),{anchor:6,head:8});
  client.history.undo();
  assert.equal(client.value,'new a 💙 b');
  assert.deepEqual(difference('a💚b','a💙b'),{start:1,remove:2,insert:'💙'});
});
