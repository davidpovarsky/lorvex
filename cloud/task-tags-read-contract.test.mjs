import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync} from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {createCloudServer} from './server.mjs';
import {SYNC_SCHEMA_HEADER} from './sync-wire.mjs';

const current=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const inputBytes=readFileSync(new URL('./fixtures/task-tag-order-inputs-v1.json',import.meta.url));
assert.equal(hash(inputBytes),'bd799d82173986bb7785f123e28be13c4c537af980c6e0135da84d7e3bec9727');
const inputs=JSON.parse(inputBytes);
const observed=JSON.parse(readFileSync(new URL('./fixtures/task-tag-order-observation-v1.json',import.meta.url)));
const source=inputs.fixtures.find(row=>row.name==='equal_time_uses_original_ascii_lookup');
const expected=observed.fixtures.find(row=>row.name===source.name).tags;

async function fixture(t,{empty=false}={}){
  assert.ok(current,'A genuine source-qualified current helper is required; no silent skip');
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;
  t.after(()=>{process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;});
  let now=Date.parse('2026-12-04T06:00:00.000Z'),request=0;
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://task-tag-contract.example.invalid/cloud',clock:()=>now});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));t.after(()=>app.close());
  const account=app.store.createAccount('tag-contract@example.invalid','Synthetic tag contract password');
  const write=app.store.issueToken(account.id).access_token;
  const read=app.store.issueToken(account.id,null,'lorvex.read').access_token;
  const post=async(route,body,status=200,token=read)=>{
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+route,{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+token,
        [SYNC_SCHEMA_HEADER]:'6'},body:JSON.stringify(body),signal:AbortSignal.timeout(25_000)});
    const value=await response.json();assert.equal(response.status,status,JSON.stringify(value));
    assert.equal(response.headers.get('cache-control'),'no-store');return value;
  };
  const push=async(envelopes,token=write)=>{
    now+=1;const result=await post('/cloud/v1/sync/push',{
      request_id:'tag-contract-'+(++request),envelopes},200,token);
    assert.equal(result.results.length,envelopes.length);
    assert.ok(result.results.every(row=>row.status==='accepted'),JSON.stringify(result));
  };
  const selected=empty?inputs.fixtures[0]:source;await push(selected.envelopes);
  const rest=(status=200)=>post('/cloud/v1/tools/call',{
    name:'get_task',arguments:{id:selected.task_id}},status);
  const rpc=async(name='get_task',args={id:selected.task_id},token=read)=>{
    const id=++request,response=await post('/cloud/mcp',{jsonrpc:'2.0',id,method:'tools/call',
      params:{name,arguments:args}},200,token);
    assert.equal(response.id,id);assert.equal(response.error,undefined);return response.result;
  };
  const snapshot=()=>JSON.stringify({tables:Object.fromEntries([
    'accounts','oauth_clients','oauth_requests','oauth_codes','tokens','entities','changes','receipts','audit','sqlite_sequence'
  ].map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    physical:app.store.previousPhysical,counter:app.store.counter,total:app.store.get('SELECT total_changes() AS n').n});
  return {app,store:app.store,account,write,push,rest,rpc,snapshot};
}

async function expectError(f,status,error,mcpError=error){
  assert.deepEqual(await f.rest(status),{error});
  const result=await f.rpc();assert.equal(result.isError,true);assert.equal(result.content[0].text,mcpError);
}

// Every altered reply first comes from the actual new original-store reader.
function acknowledgment(t,body){
  const dir=mkdtempSync(path.join(os.tmpdir(),'lorvex-task-tags-transport-'));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const marker=path.join(dir,'actual-native.jsonl'),script=path.join(dir,'fault.mjs');
  writeFileSync(script,'#!'+process.execPath+'\n'+
    "import {spawnSync} from 'node:child_process';\nimport {appendFileSync} from 'node:fs';\n"+
    'const chunks=[];for await(const chunk of process.stdin)chunks.push(chunk);\n'+
    'const input=Buffer.concat(chunks),request=JSON.parse(input);\n'+
    'const child=spawnSync('+JSON.stringify(current)+',[],{input,encoding:"utf8",maxBuffer:33554432,timeout:10000});\n'+
    'if(child.error||child.status!==0){process.stderr.write(child.stderr||String(child.error));process.exit(child.status||17);}\n'+
    'const response=JSON.parse(child.stdout);\n'+
    'appendFileSync('+JSON.stringify(marker)+',JSON.stringify({request,response})+"\\n");\n'+body+'\n',{mode:0o700});
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=script;
  return {records(count){
    const records=readFileSync(marker,'utf8').trim().split('\n').map(JSON.parse);
    assert.equal(records.length,count,'Every corruption follows an actual original-store read');
    for(const r of records){
      assert.equal(r.request.action,'read_task_tags');
      assert.equal(r.response.command_contract,'task_tags_read_v1');
      assert.equal(r.response.result.status,'materialized');assert.equal(r.response.result.reason,null);
      assert.deepEqual(r.response.result.tasks.find(task=>task.id===source.task_id).tags,expected);
    }
    return records;
  }};
}

test('task tags capture only selected task roots and original parents, retaining the account tag catalog',async t=>{
  const f=await fixture(t),unrelated=inputs.fixtures.find(row=>row.name==='one_tag_control');
  await f.push(unrelated.envelopes);
  const foreign=f.store.createAccount('foreign-tag-contract@example.invalid','Synthetic foreign tag password');
  await f.push(source.envelopes,f.store.issueToken(foreign.id).access_token);
  const before=f.snapshot(),recorder=acknowledgment(t,'process.stdout.write(JSON.stringify(response));');
  const response=await f.rest();assert.deepEqual(JSON.parse(response.content[0].text).task.tags,expected);
  const request=recorder.records(1)[0].request;
  assert.deepEqual(Object.keys(request).sort(),['action','arguments','command_contract','device_id','envelopes'].sort());
  assert.deepEqual(request.arguments,{id:'captured_tasks'});
  assert.deepEqual(request.envelopes.filter(row=>row.entity_type==='task').map(row=>row.entity_id),[source.task_id]);
  assert.deepEqual(request.envelopes.filter(row=>row.entity_type==='list').map(row=>row.entity_id),
    source.envelopes.filter(row=>row.entity_type==='list').map(row=>row.entity_id));
  assert.equal(request.envelopes.filter(row=>row.entity_type==='tag').length,source.tag_ids.length+unrelated.tag_ids.length);
  assert.equal(request.envelopes.filter(row=>row.entity_type==='task_tag').length,source.tag_ids.length);
  for(const row of request.envelopes){
    const stored=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
      f.account.id,row.entity_type,row.entity_id);
    assert.equal(row.payload,stored.payload);assert.equal(row.version,stored.version);
  }
  assert.equal(f.snapshot(),before);
});

test('task tags empty relationship keeps the original read without an available helper',async t=>{
  const f=await fixture(t,{empty:true}),before=f.snapshot();
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'absent-tag-empty-'+process.pid);
  const rest=await f.rest(),mcp=await f.rpc();
  assert.equal(rest.isError,false);assert.deepEqual(JSON.parse(rest.content[0].text).task.tags,[]);
  assert.deepEqual(mcp,rest);assert.equal(f.snapshot(),before);
});

test('task tags genuine collision remains explicit reconciliation with every raw row intact',async t=>{
  const f=await fixture(t),original=source.envelopes.find(row=>row.entity_type==='tag');
  const id='00000001-0000-4000-8000-000000000001',version='1796364000001_0002_fffffffffffffffe';
  await f.push([{...original,entity_id:id,version,payload:JSON.stringify({...JSON.parse(original.payload),id,version})}]);
  const before=f.snapshot();await expectError(f,409,'task_tags_reconciliation_required');assert.equal(f.snapshot(),before);
});

test('task tags original348 helper is operational and genuinely refuses the additive read',async t=>{
  const f=await fixture(t),helper=process.env.LORVEX_TASK_TAGS_OLD_NATIVE_EXECUTABLE;
  assert.ok(helper,'Exact immutable348 is required, not a skip');
  const expectedSHA='348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8';
  assert.equal(hash(readFileSync(helper)),expectedSHA);process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=helper;
  const started=await f.rpc('start_task',{id:source.task_id,request_id:'original348-tag-control'},f.write);
  assert.equal(started.isError,false,JSON.stringify(started));
  assert.equal(JSON.parse(started.content[0].text).task.status,'in_progress');
  const before=f.snapshot();await expectError(f,422,'canonical_transition_rejected');
  assert.equal(f.snapshot(),before);assert.equal(hash(readFileSync(helper)),expectedSHA);
});

test('task tags transport validates genuine response contract, exact membership, versions and arrays',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const variants=[
    'response.command_contract="other";','response.envelopes=[];',
    'response.result.extra=true;','delete response.result.tasks;','delete response.result.reason;',
    'response.result.status="unknown";','response.result.reason="reconciliation_required";',
    'response.result.tasks=[];','response.result.tasks.push(response.result.tasks[0]);',
    'response.result.tasks[0].id="foreign";','response.result.tasks[0].source_version="unbound";',
    'response.result.tasks[0].extra=true;','response.result.tasks[0].tags=null;','response.result.tasks[0].tags=[];',
    'response.result.tasks[0].tags=[42];','response.result.tasks[0].tags=["same","same"];',
    'response.result.status="deferred";response.result.tasks=null;response.result.reason="unknown";'
  ];
  for(const change of variants){
    const recorder=acknowledgment(t,change+'\nprocess.stdout.write(JSON.stringify(response));');
    await expectError(f,502,'invalid_task_tags_response');recorder.records(2);assert.equal(f.snapshot(),before);
  }
});

test('task tags SQLite capture and real process failures reach the existing REST and MCP error mapping',async t=>{
  const f=await fixture(t),before=f.snapshot(),all=f.store.all;
  f.store.all=function(sql,...args){
    if(sql.includes("entity_type IN ('list','tag','task_tag')"))return all.call(this,'SELECT * FROM task_tags_missing_table');
    return all.call(this,sql,...args);
  };
  try{await expectError(f,500,'internal_error','tool_failed');}finally{f.store.all=all;}
  assert.equal(f.snapshot(),before);
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'absent-tag-process-'+process.pid);
  await expectError(f,503,'canonical_core_unavailable');assert.equal(f.snapshot(),before);
  for(const fault of [{status:422,error:'canonical_transition_rejected',body:'process.exit(17);'},
    {status:502,error:'invalid_canonical_response',body:'process.stdout.write("not-json");'}]){
    const recorder=acknowledgment(t,fault.body);await expectError(f,fault.status,fault.error);
    recorder.records(2);assert.equal(f.snapshot(),before);
  }
});

test('task tags keeps the actual original fifteen-second helper deadline',async t=>{
  const f=await fixture(t),before=f.snapshot(),recorder=acknowledgment(t,'setInterval(()=>{},1000);');
  const started=performance.now(),result=await f.rpc();assert.equal(result.isError,true);
  assert.equal(result.content[0].text,'canonical_transition_timeout');assert.ok(performance.now()-started>=14900);
  recorder.records(1);assert.equal(f.snapshot(),before);
});

test('task tags selected capture excludes more than one hundred thousand unrelated valid relationships',
  {timeout:60_000},async t=>{
  const f=await fixture(t),count=100_005;
  const originalTask=source.envelopes.find(row=>row.entity_type==='task');
  const originalEdge=source.envelopes.find(row=>row.entity_type==='task_tag');
  const tagID=JSON.parse(originalEdge.payload).tag_id;
  const ids="WITH RECURSIVE numbers(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM numbers WHERE n<?), "+
    "ids(id) AS (SELECT printf('00000070-0000-4000-8000-%012x',n) FROM numbers) ";
  // Replicate actual valid fixture rows; every unrelated edge has its real task
  // and existing tag parent. This is fixture population, not a fabricated read.
  f.store.tx(()=>{
    f.store.run(ids+"INSERT INTO entities SELECT e.account_id,e.entity_type,ids.id,e.version,e.operation,"+
      "json_set(e.payload,'$.id',ids.id),e.payload_schema_version,e.device_id,e.changed "+
      "FROM entities e CROSS JOIN ids WHERE e.account_id=? AND e.entity_type='task' AND e.entity_id=?",
      count,f.account.id,originalTask.entity_id);
    f.store.run(ids+"INSERT INTO entities SELECT e.account_id,e.entity_type,ids.id||':'||?,e.version,e.operation,"+
      "json_set(e.payload,'$.task_id',ids.id),e.payload_schema_version,e.device_id,e.changed "+
      "FROM entities e CROSS JOIN ids WHERE e.account_id=? AND e.entity_type='task_tag' AND e.entity_id=?",
      count,tagID,f.account.id,originalEdge.entity_id);
  });
  assert.equal(f.store.get("SELECT count(*) AS n FROM entities WHERE account_id=? AND entity_type='task_tag'",
    f.account.id).n,count+source.tag_ids.length);
  const fingerprint=()=>{
    const h=createHash('sha256');
    for(const table of ['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
      'entities','changes','receipts','audit','sqlite_sequence']){
      h.update(table);
      for(const row of f.store.db.prepare('SELECT * FROM '+table+' ORDER BY rowid').iterate())h.update(JSON.stringify(row));
    }
    return JSON.stringify({sha256:h.digest('hex'),physical:f.store.previousPhysical,
      counter:f.store.counter,total:f.store.get('SELECT total_changes() AS n').n});
  };
  const before=fingerprint(),recorder=acknowledgment(t,'process.stdout.write(JSON.stringify(response));');
  const rest=await f.rest(),mcp=await f.rpc();assert.deepEqual(rest,mcp);
  assert.deepEqual(JSON.parse(rest.content[0].text).task.tags,expected);
  for(const {request} of recorder.records(2)){
    assert.equal(request.envelopes.length,source.envelopes.length);
    assert.deepEqual(request.envelopes.filter(row=>row.entity_type==='task').map(row=>row.entity_id),[source.task_id]);
    assert.equal(request.envelopes.filter(row=>row.entity_type==='task_tag').length,source.tag_ids.length);
  }
  assert.equal(fingerprint(),before,'All unrelated fixture rows and every persistent clock remain exact');
});
