import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync} from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {createCloudServer} from './server.mjs';
import {readHabitOrder} from './habit-order-read.mjs';
import {SCHEMA_VERSION} from './store.mjs';

const clock=Date.parse('2026-12-04T05:00:00.000Z'),day='2026-12-04',stamp=new Date(clock).toISOString();
const idFor=n=>'01966a3f-7c8b-7d4e-8f3a-'+n.toString(16).padStart(12,'0');
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens','entities','changes','receipts','audit','sqlite_sequence'];
const current=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
const original=process.env.LORVEX_HABIT_OLD_NATIVE_EXECUTABLE;
const originalSHA='348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8';
const hash=data=>createHash('sha256').update(data).digest('hex');

async function fixture(t,names){
  assert.ok(current,'A source-qualified current helper is required; this contract may not silently skip');
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;
  t.after(()=>{process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;});
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://habit-order.example.invalid/cloud',clock:()=>clock});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));t.after(()=>app.close());
  const account=app.store.createAccount('habit-order-contract@example.invalid','Synthetic habit order contract password');
  const token=app.store.issueToken(account.id).access_token;
  const rows=names.map((name,i)=>{
    const id=idFor(13000+i);
    return app.store.writeEntity(account.id,'habit',id,{id,name,icon:'💧',cue:'Keep\n  authored bytes',
      frequency_type:'daily',weekdays:[],per_period_target:1,target_count:3,archived:false,position:0,
      created_at:stamp,updated_at:stamp}).entity;
  });
  const post=async(expectedStatus=200)=>{
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/v1/tools/call',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+token},
      body:JSON.stringify({name:'list_habits',arguments:{date:day}})
    });
    assert.equal(response.status,expectedStatus);return response.json();
  };
  const rpc=async(name='list_habits',args={date:day})=>{
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+token},
      body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/call',params:{name,arguments:args}})
    });
    assert.equal(response.status,200);const body=await response.json();
    assert.equal(body.id,1);assert.equal(body.error,undefined);return body.result;
  };
  const snapshot=()=>JSON.stringify({tables:Object.fromEntries(tables.map(table=>
    [table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    physical:app.store.previousPhysical,counter:app.store.counter,
    total:app.store.get('SELECT total_changes() AS n').n});
  const metadata=()=>new Map(app.store.all(
    'SELECT entity_type,entity_id,version,payload,payload_schema_version,device_id FROM entities WHERE account_id=? AND entity_type=? AND operation=?',
    account.id,'habit','upsert').map(row=>['habit:'+row.entity_id,row]));
  const catalog=()=>app.store.list(account.id,'habit');
  return {store:app.store,account,rows,post,rpc,snapshot,metadata,catalog};
}

test('habit order read: actual original normalization orders raw authored rows without rewriting them',async t=>{
  const f=await fixture(t,['  E\u0301nergie  ','Zeta']),before=f.snapshot();
  const response=await f.post();assert.equal(response.isError,false,JSON.stringify(response));
  const actual=JSON.parse(response.content[0].text);
  assert.deepEqual(actual,{date:day,habits:[f.rows[1],f.rows[0]].map(row=>({...row,completed:false}))});
  assert.equal(actual.habits[1].name,'  E\u0301nergie  ','Ordering must not rewrite the public authored field');
  assert.equal(f.snapshot(),before);
});

test('habit order read: real normalized-name merge is explicit reconciliation rather than an invented ID mapping',async t=>{
  const f=await fixture(t,['Straße','STRASSE']),captured=f.catalog(),before=f.snapshot();
  const internal=await readHabitOrder(day,captured,f.metadata());
  assert.equal(internal.status,'deferred');assert.equal(internal.reason,'reconciliation_required');
  assert.deepEqual(internal.catalog,captured);
  console.log('HABIT_ORDER_COMPATIBILITY '+JSON.stringify({status:internal.status,reason:internal.reason}));
  const response=await f.post();assert.equal(response.isError,false);
  assert.deepEqual(JSON.parse(response.content[0].text),{
    date:day,habits:captured.map(row=>({...row,completed:false}))
  });
  assert.equal(f.snapshot(),before,'Original native reconciliation is disposable; cloud state is unchanged');
});

test('habit order read: the immutable original helper surfaces its real new-command refusal',async t=>{
  const f=await fixture(t,['Zulu','Alpha']);
  assert.ok(original,'The immutable original helper is required; refusal may not be mocked or skipped');
  assert.equal(hash(readFileSync(original)),originalSHA);
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=original;
  const created=await f.rpc('create_task',{title:'Original helper operational control'});
  assert.equal(created.isError,false,JSON.stringify(created));
  const task=JSON.parse(created.content[0].text).task;
  const started=await f.rpc('start_task',{id:task.id,request_id:'habit-order-old-helper-control'});
  assert.equal(started.isError,false,JSON.stringify(started));
  assert.equal(JSON.parse(started.content[0].text).task.status,'in_progress');
  const before=f.snapshot();
  assert.deepEqual(await f.post(422),{error:'canonical_transition_rejected'});
  const response=await f.rpc();
  assert.equal(response.isError,true);
  assert.equal(response.content[0].text,'canonical_transition_rejected');
  assert.equal(hash(readFileSync(original)),originalSHA);
  assert.equal(f.snapshot(),before);
});

test('habit order read: a real metadata version change returns one captured snapshot then refreshes',async t=>{
  const f=await fixture(t,['Zulu','Alpha']),captured=f.catalog(),originalAll=f.store.all;
  let changed=false,afterWrite;
  f.store.all=function(sql,...args){
    if(!changed&&/SELECT entity_type,entity_id,version,payload,payload_schema_version,device_id FROM entities/.test(sql)){
      changed=true;
      f.store.writeEntity(f.account.id,'habit',captured[0].id,{...captured[0],name:'A renamed habit'});
      afterWrite=f.snapshot();
    }
    return originalAll.call(this,sql,...args);
  };
  let response;
  try{response=await f.post();}finally{f.store.all=originalAll;}
  assert.equal(changed,true,'The real SQLite write occurred; no captured return value was mocked');
  assert.equal(response.isError,false);
  assert.deepEqual(JSON.parse(response.content[0].text),{date:day,habits:captured.map(row=>({...row,completed:false}))});
  assert.equal(f.snapshot(),afterWrite);
  const fresh=await f.post();assert.equal(fresh.isError,false);
  const expected=f.catalog().sort((a,b)=>a.name==='A renamed habit'?-1:b.name==='A renamed habit'?1:0);
  assert.deepEqual(JSON.parse(fresh.content[0].text),{date:day,habits:expected.map(row=>({...row,completed:false}))});
});

test('habit order read: tied catalogs retain the constant account query budget and exclude unrelated tasks',async t=>{
  const names=Array.from({length:120},(_,i)=>'Habit '+String(119-i).padStart(3,'0'));
  const f=await fixture(t,names);
  const unrelated=await f.rpc('create_task',{title:'Unrelated task'});
  assert.equal(unrelated.isError,false,JSON.stringify(unrelated));
  const before=f.snapshot(),queries=[],all=f.store.all,get=f.store.get;
  f.store.all=function(sql,...args){queries.push({sql,args});return all.call(this,sql,...args);};
  f.store.get=function(sql,...args){queries.push({sql,args});return get.call(this,sql,...args);};
  let response;
  try{response=await f.post();}finally{f.store.all=all;f.store.get=get;}
  assert.equal(response.isError,false,JSON.stringify(response));
  assert.ok(queries.length<=4,'No per-row account read or extra task snapshot is introduced');
  assert.ok(queries.filter(q=>/payload_schema_version/.test(q.sql)).length<=1);
  assert.ok(queries.every(q=>!q.args.includes('task')),'The native read capture cannot load unrelated tasks');
  const actual=JSON.parse(response.content[0].text);
  assert.deepEqual(actual.habits.map(row=>row.id),[...f.rows].reverse().map(row=>row.id));
  assert.equal(f.snapshot(),before);
  assert.equal(SCHEMA_VERSION,6,'Fixture binds the currently qualified payload generation');
});


// Negative transport fixtures execute the source-qualified real helper first.
// They alter only that acknowledgment after recording its successful response;
// they never stand in for a successful native ordering or persistence engine.
function faultyAcknowledgment(t,body){
  const dir=mkdtempSync(path.join(os.tmpdir(),'lorvex-habit-order-transport-'));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const marker=path.join(dir,'actual-native-responses.jsonl'),script=path.join(dir,'fault.mjs');
  const source='#!'+process.execPath+'\n'+
    "import {spawnSync} from 'node:child_process';\n"+
    "import {appendFileSync} from 'node:fs';\n"+
    "const chunks=[];for await(const chunk of process.stdin)chunks.push(chunk);\n"+
    'const child=spawnSync('+JSON.stringify(current)+',[],{input:Buffer.concat(chunks),encoding:"utf8",maxBuffer:33554432,timeout:10000});\n'+
    'if(child.error||child.status!==0){process.stderr.write(child.stderr||String(child.error));process.exit(child.status||17);}\n'+
    'const response=JSON.parse(child.stdout);\n'+
    'appendFileSync('+JSON.stringify(marker)+',JSON.stringify(response)+"\\n");\n'+body+'\n';
  writeFileSync(script,source,{mode:0o700});
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=script;
  return {assertActual(f,count){
    const lines=readFileSync(marker,'utf8').trim().split('\n').map(JSON.parse);
    assert.equal(lines.length,count,'Both wrappers reached the genuine helper before the transport fault');
    for(const actual of lines)assert.deepEqual(actual,{
      command_contract:'habit_order_read_v1',
      result:{date:day,status:'materialized',ordered_ids:[f.rows[1].id,f.rows[0].id],reason:null}
    });
  }};
}
async function expectWrapperError(f,status,error){
  assert.deepEqual(await f.post(status),{error});
  const response=await f.rpc();assert.equal(response.isError,true);
  assert.equal(response.content[0].text,error);
}

test('habit order transport: exact contract date keys unique IDs and membership reject altered real acknowledgments',async t=>{
  const variants=[
    'response.command_contract="other_contract";',
    'response.result.date="2026-12-05";',
    'response.result.status="unknown";',
    'response.envelopes=[];',
    'response.result.version="unexpected";',
    'delete response.result.reason;',
    'response.result.ordered_ids=null;',
    'response.result.ordered_ids="not-an-array";',
    'response.result.ordered_ids=[response.result.ordered_ids[0],response.result.ordered_ids[0]];',
    'response.result.ordered_ids=[response.result.ordered_ids[0]];',
    'response.result.ordered_ids=[response.result.ordered_ids[0],"foreign-id"];',
    'response.result.ordered_ids=[response.result.ordered_ids[0],7];',
    'response.result.reason="unexpected";',
    'response.result.status="deferred";response.result.reason="reconciliation_required";',
    'response.result.status="deferred";response.result.ordered_ids=null;response.result.reason="unknown";'
  ];
  for(const change of variants){
    const f=await fixture(t,['Zulu','Alpha']),before=f.snapshot();
    const fault=faultyAcknowledgment(t,change+'\nprocess.stdout.write(JSON.stringify(response));');
    await expectWrapperError(f,502,'invalid_habit_order_response');fault.assertActual(f,2);
    assert.equal(f.snapshot(),before,'A rejected acknowledgment cannot mutate cloud rows or clocks');
  }
});

test('habit order transport: spawn process JSON and bounded-output failures propagate through both wrappers',async t=>{
  {
    const f=await fixture(t,['Zulu','Alpha']),before=f.snapshot();
    process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'missing-habit-order-'+process.pid);
    await expectWrapperError(f,503,'canonical_core_unavailable');
    assert.equal(f.snapshot(),before);
  }
  for(const variant of [
    {status:422,error:'canonical_transition_rejected',body:'process.exit(17);'},
    {status:502,error:'invalid_canonical_response',body:'process.stdout.write("not-json");'},
    {status:502,error:'canonical_error_output_too_large',body:'process.stderr.write("x".repeat(65537));'},
    {status:502,error:'canonical_output_too_large',body:'process.stdout.write(" ".repeat(33554433));'}
  ]){
    const f=await fixture(t,['Zulu','Alpha']),before=f.snapshot(),fault=faultyAcknowledgment(t,variant.body);
    await expectWrapperError(f,variant.status,variant.error);fault.assertActual(f,2);
    assert.equal(f.snapshot(),before,'Operational failure is not a compatibility fallback');
  }
});

test('habit order transport: the unchanged original fifteen-second deadline remains an explicit error',async t=>{
  const f=await fixture(t,['Zulu','Alpha']),before=f.snapshot();
  const fault=faultyAcknowledgment(t,'setInterval(()=>{},1000);'),started=performance.now();
  const response=await f.rpc();assert.equal(response.isError,true);
  assert.equal(response.content[0].text,'canonical_transition_timeout');
  assert.ok(performance.now()-started>=14900,'The original 15000 ms boundary is not shortened for this test');
  fault.assertActual(f,1);assert.equal(f.snapshot(),before);
});
