import {test} from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {CloudStore} from './store.mjs';
import {canonicalSnapshot,executeCanonicalTransition} from './canonical.mjs';
import {mixedEnvelope,mixedTask,mixedId,mixedNow,replaceMixedPayload,
 canonicalMixedFixture} from './canonical-mixed-fixtures.mjs';

const native={skip:!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE};
function fixture(kind,change){
 const tasks=[1,2,3].map(n=>mixedTask(mixedId(n)));
 const child=mixedEnvelope('task_checklist_item',mixedId(100),
  {task_id:tasks[1].entity_id,text:'בדיקה',position:1});
 const original=kind==='task'?tasks[1]:child,row=change(original);
 const rows=[...tasks,child].map(item=>item===original?row:item);
 return {rows,row,target:tasks[0].entity_id,owner:tasks[1].entity_id,childId:child.entity_id};
}
function changeWire(row,defect){
 const task=row.entity_type==='task',key=task?'defer_count':'position',n=task?'0':'1';
 if(defect==='device_utf8')return {...row,device_id:'א'.repeat(70)};
 if(defect==='device_surrogate')return {...row,device_id:'abc\ud800'};
 if(defect==='decimal'||defect==='exponent'||defect==='negative_zero'){
  const value=defect==='decimal'?n+'.0':defect==='exponent'?n+'e0':'-0';
  return {...row,payload:row.payload.replace('"'+key+'":'+n,'"'+key+'":'+value)};
 }
 if(defect==='duplicate_depth')return {...row,payload:'{"'+(task?'title':'text')+'":'+
  '['.repeat(33)+'0'+']'.repeat(33)+','+row.payload.slice(1)};
 if(defect==='duplicate_valid')return {...row,payload:'{"'+(task?'title':'text')+'":"earlier",'+row.payload.slice(1)};
 if(defect==='pretty')return {...row,payload:JSON.stringify(JSON.parse(row.payload),null,2)};
 if(defect==='escaped_key')return {...row,payload:row.payload.replace(task?'"title":':'"text":',task?'"\\u0074itle":':'"\\u0074ext":')};
 throw Error(defect);
}
function input(rows,target,projected=true){
 return {action:'start_task',arguments:{id:target},now:mixedNow,timezone:'UTC',
  device_id:'lorvex-cloud-server',...(projected?canonicalSnapshot(rows,'start_task',target):{envelopes:rows})};
}
function execute(request){
 const result=spawnSync(process.env.LORVEX_CANONICAL_CORE_EXECUTABLE,[],{
  input:JSON.stringify(request),encoding:'utf8',timeout:15000,maxBuffer:8*1024*1024});
 assert.equal(result.error,undefined,result.error?.message);
 return {status:result.status,stderr:result.stderr,stdout:result.stdout};
}
function compare(f){
 const full=execute(input(f.rows,f.target,false)),selected=execute(input(f.rows,f.target));
 assert.equal(selected.status,full.status);assert.equal(selected.stderr,full.stderr);
 if(full.status===0){
  const a=JSON.parse(full.stdout),b=JSON.parse(selected.stdout);delete a.snapshot_scope;delete b.snapshot_scope;
  assert.equal(JSON.stringify(b),JSON.stringify(a));
 }else assert.equal(selected.stdout,full.stdout);
 return full;
}
function assertRetained(f){
 const selected=canonicalSnapshot(f.rows,'start_task',f.target);
 assert.ok(selected.envelopes.includes(f.row));
 assert.ok(selected.envelopes.some(r=>r.entity_id===f.owner));
 assert.ok(selected.envelopes.some(r=>r.entity_id===f.childId));
}

test('wire ambiguity retains the complete task/checklist component',()=>{
 for(const kind of ['task','task_checklist_item'])
 for(const defect of ['device_utf8','device_surrogate','decimal','exponent','negative_zero',
  'duplicate_depth','duplicate_valid','pretty','escaped_key']){
  assertRetained(fixture(kind,row=>changeWire(row,defect)));
 }
});

test('original device, integer-syntax and discarded-depth rejections survive projection',native,()=>{
 for(const kind of ['task','task_checklist_item'])
 for(const defect of ['device_utf8','device_surrogate','decimal','exponent','duplicate_depth']){
  const f=fixture(kind,row=>changeWire(row,defect));assertRetained(f);
  assert.equal(compare(f).status,1,kind+' '+defect);
 }
});

test('valid noncanonical JSON stays in the original parser with exact outcomes',native,()=>{
 for(const kind of ['task','task_checklist_item'])
 for(const defect of ['negative_zero','duplicate_valid','pretty','escaped_key']){
  const f=fixture(kind,row=>changeWire(row,defect));assertRetained(f);compare(f);
 }
});

test('every admitted payload string remains scalar-safe including escaped lone surrogates',native,()=>{
 for(const key of ['title','body','raw_input','ai_notes','last_defer_reason']){
  const f=fixture('task',row=>replaceMixedPayload(row,{[key]:'\ud800'}));
  assert.equal(f.row.payload,JSON.stringify(JSON.parse(f.row.payload)));
  assertRetained(f);assert.equal(compare(f).status,1,key);
 }
 const f=fixture('task_checklist_item',row=>replaceMixedPayload(row,{text:'\ud800'}));
 assertRetained(f);assert.equal(compare(f).status,1);
});

test('original UTF8 device boundary admits valid Hebrew and supplementary scalars',native,()=>{
 for(const kind of ['task','task_checklist_item'])
 for(const [device,valid] of [['א'.repeat(64),true],['א'.repeat(65),false],
  ['😀'.repeat(32),true],['😀'.repeat(33),false]]){
  const f=fixture(kind,row=>({...row,device_id:device}));
  const selected=canonicalSnapshot(f.rows,'start_task',f.target);
  assert.equal(selected.envelopes.includes(f.row),!valid);
  assert.equal(compare(f).status,valid?0:1);
 }
});

test('original native writer payloads satisfy the conservative raw representation subset',native,()=>{
 const source=mixedTask(mixedId(20),{body:'שָׁלוֹם مرحبا 检查 😀'});
 const response=execute(input([source],source.entity_id,false));assert.equal(response.status,0,response.stderr);
 const task=JSON.parse(response.stdout).envelopes.find(row=>row.entity_type==='task');
 assert.equal(task.payload,JSON.stringify(JSON.parse(task.payload)));
 const target=mixedTask(mixedId(21)),selected=canonicalSnapshot([target,task],'start_task',target.entity_id);
 assert.deepEqual(selected.envelopes,[target]);compare({rows:[target,task],target:target.entity_id});
 const f=canonicalMixedFixture(),recurring={...input(f.rows,f.t[6],false),action:'complete_task'};
 const result=execute(recurring);assert.equal(result.status,0,result.stderr);
 const children=JSON.parse(result.stdout).envelopes.filter(row=>row.entity_type==='task_checklist_item');
 assert.ok(children.length>0);
 for(const child of children)assert.equal(child.payload,JSON.stringify(JSON.parse(child.payload)));
});

test('rejected wire components commit no entity audit receipt or checkpoint changes',native,async()=>{
 for(const kind of ['task','task_checklist_item'])for(const defect of ['device_utf8','decimal']){
  const store=new CloudStore(':memory:',{clock:()=>Date.parse(mixedNow)});
  try{
   const account=store.createAccount('wire@quality-lab.invalid','Synthetic wire-only fixture password');
   const f=fixture(kind,row=>changeWire(row,defect));store.tx(()=>f.rows.forEach(row=>store.receive(account.id,row)));
   const dump=()=>JSON.stringify(['entities','changes','audit','receipts'].map(table=>
    [table,store.all('SELECT * FROM '+table+' ORDER BY rowid')]));
   const before=dump();
   await assert.rejects(executeCanonicalTransition(store,account.id,'start_task',
    {id:f.target,request_id:'wire-reject-'+kind+'-'+defect}),/canonical_transition_rejected/);
   assert.equal(dump(),before);
  }finally{store.close();}
 }
});
