import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';

// Native ListValidation.normalizeOptionalText clears these after hygiene + trim.
// The cloud preserves visible authored bytes; this test scopes only blank values.
const blankDescriptions=[
  ['exact empty',''],
  ['ASCII whitespace',' \t\r\n '],
  ['Unicode whitespace','\u00a0\u1680\u2003\u2028\u2029\u202f\u205f\u3000'],
  ['invisible-only','\u200b\u200c\u200d\u2060\ufeff'],
  ['bidi/control only','\u0000\u000b\u007f\u0085\u061c\u200e\u202e\u2069'],
  ['tag characters only','\u{e0001}\u{e0020}\u{e007f}'],
  ['mixed whitespace and invisibles',' \u200b\n\u200c\u{e0001}\u2066 \u2029']
];
const visibleText=[
  '  שָׁלוֹם\nשורה שנייה\t  ',
  'می\u200cخواهم',
  'كلمة\u200dكلمة',
  '👩\u200d💻',
  'क्\u200dष',
  '🏴\u{e0067}\u{e0062}\u{e0065}\u{e006e}\u{e0067}\u{e007f}',
  'e\u0301\nSecond line',
  'Hello \u200fעברית',
  '\u0301'
];
async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://optional-body.example.invalid/cloud',
    clock:()=>Date.parse('2026-12-04T07:20:00.000Z')});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=app.store.createAccount('optional-body@example.invalid','Synthetic optional body test password');
  const token=app.store.issueToken(account.id).access_token;
  const origin='http://127.0.0.1:'+app.server.address().port;let rpcID=0;
  const rpc=async(name,args)=>{
    const response=await fetch(origin+'/cloud/mcp',{method:'POST',
      headers:{'content-type':'application/json',authorization:'Bearer '+token},
      body:JSON.stringify({jsonrpc:'2.0',id:++rpcID,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const payload=await response.json();
    assert.equal(payload.jsonrpc,'2.0');assert.equal(payload.id,rpcID);assert.equal(payload.error,undefined);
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

test('public MCP clears blank list descriptions using the original native list write convention',async t=>{
  const f=await fixture(t);
  for(const [index,[label,description]] of blankDescriptions.entries()){
    const result=await f.call('create_list',{name:'List '+index,description,request_id:'blank-list-'+index});
    assert.equal(result.list.description,null,label);
    assert.equal(f.store.entity(f.account,'list',result.list.id).description,null,label);
    const change=f.store.get('SELECT payload FROM changes WHERE account_id=? AND entity_type=? AND entity_id=? ORDER BY seq DESC LIMIT 1',
      f.account,'list',result.list.id);
    assert.equal(JSON.parse(change.payload).description,null,label);
  }
  const omitted=await f.call('create_list',{name:'Omitted description'});
  assert.equal(omitted.list.description,null);
});

test('public MCP keeps every visible list-description byte including multiline text, joiners and graphemes',async t=>{
  const f=await fixture(t);
  for(const [index,description] of visibleText.entries()){
    const result=await f.call('create_list',{name:'Visible '+index,description});
    assert.equal(result.list.description,description);
    assert.equal(f.store.entity(f.account,'list',result.list.id).description,description);
    const lists=await f.call('list_lists');
    assert.equal(lists.lists.find(list=>list.id===result.list.id).description,description);
  }
});

test('blank-description normalization keeps receipt replay, conflicts and account isolation intact',async t=>{
  const f=await fixture(t);
  const foreign=f.store.createAccount('other-body@example.invalid','Synthetic other body test password');
  const foreignID='019ad4b2-0000-7000-8000-000000000099';
  f.store.writeEntity(foreign.id,'list',foreignID,{id:foreignID,name:'Foreign list',description:'Foreign text',position:0,created_at:'2026-12-04T07:20:00.000Z',updated_at:'2026-12-04T07:20:00.000Z'});
  const beforeForeign=JSON.stringify(f.store.all('SELECT * FROM entities WHERE account_id=?',foreign.id));
  const args={name:'Local list',description:' \u200b\n',request_id:'normalization-replay'};
  const result=await f.call('create_list',args),after=f.snapshot();
  assert.equal(result.list.description,null);
  assert.deepEqual(await f.call('create_list',args),result);assert.equal(f.snapshot(),after);
  const conflict=await f.rpc('create_list',{...args,description:''});
  assert.equal(conflict.isError,true);assert.equal(conflict.content[0].text,'idempotency_conflict');
  assert.equal(f.snapshot(),after);
  assert.equal(JSON.stringify(f.store.all('SELECT * FROM entities WHERE account_id=?',foreign.id)),beforeForeign);
  assert.equal(f.store.list(f.account,'list').length,1);
});

test('task notes keep exact empty, omitted, invisible-only and visible content semantics without changing rich state',async t=>{
  const f=await fixture(t);
  const task=(await f.call('create_task',{title:'Valid task',notes:'Original notes',
    rich_source:'Original interactive content',rich_plain_text:'Summary'})).task;
  const doc=JSON.parse(task.rich_content);doc.snapshot.values={checked:true,answer:'תשובה'};
  const rich=JSON.stringify(doc);f.store.writeEntity(f.account,'task',task.id,{...task,rich_content:rich});
  const titleOnly=(await f.call('update_task',{id:task.id,title:'Changed title'})).task;
  assert.equal(titleOnly.body,'Original notes');assert.equal(titleOnly.rich_content,rich);
  for(const notes of ['', '\u200b\u200c\u200d\u2028', '\u0000\u000b\u000c\u007f\u0085\u2028\u2029\u{e0001}\u{e007f}', ...visibleText]){
    const created=(await f.call('create_task',{title:'Another valid task',notes})).task;
    assert.equal(created.body,notes);
    const updated=(await f.call('update_task',{id:task.id,notes})).task;
    assert.equal(updated.body,notes);assert.equal(updated.rich_content,rich);
    const stored=f.store.entity(f.account,'task',task.id);
    assert.equal(stored.body,notes);assert.equal(stored.rich_content,rich);
    const omitted=(await f.call('update_task',{id:task.id,title:'Changed again'})).task;
    assert.equal(omitted.body,notes);assert.equal(omitted.rich_content,rich);
  }
});

const invalidNotes=[
  ['ASCII whitespace',' \t\r\n '],
  ['native-preserved Unicode whitespace','\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u202f\u205f\u3000'],
  ['whitespace with removed codepoints','\u0000\u0085\u200b \u200c\n\u2028\u2029\u{e007f}']
];
function rejected(result,field,label){
  assert.equal(result.isError,true,label);
  assert.equal(result.content[0].text,'invalid_argument_'+field,label);
}

test('public MCP rejects native-unapplyable new task notes without publishing rows, receipts or advancing HLC',async t=>{
  const f=await fixture(t),before=f.snapshot();
  for(const [index,[label,notes]] of invalidNotes.entries()){
    rejected(await f.rpc('create_task',{title:'Valid title',notes,
      rich_source:'Must not be written',rich_plain_text:'No document',request_id:'invalid-notes-create-'+index}),
      'notes',label);
    assert.equal(f.snapshot(),before,label);
  }
  const args={title:'Valid title',notes:'',request_id:'invalid-notes-create-0'};
  const valid=await f.call('create_task',args);assert.equal(valid.task.body,'');
  const after=f.snapshot();assert.deepEqual(await f.call('create_task',args),valid);assert.equal(f.snapshot(),after);
});

test('public MCP rejects native-unapplyable note updates before rich-state changes and permits request retry',async t=>{
  const f=await fixture(t);
  const task=(await f.call('create_task',{title:'Original task',notes:'Original notes',
    rich_source:'Original interactive content',rich_plain_text:'Summary'})).task;
  const document=JSON.parse(task.rich_content);document.snapshot.values={answer:'תשובה',count:3,checked:true};
  const rich=JSON.stringify(document);f.store.writeEntity(f.account,'task',task.id,{...task,rich_content:rich});
  const before=f.snapshot();
  for(const [index,[label,notes]] of invalidNotes.entries()){
    rejected(await f.rpc('update_task',{id:task.id,notes,title:'Must not replace',clear_rich_content:true,
      request_id:'invalid-notes-update-'+index}),'notes',label);
    assert.equal(f.snapshot(),before,label);
    assert.equal(f.store.entity(f.account,'task',task.id).rich_content,rich,label);
  }
  const args={id:task.id,notes:'',request_id:'invalid-notes-update-0'};
  const valid=await f.call('update_task',args);
  assert.equal(valid.task.body,'');assert.equal(valid.task.title,'Original task');assert.equal(valid.task.rich_content,rich);
  const after=f.snapshot();assert.deepEqual(await f.call('update_task',args),valid);assert.equal(f.snapshot(),after);
});
