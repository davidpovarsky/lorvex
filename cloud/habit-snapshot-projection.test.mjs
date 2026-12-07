import {SCHEMA_VERSION} from './store.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {readFileSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {canonicalSnapshot,canonicalHabitSnapshot} from './canonical.mjs';
import {canonicalMixedFixture,mixedEnvelope,mixedTask,mixedId,mixedNow,mixedVersion,
 replaceMixedPayload} from './canonical-mixed-fixtures.mjs';

const day='2026-12-04',scope='independent_tasks_for_habits_v1',contract='habit_completion_v1';
const executable=process.env.LORVEX_HABIT_PROJECTION_EXECUTABLE;
const expectedHelperSha=process.env.LORVEX_HABIT_PROJECTION_SHA256;
const evidence=process.env.LORVEX_HABIT_PROJECTION_EVIDENCE;
const baselineRoot=process.env.LORVEX_HABIT_PROJECTION_BASELINE_CLOUD;
const baseline=baselineRoot?await import(pathToFileURL(join(baselineRoot,'canonical.mjs')).href):null;
const native={skip:!executable};
const digest=bytes=>createHash('sha256').update(bytes).digest('hex');
const kindId=row=>row.entity_type+':'+row.entity_id;
const replace=replaceMixedPayload;

function fixture({value=2,skip=true,archived=false}={}){
 const habit=mixedId(200),list=mixedId(601),taskIds=[habit,mixedId(1),mixedId(2)];
 const tasks=taskIds.map((id,i)=>mixedTask(id,{list_id:i===2?list:'inbox'}));
 const children=tasks.map((row,i)=>mixedEnvelope('task_checklist_item',mixedId(700+i),
  {task_id:row.entity_id,text:'פעולה '+i,position:i}));
 const h=mixedEnvelope('habit',habit,{name:'הרגל محفوظ 😀',frequency_type:'daily',
  weekdays:[],target_count:3,per_period_target:1,position:0,archived});
 const history=[
  mixedEnvelope('habit_completion',habit+':2026-12-03',{habit_id:habit,completed_date:'2026-12-03',
   value:1,note:'Preserve older history',created_at:'2026-12-03T06:00:00.000Z'}),
  mixedEnvelope('habit_skip',habit+':2026-12-02',{habit_id:habit,skipped_date:'2026-12-02'}),
  mixedEnvelope('habit_reminder_policy',mixedId(201),{habit_id:habit,enabled:true,reminder_time:'09:00'})
 ];
 const completion=value===null?[]:[mixedEnvelope('habit_completion',habit+':'+day,{
  habit_id:habit,completed_date:day,value,note:'Keep note שלום e\u0301 😀',created_at:'2026-12-01T06:00:00.000Z'})];
 const skipped=skip?[mixedEnvelope('habit_skip',habit+':'+day,{habit_id:habit,skipped_date:day})]:[];
 return {habit,list,tasks,children,h,history,completion,skipped,
  rows:[...tasks,...children,mixedEnvelope('list',list,{name:'רשימה',position:0}),h,...history,...completion,...skipped]};
}
function common(action,id,date=day){
 return {action,arguments:{id,date},now:mixedNow,timezone:'UTC',
  device_id:'lorvex-cloud-server',command_contract:contract};
}
function requests(rows,action,id,date=day){
 const base=common(action,id,date);
 return {full:{...base,envelopes:rows},projected:{...base,...canonicalHabitSnapshot(rows,action,id)}};
}

test('selection: habit identity is independent of equal task IDs and all history stays byte-exact',()=>{
 for(const action of ['complete_habit','uncomplete_habit']){
  const f=fixture(),p=canonicalHabitSnapshot(f.rows,action,f.habit);
  assert.equal(p.snapshot_scope,scope);
  assert.deepEqual(p.envelopes,f.rows.filter(r=>!['task','task_checklist_item'].includes(r.entity_type)));
  assert.deepEqual(p.observed_versions,f.rows.map(r=>r.version));
  assert.ok(!p.envelopes.some(r=>r.entity_type==='task'&&r.entity_id===f.habit));
  for(const row of [f.h,...f.history,...f.completion,...f.skipped])assert.ok(p.envelopes.includes(row));
  assert.deepEqual(canonicalSnapshot(f.rows,action,f.habit),{envelopes:f.rows});
 }
 const f=fixture(),onlyHabit=f.rows.filter(r=>!['task','task_checklist_item'].includes(r.entity_type));
 assert.deepEqual(canonicalHabitSnapshot(onlyHabit,'complete_habit',f.habit),{envelopes:onlyHabit});
 for(const action of ['start_task','delete_habit','get_habit','future_action'])
  assert.deepEqual(canonicalHabitSnapshot(f.rows,action,f.habit),{envelopes:f.rows});
});

test('selection: one original closure retains hard and soft edges, recurrence, death barriers and reserved IDs',()=>{
 const f=canonicalMixedFixture(),death={...mixedTask(mixedId(810)),operation:'delete',
  payload:JSON.stringify({version:mixedVersion})};
 const reserved=mixedTask(mixedId(811).replace('-7000-','-8000-'));
 const rows=[...f.rows,death,reserved],p=canonicalHabitSnapshot(rows,'complete_habit',f.habit);
 assert.equal(p.snapshot_scope,scope);
 const omitted=new Set([f.t[8],f.t[10],f.t[11]]);
 assert.deepEqual(p.envelopes,rows.filter(r=>r.entity_type!=='task'||!omitted.has(r.entity_id)));
 assert.deepEqual(p.observed_versions,rows.map(r=>r.version));
 assert.ok(p.envelopes.includes(death));assert.ok(p.envelopes.includes(reserved));
 const independent=fixture(),badChild=replace(independent.children[1],{text:'\u200b'});
 const withBad=independent.rows.map(r=>r===independent.children[1]?badChild:r);
 const selected=canonicalHabitSnapshot(withBad,'uncomplete_habit',independent.habit);
 assert.ok(selected.envelopes.includes(badChild));
 assert.ok(selected.envelopes.includes(independent.tasks[1]));
 assert.ok(!selected.envelopes.includes(independent.tasks[0]));
});

test('selection: unknown, future, unresolved and raw-wire ambiguity remain with original validation',()=>{
 const f=fixture(),base=f.rows;
 const fullCases=[
  [...base,{...f.tasks[0],entity_type:'future_entity'}],
  base.map(r=>r===f.tasks[0]?{...r,payload_schema_version:SCHEMA_VERSION+1}:r),
  base.map(r=>r===f.tasks[0]?{...r,payload:'{'}:r),
  [...base,mixedEnvelope('task_reminder',mixedId(900),{task_id:mixedId(999),reminder_at:mixedNow})],
  [...base,{...mixedEnvelope('task_dependency',mixedId(1)+':'+mixedId(2),
   {task_id:mixedId(1),depends_on_task_id:mixedId(2)}),operation:'delete',payload:JSON.stringify({version:mixedVersion})}]
 ];
 for(const rows of fullCases)assert.deepEqual(canonicalHabitSnapshot(rows,'complete_habit',f.habit),{envelopes:rows});
 const variants=[
  r=>({...r,device_id:'א'.repeat(70)}),
  r=>({...r,device_id:'abc\ud800'}),
  r=>({...r,payload:r.payload.replace('"defer_count":0','"defer_count":0.0')}),
  r=>({...r,payload:JSON.stringify(JSON.parse(r.payload),null,2)}),
  r=>({...r,payload:'{"title":"earlier",'+r.payload.slice(1)}),
  r=>replace(r,{body:'\ud800'}),
  r=>replace(r,{rich_content:'{"schema":"unrecognized"}'}),
  r=>replace(r,{planned_date:day,planned_start_minutes:30,planned_end_minutes:null}),
  r=>({...r,payload_schema_version:4})
 ];
 for(const change of variants){
  const bad=change(f.tasks[0]),rows=base.map(r=>r===f.tasks[0]?bad:r);
  const p=canonicalHabitSnapshot(rows,'complete_habit',f.habit);
  assert.ok(p.envelopes.includes(bad));
  assert.ok(p.envelopes.includes(f.children[0]));
 }
 const missingList=base.filter(r=>r.entity_type!=='list');
 const selected=canonicalHabitSnapshot(missingList,'complete_habit',f.habit);
 assert.ok(selected.envelopes.includes(f.tasks[2]));
 assert.ok(selected.envelopes.includes(f.children[2]));
});

test('selection: every old task dispatch matches the unchanged original selector',{skip:!baseline},()=>{
 const f=fixture(),g=canonicalMixedFixture();
 const candidates=[f.rows,g.rows,
  f.rows.map(r=>r===f.tasks[0]?replace(r,{body:'\ud800'}):r),
  g.rows.filter(r=>r.entity_type!=='list'),
  [...f.rows,{...f.tasks[0],entity_type:'future_entity'}]];
 for(const rows of candidates){
  const id=rows.find(r=>r.entity_type==='task').entity_id;
  for(const action of ['start_task','pause_task','complete_task','cancel_task','reopen_task',
   'create_task','delete_task','complete_habit','uncomplete_habit'])
   assert.deepEqual(canonicalSnapshot(rows,action,id),baseline.canonicalSnapshot(rows,action,id),action);
 }
});

let runNumber=0;
function runActual(request,label){
 assert.ok(executable,'Actual new helper is required');
 assert.match(expectedHelperSha??'',/^[0-9a-f]{64}$/,'Pin the immutable new helper SHA256');
 assert.equal(digest(readFileSync(executable)),expectedHelperSha,'Native helper source binding changed');
 const input=JSON.stringify(request);
 assert.ok(Buffer.byteLength(input)<=32*1024*1024);
 const started=performance.now();
 const processResult=spawnSync(executable,[],{input,encoding:'utf8',timeout:15000,maxBuffer:32*1024*1024,
  env:{PATH:process.env.PATH,LANG:'C.UTF-8',TZ:request.timezone,
   ...(process.env.LD_LIBRARY_PATH?{LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH}:{})}});
 const elapsedMs=performance.now()-started,n=++runNumber;
 const receipt={n,label,helperSha256:expectedHelperSha,inputSha256:digest(input),
  inputBytes:Buffer.byteLength(input),envelopes:request.envelopes.length,
  observedVersions:request.observed_versions?.length??null,scope:request.snapshot_scope??null,
  status:processResult.status,signal:processResult.signal,error:processResult.error?.code??null,
  stdoutSha256:digest(processResult.stdout??''),stderrSha256:digest(processResult.stderr??''),elapsedMs,
  timingClaim:'Test execution only; not an uncontended performance measurement'};
 if(evidence){
  const stem=String(n).padStart(3,'0')+'-'+label.replace(/[^a-zA-Z0-9_-]/g,'_');
  writeFileSync(join(evidence,stem+'.input.json'),input+'\n');
  writeFileSync(join(evidence,stem+'.stdout'),processResult.stdout??'');
  writeFileSync(join(evidence,stem+'.stderr'),processResult.stderr??'');
  writeFileSync(join(evidence,stem+'.receipt.json'),JSON.stringify(receipt,null,2)+'\n');
 }
 console.log('HABIT_PROJECTION_PROCESS '+JSON.stringify(receipt));
 assert.equal(processResult.error,undefined,processResult.error?.message);
 assert.equal(processResult.signal,null);
 assert.equal(digest(readFileSync(executable)),expectedHelperSha);
 return {status:processResult.status,stdout:processResult.stdout,stderr:processResult.stderr,receipt};
}
function compareRequests(full,projected,label,{status=0,diagnostics=true}={}){
 const before=runActual(full,label+'-full');
 // A conservative full fallback is the exact same request. Reuse its actual
 // process result after a byte equality assertion, rather than rerunning it.
 const identical=JSON.stringify(full)===JSON.stringify(projected);
 const after=identical?before:runActual(projected,label+'-projected');
 if(status!==null)assert.equal(before.status,status,label+' full reference status');
 assert.equal(after.status,before.status,label+' exit status');
 if(diagnostics)assert.equal(after.stderr,before.stderr,label+' diagnostics');
 let response;
 if(before.status===0){
  const expected=JSON.parse(before.stdout),actual=JSON.parse(after.stdout);
  assert.equal(actual.snapshot_scope??null,projected.snapshot_scope??null,'exact capability acknowledgement');
  assert.equal(expected.snapshot_scope??null,null,'full reference has no projection capability');
  delete actual.snapshot_scope;delete expected.snapshot_scope;
  assert.equal(JSON.stringify(actual),JSON.stringify(expected),'complete native response except scope acknowledgement');
  response=actual;
 }else assert.equal(after.stdout,before.stdout,'rejected process output');
 console.log('HABIT_PROJECTION_PAIR '+JSON.stringify({label,full:before.receipt.n,projected:after.receipt.n,
  identicalRequestReused:identical,status:before.status,diagnosticsCompared:diagnostics}));
 return {response,full:before,projected:after};
}
function compare(rows,action,id,label,options={}){
 const pair=requests(rows,action,id);
 if(options.requiresProjection!==false)assert.equal(pair.projected.snapshot_scope,scope,label+' must exercise real omission');
 return compareRequests(pair.full,pair.projected,label,options);
}

test('native: complete and uncomplete retain original partial, no-op, metadata, skip and archive behavior',native,()=>{
 const cases=[
  ['partial-complete',{value:2,skip:true},'complete_habit',0],
  ['absent-complete',{value:null,skip:false},'complete_habit',0],
  ['equal-noop',{value:3,skip:true},'complete_habit',0],
  ['above-target',{value:5,skip:true},'complete_habit',0],
  ['present-uncomplete',{value:2,skip:true},'uncomplete_habit',0],
  ['absent-uncomplete',{value:null,skip:true},'uncomplete_habit',0],
  ['archived-complete',{value:2,skip:true,archived:true},'complete_habit',1],
  ['archived-uncomplete',{value:2,skip:true,archived:true},'uncomplete_habit',1]
 ];
 for(const [label,options,action,status] of cases){
  const f=fixture(options),out=compare(f.rows,action,f.habit,label,{status}).response;
  if(!out)continue;
  assert.equal(out.command_contract,contract);
  assert.deepEqual(out.result,{date:day,habit_id:f.habit});
  if(label==='partial-complete'){
   const row=out.envelopes.find(r=>r.entity_type==='habit_completion'&&r.entity_id===f.habit+':'+day);
   assert.ok(row);const p=JSON.parse(row.payload);assert.equal(p.value,3);
   assert.equal(p.note,JSON.parse(f.completion[0].payload).note);
   assert.equal(p.created_at,JSON.parse(f.completion[0].payload).created_at);
  }
  if(label==='present-uncomplete'){
   const row=out.envelopes.find(r=>r.entity_type==='habit_completion'&&r.operation==='delete');
   assert.ok(row);const p=JSON.parse(row.payload);
   assert.equal(p.value,2);assert.equal(p.note,JSON.parse(f.completion[0].payload).note);
  }
 }
});

test('native: mixed original graphs, recurrence, list repair, tombstones and history match full hydration',native,()=>{
 const f=canonicalMixedFixture();
 const current=mixedEnvelope('habit_completion',f.habit+':'+day,
  {habit_id:f.habit,completed_date:day,value:1,note:'Retained full current row'});
 const rows=[...f.rows,current],target=f.rows.find(r=>r.entity_type==='habit');
 const partial=rows.map(r=>r===target?replace(r,{target_count:3}):r);
 for(const action of ['complete_habit','uncomplete_habit'])compare(partial,action,f.habit,'mixed-'+action);
 const base=fixture(),death={...mixedTask(mixedId(810)),operation:'delete',payload:JSON.stringify({version:mixedVersion})};
 const reserved=mixedTask(mixedId(811).replace('-7000-','-8000-'));
 compare([...base.rows,death,reserved],'complete_habit',base.habit,'reserved-and-death');
 const deletedList=base.rows.map(r=>r.entity_type==='list'
  ?{...r,operation:'delete',payload:JSON.stringify({version:mixedVersion})}:r);
 compare(deletedList,'complete_habit',base.habit,'deleted-list-repair');
 const missingReference=[...base.rows,mixedEnvelope('daily_review','2026-12-03',{
  date:'2026-12-03',summary:'Original soft-reference fallback',linked_task_ids:[mixedId(999)],linked_list_ids:[]})];
 compare(missingReference,'complete_habit',base.habit,'missing-soft-reference',{requiresProjection:false});
});

test('native: omitted high-water clocks and rejected clock boundaries preserve original outcomes',native,()=>{
 for(const [label,version,status] of [
  ['far-future','9000000000000_6789_fffffffffffffffe',0],
  ['reserved-overflow','9999913600000_0000_abcdabcdabcdabcd',1],
  ['logical-overflow','9999913599999_9999_abcdabcdabcdabcd',1]
 ]){
  const f=fixture(),source=f.tasks[1],advanced={...replace(source,{version,content_version:version,
   schedule_version:version,lifecycle_version:version,archive_version:version}),version};
  const rows=f.rows.map(r=>r===source?advanced:r),p=canonicalHabitSnapshot(rows,'complete_habit',f.habit);
  assert.ok(!p.envelopes.includes(advanced));assert.deepEqual(p.observed_versions,rows.map(r=>r.version));
  compare(rows,'complete_habit',f.habit,label,{status});
 }
});

test('native: retained raw-wire and schema ambiguity preserve validation and conservative full fallback',native,()=>{
 const variants=[
  ['device-utf8',r=>({...r,device_id:'א'.repeat(70)}),1],
  ['decimal-integer',r=>({...r,payload:r.payload.replace('"defer_count":0','"defer_count":0.0')}),1],
  ['lone-surrogate',r=>replace(r,{body:'\ud800'}),1],
  ['pretty-valid',r=>({...r,payload:JSON.stringify(JSON.parse(r.payload),null,2)}),0],
  ['historical',r=>({...r,payload_schema_version:4}),null],
  ['future',r=>({...r,payload_schema_version:SCHEMA_VERSION+1}),null]
 ];
 for(const [label,change,status] of variants){
  const f=fixture(),bad=change(f.tasks[0]),rows=f.rows.map(r=>r===f.tasks[0]?bad:r);
  const p=canonicalHabitSnapshot(rows,'complete_habit',f.habit);
  assert.ok(p.envelopes.includes(bad));assert.ok(p.envelopes.includes(f.children[0]));
  compare(rows,'complete_habit',f.habit,label,{status,requiresProjection:label!=='future'});
 }
 // Existing dual-cause diagnostic precedence is deliberately not generalized:
 // full Apply may reject a malformed list before projected HLC preflight does.
 const f=fixture(),version='9999913600000_0000_abcdabcdabcdabcd';
 const rows=f.rows.map(r=>r===f.tasks[0]?{...replace(r,{version,content_version:version,
  schedule_version:version,lifecycle_version:version,archive_version:version}),version}:
  r.entity_type==='list'?replace(r,{name:' '}):r);
 compare(rows,'complete_habit',f.habit,'two-rejection-causes',{status:1,diagnostics:false});
});

test('native: original task family still matches its full path after shared selector factoring',native,()=>{
 const f=canonicalMixedFixture();let rows=f.rows;
 for(const action of ['start_task','pause_task','complete_task','reopen_task','cancel_task','reopen_task']){
  const base={action,arguments:{id:f.t[0]},now:mixedNow,timezone:'UTC',device_id:'lorvex-cloud-server'};
  const full={...base,envelopes:rows},projected={...base,...canonicalSnapshot(rows,action,f.t[0])};
  assert.equal(projected.snapshot_scope,'independent_tasks_v2');
  const result=compareRequests(full,projected,'old-'+action).response;
  assert.equal(result.command_contract,undefined);
  const merged=new Map(rows.map(r=>[kindId(r),r]));
  for(const row of result.envelopes)merged.set(kindId(row),row);
  rows=[...merged.values()];
 }
});
