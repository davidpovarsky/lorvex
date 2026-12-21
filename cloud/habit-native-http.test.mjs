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


// Selected follow-up cases use the actual new original Swift command.
// This observer changes no request bytes or helper response.
import childProcess from 'node:child_process';
import {syncBuiltinESMExports} from 'node:module';
import {mkdirSync,mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';

const sharedHelper=process.env.LORVEX_HABIT_NATIVE_EXECUTABLE;
const sharedHelperSha=process.env.LORVEX_HABIT_NATIVE_SHA256;
const sharedEvidence=process.env.LORVEX_HABIT_NATIVE_EVIDENCE;
const nativeOptions={skip:!sharedHelper,concurrency:false};
const sharedSnapshotMode=process.env.LORVEX_HABIT_NATIVE_SNAPSHOT_MODE??'full';
const projectedSnapshotScope='independent_tasks_for_habits_v1';
const priorDay='2026-12-03',authoredCreated='2026-11-01T00:00:00.000Z';
const authoredNote='שָׁלוֹם · العربية · 東京 🧭 e\u0301';
let nativeFixtureNumber=0;

function observeActualHelper({cohortSize=0,directory,captureAccountRows}){
 const originalSpawn=childProcess.spawn,records=[],pending=[];
 let held=0,timer=null,barrierError=null;
 const killOwned=()=>{for(const r of records)if(r.child.exitCode===null&&r.child.signalCode===null)r.child.kill('SIGTERM');};
 const flush=()=>{
  clearTimeout(timer);timer=null;
  const cohort=pending.splice(0);
  for(const entry of cohort){
   try {Reflect.apply(entry.end,entry.stream,entry.args);entry.record.forwardedSha256=digest(entry.record.input);}
   catch(error){barrierError='stdin forwarding failed: '+error.message;killOwned();throw error;}
  }
 };
 childProcess.spawn=function(...args){
  const child=Reflect.apply(originalSpawn,childProcess,args);
  if(args[0]!==sharedHelper)return child;
  const record={child,pid:child.pid,executable:args[0],argv:args[1]??[],input:Buffer.alloc(0),stdout:[],stderr:[],exit:null,signal:null,closed:false};
  records.push(record);
  child.stdout.on('data',chunk=>record.stdout.push(Buffer.from(chunk)));
  child.stderr.on('data',chunk=>record.stderr.push(Buffer.from(chunk)));
  child.once('close',(code,signal)=>{record.exit=code;record.signal=signal;record.closed=true;});
  const end=child.stdin.end;
  child.stdin.end=function(...endArgs){
   const chunk=endArgs[0];
   record.input=chunk===undefined?Buffer.alloc(0):Buffer.isBuffer(chunk)?Buffer.from(chunk):Buffer.from(chunk,typeof endArgs[1]==='string'?endArgs[1]:'utf8');
   // Observe the same account before forwarding; never select or rewrite input.
   if(captureAccountRows)record.accountRows=captureAccountRows();
   if(held<cohortSize){
    held++;pending.push({record,stream:this,end,args:endArgs});
    if(!timer)timer=setTimeout(()=>{barrierError='Two actual helper requests did not rendezvous within 5 seconds';killOwned();},5000);
    if(pending.length===cohortSize)flush();
    return this;
   }
   record.forwardedSha256=digest(record.input);
   return Reflect.apply(end,this,endArgs);
  };
  return child;
 };
 syncBuiltinESMExports();
 return {
  records,
  assertCohort(){
   assert.equal(barrierError,null);assert.equal(held,cohortSize);assert.equal(pending.length,0);
   for(const r of records)assert.equal(r.forwardedSha256,digest(r.input),'Forward exactly the original stdin bytes');
  },
  async finish(){
   clearTimeout(timer);childProcess.spawn=originalSpawn;syncBuiltinESMExports();
   const cleanup={sigterm:[],sigkill:[],unclosed:[]};
   const waitForClosed=rows=>Promise.all(rows.map(r=>new Promise(resolve=>{
    if(r.closed)return resolve();
    const onClose=()=>{clearTimeout(stop);resolve();};
    const stop=setTimeout(()=>{r.child.off('close',onClose);resolve();},1500);
    r.child.once('close',onClose);
   })));
   const live=records.filter(r=>!r.closed);
   if(live.length){
    cleanup.sigterm=live.filter(r=>r.child.exitCode===null&&r.child.signalCode===null).map(r=>r.pid);
    killOwned();await waitForClosed(live);
    const stubborn=records.filter(r=>!r.closed);
    for(const r of stubborn)if(r.child.exitCode===null&&r.child.signalCode===null){
     cleanup.sigkill.push(r.pid);r.child.kill('SIGKILL');
    }
    await waitForClosed(stubborn);
   }
   cleanup.unclosed=records.filter(r=>!r.closed).map(r=>r.pid);
   const summary=[];
   for(const [index,r] of records.entries()){
    const stdout=Buffer.concat(r.stdout),stderr=Buffer.concat(r.stderr),prefix='native-'+String(index+1);
    if(directory){
     writeFileSync(join(directory,prefix+'.stdin.json'),r.input);
     writeFileSync(join(directory,prefix+'.stdout'),stdout);writeFileSync(join(directory,prefix+'.stderr'),stderr);
     if(r.accountRows)writeFileSync(join(directory,prefix+'.account-rows.json'),JSON.stringify(r.accountRows,null,2)+'\n');
    }
    summary.push({pid:r.pid,executable:r.executable,argv:r.argv,exit:r.exit,signal:r.signal,closed:r.closed,
     inputSha256:digest(r.input),forwardedSha256:r.forwardedSha256,stdoutSha256:digest(stdout),stderrSha256:digest(stderr),
     ...(r.accountRows?{accountRowsSha256:digest(JSON.stringify(r.accountRows,null,2)+'\n'),accountRowsCount:r.accountRows.length}:{})});
   }
   const proof={actualExecutableSha256:sharedHelperSha,cohortSize,held,barrierError,cleanup,records:summary,
    scheduling:'Only paired cases hold two exact stdin buffers until two real children exist; no response is substituted.',timingAcceptance:false};
   if(directory)writeFileSync(join(directory,'native-processes.json'),JSON.stringify(proof,null,2)+'\n');
   console.log('HABIT_ACTUAL_NATIVE '+JSON.stringify(proof));
   assert.deepEqual(cleanup.unclosed,[],'Every observer-owned helper must be reaped; see preserved process receipt');
  }
 };
}

async function actualNativeFixture(t,{value=2,target=3,note=authoredNote,skips=[],archived=false,persistent=false,cohortSize=0}={}){
 assert.ok(sharedHelper);assert.match(sharedHelperSha??'',/^[0-9a-f]{64}$/);
 assert.ok(['full','projected'].includes(sharedSnapshotMode),'Choose an explicit full or projected snapshot test mode');
 assert.equal(digest(readFileSync(sharedHelper)),sharedHelperSha);
 const number=++nativeFixtureNumber;
 const directory=sharedEvidence?join(sharedEvidence,'case-'+number):mkdtempSync(join(tmpdir(),'lorvex-habit-native-'));
 if(sharedEvidence)mkdirSync(directory,{recursive:false});
 const dbFile=persistent?join(directory,'account.sqlite'):':memory:';
 const previous=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
 let app,rpcId=0,closed=true,observer;
 t.after(async()=>{
  try{
   try{if(observer)await observer.finish();}finally{if(app&&!closed){await app.close();closed=true;}}
   assert.equal(digest(readFileSync(sharedHelper)),sharedHelperSha);
  }
  finally{if(previous===undefined)delete process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;else process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=previous;if(!sharedEvidence)rmSync(directory,{recursive:true,force:true});}
 });
 process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=sharedHelper;
 observer=observeActualHelper({cohortSize,directory,captureAccountRows:sharedSnapshotMode==='projected'?
  ()=>app.store.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',owner.id):undefined});
 const open=async()=>{
  const next=createCloudServer({dbFile,publicOrigin:'https://habit-integration.example.invalid/cloud',clock:()=>clock});
  app=next;closed=false;
  await new Promise((resolve,reject)=>{
   const onError=error=>{next.server.off('listening',onListening);reject(error);};
   const onListening=()=>{next.server.off('error',onError);resolve();};
   next.server.once('error',onError);next.server.once('listening',onListening);
   next.server.listen(0,'127.0.0.1');
  });
  return next;
 };
 app=await open();
 const account=email=>{const a=app.store.createAccount(email,'Synthetic actual habit integration password');return {id:a.id,token:app.store.issueToken(a.id).access_token};};
 const owner=account('habit-integration-owner@example.invalid'),foreign=account('habit-integration-other@example.invalid');
 const seed=(acting,settings)=>{
  app.store.writeEntity(acting.id,'habit',defaultId,{id:defaultId,name:'הרגל محفوظ 😀',icon:'💧',color:null,cue:'Keep original cue',
   frequency_type:'daily',weekdays:[],per_period_target:1,day_of_month:null,target_count:settings.target,milestone_target:null,
   archived:settings.archived,position:0,created_at:authoredCreated,updated_at:instant});
  if(settings.value!==null)app.store.writeEntity(acting.id,'habit_completion',defaultId+':'+day,
   {habit_id:defaultId,completed_date:day,value:settings.value,note:settings.note,created_at:authoredCreated,updated_at:instant});
  for(const date of settings.skips)app.store.writeEntity(acting.id,'habit_skip',defaultId+':'+date,
   {habit_id:defaultId,skipped_date:date,created_at:authoredCreated,updated_at:instant});
 };
 seed(owner,{value,target,note,skips,archived});
 seed(foreign,{value:2,target:3,note:'Foreign authored note',skips:[day],archived:false});
 const rpc=async(name,args,acting=owner)=>{
  const id=++rpcId,response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
   method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
   body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
  assert.equal(response.status,200);const body=await response.json();assert.equal(body.id,id);assert.equal(body.error,undefined);return body.result;
 };
 const call=async(name,args,acting=owner)=>{const r=await rpc(name,args,acting);assert.equal(r.isError,false,JSON.stringify(r));return JSON.parse(r.content[0].text);};
 const snapshot=()=>({rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
  previousPhysical:app.store.previousPhysical,counter:app.store.counter,totalChanges:app.store.get('SELECT total_changes() AS n').n});
 const raw=(kind,id=defaultId,acting=owner)=>app.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',acting.id,kind,id);
 const row=(kind,id=defaultId)=>app.store.entity(owner.id,kind,id);
 const changes=cursor=>app.store.all('SELECT * FROM changes WHERE account_id=? AND seq>? ORDER BY seq',owner.id,cursor);
 const cursor=()=>app.store.get('SELECT coalesce(max(seq),0) AS n FROM changes WHERE account_id=?',owner.id).n;
 const foreignRows=()=>app.store.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',foreign.id);
  const command=(action,key)=>rpc(action,{id:defaultId,date:day,request_id:key});
  const omittedTaskIds=new Set(),protectedTasks=new Map();
  if(sharedSnapshotMode==='projected'){
   // Original HTTP creation supplies the ordinary schema; this fixture names its
   // sole omit candidate explicitly and never calls the production selector.
   const {task}=await call('create_task',{title:'Independent task preserved through habit commands',list_id:'inbox'});
   assert.match(task.id,/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
   const stored=raw('task',task.id),payload=JSON.parse(stored.payload);
   assert.equal(stored.operation,'upsert');assert.equal(stored.payload_schema_version,5);
   assert.equal(payload.list_id,'inbox');assert.equal(Object.hasOwn(payload,'rich_content'),false);
   omittedTaskIds.add(task.id);protectedTasks.set(task.id,stored);
   writeFileSync(join(directory,'projection-protected-task.json'),JSON.stringify({task_id:task.id,row:stored},null,2)+'\n');
  }
  return {owner,foreign,rpc,call,snapshot,raw,row,changes,cursor,foreignRows,command,observer,directory,
  get store(){return app.store;},
  async restart(){assert.equal(persistent,true);await app.close();closed=true;app=await open();closed=false;},
  assertCalls(count){
   assert.equal(observer.records.length,count);observer.assertCohort();
    for(const r of observer.records){
     const input=JSON.parse(r.input);assert.equal(input.command_contract,'habit_completion_v1');
     if(sharedSnapshotMode==='full'){
      assert.equal(input.snapshot_scope,undefined);assert.equal(input.observed_versions,undefined);
     }else{
      assert.equal(input.snapshot_scope,projectedSnapshotScope);
      assert.ok(Array.isArray(r.accountRows),'Capture every original account row before stdin forwarding');
      const rows=r.accountRows;
      assert.ok(rows.every(row=>row.account_id===owner.id));
      assert.deepEqual(input.observed_versions,rows.map(row=>row.version),'Preserve full ordered clocks, including multiplicity');
      assert.equal(rows.filter(row=>row.entity_type==='task'&&omittedTaskIds.has(row.entity_id)).length,omittedTaskIds.size);
      const expected=rows.filter(row=>!(row.entity_type==='task'&&omittedTaskIds.has(row.entity_id))).map(row=>({
       entity_type:row.entity_type,entity_id:row.entity_id,operation:row.operation,version:row.version,
       payload_schema_version:row.payload_schema_version,payload:row.payload,device_id:row.device_id}));
      assert.deepEqual(Buffer.from(JSON.stringify(input.envelopes)),Buffer.from(JSON.stringify(expected)),
       'Retain every other original wire row byte-for-byte and in order, including the rich task');
      for(const task of rows.filter(row=>row.entity_type==='task'))assert.deepEqual(raw('task',task.entity_id),task);
     }
    }
    for(const [id,stored] of protectedTasks)assert.deepEqual(raw('task',id),stored);
  }
 };
}


test('actual native partial completion preserves authored metadata, rich state and other-account rows',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{skips:[day,priorDay]});
 const {task}=await f.call('create_task',{title:'Preserve rich task',rich_source:'Original document',rich_plain_text:'תוכן محفوظ 😀'});
 const protectedTask=f.raw('task',task.id),foreign=f.foreignRows(),before=f.raw('habit_completion',defaultId+':'+day);
 const oldSkip=f.raw('habit_skip',defaultId+':'+day),cursor=f.cursor();
 const answer=await f.command('complete_habit','native-partial');assert.equal(answer.isError,false);
 assert.equal(answer.content[0].text,JSON.stringify({habits:f.store.list(f.owner.id,'habit')}));
 const row=f.row('habit_completion',defaultId+':'+day);
 assert.equal(row.value,3);assert.equal(row.created_at,JSON.parse(before.payload).created_at);
 assert.deepEqual(Buffer.from(row.note),Buffer.from(authoredNote));
 assert.equal(f.row('habit_skip',defaultId+':'+day),null);assert.ok(f.row('habit_skip',defaultId+':'+priorDay));
 const deleted=f.raw('habit_skip',defaultId+':'+day);assert.equal(deleted.operation,'delete');
 assert.deepEqual(JSON.parse(deleted.payload),JSON.parse(oldSkip.payload));assert.ok(deleted.version>JSON.parse(deleted.payload).version);
 assert.deepEqual(f.raw('task',task.id),protectedTask);assert.deepEqual(f.foreignRows(),foreign);
 assert.deepEqual(f.changes(cursor).map(r=>r.entity_type).sort(),['habit_completion','habit_skip']);
 assert.equal((await f.call('list_habits',{date:day})).habits.find(h=>h.id===defaultId).completed,true);f.assertCalls(1);
});

test('actual native absent completion creates the original nullable note and one dated row',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{value:null}),cursor=f.cursor();
 assert.equal((await f.command('complete_habit','native-create-completion')).isError,false);
 const row=f.row('habit_completion',defaultId+':'+day);
 assert.equal(row.value,1);assert.equal(row.note,null);assert.equal(row.habit_id,defaultId);assert.equal(row.completed_date,day);
 assert.equal(f.changes(cursor).length,1);assert.equal(f.changes(cursor)[0].operation,'upsert');
 assert.equal((await f.call('list_habits',{date:day})).habits[0].completed,false);f.assertCalls(1);
});

test('actual native completion after a reduced target preserves note and creation date',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{value:5,target:3}),before=f.row('habit_completion',defaultId+':'+day),cursor=f.cursor();
 assert.equal((await f.command('complete_habit','native-reduced-target')).isError,false);
 const row=f.row('habit_completion',defaultId+':'+day);assert.equal(row.value,3);assert.equal(row.note,before.note);assert.equal(row.created_at,before.created_at);
 assert.equal(f.changes(cursor).length,1);f.assertCalls(1);
});

test('actual native at-target no-op retains the inconsistent skip and records only receipt and audit',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{value:3,target:3,skips:[day]}),before=f.snapshot(),cursor=f.cursor();
 assert.equal((await f.command('complete_habit','native-noop')).isError,false);
 const after=f.snapshot();assert.deepEqual(after.rows.entities,before.rows.entities);assert.deepEqual(after.rows.changes,before.rows.changes);
 assert.equal(after.rows.receipts.length,before.rows.receipts.length+1);assert.equal(after.rows.audit.length,before.rows.audit.length+1);
 assert.equal(f.changes(cursor).length,0);assert.ok(f.row('habit_skip',defaultId+':'+day));f.assertCalls(1);
});

test('actual native uncomplete retains the full prior payload and preserves both skips, including absent retry',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{skips:[day,priorDay]}),before=f.raw('habit_completion',defaultId+':'+day),cursor=f.cursor();
 assert.equal((await f.command('uncomplete_habit','native-uncomplete')).isError,false);
 const deleted=f.raw('habit_completion',defaultId+':'+day);assert.equal(deleted.operation,'delete');
 assert.deepEqual(JSON.parse(deleted.payload),JSON.parse(before.payload));assert.ok(deleted.version>JSON.parse(deleted.payload).version);
 assert.equal(f.row('habit_completion',defaultId+':'+day),null);
 assert.ok(f.row('habit_skip',defaultId+':'+day));assert.ok(f.row('habit_skip',defaultId+':'+priorDay));
 assert.equal(f.changes(cursor).length,1);const noOpCursor=f.cursor();
 assert.equal((await f.command('uncomplete_habit','native-uncomplete-absent')).isError,false);
 assert.equal(f.changes(noOpCursor).length,0);assert.deepEqual(f.raw('habit_completion',defaultId+':'+day),deleted);f.assertCalls(2);
});

test('actual native archived refusal has no effects and leaves the same request ID usable after restoration',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{archived:true}),before=f.snapshot();
 const rejected=await f.command('complete_habit','native-retry-archive');
 assert.equal(rejected.isError,true);assert.equal(rejected.content[0].text,'canonical_transition_rejected');assert.deepEqual(f.snapshot(),before);
 f.store.writeEntity(f.owner.id,'habit',defaultId,{...f.row('habit'),archived:false});
 assert.equal((await f.command('complete_habit','native-retry-archive')).isError,false);
 assert.equal(f.row('habit_completion',defaultId+':'+day).value,3);
 assert.equal(f.store.get('SELECT count(*) AS n FROM receipts WHERE account_id=? AND request_id=?',f.owner.id,'native-retry-archive').n,1);f.assertCalls(2);
 assert.notEqual(f.observer.records[0].exit,0);assert.equal(f.observer.records[1].exit,0);
});

test('actual native first response survives database reopen and later deletion while helper-free replay starts no process',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{persistent:true}),first=await f.command('complete_habit','native-durable-replay');
 assert.equal(first.isError,false);f.assertCalls(1);
 f.store.writeEntity(f.owner.id,'habit',defaultId,{...f.row('habit'),name:'Later catalog name'});
 f.store.writeEntity(f.owner.id,'habit',defaultId,{},'delete');
 const rows=f.snapshot().rows;assert.equal(f.store.get('PRAGMA integrity_check').integrity_check,'ok');
 await f.restart();assert.deepEqual(f.snapshot().rows,rows);assert.equal(f.store.get('PRAGMA integrity_check').integrity_check,'ok');
 delete process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
 const before=f.snapshot(),again=await f.command('complete_habit','native-durable-replay');
 assert.deepEqual(again,first);assert.deepEqual(f.snapshot(),before);f.assertCalls(1);
 writeFileSync(join(f.directory,'durable-logical-state.json'),JSON.stringify({beforeRestartSha256:digest(JSON.stringify(rows)),
  afterRestartSha256:digest(JSON.stringify(f.snapshot().rows)),integrity:'ok',nativeInvocations:f.observer.records.length},null,2)+'\n');
});

test('actual native distinct concurrent HTTP requests preserve both increments through the original checkpoint retry',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{value:1,target:5,cohortSize:2}),cursor=f.cursor(),foreign=f.foreignRows();
 const [a,b]=await Promise.all([f.command('complete_habit','native-concurrent-a'),f.command('complete_habit','native-concurrent-b')]);
 assert.equal(a.isError,false);assert.equal(b.isError,false);assert.equal(f.row('habit_completion',defaultId+':'+day).value,3);
 assert.equal(f.changes(cursor).length,2);assert.equal(f.store.get('SELECT count(*) AS n FROM receipts WHERE account_id=?',f.owner.id).n,2);
 assert.equal(f.store.get('SELECT count(*) AS n FROM audit WHERE account_id=? AND action=?',f.owner.id,'complete_habit').n,2);
 assert.deepEqual(f.foreignRows(),foreign);f.assertCalls(3);
 assert.equal(digest(f.observer.records[0].input),digest(f.observer.records[1].input));
 assert.notEqual(digest(f.observer.records[0].input),digest(f.observer.records[2].input));
});

test('actual native concurrent duplicate HTTP request commits once and shares the first cached response',nativeOptions,async t=>{
 const f=await actualNativeFixture(t,{value:1,target:5,cohortSize:2}),cursor=f.cursor();
 const [a,b]=await Promise.all([f.command('complete_habit','native-concurrent-same'),f.command('complete_habit','native-concurrent-same')]);
 assert.equal(a.isError,false);assert.deepEqual(a,b);assert.equal(f.row('habit_completion',defaultId+':'+day).value,2);
 assert.equal(f.changes(cursor).length,1);assert.equal(f.store.get('SELECT count(*) AS n FROM receipts WHERE account_id=?',f.owner.id).n,1);
 assert.equal(f.store.get('SELECT count(*) AS n FROM audit WHERE account_id=? AND action=?',f.owner.id,'complete_habit').n,1);f.assertCalls(2);
});
