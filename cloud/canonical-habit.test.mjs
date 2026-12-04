import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync,copyFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {CloudStore,SCHEMA_VERSION} from './store.mjs';
import {executeCanonicalHabitCommand,executeCanonicalTransition} from './canonical.mjs';
import {invokeCloudTool} from './tools.mjs';
import {requestFingerprint} from './request-fingerprint.mjs';

// Authored wire fixtures test the shared transport only. They do not execute or
// reproduce the original Swift habit command, which has a separate pending gate.
const now='2026-12-04T12:00:00.000Z',clock=Date.parse(now),day='2026-12-04';
const id='01966a3f-7c8b-7d4e-8f3a-000000000001';
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens','entities','changes','receipts','audit','sqlite_sequence'];
const version=n=>String(clock+n)+'_0000_1111111111111111';
const validateDate=value=>assert.equal(value,day);
const decode=result=>JSON.parse(result.content[0].text);
const legacyRoot=process.env.LORVEX_HABIT_LEGACY_CLOUD;
const legacy=legacyRoot?await import(pathToFileURL(join(legacyRoot,'tools.mjs')).href):null;
const legacyCanonical=legacyRoot?await import(pathToFileURL(join(legacyRoot,'canonical.mjs')).href):null;
function state(store){return {rows:Object.fromEntries(tables.map(t=>[t,store.all('SELECT * FROM '+t+' ORDER BY rowid')])),previousPhysical:store.previousPhysical,counter:store.counter};}
function fixture(t,{file=false}={}){
 const directory=file?mkdtempSync(join(tmpdir(),'lorvex-habit-transport-')):null;
 const database=directory?join(directory,'store.sqlite'):':memory:';
 const store=new CloudStore(database);store.clock=()=>clock;
 const connections=[store];t.after(()=>{for(const s of connections)s.close();if(directory)rmSync(directory,{recursive:true,force:true});});
 const account=store.createAccount('habit-transport@example.invalid','Synthetic transport fixture password');
 store.writeEntity(account.id,'habit',id,{id,name:'הרגל محفوظ 😀',icon:'💧',color:null,cue:'Keep cue',frequency_type:'daily',weekdays:[],per_period_target:1,day_of_month:null,target_count:3,milestone_target:null,archived:false,position:0,created_at:now,updated_at:now});
 store.writeEntity(account.id,'habit_completion',id+':'+day,{habit_id:id,completed_date:day,value:2,note:'Keep authored note',created_at:now,updated_at:now});
 const open=()=>{const s=new CloudStore(database);s.clock=()=>clock;connections.push(s);return s;};
 return {store,account:account.id,open,directory,database};
}
function wireResult(store,account,{operation='upsert',value=3,n=100,idOverride=id,date=day}={}){
 const row=store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',account,'habit_completion',id+':'+day);
 const old=JSON.parse(row.payload),payload=operation==='delete'?old:{...old,value,version:version(n)};
 return {command_contract:'habit_completion_v1',result:{habit_id:idOverride,date},changed:true,
  envelopes:[{...store.wire(row),operation,version:version(n),payload:JSON.stringify(payload),device_id:'habit-protocol-fixture',payload_schema_version:SCHEMA_VERSION}]};
}
const call=(f,action,args,execute,extra={})=>executeCanonicalHabitCommand(f.store,f.account,action,{id,date:day,...args},{execute,validateDate,...extra});

test('habit bridge sends full account input and captures the exact raw catalog in one commit',async t=>{
 const f=fixture(t),foreign=f.store.createAccount('habit-foreign@example.invalid','Synthetic foreign fixture password');
 const task=decode(invokeCloudTool(f.store,f.account,'create_task',{title:'Keep unrelated rich task',rich_source:'Original content',rich_plain_text:'טקסט'})).task;
 const protectedRow=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',f.account,'task',task.id);
 f.store.writeEntity(foreign.id,'habit',id,{...f.store.entity(f.account,'habit',id),name:'Foreign private catalog'});
 const foreignRows=f.store.all('SELECT * FROM entities WHERE account_id=?',foreign.id),before=f.store.changes(f.account,0).cursor;
 let calls=0;
 const answer=await call(f,'complete_habit',{request_id:'habit-protocol-commit'},async input=>{
  calls++;assert.equal(input.command_contract,'habit_completion_v1');assert.equal(input.snapshot_scope,undefined);assert.equal(input.observed_versions,undefined);
  assert.deepEqual(input.arguments,{id,date:day});assert.equal(input.envelopes.length,3);assert.ok(input.envelopes.some(e=>e.entity_id===task.id));
  assert.ok(!JSON.stringify(input).includes('Foreign private catalog'));return wireResult(f.store,f.account);
 });
 assert.equal(calls,1);assert.deepEqual(answer,{content:[{type:'text',text:JSON.stringify({habits:f.store.list(f.account,'habit')})}],isError:false});
 assert.equal(f.store.entity(f.account,'habit_completion',id+':'+day).value,3);
 assert.equal(f.store.entity(f.account,'habit_completion',id+':'+day).note,'Keep authored note');
 assert.deepEqual(f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',f.account,'task',task.id),protectedRow);
 assert.deepEqual(f.store.all('SELECT * FROM entities WHERE account_id=?',foreign.id),foreignRows);
 assert.equal(f.store.changes(f.account,before).envelopes.length,1);
 const saved=JSON.parse(f.store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',f.account,'habit-protocol-commit').response);
 assert.equal(saved.request_fingerprint,requestFingerprint('complete_habit',{id,date:day}));assert.deepEqual(saved.mcp_response,answer);
 assert.equal(f.store.get('SELECT entity_id FROM audit WHERE account_id=? ORDER BY seq DESC LIMIT 1',f.account).entity_id,id+':'+day);
});

test('whole-day deletion preserves the native fixture full prior payload and older payload version',async t=>{
 const f=fixture(t),old=f.store.entity(f.account,'habit_completion',id+':'+day),output=wireResult(f.store,f.account,{operation:'delete'});
 await call(f,'uncomplete_habit',{request_id:'habit-full-delete'},async()=>output);
 const stored=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',f.account,'habit_completion',id+':'+day);
 assert.equal(stored.operation,'delete');assert.equal(stored.payload,output.envelopes[0].payload);assert.equal(JSON.parse(stored.payload).note,old.note);assert.ok(JSON.parse(stored.payload).version<stored.version);
});

test('native no-op fixture adds only original audit and receipt, then replays the first catalog',async t=>{
 const f=fixture(t),rows=f.store.all('SELECT * FROM entities WHERE account_id=?',f.account),cursor=f.store.changes(f.account,0).cursor;
 const answer=await call(f,'complete_habit',{request_id:'habit-noop-replay'},async()=>({command_contract:'habit_completion_v1',result:{habit_id:id,date:day},changed:false,envelopes:[]}));
 assert.deepEqual(f.store.all('SELECT * FROM entities WHERE account_id=?',f.account),rows);assert.equal(f.store.changes(f.account,0).cursor,cursor);
 f.store.writeEntity(f.account,'habit',id,{...f.store.entity(f.account,'habit',id),name:'Later name'});
 const before=state(f.store),again=await call(f,'complete_habit',{request_id:'habit-noop-replay'},()=>{throw Error('must not execute');});
 assert.deepEqual(again,answer);assert.deepEqual(state(f.store),before);assert.notEqual(decode(again).habits[0].name,'Later name');
});

test('old actual habit receipt replays after deletion without date callback or available helper',{skip:!legacy},async t=>{
 const f=fixture(t),args={id,date:day,request_id:'habit-old-reader'};
 const original=await legacy.invokeCloudTool(f.store,f.account,'complete_habit',args);
 f.store.writeEntity(f.account,'habit',id,{},'delete');const before=state(f.store);
 const again=await executeCanonicalHabitCommand(f.store,f.account,'complete_habit',args,{execute:()=>{throw Error('must not execute');}});
 assert.deepEqual(again,original);assert.deepEqual(state(f.store),before);
});

test('the original public reader can replay a newly committed habit receipt',{skip:!legacy},async t=>{
 const f=fixture(t),args={id,date:day,request_id:'habit-new-reader'};
 const answer=await call(f,'complete_habit',args,async()=>wireResult(f.store,f.account));
 f.store.writeEntity(f.account,'habit',id,{},'delete');const before=state(f.store);
 assert.deepEqual(await legacy.invokeCloudTool(f.store,f.account,'complete_habit',args),answer);assert.deepEqual(state(f.store),before);
});

test('legacy reconciliation and fingerprint conflicts precede helper and current target errors',async t=>{
 const f=fixture(t);f.store.writeEntity(f.account,'habit',id,{},'delete');
 const cases=[['missing-fingerprint',{},'idempotency_reconciliation_required'],['wrong-tool',{request_fingerprint:requestFingerprint('complete_habit',{id,date:day}),mcp_tool:'uncomplete_habit',mcp_response:{}},'idempotency_conflict']];
 for(const [key,response,error] of cases){f.store.run('INSERT INTO receipts(account_id,request_id,response,created) VALUES(?,?,?,?)',f.account,key,JSON.stringify(response),clock);const before=state(f.store);await assert.rejects(call(f,'complete_habit',{request_id:key},()=>{throw Error('must not execute');}),new RegExp(error));assert.deepEqual(state(f.store),before);}
});

test('wrong or absent command acknowledgement, identity, date and unsolicited scope are atomic refusals',async t=>{
 const f=fixture(t),mutations=[x=>delete x.command_contract,x=>x.command_contract='future',x=>x.result.habit_id='other',x=>x.result.date='2026-12-05',x=>x.snapshot_scope='independent_tasks_for_habits_v1',x=>x.changed='true',x=>x.envelopes.push(structuredClone(x.envelopes[0]))];
 for(const [index,mutate] of mutations.entries()){
  const before=state(f.store),output=wireResult(f.store,f.account);mutate(output);
  await assert.rejects(call(f,'complete_habit',{request_id:'habit-refusal-'+index},async()=>output),/canonical_(command_protocol_mismatch|snapshot_protocol_mismatch)|invalid_canonical_(response|envelope)/);assert.deepEqual(state(f.store),before);
 }
});

test('receipt insertion failure rolls every received entity and audit back',async t=>{
 const f=fixture(t),before=state(f.store);
 f.store.run("CREATE TRIGGER habit_receipt_failure BEFORE INSERT ON receipts BEGIN SELECT RAISE(ABORT, 'synthetic receipt failure'); END");
 await assert.rejects(call(f,'complete_habit',{request_id:'habit-receipt-abort'},async()=>wireResult(f.store,f.account)),/synthetic receipt failure/);assert.deepEqual(state(f.store),before);
});

test('a stale emitted winner rolls back an earlier otherwise valid emitted row',async t=>{
 const f=fixture(t),before=state(f.store),output=wireResult(f.store,f.account);
 const current=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',f.account,'habit',id);
 output.envelopes.push({...f.store.wire(current),payload:JSON.stringify({...JSON.parse(current.payload),name:'Same-clock conflict'})});
 await assert.rejects(call(f,'complete_habit',{request_id:'habit-stale-output'},async()=>output),/canonical_result_stale/);assert.deepEqual(state(f.store),before);
});

test('same request on two actual SQLite connections commits one fixture and returns one cached response',async t=>{
 const f=fixture(t,{file:true}),second=f.open(),before=f.store.changes(f.account,0).cursor;
 let release,calls=0;const barrier=new Promise(resolve=>{release=resolve;});
 const execute=async()=>{if(++calls===2)release();await barrier;return wireResult(f.store,f.account);};
 const args={id,date:day,request_id:'habit-two-connections'};
 const [a,b]=await Promise.all([executeCanonicalHabitCommand(f.store,f.account,'complete_habit',args,{execute,validateDate}),executeCanonicalHabitCommand(second,f.account,'complete_habit',args,{execute,validateDate})]);
 assert.equal(calls,2);assert.deepEqual(a,b);assert.equal(f.store.changes(f.account,before).envelopes.length,1);assert.equal(f.store.get('SELECT count(*) AS n FROM receipts WHERE account_id=?',f.account).n,1);
 assert.equal(f.store.get('SELECT count(*) AS n FROM audit WHERE account_id=? AND action=?',f.account,'complete_habit').n,1);
});

test('account checkpoint retries a fresh full snapshot and keeps an intervening accepted row',async t=>{
 const f=fixture(t,{file:true}),second=f.open();let calls=0;
 await call(f,'complete_habit',{request_id:'habit-checkpoint-retry'},async input=>{
  calls++;assert.equal(input.snapshot_scope,undefined);
  if(calls===1){second.receive(f.account,wireResult(second,f.account,{value:2,n:10}).envelopes[0]);return wireResult(f.store,f.account,{value:2,n:20});}
  assert.equal(JSON.parse(input.envelopes.find(e=>e.entity_type==='habit_completion').payload).value,2);return wireResult(f.store,f.account,{value:3,n:30});
 });
 assert.equal(calls,2);assert.equal(f.store.entity(f.account,'habit_completion',id+':'+day).value,3);
 assert.equal(f.store.all('SELECT * FROM changes WHERE account_id=? AND version=?',f.account,version(10)).length,1);
});

test('three checkpoint conflicts retain intervening changes without a habit receipt',async t=>{
 const f=fixture(t);let calls=0;
 await assert.rejects(call(f,'complete_habit',{request_id:'habit-bounded-retry'},async()=>{
  calls++;f.store.writeEntity(f.account,'habit',id,{...f.store.entity(f.account,'habit',id),name:'Concurrent '+calls});return wireResult(f.store,f.account,{n:100+calls});
 }),/canonical_snapshot_changed_retry/);
 assert.equal(calls,3);assert.equal(f.store.entity(f.account,'habit',id).name,'Concurrent 3');assert.equal(f.store.entity(f.account,'habit_completion',id+':'+day).value,2);
 assert.equal(f.store.get('SELECT count(*) AS n FROM receipts WHERE account_id=?',f.account).n,0);
});

test('factoring preserves original task response and serialized receipt bytes',{skip:!legacyCanonical},async t=>{
 const f=fixture(t,{file:true}),created=decode(invokeCloudTool(f.store,f.account,'create_task',{title:'Task compatibility',rich_source:'Keep original',rich_plain_text:'טקסט'})).task;
 const clonePath=join(f.directory,'original.sqlite');f.store.db.exec('PRAGMA wal_checkpoint(TRUNCATE)');copyFileSync(f.database,clonePath);
 const original=new CloudStore(clonePath);original.clock=()=>clock;t.after(()=>original.close());
 const execute=async input=>{
  const row=input.envelopes.find(e=>e.entity_type==='task'&&e.entity_id===created.id),v=version(500),task={...JSON.parse(row.payload),status:'completed',completed_at:now,lifecycle_version:v,version:v};
  return {envelopes:[{...row,version:v,payload:JSON.stringify(task),device_id:input.device_id}],result:{task},changed:true};
 };
 const args={id:created.id,request_id:'unchanged-task-receipt'};
 const old=await legacyCanonical.executeCanonicalTransition(original,f.account,'complete_task',args,{execute});
 const current=await executeCanonicalTransition(f.store,f.account,'complete_task',args,{execute});
 assert.deepEqual(current,old);
 assert.equal(f.store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',f.account,args.request_id).response,original.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',f.account,args.request_id).response);
});
