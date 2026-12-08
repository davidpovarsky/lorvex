import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {assertOriginalCreatedEvent} from './script/calendar-created-getter-assertions.mjs';

async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://calendar.example.invalid/cloud',
    clock:()=>Date.parse('2026-12-04T06:00:00.000Z')});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=app.store.createAccount('calendar@example.invalid','Synthetic calendar test password');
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

// Calendar creation follows the existing native entry-point title requirement.
// Empty optional description/location remain valid calendar values.
const badTitles=['   ','\t\n','\u200b\u200f\u2060','\u061c\u202e','\u0000\u0007','\u{e0061}','\u00a0\u3000'];
const date='2026-12-04';
test('calendar rejects visually empty titles before any persisted or HLC change',async t=>{
 const f=await fixture(t);
 for(const [i,title] of badTitles.entries()){
  const before=f.snapshot();
  const result=await f.rpc('create_event',{title,start_date:date,all_day:true,request_id:'empty-event-'+i});
  assert.equal(result.isError,true,'empty calendar title #'+i);
  assert.equal(result.content[0].text,'invalid_argument_title');
  assert.equal(f.snapshot(),before,'no entity/change/receipt/audit/sequence/HLC mutation #'+i);
 }
});
test('rejected event title leaves request ID reusable and accepted replay writes once',async t=>{
 const f=await fixture(t),request_id='title-retry';
 const before=f.snapshot();
 const rejected=await f.rpc('create_event',{title:'\u200b ',start_date:date,all_day:true,request_id});
 assert.equal(rejected.isError,true);
 assert.equal(rejected.content[0].text,'invalid_argument_title');
 assert.equal(f.snapshot(),before);
 const args={title:'פגישה עם נִקּוּד العربية',start_date:date,all_day:true,request_id};
 const accepted=await f.call('create_event',args),after=f.snapshot();
 assert.deepEqual(await f.call('create_event',args),accepted);
 assert.equal(f.snapshot(),after);
 const conflict=await f.rpc('create_event',{...args,title:'Changed visible title'});
 assert.equal(conflict.isError,true);assert.equal(conflict.content[0].text,'idempotency_conflict');
 assert.equal(f.snapshot(),after);
});
test('calendar preserves visible Unicode title and optional text bytes',async t=>{
 const f=await fixture(t);
 const titles=['פגישה עם נִקּוּד','العربية 中文','👩‍💻 תזכורת','Cafe\u0301','\u200fעברית\u200f','  Visible text  ','line one\nline two'];
 for(const [i,title] of titles.entries()){
  const notes=i%2?'\t\n ':'',location=i%2?'\u200b':'';
  const args={title,notes,location,start_date:date,all_day:true,request_id:'visible-event-'+i};
  const event=(await f.call('create_event',args)).event;
  assert.equal(event.title,title);assert.equal(event.description,notes);assert.equal(event.location,location);
  const beforeRead=f.snapshot();
  const saved=(await f.call('get_event',{id:event.id})).event;
  assertOriginalCreatedEvent(saved,event,args,'unicode-'+i);
  assert.equal(f.snapshot(),beforeRead,'Original public getter must not rewrite authored data');
 }
 assert.equal((await f.call('list_events',{from:date,to:date})).events.length,titles.length);
});
