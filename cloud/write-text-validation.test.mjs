import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';

// These are the empty-input classes recognized by the original native
// ValidationText.isVisuallyEmpty / UnicodeHygiene.isInvisibleCodepoint.
const emptyNames=[
  ['ASCII whitespace',' \t\r\n '],
  ['Unicode whitespace','\u00a0\u1680\u2003\u2028\u2029\u202f\u205f\u3000'],
  ['zero-width spaces and joiners','\u200b\u200c\u200d'],
  ['direction controls','\u061c\u200e\u200f\u202a\u202e\u2066\u2069'],
  ['control and invisible operators','\u0000\u0001\u007f\u0085\u009f\u180e\u2060\u2064\ufeff'],
  ['language and tag characters','\u{e0001}\u{e0020}\u{e007f}']
];
async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://text.example.invalid/cloud',
    clock:()=>Date.parse('2026-12-04T06:00:00.000Z')});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=app.store.createAccount('text@example.invalid','Synthetic required-text test password');
  const token=app.store.issueToken(account.id).access_token;
  const origin='http://127.0.0.1:'+app.server.address().port;let rpcID=0;
  const rpc=async(name,args)=>{
    const response=await fetch(origin+'/cloud/mcp',{method:'POST',
      headers:{'content-type':'application/json',authorization:'Bearer '+token},
      body:JSON.stringify({jsonrpc:'2.0',id:++rpcID,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const payload=await response.json();assert.equal(payload.jsonrpc,'2.0');
    assert.equal(payload.id,rpcID);assert.equal(payload.error,undefined);
    return payload.result;
  };
  const call=async(name,args={})=>{
    const result=await rpc(name,args);assert.equal(result.isError,false,JSON.stringify(result));
    return JSON.parse(result.content[0].text);
  };
  const snapshot=()=>JSON.stringify({
    entities:app.store.all('SELECT * FROM entities ORDER BY account_id,entity_type,entity_id'),
    changes:app.store.all('SELECT * FROM changes ORDER BY seq'),
    receipts:app.store.all('SELECT * FROM receipts ORDER BY account_id,request_id'),
    audit:app.store.all('SELECT * FROM audit ORDER BY seq'),
    sequences:app.store.all('SELECT * FROM sqlite_sequence ORDER BY name'),
    hlc:{previousPhysical:app.store.previousPhysical,counter:app.store.counter}
  });
  return {store:app.store,account:account.id,rpc,call,snapshot};
}
function rejected(result,field,label){
  assert.equal(result.isError,true,label);
  assert.equal(result.content[0].text,'invalid_argument_'+field,label);
}

test('public MCP rejects visually empty task creation without entity, change, receipt or HLC mutation',async t=>{
  const f=await fixture(t),before=f.snapshot();
  for(const [index,[label,title]] of emptyNames.entries()){
    rejected(await f.rpc('create_task',{title,rich_source:'Must not be written',rich_plain_text:'No document',
      request_id:'invalid-create-'+index}),'title',label);
    assert.equal(f.snapshot(),before,label);
  }
  const valid=await f.call('create_task',{title:'משימה תקינה',request_id:'invalid-create-0'});
  assert.equal(valid.task.title,'משימה תקינה');
});

test('public MCP rejects visually empty title updates and preserves the exact rich document and component state',async t=>{
  const f=await fixture(t);
  const task=(await f.call('create_task',{title:'Original title',notes:'Keep the notes',
    rich_source:'Interactive document',rich_plain_text:'Summary'})).task;
  const document=JSON.parse(task.rich_content);document.snapshot.values={answer:'תשובה',checked:true,count:3};
  const rich=JSON.stringify(document);
  f.store.writeEntity(f.account,'task',task.id,{...task,rich_content:rich});
  const before=f.snapshot();
  for(const [index,[label,title]] of emptyNames.entries()){
    rejected(await f.rpc('update_task',{id:task.id,title,notes:'Must not overwrite',
      clear_rich_content:true,request_id:'invalid-update-'+index}),'title',label);
    assert.equal(f.snapshot(),before,label);
    assert.equal(f.store.entity(f.account,'task',task.id).rich_content,rich,label);
  }
  const args={id:task.id,title:'כותרת תקינה 👩‍💻',request_id:'invalid-update-0'};
  const valid=await f.call('update_task',args);
  assert.equal(valid.task.title,args.title);assert.equal(valid.task.body,'Keep the notes');
  assert.equal(valid.task.rich_content,rich);
  const after=f.snapshot();assert.deepEqual(await f.call('update_task',args),valid);
  assert.equal(f.snapshot(),after);
});

test('public MCP rejects visually empty list names before publishing an unapplyable native list',async t=>{
  const f=await fixture(t),before=f.snapshot();
  for(const [index,[label,name]] of emptyNames.entries()){
    rejected(await f.rpc('create_list',{name,description:'Must not be written',
      request_id:'invalid-list-'+index}),'name',label);
    assert.equal(f.snapshot(),before,label);
  }
  const valid=await f.call('create_list',{name:'רשימה תקינה',request_id:'invalid-list-0'});
  assert.equal(valid.list.name,'רשימה תקינה');
});

test('public MCP preserves visible Hebrew, Arabic, joiners and emoji bytes and permits updates without a title',async t=>{
  const f=await fixture(t);
  const values=['שָׁלוֹם עולם','می\u200cخواهم','كلمة\u200dكلمة','👩\u200d💻','क्\u200dष',
    '🏴\u{e0067}\u{e0062}\u{e0065}\u{e006e}\u{e0067}\u{e007f}','Hello \u200fעברית'];
  for(const title of values){
    const task=(await f.call('create_task',{title,rich_source:'Original content',rich_plain_text:'Summary'})).task;
    assert.equal(task.title,title);
    const rich=task.rich_content,changed=(await f.call('update_task',{id:task.id,title:title+' 2'})).task;
    assert.equal(changed.title,title+' 2');assert.equal(changed.rich_content,rich);
    const list=(await f.call('create_list',{name:title})).list;assert.equal(list.name,title);
    const notes=(await f.call('update_task',{id:task.id,notes:'Updated notes'})).task;
    assert.equal(notes.title,title+' 2');assert.equal(notes.body,'Updated notes');assert.equal(notes.rich_content,rich);
  }
});
