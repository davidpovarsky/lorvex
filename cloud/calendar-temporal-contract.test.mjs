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

function rejected(result,code,label){
  assert.equal(result.isError,true,label);
  assert.equal(result.content[0].text,code,label);
}
const date='2026-12-04';
const invalidTiming=[
  ['implicit timed event without start',{},'missing_start_time'],
  ['explicit timed event without start',{all_day:false},'missing_start_time'],
  ['end-only timed event',{end_time:'11:00'},'missing_start_time'],
  ['backward same-day clocks',{start_time:'10:00',end_time:'09:00'},'invalid_time_range'],
  ['explicit same-day backward clocks',{start_time:'10:00',end_date:date,end_time:'09:00'},'invalid_time_range'],
  ['multi-day event without end clock',{start_time:'10:00',end_date:'2026-12-05'},'missing_end_time'],
  ['backward dates',{start_time:'10:00',end_date:'2026-12-03',end_time:'12:00'},'invalid_date_range'],
  ['invalid minute',{start_time:'10:60'},'invalid_time'],
  ['non-padded clock',{start_time:'9:00'},'invalid_time'],
  ['impossible date',{start_date:'2026-02-30',start_time:'10:00'},'invalid_date']
];

test('public MCP refuses native-invalid calendar timing without entity/change/receipt/audit/clock writes',async t=>{
  const f=await fixture(t);
  for(const [index,[label,timing,code]] of invalidTiming.entries()){
    const before=f.snapshot();
    rejected(await f.rpc('create_event',{title:'אסור לשמור',start_date:date,...timing,
      notes:'Must not persist',request_id:'invalid-calendar-'+index}),code,label);
    assert.equal(f.snapshot(),before,label);
  }
});

test('rejected calendar request IDs stay reusable and successful retries write exactly once',async t=>{
  const f=await fixture(t),request_id='calendar-correct-and-retry';
  const before=f.snapshot();
  rejected(await f.rpc('create_event',{title:'פגישה',start_date:date,start_time:'10:00',
    end_time:'09:00',request_id}),'invalid_time_range','initial invalid span');
  assert.equal(f.snapshot(),before);
  const args={title:'פגישה',start_date:date,start_time:'10:00',end_time:'11:00',request_id};
  const saved=await f.call('create_event',args),after=f.snapshot();
  assert.equal(saved.event.title,args.title);
  assert.deepEqual(await f.call('create_event',args),saved);
  assert.equal(f.snapshot(),after);
  rejected(await f.rpc('create_event',{...args,end_time:'12:00'}),'idempotency_conflict','different retry');
  assert.equal(f.snapshot(),after);
});

test('all-day input follows original native MCP normalization and never publishes clocks',async t=>{
  const f=await fixture(t);
  for(const [index,times] of [{},{start_time:'10:00'},{end_time:'11:00'},
    {start_time:'10:00',end_time:'09:00'}].entries()){
    const args={title:'יום מלא עברית العربية',start_date:date,all_day:true,...times,
      request_id:'all-day-'+index};
    const event=(await f.call('create_event',args)).event;
    assert.equal(event.all_day,true);
    assert.equal(event.start_time,null);
    assert.equal(event.end_time,null);
    const beforeRead=f.snapshot();
    const saved=(await f.call('get_event',{id:event.id})).event;
    assertOriginalCreatedEvent(saved,event,args,'all-day-'+index);
    assert.equal(f.snapshot(),beforeRead,'Original public getter must not rewrite authored data');
    assert.deepEqual((await f.call('create_event',args)).event,event);
  }
});

test('public MCP preserves every valid native timing form, equal endpoints and overnight spans',async t=>{
  const f=await fixture(t);
  const valid=[
    {all_day:true},
    {all_day:true,end_date:'2026-12-06'},
    {start_time:'00:00'},
    {start_time:'23:59'},
    {start_time:'10:00',end_time:'10:00'},
    {start_time:'10:00',end_time:'11:00',end_date:date},
    {start_time:'23:30',end_date:'2026-12-05',end_time:'00:15'},
    {start_time:'10:00',end_date:'2026-12-06',end_time:'09:00'}
  ];
  for(const [index,timing] of valid.entries()){
    const args={title:'תזכורת 👩‍💻 العربية',notes:'שורות\n保留原文',location:'ירושלים',
      start_date:date,...timing,request_id:'valid-calendar-'+index};
    const event=(await f.call('create_event',args)).event;
    assert.equal(event.title,args.title);assert.equal(event.description,args.notes);
    assert.equal(event.location,args.location);assert.equal(event.all_day,timing.all_day??false);
    assert.equal(event.start_date,date);assert.equal(event.end_date,timing.end_date??date);
    assert.equal(event.start_time,timing.start_time??null);assert.equal(event.end_time,timing.end_time??null);
    const beforeRead=f.snapshot();
    const saved=(await f.call('get_event',{id:event.id})).event;
    assertOriginalCreatedEvent(saved,event,args,'timing-'+index);
    assert.equal(f.snapshot(),beforeRead,'Original public getter must not rewrite authored data');
  }
  assert.equal((await f.call('list_events',{from:date,to:'2026-12-06'})).events.length,valid.length);
});
