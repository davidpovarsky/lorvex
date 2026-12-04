import {test} from 'node:test';
import assert from 'node:assert/strict';
import {canonicalSnapshot,runCanonicalProcess} from './canonical.mjs';
import {canonicalMixedFixture,mixedEnvelope,mixedTask,mixedId,mixedNow,mixedVersion,
 replaceMixedPayload} from './canonical-mixed-fixtures.mjs';

const semantic=r=>({envelopes:r.envelopes,result:r.result,changed:r.changed});
const native={skip:!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE};
const request=(rows,action,id)=>({...canonicalSnapshot(rows,action,id),
 action,arguments:{id},now:mixedNow,timezone:'UTC',device_id:'lorvex-cloud-server'});
async function compare(rows,action,id,normalize=semantic){
 const projected=request(rows,action,id);
 assert.equal(projected.snapshot_scope,'independent_tasks_v2');
 const full={...projected,envelopes:rows};delete full.snapshot_scope;delete full.observed_versions;
 const expected=await runCanonicalProcess(full),actual=await runCanonicalProcess(projected);
 assert.deepEqual(normalize(actual),normalize(expected),action);
 return actual;
}

test('typed closure retains both dependency endpoints, soft review links and all non-task graphs',()=>{
 const {rows,t}=canonicalMixedFixture(),p=canonicalSnapshot(rows,'start_task',t[0]);
 assert.equal(p.snapshot_scope,'independent_tasks_v2');
 assert.deepEqual(p.envelopes,rows.filter(row=>!t.slice(10).includes(row.entity_id)));
 assert.deepEqual(p.observed_versions,rows.map(row=>row.version));
 for(const row of rows.filter(row=>row.entity_type!=='task'))assert.ok(p.envelopes.includes(row));
});

test('recurrence lineage retains otherwise plain endpoints and ambiguous metadata',()=>{
 const {rows,t}=canonicalMixedFixture();
 for(const key of ['spawned_from','recurrence_successor_id']){
  const modified=rows.map(row=>row.entity_id===t[6]?replaceMixedPayload(row,{[key]:t[10]}):row);
  const p=canonicalSnapshot(modified,'start_task',t[0]);
  assert.ok(p.envelopes.some(row=>row.entity_id===t[10]),key);
  assert.ok(!p.envelopes.some(row=>row.entity_id===t[11]),key);
 }
 for(const key of ['recurrence','recurrence_group_id','canonical_occurrence_date',
  'recurrence_instance_key','spawned_from_version']){
  const modified=rows.map(row=>row.entity_id===t[10]?replaceMixedPayload(row,{[key]:'invalid'}):row);
  assert.ok(canonicalSnapshot(modified,'start_task',t[0]).envelopes.includes(modified[10]),key);
 }
});

test('unknown, future, missing-reference and task-death states retain the original full snapshot',()=>{
 const {rows,t}=canonicalMixedFixture();
 const cases=[
  rows.map(row=>row.entity_id===t[11]?{...row,payload_schema_version:6}:row),
  [...rows,{...rows[0],entity_type:'entity_redirect'}],
  [...rows,{...rows[0],entity_type:'future_entity'}],
  rows.map(row=>row.entity_id===t[11]?{...row,operation:'delete',payload:JSON.stringify({version:mixedVersion})}:row),
  rows.filter(row=>row.entity_id!==t[1]),
  rows.filter(row=>row.entity_id!==t[4]),
  [...rows,mixedEnvelope('task_reminder',mixedId(998),{task_id:mixedId(999),reminder_at:mixedNow})],
  [...rows,{...mixedEnvelope('task_dependency',t[11]+':'+t[0],{task_id:t[11],depends_on_task_id:t[0]}),
   operation:'delete',payload:JSON.stringify({version:mixedVersion})}],
 ];
 for(const candidate of cases)assert.deepEqual(canonicalSnapshot(candidate,'complete_task',t[0]),{envelopes:candidate});
});

test('actual native mixed-graph outputs and HLC match full hydration for lifecycle changes',native,async()=>{
 const fixture=canonicalMixedFixture();let rows=fixture.rows;
 for(const action of ['start_task','pause_task','complete_task','reopen_task','cancel_task','reopen_task']){
  const output=await compare(rows,action,fixture.t[0]);
  if(action==='cancel_task'){
   const deleted=output.envelopes.filter(row=>row.entity_type==='task_dependency'&&row.operation==='delete');
   assert.deepEqual(new Set(deleted.map(row=>row.entity_id)),
    new Set([fixture.t[1]+':'+fixture.t[0],fixture.t[0]+':'+fixture.t[2]]));
  }
  const merged=new Map(rows.map(row=>[row.entity_type+':'+row.entity_id,row]));
  for(const row of output.envelopes)merged.set(row.entity_type+':'+row.entity_id,row);
  rows=[...merged.values()];
 }
});

test('actual recurring completion preserves successor and children with original fresh child identities',native,async()=>{
 const {rows,t}=canonicalMixedFixture(),existing=new Set(rows.map(row=>row.entity_id));
 // LifecycleSpawnSuccessor.copyChecklistItems/copyReminders mint native UUIDv7
 // identities. Validate those two fresh identities; compare every other byte,
 // including the deterministic successor task id, payloads and HLC sequence.
 const normalize=output=>{
  const copy=structuredClone(semantic(output)),fresh=new Set();
  const successor=copy.envelopes.find(row=>row.entity_type==='task'&&!existing.has(row.entity_id));
  assert.ok(successor);
  for(const kind of ['task_checklist_item','task_reminder']){
   const children=copy.envelopes.filter(row=>row.entity_type===kind&&!existing.has(row.entity_id));
   assert.equal(children.length,1,kind);
   const child=children[0],payload=JSON.parse(child.payload);
   assert.match(child.entity_id,/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
   assert.equal(payload.id,child.entity_id);assert.equal(payload.task_id,successor.entity_id);
   assert.ok(!fresh.has(child.entity_id));fresh.add(child.entity_id);
   child.entity_id='fresh-'+kind;payload.id=child.entity_id;child.payload=JSON.stringify(payload);
  }
  return copy;
 };
 const output=await compare(rows,'complete_task',t[6],normalize);
 const tasks=output.envelopes.filter(row=>row.entity_type==='task');
 assert.ok(tasks.length>=2,'recurring completion must create a successor');
 assert.ok(output.envelopes.some(row=>row.entity_type==='task_checklist_item'));
 assert.ok(output.envelopes.some(row=>row.entity_type==='task_reminder'));
});

test('actual tag-name convergence preserves task owners and canonical repairs',native,async()=>{
 const {rows,t}=canonicalMixedFixture(),tag=mixedId(101);
 rows.push(mixedEnvelope('tag',tag,{display_name:'project'}),
  mixedEnvelope('task_tag',t[10]+':'+tag,{task_id:t[10],tag_id:tag}));
 const output=await compare(rows,'start_task',t[0]);
 assert.ok(output.envelopes.some(row=>row.entity_type==='entity_redirect'),'original engine must resolve the collision');
});

test('actual malformed mixed records and missing references reject on both paths',native,async()=>{
 const {rows,t}=canonicalMixedFixture();
 const candidates=[
  rows.map(row=>row.entity_type==='habit'?replaceMixedPayload(row,{target_count:0}):row),
  rows.map(row=>row.entity_type==='calendar_event'?replaceMixedPayload(row,{start_time:'25:00'}):row),
  rows.map(row=>row.entity_type==='task_dependency'?replaceMixedPayload(row,{task_id:t[11]}):row),
  rows.filter(row=>row.entity_type!=='habit'),
 ];
 for(const candidate of candidates){
  const projected=request(candidate,'start_task',t[0]);
  const full={...projected,envelopes:candidate};delete full.snapshot_scope;delete full.observed_versions;
  await assert.rejects(runCanonicalProcess(full),/canonical_transition_rejected/);
  await assert.rejects(runCanonicalProcess(projected),/canonical_transition_rejected/);
 }
});

test('actual mixed graph preserves a future HLC on an omitted unrelated task',native,async()=>{
 const {rows,t}=canonicalMixedFixture(),future='9000000000000_6789_fffffffffffffffe';
 const changed=rows.map(row=>row.entity_id===t[11]?{...replaceMixedPayload(row,{version:future,
  content_version:future,schedule_version:future,lifecycle_version:future,archive_version:future}),version:future}:row);
 await compare(changed,'start_task',t[0]);
});


test('a missing daily-review soft reference preserves the accepted full-fallback behavior',native,async()=>{
 const {rows,t}=canonicalMixedFixture();
 const candidate=rows.map(row=>row.entity_type==='daily_review'?
  replaceMixedPayload(row,{linked_task_ids:[mixedId(999)]}):row);
 const full={envelopes:candidate,action:'start_task',arguments:{id:t[0]},now:mixedNow,
  timezone:'UTC',device_id:'lorvex-cloud-server'};
 const selected=request(candidate,'start_task',t[0]);
 assert.equal(selected.snapshot_scope,undefined);
 assert.deepEqual(semantic(await runCanonicalProcess(selected)),semantic(await runCanonicalProcess(full)));
});


test('operationally unusable omitted clocks retain the original native rejection',native,async()=>{
 for(const version of ['9999913600000_0000_abcdabcdabcdabcd','9999913599999_9999_abcdabcdabcdabcd']){
  const rows=[mixedTask(mixedId(1)),mixedTask(mixedId(2))];
  rows[1]={...replaceMixedPayload(rows[1],{version,content_version:version,
   schedule_version:version,lifecycle_version:version,archive_version:version}),version};
  const projected=request(rows,'start_task',mixedId(1));
  assert.equal(projected.envelopes.length,1);
  const full={...projected,envelopes:rows};delete full.snapshot_scope;delete full.observed_versions;
  await assert.rejects(runCanonicalProcess(full),/canonical_transition_rejected/);
  await assert.rejects(runCanonicalProcess(projected),/canonical_transition_rejected/);
 }
});


test('implicit reserved successor identity preserves advanced-row rejection and plain-row adoption',native,async()=>{
 // Produced by the original TaskRecurrenceSuccessorID for fixture t[6]/group900.
 const reserved='8982ed45-5185-8dce-b154-35822d3b73d6';
 for(const status of ['completed','open']){
  const {rows,t}=canonicalMixedFixture();
  rows.push(mixedTask(reserved,{status,completed_at:status==='completed'?mixedNow:null}));
  const selected=request(rows,'complete_task',t[6]);
  assert.ok(selected.envelopes.some(row=>row.entity_id===reserved));
  if(status==='completed'){
   const full={...selected,envelopes:rows};delete full.snapshot_scope;delete full.observed_versions;
   await assert.rejects(runCanonicalProcess(full),/canonical_transition_rejected/);
   await assert.rejects(runCanonicalProcess(selected),/canonical_transition_rejected/);
  }else{
   const result=await compare(rows,'complete_task',t[6]);
   const successor=result.envelopes.find(row=>row.entity_type==='task'&&row.entity_id===reserved);
   assert.ok(successor);assert.equal(JSON.parse(successor.payload).spawned_from,t[6]);
  }
 }
});
