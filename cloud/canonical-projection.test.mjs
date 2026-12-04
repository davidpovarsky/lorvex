import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {CloudStore,SCHEMA_VERSION} from './store.mjs';
import {projectServerPayload} from './payload.mjs';
import {invokeCloudTool} from './tools.mjs';
import {canonicalSnapshot,executeCanonicalTransition,runCanonicalProcess} from './canonical.mjs';

const ids=['019ad4b2-0000-7000-8000-000000000011','019ad4b2-0000-7000-8000-000000000012',
 '019ad4b2-0000-7000-8000-000000000013','019ad4b2-0000-7000-8000-000000000014'];
const now='2026-12-04T06:00:00.000Z';
const version='1796363000000_0001_fffffffffffffffe';
function task(id,fields={},rowFields={}){
 const payload=projectServerPayload('task',{id,title:'משימה '+id,status:'open',list_id:'inbox',
   defer_count:0,created_at:now,...fields},id,version);
 return {entity_type:'task',entity_id:id,operation:'upsert',version,payload_schema_version:SCHEMA_VERSION,
   device_id:'projection-test',payload:JSON.stringify(payload),...rowFields};
}
function child(kind,taskId){
 const id=randomUUID();
 const fields=kind==='task_reminder'
  ? {task_id:taskId,reminder_at:'2026-12-10T06:00:00.000Z',created_at:now}
  : {task_id:taskId,text:'בדיקה',position:0,created_at:now};
 return {entity_type:kind,entity_id:id,operation:'upsert',version,payload_schema_version:SCHEMA_VERSION,
   device_id:'projection-test',payload:JSON.stringify(projectServerPayload(kind,fields,id,version))};
}
const replace=(row,patch)=>({...row,payload:JSON.stringify({...JSON.parse(row.payload),...patch})});
const input=(rows,action='start_task',id=ids[0])=>({...canonicalSnapshot(rows,action,id),
 action,arguments:{id},now,timezone:'UTC',device_id:'lorvex-cloud-server'});
const semantic=response=>({envelopes:response.envelopes,result:response.result,changed:response.changed});

test('flat projection retains target and the exact complete ordered account clock sequence',()=>{
 const rows=ids.map(id=>task(id));
 const snapshot=canonicalSnapshot(rows,'start_task',ids[0]);
 assert.equal(snapshot.snapshot_scope,'independent_tasks_v1');
 assert.deepEqual(snapshot.envelopes,[rows[0]]);
 assert.deepEqual(snapshot.observed_versions,rows.map(row=>row.version));
 assert.equal(canonicalSnapshot(rows,'get_task',ids[0]).envelopes,rows);
 assert.equal(canonicalSnapshot(rows,'list_tasks',ids[0]).envelopes,rows);
 assert.equal(canonicalSnapshot(rows,'delete_task',ids[0]).envelopes,rows);
 assert.equal(canonicalSnapshot(rows,'start_task','missing').envelopes,rows);
});

test('all children and their owning tasks remain, including unrelated reminder/checklist state',()=>{
 const rows=ids.map(id=>task(id));
 const reminder=child('task_reminder',ids[0]),otherReminder=child('task_reminder',ids[1]);
 const checklist=child('task_checklist_item',ids[2]);
 rows.push(reminder,otherReminder,checklist);
 const snapshot=canonicalSnapshot(rows,'complete_task',ids[0]);
 assert.deepEqual(snapshot.envelopes,rows.filter(row=>row.entity_id!==ids[3]));
 assert.deepEqual(snapshot.observed_versions,rows.map(row=>row.version));
 assert.ok(snapshot.envelopes.includes(otherReminder));
});

test('dependencies, recurrence in either direction, unknown kinds/schema and unowned tombstones use full snapshot',()=>{
 const base=ids.map(id=>task(id));
 const cases=[
  [...base,{...base[0],entity_type:'task_dependency',entity_id:ids[1]+':'+ids[0]}],
  [...base,{...base[0],entity_type:'tag'}],
  [...base,{...base[0],entity_type:'future_entity'}],
  base.map((row,i)=>i===1?{...row,payload_schema_version:SCHEMA_VERSION+1}:row),
  base.map((row,i)=>i===1?{...row,operation:'delete',payload:JSON.stringify({version})}:row),
  [...base,{...child('task_reminder',ids[1]),operation:'delete',payload:JSON.stringify({version})}],
  [...base,child('task_checklist_item','019ad4b2-0000-7000-8000-000000000099')],
 ];
 for(const field of ['recurrence','recurrence_group_id','canonical_occurrence_date',
   'recurrence_instance_key','recurrence_successor_id','spawned_from','spawned_from_version'])
  cases.push(base.map((row,i)=>i===1?replace(row,{[field]:'related'}):row));
 for(const rows of cases){
  assert.deepEqual(canonicalSnapshot(rows,'complete_task',ids[0]),{envelopes:rows});
 }
});

test('ambiguous or invalid unrelated tasks are retained for original native validation',()=>{
 const invalid=[
  {title:''},{title:'\u200b'},{title:42},{body:' '},{body:'x'.repeat(1001)},
  {status:'new_status'},{completed_at:now},{status:'completed',completed_at:null},
  {due_date:'2026-02-30'},{due_date:'not-a-date'},{updated_at:'2026-12-04'},
  {planned_start_minutes:12,planned_end_minutes:null},{planned_start_minutes:20,planned_end_minutes:10,planned_date:'2026-12-04'},
  {content_version:'9999999999999_0000_fffffffffffffffe'},
  {rich_content:'{"schema":"unrecognized"}'},{future_key:true},{list_id:ids[3]},
  {recurrence_rollover_state:'ended'},
 ];
 for(const patch of invalid){
  const rows=[task(ids[0]),replace(task(ids[1]),patch),task(ids[2])];
  const snapshot=canonicalSnapshot(rows,'start_task',ids[0]);
  assert.ok(snapshot.envelopes.includes(rows[1]),JSON.stringify(patch));
 }
 const historical=[task(ids[0]),task(ids[1],{},{payload_schema_version:3}),task(ids[2])];
 assert.ok(canonicalSnapshot(historical,'start_task',ids[0]).envelopes.includes(historical[1]));
});

async function fixture(fn){
 const s=new CloudStore(':memory:',{clock:()=>Date.parse(now)});
 try{
  const a=s.createAccount('projection@quality-lab.invalid','Synthetic projection fixture password');
  const values=ids.slice(0,2).map((_,i)=>JSON.parse(invokeCloudTool(s,a.id,'create_task',{title:'Projection '+i}).content[0].text).task);
  await fn(s,a.id,values);
 }finally{s.close();}
}
test('old helper response cannot silently commit a projected operation',()=>fixture(async(s,a,tasks)=>{
 const before=JSON.stringify(s.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',a));
 const counts=()=>['changes','audit','receipts'].map(table=>s.get('SELECT count(*) AS n FROM '+table+' WHERE account_id=?',a).n);
 const prior=counts();
 await assert.rejects(executeCanonicalTransition(s,a,'start_task',{id:tasks[0].id,request_id:'old-helper-0001'},{
  execute:async request=>{
   assert.equal(request.snapshot_scope,'independent_tasks_v1');
   return {envelopes:[],result:{task:tasks[0]},changed:false};
  }}),/canonical_snapshot_protocol_mismatch/);
 assert.equal(JSON.stringify(s.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',a)),before);
 assert.deepEqual(counts(),prior);
}));

test('projected operation keeps account cursor retry, isolation, receipt replay and conflict guards',()=>fixture(async(s,a,tasks)=>{
 const foreign=s.createAccount('other-projection@quality-lab.invalid','Synthetic other fixture password');
 invokeCloudTool(s,foreign.id,'create_task',{title:'Foreign secret'});
 let calls=0;
 const execute=async request=>{
  calls++;assert.equal(request.envelopes.length,1);
  assert.equal(request.envelopes[0].entity_id,tasks[0].id);
  assert.equal(request.observed_versions.length,2);
  if(calls===1)invokeCloudTool(s,a,'update_task',{id:tasks[1].id,title:'Concurrent unrelated edit'});
  const source=request.envelopes[0];
  const next=String(Math.max(...request.observed_versions.map(v=>Number(v.slice(0,13))))+1)+'_0000_fffffffffffffffd';
  const payload={...JSON.parse(source.payload),status:'in_progress',version:next,lifecycle_version:next};
  return {snapshot_scope:request.snapshot_scope,envelopes:[{...source,version:next,payload:JSON.stringify(payload)}],
   result:{task:payload},changed:true};
 };
 const args={id:tasks[0].id,request_id:'projected-retry-0001'};
 const result=await executeCanonicalTransition(s,a,'start_task',args,{execute});
 assert.equal(calls,2);assert.equal(result.status,'in_progress');
 assert.equal(s.entity(a,'task',tasks[1].id).title,'Concurrent unrelated edit');
 assert.equal(s.list(foreign.id,'task')[0].title,'Foreign secret');
 assert.deepEqual(await executeCanonicalTransition(s,a,'start_task',args,{execute:()=>{throw Error('replay spawned helper');}}),result);
 await assert.rejects(executeCanonicalTransition(s,a,'pause_task',args,{execute}),/idempotency_conflict/);
 assert.equal(s.get('SELECT count(*) AS n FROM receipts WHERE account_id=?',a).n,1);
}));

const nativeOptions={skip:!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE};
test('actual native outputs match full hydration with children, rich text, Unicode and every lifecycle',nativeOptions,async()=>{
 let rows=ids.map(id=>task(id));
 rows[0]=replace(rows[0],{body:'עברית e\u0301 👩‍👩‍👦',rich_content:'{"version":1,"source":"Text(\\\"שלום\\\")"}'});
 rows.push(child('task_reminder',ids[0]),child('task_checklist_item',ids[0]),child('task_reminder',ids[1]));
 for(const action of ['start_task','start_task','pause_task','complete_task','complete_task','reopen_task','cancel_task','reopen_task']){
  const request=input(rows,action),full={...request,envelopes:rows};
  delete full.snapshot_scope;delete full.observed_versions;
  assert.equal(request.snapshot_scope,'independent_tasks_v1');
  const expected=await runCanonicalProcess(full);
  const actual=await runCanonicalProcess(request);
  assert.deepEqual(semantic(actual),semantic(expected),action);
  const merged=new Map(rows.map(row=>[row.entity_type+':'+row.entity_id,row]));
  for(const row of expected.envelopes)merged.set(row.entity_type+':'+row.entity_id,row);
  rows=[...merged.values()];
 }
});

test('actual native rejection remains identical when an unrelated record is malformed',nativeOptions,async()=>{
 const rows=[task(ids[0]),replace(task(ids[1]),{planned_start_minutes:20,planned_end_minutes:null}),task(ids[2])];
 const projected=input(rows);
 const full={...projected,envelopes:rows};delete full.snapshot_scope;delete full.observed_versions;
 await assert.rejects(runCanonicalProcess(full),/canonical_transition_rejected/);
 await assert.rejects(runCanonicalProcess(projected),/canonical_transition_rejected/);
});

test('projected detached HLC retry preserves the complete account high-water mark',nativeOptions,async()=>{
 function future(id,v){
  return task(id,{version:v,content_version:v,schedule_version:v,lifecycle_version:v,archive_version:v},{version:v,
   payload:JSON.stringify({...JSON.parse(task(id).payload),version:v,content_version:v,schedule_version:v,lifecycle_version:v,archive_version:v})});
 }
 const rows=[future(ids[0],'9000000000000_1234_fffffffffffffffe'),future(ids[1],'9000000000000_6789_fffffffffffffffe')];
 const request=input(rows),full={...request,envelopes:rows};delete full.snapshot_scope;delete full.observed_versions;
 assert.equal(request.snapshot_scope,'independent_tasks_v1');
 assert.deepEqual(semantic(await runCanonicalProcess(request)),semantic(await runCanonicalProcess(full)));
});
