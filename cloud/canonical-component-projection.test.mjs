import {test} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {CloudStore,SCHEMA_VERSION} from './store.mjs';
import {invokeCloudTool} from './tools.mjs';
import {canonicalSnapshot,executeCanonicalTransition,runCanonicalProcess} from './canonical.mjs';
import {canonicalMixedFixture,mixedEnvelope,mixedTask,mixedId,mixedNow,mixedVersion,
 replaceMixedPayload} from './canonical-mixed-fixtures.mjs';

const texts=['Check item','בדיקה בעברית','שָׁלוֹם','مرحبا','检查项目'];
function fixture(uuid4=false){
 const ids=Array.from({length:6},(_,i)=>uuid4?randomUUID():mixedId(i+1));
 const tasks=ids.map(id=>mixedTask(id));
 const children=ids.map((taskId,i)=>mixedEnvelope('task_checklist_item',
  uuid4?randomUUID():mixedId(1000+i),{task_id:taskId,text:texts[i%texts.length],position:i}));
 return {ids,tasks,children,rows:[...tasks,...children]};
}
const native={skip:!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE};
const req=(rows,action,id)=>({...canonicalSnapshot(rows,action,id),action,arguments:{id},
 now:mixedNow,timezone:'UTC',device_id:'lorvex-cloud-server'});
const semantic=value=>({envelopes:value.envelopes,result:value.result,changed:value.changed});
function originalProcess(input){
 const r=spawnSync(process.env.LORVEX_CANONICAL_CORE_EXECUTABLE,[],{
  input:JSON.stringify(input),encoding:'utf8',timeout:15000,maxBuffer:32*1024*1024});
 assert.equal(r.error,undefined,r.error?.message);
 return {status:r.status,stderr:r.stderr,stdout:r.stdout};
}
function compare(rows,action,id,{scope=true}={}){
 const selected=req(rows,action,id),full={...selected,envelopes:rows};
 delete full.snapshot_scope;delete full.observed_versions;
 if(scope)assert.equal(selected.snapshot_scope,'independent_tasks_v2');
 const before=originalProcess(full),after=originalProcess(selected);
 assert.equal(after.status,before.status,'original process status');
 assert.equal(after.stderr,before.stderr,'original error class and message bytes');
 if(before.status===0){
  const a=JSON.parse(after.stdout),b=JSON.parse(before.stdout);
  delete a.snapshot_scope;delete b.snapshot_scope;
  assert.equal(JSON.stringify(a),JSON.stringify(b),'all response bytes except protocol acknowledgement');
  return {response:a,selected};
 }
 assert.equal(after.stdout,before.stdout);
 return {status:before.status,selected};
}

for(const uuid4 of [false,true])test(`whole checklist components preserve multilingual v${uuid4?4:7} identity closure`,()=>{
 const f=fixture(uuid4),p=canonicalSnapshot(f.rows,'complete_task',f.ids[0]);
 assert.equal(p.snapshot_scope,'independent_tasks_v2');
 assert.deepEqual(p.envelopes,[f.tasks[0],f.children[0]]);
 assert.deepEqual(p.observed_versions,f.rows.map(r=>r.version));
 for(const row of f.children)assert.equal(JSON.parse(row.payload).text.normalize('NFC'),JSON.parse(row.payload).text);
});

test('another typed or soft reference retains the entire checklist owner component',()=>{
 for(const reference of ['task_reminder','task_dependency','daily_review']){
  const f=fixture();let row;
  if(reference==='task_reminder')row=mixedEnvelope(reference,mixedId(2000),{task_id:f.ids[1],reminder_at:mixedNow});
  if(reference==='task_dependency')row=mixedEnvelope(reference,f.ids[1]+':'+f.ids[0],{task_id:f.ids[1],depends_on_task_id:f.ids[0]});
  if(reference==='daily_review')row=mixedEnvelope(reference,'2026-12-03',{date:'2026-12-03',summary:'Review',linked_task_ids:[f.ids[1]],linked_list_ids:[]});
  const p=canonicalSnapshot([...f.rows,row],'start_task',f.ids[0]);
  assert.ok(p.envelopes.includes(f.tasks[1]),reference);assert.ok(p.envelopes.includes(f.children[1]),reference);
  assert.ok(!p.envelopes.includes(f.tasks[2]),reference);assert.ok(!p.envelopes.includes(f.children[2]),reference);
 }
});

test('recurrence creation keeps every checklist uniqueness barrier',()=>{
 const f=fixture();f.rows[0]=replaceMixedPayload(f.tasks[0],{recurrence:'{"FREQ":"DAILY","INTERVAL":1}',
  recurrence_group_id:mixedId(900),canonical_occurrence_date:'2026-12-04',due_date:'2026-12-04',planned_date:'2026-12-04'});
 for(const action of ['complete_task','cancel_task']){
  const p=canonicalSnapshot(f.rows,action,f.ids[0]);
  for(const row of f.rows)assert.ok(p.envelopes.includes(row),action);
 }
 const partial=f.rows.map((row,i)=>i===0?replaceMixedPayload(row,{recurrence:null}):row);
 assert.deepEqual(canonicalSnapshot(partial,'complete_task',f.ids[0]),{envelopes:partial});
});

test('task death barriers remain even when the delete carries a full otherwise plain task payload',()=>{
 for(const fullPayload of [false,true]){
  const f=fixture(),barrier={...f.tasks[2],operation:'delete',
   payload:fullPayload?f.tasks[2].payload:JSON.stringify({version:mixedVersion})};
  const rows=f.tasks.map((r,i)=>i===2?barrier:r),p=canonicalSnapshot(rows,'start_task',f.ids[0]);
  assert.equal(p.snapshot_scope,'independent_tasks_v2');assert.ok(p.envelopes.includes(barrier));
  assert.deepEqual(p.observed_versions,rows.map(r=>r.version));
 }
});

test('actual original lifecycle outputs match with omitted multilingual checklist components',native,()=>{
 for(const uuid4 of [false,true]){
  const f=fixture(uuid4);let rows=f.rows;
  for(const action of ['start_task','pause_task','complete_task','reopen_task','cancel_task','reopen_task']){
   const {response,selected}=compare(rows,action,f.ids[0]);assert.ok(response);
   assert.equal(selected.envelopes.length,2);
   const merged=new Map(rows.map(r=>[r.entity_type+':'+r.entity_id,r]));
   for(const row of response.envelopes)merged.set(row.entity_type+':'+row.entity_id,row);
   rows=[...merged.values()];
  }
 }
});

test('late malformed and unusual children retain original validation and error precedence',native,()=>{
 const patches=[{text:42},{text:' '},{text:'\u200b'},{text:'abc\u202e'},
  {text:'a\u200db'},{text:'e\u0301'},{text:'\ud800'},{text:'x'.repeat(1001)},
  {position:-1},{position:.5},{position:Number.MAX_SAFE_INTEGER+1},
  {completed_at:'invalid'},{created_at:'2026-02-30T06:00:00.000Z'},
  {updated_at:null},{id:mixedId(9999)},{future_key:true}];
 for(const patch of patches){
  const f=fixture(),late=replaceMixedPayload(f.children[5],patch);
  const rows=f.rows.map(r=>r===f.children[5]?late:r);
  const p=canonicalSnapshot(rows,'start_task',f.ids[0]);
  assert.ok(p.envelopes.includes(late),JSON.stringify(patch));
  assert.ok(p.envelopes.includes(f.tasks[5]),JSON.stringify(patch));
  compare(rows,'start_task',f.ids[0],{scope:p.snapshot_scope!==undefined});
 }
});

test('omitted checklist clocks preserve detached retry floor and operational holds',native,()=>{
 for(const version of ['9000000000000_6789_fffffffffffffffe',
  '9999913600000_0000_abcdabcdabcdabcd','9999913599999_9999_abcdabcdabcdabcd']){
  const f=fixture(),late={...replaceMixedPayload(f.children[5],{version}),version};
  const rows=f.rows.map(r=>r===f.children[5]?late:r),p=canonicalSnapshot(rows,'start_task',f.ids[0]);
  assert.ok(!p.envelopes.includes(late));assert.ok(p.observed_versions.includes(version));
  const result=compare(rows,'start_task',f.ids[0]);
  if(version.startsWith('9000'))assert.ok(result.response);else assert.equal(result.status,1);
 }
});

test('missing/deleted owners, ownerless child deletes, future schema and payload clocks keep original outcomes',native,()=>{
 const candidates=[];
 for(const kind of ['missing','deleted','child_delete','future','payload_clock']){
  const f=fixture();let rows=f.rows;
  if(kind==='missing')rows=rows.filter(r=>r!==f.tasks[5]);
  if(kind==='deleted')rows=rows.map(r=>r===f.tasks[5]?{...r,operation:'delete',payload:JSON.stringify({version:mixedVersion})}:r);
  if(kind==='child_delete')rows=rows.map(r=>r===f.children[5]?{...r,operation:'delete',payload:JSON.stringify({version:mixedVersion})}:r);
  if(kind==='future')rows=rows.map(r=>r===f.children[5]?{...r,payload_schema_version:SCHEMA_VERSION+1}:r);
  if(kind==='payload_clock')rows=rows.map(r=>r===f.children[5]?replaceMixedPayload(r,{version:'1796363000000_0002_fffffffffffffffe'}):r);
  candidates.push({rows,id:f.ids[0],kind});
 }
 for(const {rows,id,kind} of candidates){
  const selected=canonicalSnapshot(rows,'start_task',id);
  if(['missing','child_delete','future'].includes(kind))assert.equal(selected.snapshot_scope,undefined,kind);
  compare(rows,'start_task',id,{scope:selected.snapshot_scope!==undefined});
 }
});

test('actual retained tombstones preserve mixed incoming/outgoing graph rejection and standalone acceptance',native,()=>{
 for(const index of [11,1,2,6]){
  const f=canonicalMixedFixture();
  const rows=f.rows.map(r=>r.entity_type==='task'&&r.entity_id===f.t[index]?
   {...r,operation:'delete',payload:JSON.stringify({version:mixedVersion})}:r);
  const selected=canonicalSnapshot(rows,'start_task',f.t[0]);
  assert.ok(selected.envelopes.some(r=>r.entity_id===f.t[index]&&r.operation==='delete'));
  compare(rows,'start_task',f.t[0],{scope:selected.snapshot_scope!==undefined});
 }
});

test('actual cloud-created UUIDv4 tasks keep component data, account boundaries and receipt replay',native,async()=>{
 const s=new CloudStore(':memory:',{clock:()=>Date.parse(mixedNow)});
 try{
  const account=s.createAccount('component@quality-lab.invalid','Synthetic component fixture password');
  const tasks=Array.from({length:3},(_,i)=>JSON.parse(invokeCloudTool(s,account.id,'create_task',
   {title:'בדיקה '+i}).content[0].text).task);
  for(const [i,task] of tasks.entries()){
   assert.equal(task.id[14],'4');
   s.receive(account.id,mixedEnvelope('task_checklist_item',randomUUID(),{task_id:task.id,text:texts[i],position:i}));
  }
  const foreign=s.createAccount('component-foreign@quality-lab.invalid','Synthetic foreign component password');
  const foreignTask=JSON.parse(invokeCloudTool(s,foreign.id,'create_task',{title:'Foreign'}).content[0].text).task;
  const protectedRows=()=>s.all('SELECT * FROM entities WHERE account_id=? AND entity_id<>? ORDER BY entity_type,entity_id',account.id,tasks[0].id);
  const before=JSON.stringify(protectedRows());let calls=0;
  const args={id:tasks[0].id,request_id:'component-real-uuid4-0001'};
  const result=await executeCanonicalTransition(s,account.id,'start_task',args,{execute:async input=>{
   calls++;assert.equal(input.envelopes.length,2);assert.equal(input.observed_versions.length,6);
   return runCanonicalProcess(input);
  }});
  assert.equal(result.status,'in_progress');assert.equal(JSON.stringify(protectedRows()),before);
  assert.deepEqual(await executeCanonicalTransition(s,account.id,'start_task',args,{execute:()=>{throw Error('receipt replay spawned helper');}}),result);
  await assert.rejects(executeCanonicalTransition(s,account.id,'start_task',{id:foreignTask.id}),/task_not_found/);
  assert.equal(calls,1);assert.equal(s.entity(foreign.id,'task',foreignTask.id).title,'Foreign');
 }finally{s.close();}
});
