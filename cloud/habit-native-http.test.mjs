import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {createCloudServer} from './server.mjs';

const instant=new Date().toISOString(),clock=Date.parse(instant),day='2026-12-04';
const defaultId='01966a3f-7c8b-7d4e-8f3a-000000000001';
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens','entities','changes','receipts','audit','sqlite_sequence'];
const originalHelper=process.env.LORVEX_HABIT_OLD_NATIVE_EXECUTABLE;
const evidence=process.env.LORVEX_HABIT_EVIDENCE;
const legacyRoot=process.env.LORVEX_HABIT_LEGACY_CLOUD;
const legacy=legacyRoot?await import(pathToFileURL(join(legacyRoot,'tools.mjs')).href):null;
const digest=bytes=>createHash('sha256').update(bytes).digest('hex');

async function fixture(t,{seed=true}={}){
 const previous=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
 delete process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
 t.after(()=>{if(previous===undefined)delete process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;else process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=previous;});
 const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://habit-native.example.invalid/cloud',clock:()=>clock});
 await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));t.after(()=>app.close());
 const account=email=>{const a=app.store.createAccount(email,'Synthetic habit HTTP fixture password');return {id:a.id,token:app.store.issueToken(a.id).access_token};};
 const owner=account('habit-owner@example.invalid'),foreign=account('habit-other@example.invalid');
 let request=0;
 const rpc=async(name,args,acting=owner)=>{
  const id=++request,response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
   method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
   body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
  assert.equal(response.status,200);const body=await response.json();assert.equal(body.id,id);assert.equal(body.error,undefined);return body.result;
 };
 const call=async(name,args,acting=owner)=>{const r=await rpc(name,args,acting);assert.equal(r.isError,false,JSON.stringify(r));return JSON.parse(r.content[0].text);};
 const snapshot=()=>({rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
  previousPhysical:app.store.previousPhysical,counter:app.store.counter,totalChanges:app.store.get('SELECT total_changes() AS n').n});
 const seedHabit=(id=defaultId,acting=owner)=>{
  app.store.writeEntity(acting.id,'habit',id,{id,name:'הרגל محفوظ 😀',icon:'💧',color:null,cue:'Keep cue',frequency_type:'daily',weekdays:[],
   per_period_target:1,day_of_month:null,target_count:3,milestone_target:null,archived:false,position:0,created_at:instant,updated_at:instant});
  app.store.writeEntity(acting.id,'habit_completion',id+':'+day,{habit_id:id,completed_date:day,value:2,note:'Preserve original note',created_at:instant,updated_at:instant});
 };
 if(seed){seedHabit();seedHabit(defaultId,foreign);}
 const reject=async(name,args,error,acting=owner)=>{
  const before=snapshot(),result=await rpc(name,args,acting);
  assert.equal(result.isError,true);assert.equal(result.content[0].text,error);assert.deepEqual(snapshot(),before);
  return result;
 };
 return {app,store:app.store,owner,foreign,rpc,call,snapshot,seedHabit,reject};
}

test('HTTP habit writes without the original command helper fail before any persistent or clock mutation',async t=>{
 const f=await fixture(t);
 await f.call('create_task',{title:'Keep rich state',rich_source:'Original rich document',rich_plain_text:'שמור محفوظ 😀'});
 for(const name of ['complete_habit','uncomplete_habit'])
  await f.reject(name,{id:defaultId,date:day,request_id:'unavailable-'+name},'canonical_core_required');
 assert.equal(f.store.entity(f.owner.id,'habit_completion',defaultId+':'+day).value,2);
 assert.equal(f.store.entity(f.owner.id,'habit_completion',defaultId+':'+day).note,'Preserve original note');
});

test('HTTP keeps schema, current target and original civil-date error precedence, without consuming request IDs',async t=>{
 const f=await fixture(t),cases=[
  [{date:day},'missing_required_id'],[{id:defaultId},'missing_required_date'],
  [{id:defaultId,date:4},'invalid_argument_date'],[{id:defaultId,date:day,extra:true},'unknown_argument_extra'],
  [{id:'missing-habit',date:'2026-02-31'},'habit_not_found'],
  [{id:defaultId,date:'2026-02-31'},'invalid_date'],[{id:defaultId,date:'0000-01-01'},'invalid_date']
 ];
 for(const [args,error] of cases)await f.reject('complete_habit',{...args,request_id:'same-unconsumed-key'},error);
 await f.reject('complete_habit',{id:defaultId,date:day,request_id:'same-unconsumed-key'},'canonical_core_required');
 const foreignOnly='01966a3f-7c8b-7d4e-8f3a-000000000002';f.seedHabit(foreignOnly,f.foreign);
 await f.reject('uncomplete_habit',{id:foreignOnly,date:day,request_id:'foreign-only'},'habit_not_found');
});

test('HTTP replays actual pre-upgrade receipts after target deletion while the helper is absent',{skip:!legacy},async t=>{
 const f=await fixture(t);
 for(const action of ['complete_habit','uncomplete_habit']){
  const args={id:defaultId,date:day,request_id:'pre-upgrade-'+action};
  const original=await legacy.invokeCloudTool(f.store,f.owner.id,action,args);
  if(action==='complete_habit'){
   const row=f.store.entity(f.owner.id,'habit_completion',defaultId+':'+day);
   assert.equal(row.value,1);assert.equal(row.note,null);
   console.log('HABIT_LEGACY_OBSERVATION '+JSON.stringify({action,prior_value:2,stored_value:row.value,prior_note_preserved:false}));
  }
  f.store.writeEntity(f.owner.id,'habit',defaultId,{},'delete');
  const before=f.snapshot();assert.deepEqual(await f.rpc(action,args),original);assert.deepEqual(f.snapshot(),before);
  if(action==='complete_habit')f.seedHabit();
 }
});

test('HTTP legacy conflicts remain account scoped and do not fall through to an unkeyed write',{skip:!legacy},async t=>{
 const f=await fixture(t),args={id:defaultId,date:day,request_id:'legacy-key'};
 await legacy.invokeCloudTool(f.store,f.owner.id,'complete_habit',args);
 await f.reject('uncomplete_habit',args,'idempotency_conflict');
 await f.reject('complete_habit',{...args,date:'2026-12-05'},'idempotency_conflict');
 await f.reject('complete_habit',args,'canonical_core_required',f.foreign);
 f.store.run('INSERT INTO receipts(account_id,request_id,response,created) VALUES(?,?,?,?)',f.owner.id,'old-unreconciled','{}',clock);
 await f.reject('complete_habit',{id:defaultId,date:day,request_id:'old-unreconciled'},'idempotency_reconciliation_required');
});

test('HTTP requires the original write scope before attempting the native habit command',async t=>{
 const f=await fixture(t);
 const readOnly={id:f.owner.id,token:f.store.issueToken(f.owner.id,'synthetic-read-client','lorvex.read').access_token};
 const before=f.snapshot(),result=await f.rpc('complete_habit',{id:defaultId,date:day},readOnly);
 assert.equal(result.isError,true);assert.ok(result._meta['mcp/www_authenticate'][0].includes('insufficient_scope'));
 assert.deepEqual(f.snapshot(),before);
 assert.equal((await f.call('list_habits',{},readOnly)).habits.length,1);
 assert.deepEqual(f.snapshot(),before);
});

test('an unchanged original task helper accepts the account but refuses both new habit commands without fallback',{skip:!originalHelper},async t=>{
 const f=await fixture(t,{seed:false}),helperSha=digest(readFileSync(originalHelper));
 assert.equal(helperSha,'348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8');
 const {task}=await f.call('create_task',{title:'Original task helper control'});
 f.seedHabit(task.id); // Same ID in two original entity kinds, still separate account state.
 process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=originalHelper;
 const control=await f.call('start_task',{id:task.id,request_id:'old-helper-task-control'});
 assert.equal(control.task.id,task.id);assert.equal(control.task.status,'in_progress');
 const results=[];
 for(const action of ['complete_habit','uncomplete_habit']){
  const before=f.snapshot(),result=await f.reject(action,{id:task.id,date:day,request_id:'old-helper-'+action},'canonical_transition_rejected');
  const after=f.snapshot();results.push({action,error:result.content[0].text,beforeSha256:digest(JSON.stringify(before)),afterSha256:digest(JSON.stringify(after))});
 }
 assert.equal(f.store.entity(f.owner.id,'habit_completion',task.id+':'+day).value,2);
 assert.equal(f.store.entity(f.owner.id,'habit_completion',task.id+':'+day).note,'Preserve original note');
 const receipt={helperSha256:helperSha,taskControl:'PASS',habitSuccessProven:false,results};
 if(evidence)writeFileSync(join(evidence,'old-helper-http-refusal.json'),JSON.stringify(receipt,null,2)+'\n');
 console.log('HABIT_OLD_HELPER '+JSON.stringify(receipt));
 assert.equal(digest(readFileSync(originalHelper)),helperSha);
});

test('unkeyed HTTP habit calls also refuse a missing helper without changing an existing completion',async t=>{
 const f=await fixture(t);
 for(const action of ['complete_habit','uncomplete_habit'])
  await f.reject(action,{id:defaultId,date:day},'canonical_core_required');
});
