import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {CloudStore,SCHEMA_VERSION} from './store.mjs';
import {invokeCloudTool} from './tools.mjs';
import {canonicalSnapshot,executeCanonicalTransition,runCanonicalProcess} from './canonical.mjs';
import {mixedEnvelope,mixedTask,mixedId,mixedNow,mixedVersion,replaceMixedPayload}
 from './canonical-mixed-fixtures.mjs';

const native={skip:!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE};
const texts=['Check item','בדיקה בעברית','שָׁלוֹם','مرحبا','检查项目','עוד בדיקה'];
function fixture(uuid4=false){
 const ids=Array.from({length:6},(_,i)=>uuid4?randomUUID():mixedId(i+1));
 const listIds=[uuid4?randomUUID():mixedId(600),uuid4?randomUUID():mixedId(601)];
 const lists=[mixedEnvelope('list',listIds[0],{name:'רשימת עבודה',position:0}),
  mixedEnvelope('list',listIds[1],{name:'Archived',position:1,archived_at:mixedNow})];
 const tasks=ids.map((id,i)=>mixedTask(id,{list_id:i===4?'inbox':listIds[i===2?1:0]}));
 const children=ids.map((id,i)=>mixedEnvelope('task_checklist_item',uuid4?randomUUID():mixedId(1000+i),
  {task_id:id,text:texts[i],position:i}));
 return {ids,listIds,lists,tasks,children,rows:[...tasks,...children,...lists]};
}
function run(input){
 const r=spawnSync(process.env.LORVEX_CANONICAL_CORE_EXECUTABLE,[],{
  input:JSON.stringify(input),encoding:'utf8',timeout:15000,maxBuffer:32*1024*1024});
 assert.equal(r.error,undefined,r.error?.message);
 return {status:r.status,stderr:r.stderr,stdout:r.stdout};
}
function compare(rows,action,id){
 const projected={...canonicalSnapshot(rows,action,id),action,arguments:{id},now:mixedNow,
  timezone:'UTC',device_id:'lorvex-cloud-server'};
 const full={...projected,envelopes:rows};delete full.snapshot_scope;delete full.observed_versions;
 const before=run(full),after=run(projected);
 assert.equal(after.status,before.status,'original process status');
 assert.equal(after.stderr,before.stderr,'original error class/message for this comparable case');
 if(before.status===0){
  const a=JSON.parse(after.stdout),b=JSON.parse(before.stdout);delete a.snapshot_scope;delete b.snapshot_scope;
  assert.equal(JSON.stringify(a),JSON.stringify(b),'all original response bytes except scope acknowledgement');
  return {response:a,projected};
 }
 assert.equal(after.stdout,before.stdout);return {status:before.status,projected};
}
function assertOwnerRetained(p,f,index){
 assert.ok(p.envelopes.includes(f.tasks[index]));assert.ok(p.envelopes.includes(f.children[index]));
}

test('unique current custom lists admit independent v4/v7 components and retain every list',()=>{
 for(const uuid4 of [false,true]){
  const f=fixture(uuid4),p=canonicalSnapshot(f.rows,'start_task',f.ids[0]);
  assert.equal(p.snapshot_scope,'independent_tasks_v2');
  assert.deepEqual(p.envelopes,[f.tasks[0],f.children[0],...f.lists]);
  assert.deepEqual(p.observed_versions,f.rows.map(r=>r.version));
  assert.equal(JSON.parse(f.lists[1].payload).archived_at,mixedNow);
 }
});

test('missing deleted historical malformed and duplicate list identities retain their task components',()=>{
 for(const kind of ['missing','deleted','historical','duplicate','duplicate_delete','identity','version','uppercase']){
  const f=fixture();let rows=f.rows;
  const original=f.lists[0];let replacement=original;
  if(kind==='missing')rows=rows.filter(r=>r!==original);
  if(kind==='deleted')replacement={...original,operation:'delete',payload:JSON.stringify({version:mixedVersion})};
  if(kind==='historical')replacement={...original,payload_schema_version:4};
  if(kind==='duplicate')rows=[...rows,{...original}];
  if(kind==='duplicate_delete')rows=[...rows,{...original,operation:'delete',payload:JSON.stringify({version:mixedVersion})}];
  if(kind==='identity')replacement=replaceMixedPayload(original,{id:mixedId(699)});
  if(kind==='version')replacement=replaceMixedPayload(original,{version:'1796363000000_0002_fffffffffffffffe'});
  if(kind==='uppercase')replacement={...replaceMixedPayload(original,{id:f.listIds[0].toUpperCase()}),entity_id:f.listIds[0].toUpperCase()};
  if(replacement!==original)rows=rows.map(r=>r===original?replacement:r);
  const p=canonicalSnapshot(rows,'start_task',f.ids[0]);
  for(const i of [0,1,3,5])assertOwnerRetained(p,f,i);
  for(const row of rows.filter(r=>r.entity_type==='list'))assert.ok(p.envelopes.includes(row),kind);
 }
});

test('hard task edges and soft review references retain whole custom-list components',()=>{
 const f=fixture();const references=[
  mixedEnvelope('task_dependency',f.ids[1]+':'+f.ids[0],{task_id:f.ids[1],depends_on_task_id:f.ids[0]}),
  mixedEnvelope('daily_review','2026-12-03',{date:'2026-12-03',summary:'Review',linked_task_ids:[f.ids[2]],linked_list_ids:[f.listIds[0]]})];
 const p=canonicalSnapshot([...f.rows,...references],'start_task',f.ids[0]);
 for(const i of [0,1,2])assertOwnerRetained(p,f,i);
 for(const i of [3,4,5]){assert.ok(!p.envelopes.includes(f.tasks[i]));assert.ok(!p.envelopes.includes(f.children[i]));}
 for(const list of f.lists)assert.ok(p.envelopes.includes(list));
});

test('custom-list lifecycle results and multilingual checklist bytes match original full hydration',native,()=>{
 for(const uuid4 of [false,true]){
  const f=fixture(uuid4);let rows=f.rows;
  for(const action of ['start_task','pause_task','complete_task','reopen_task','cancel_task','reopen_task']){
   const {response,projected}=compare(rows,action,f.ids[0]);assert.ok(response);assert.equal(projected.envelopes.length,4);
   const merged=new Map(rows.map(r=>[r.entity_type+':'+r.entity_id,r]));
   for(const row of response.envelopes)merged.set(row.entity_type+':'+row.entity_id,row);
   rows=[...merged.values()];
  }
  const archived=compare(f.rows,'start_task',f.ids[2]);assert.ok(archived.response);
  assert.equal(archived.response.result.task.list_id,f.listIds[1]);
 }
});

test('original list repair duplicate and missing-parent outcomes remain exact',native,()=>{
 for(const kind of ['missing','deleted','historical','duplicate','duplicate_delete','identity','version','future']){
  const f=fixture();let rows=f.rows;const original=f.lists[0];let replacement=original;
  if(kind==='missing')rows=rows.filter(r=>r!==original);
  if(kind==='deleted')replacement={...original,operation:'delete',payload:JSON.stringify({version:mixedVersion})};
  if(kind==='historical')replacement={...original,payload_schema_version:4};
  if(kind==='duplicate')rows=[...rows,{...original}];
  if(kind==='duplicate_delete')rows=[...rows,{...original,operation:'delete',payload:JSON.stringify({version:mixedVersion})}];
  if(kind==='identity')replacement=replaceMixedPayload(original,{id:mixedId(699)});
  if(kind==='version')replacement=replaceMixedPayload(original,{version:'1796363000000_0002_fffffffffffffffe'});
  if(kind==='future')replacement={...original,payload_schema_version:SCHEMA_VERSION+1};
  if(replacement!==original)rows=rows.map(r=>r===original?replacement:r);
  const result=compare(rows,'start_task',f.ids[0]);
  if(kind==='deleted'){
   assert.ok(result.response);assert.equal(result.response.result.task.list_id,'inbox');
   const repaired=result.response.envelopes.filter(r=>r.entity_type==='task');
   // This helper runs Apply directly. The app-level reemit driver is separate;
   // original full hydration emits the acted-on target here, not every fallback row.
   assert.deepEqual(repaired.map(r=>r.entity_id),[f.ids[0]]);
  }
 }
});

test('retained malformed and wire-ambiguous lists preserve original native rejection',native,()=>{
 const variants=[{name:' '},{color:'invalid'},{icon:'not an icon token'},{description:' '},
  {position:-1},{position:.5},{id:mixedId(699)},{name:'\ud800'}];
 for(const patch of variants){
  const f=fixture(),bad=replaceMixedPayload(f.lists[0],patch),rows=f.rows.map(r=>r===f.lists[0]?bad:r);
  const selected=canonicalSnapshot(rows,'start_task',f.ids[0]);assert.ok(selected.envelopes.includes(bad));
  assert.equal(compare(rows,'start_task',f.ids[0]).status,1);
 }
 for(const kind of ['device_utf8','device_surrogate','decimal_integer','discarded_depth']){
  const f=fixture();let bad=f.lists[0];
  if(kind==='device_utf8')bad={...bad,device_id:'א'.repeat(70)};
  if(kind==='device_surrogate')bad={...bad,device_id:'\ud800'};
  if(kind==='decimal_integer')bad={...bad,payload:bad.payload.replace('"position":0','"position":0.0')};
  if(kind==='discarded_depth')bad={...bad,payload:'{"name":'+('['.repeat(33))+'0'+(']'.repeat(33))+','+bad.payload.slice(1)};
  const rows=f.rows.map(r=>r===f.lists[0]?bad:r);assert.equal(compare(rows,'start_task',f.ids[0]).status,1);
 }
});

test('custom-list task and child wire ambiguity retains original complete components',native,()=>{
 for(const kind of ['task_decimal','task_surrogate','task_spaced','child_decimal','child_surrogate','child_spaced']){
  const f=fixture();const row=kind.startsWith('task')?f.tasks[5]:f.children[5];let bad=row;
  if(kind.endsWith('decimal'))bad={...row,payload:row.payload.replace(kind.startsWith('task')?'"defer_count":0':'"position":5',kind.startsWith('task')?'"defer_count":0.0':'"position":5.0')};
  if(kind.endsWith('surrogate'))bad=replaceMixedPayload(row,{[kind.startsWith('task')?'body':'text']:'\ud800'});
  if(kind.endsWith('spaced'))bad={...row,payload:JSON.stringify(JSON.parse(row.payload),null,2)};
  const rows=f.rows.map(r=>r===row?bad:r),p=canonicalSnapshot(rows,'start_task',f.ids[0]);
  assert.ok(p.envelopes.includes(bad));assert.ok(p.envelopes.includes(kind.startsWith('task')?f.children[5]:f.tasks[5]));
  compare(rows,'start_task',f.ids[0]);
 }
});

test('custom-list omission retains all HLC values and original high-clock outcomes',native,()=>{
 for(const version of ['9000000000000_6789_fffffffffffffffe','9999913600000_0000_abcdabcdabcdabcd','9999913599999_9999_abcdabcdabcdabcd']){
  const f=fixture();const bad={...replaceMixedPayload(f.tasks[5],{version}),version};
  const rows=f.rows.map(r=>r===f.tasks[5]?bad:r),selected=canonicalSnapshot(rows,'start_task',f.ids[0]);
  assert.ok(!selected.envelopes.includes(bad));assert.deepEqual(selected.observed_versions,rows.map(r=>r.version));
  const result=compare(rows,'start_task',f.ids[0]);
  if(version.startsWith('9000'))assert.ok(result.response);else assert.equal(result.status,1);
 }
});

test('custom-list hard and soft graph actions preserve output and recurrence collision barriers',native,()=>{
 const f=fixture(),rows=[...f.rows,
  mixedEnvelope('task_dependency',f.ids[1]+':'+f.ids[0],{task_id:f.ids[1],depends_on_task_id:f.ids[0]}),
  mixedEnvelope('daily_review','2026-12-03',{date:'2026-12-03',summary:'Review',linked_task_ids:[f.ids[2]],linked_list_ids:[f.listIds[0]]})];
 assert.ok(compare(rows,'cancel_task',f.ids[0]).response);
 const recurring=f.rows.map(r=>r===f.tasks[0]?replaceMixedPayload(r,{recurrence:'{"FREQ":"DAILY","INTERVAL":1}',
  recurrence_group_id:mixedId(900),canonical_occurrence_date:'2026-12-04',due_date:'2026-12-04',planned_date:'2026-12-04'}):r);
 for(const action of ['complete_task','cancel_task'])assert.deepEqual(canonicalSnapshot(recurring,action,f.ids[0]),{envelopes:recurring});
 const reserved=f.ids[5].slice(0,14)+'8'+f.ids[5].slice(15);
 const protectedRows=f.rows.map(r=>r===f.tasks[5]?{...replaceMixedPayload(r,{id:reserved}),entity_id:reserved}:
  r===f.children[5]?replaceMixedPayload(r,{task_id:reserved}):r);
 const selected=canonicalSnapshot(protectedRows,'start_task',f.ids[0]);
 assert.ok(selected.envelopes.some(r=>r.entity_type==='task'&&r.entity_id===reserved));
 assert.ok(compare(protectedRows,'start_task',f.ids[0]).response);
});

test('actual cloud custom-list creation keeps account boundaries protected bytes and replay receipts',native,async()=>{
 const store=new CloudStore(':memory:',{clock:()=>Date.parse(mixedNow)});
 const decode=r=>JSON.parse(r.content[0].text);
 try{
  const a=store.createAccount('custom-list@quality-lab.invalid','Synthetic custom list fixture password');
  const list=decode(await invokeCloudTool(store,a.id,'create_list',{name:'רשימה חדשה'})).list;
  const tasks=[];
  for(let i=0;i<3;i++)tasks.push(decode(await invokeCloudTool(store,a.id,'create_task',{title:'משימה '+i,list_id:list.id})).task);
  const foreign=store.createAccount('foreign-list@quality-lab.invalid','Synthetic foreign list fixture password');
  const foreignTask=decode(await invokeCloudTool(store,foreign.id,'create_task',{title:'Foreign'})).task;
  const protectedRows=()=>store.all('SELECT * FROM entities WHERE (account_id=? AND entity_id<>?) OR account_id=? ORDER BY account_id,entity_type,entity_id',a.id,tasks[0].id,foreign.id);
  const before=JSON.stringify(protectedRows());let calls=0;const args={id:tasks[0].id,request_id:'custom-list-real-uuid4-0001'};
  const result=await executeCanonicalTransition(store,a.id,'start_task',args,{execute:input=>{
   calls++;assert.equal(input.envelopes.length,2);assert.ok(input.envelopes.some(r=>r.entity_type==='list'&&r.entity_id===list.id));
   return runCanonicalProcess(input);
  }});
  assert.equal(result.status,'in_progress');assert.equal(result.list_id,list.id);assert.equal(JSON.stringify(protectedRows()),before);
  assert.deepEqual(await executeCanonicalTransition(store,a.id,'start_task',args,{execute:()=>{throw Error('receipt replay spawned helper');}}),result);
  await assert.rejects(executeCanonicalTransition(store,a.id,'start_task',{id:foreignTask.id}),/task_not_found/);
  assert.equal(calls,1);assert.equal(JSON.stringify(protectedRows()),before);
 }finally{store.close();}
});
