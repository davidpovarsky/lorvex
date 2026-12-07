import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync,appendFileSync,mkdtempSync,rmSync} from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {createCloudServer} from './server.mjs';
import {runCanonicalProcess} from './canonical.mjs';
import {SYNC_SCHEMA_HEADER} from './sync-wire.mjs';

const current=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
const original=process.env.LORVEX_CALENDAR_OLD_NATIVE_EXECUTABLE;
const originalSHA='348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8';
const hash=data=>createHash('sha256').update(data).digest('hex');
const fixtureBytes=readFileSync(new URL('./fixtures/calendar-public-parity-observation-v1.json',import.meta.url));
assert.equal(hash(fixtureBytes),'f08d9ecaf147867dcb1f45d94d47b583074e0be1330adb8346533898ff92ee86');
const observations=JSON.parse(fixtureBytes);
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens','entities','changes','receipts','audit','sqlite_sequence'];
const clock=()=>Date.parse('2026-12-04T06:00:00.000Z');
const publicFields=row=>({id:row.id,title:row.title,startDate:row.start_date,
  startTime:row.start_time,endDate:row.end_date,endTime:row.end_time,
  allDay:row.all_day,source:row.source,location:row.location});

async function fixture(t,name='plain_original_timeline_order',{persistent=false,transform,pushInitial=true}={}){
  assert.ok(current,'A source-qualified real current helper is required; no silent skip');
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;
  t.after(()=>{process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;});
  const observed=structuredClone(observations.fixtures.find(row=>row.name===name));
  assert.ok(observed,'Use an exact original-native observation');
  if(transform)transform(observed.envelopes);
  const directory=persistent?mkdtempSync(path.join(os.tmpdir(),'lorvex-calendar-persistence-')):null;
  const config={dbFile:directory?path.join(directory,'cloud.sqlite'):':memory:',
    publicOrigin:'https://calendar-reader.example.invalid/cloud',clock};
  let app=createCloudServer(config);
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{await app.close();if(directory)rmSync(directory,{recursive:true,force:true});});
  const account=app.store.createAccount('calendar-reader@example.invalid','Synthetic calendar reader password');
  const token=app.store.issueToken(account.id).access_token;
  const readonly=app.store.issueToken(account.id,null,'lorvex.read').access_token;
  let rpcID=0;
  const post=async(route,body,expectedStatus=200,useToken=token)=>{
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+route,{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+useToken,
        [SYNC_SCHEMA_HEADER]:'6'},body:JSON.stringify(body)});
    const data=await response.json();
    assert.equal(response.status,expectedStatus,JSON.stringify(data));
    assert.equal(response.headers.get('cache-control'),'no-store');
    return data;
  };
  const push=async(envelopes,targetToken=token,requestID='calendar-reader-fixture')=>{
    const result=await post('/cloud/v1/sync/push',{request_id:requestID,envelopes},200,targetToken);
    assert.equal(result.results.length,envelopes.length);
    assert.ok(result.results.every(row=>row.status==='accepted'),JSON.stringify(result));
    return result;
  };
  if(pushInitial)await push(observed.envelopes);
  const args={from:observed.from,to:observed.to};
  const rest=(status=200)=>post('/cloud/v1/tools/call',{name:'list_events',arguments:args},status,readonly);
  const rpc=async(name='list_events',input=args)=>{
    const id=++rpcID;
    const body=await post('/cloud/mcp',{jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:input}});
    assert.equal(body.id,id);assert.equal(body.error,undefined);return body.result;
  };
  const rows=()=>Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')]));
  const snapshot=()=>JSON.stringify({rows:rows(),physical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n});
  const value=async()=>{
    const response=await rest();assert.equal(response.isError,false,JSON.stringify(response));
    return JSON.parse(response.content[0].text);
  };
  return {observed,account,token,readonly,args,post,push,rest,rpc,rows,snapshot,value,
    get store(){return app.store;},
    async restart(){assert.ok(directory);await app.close();app=createCloudServer(config);
      await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));}};
}

test('calendar timeline read: exact original natural and replacement projection retains captured authored metadata',async t=>{
  const f=await fixture(t,'cancel_replace_inherit_decisions'),before=f.snapshot();
  const result=await f.value();
  assert.deepEqual(result.events.map(publicFields),f.observed.expected.events);
  for(const event of result.events){
    const sourceID=event.occurrence_state==='replacement'?event.id:event.event_id;
    const source=JSON.parse(f.observed.envelopes.find(row=>row.entity_type==='calendar_event'&&row.entity_id===sourceID).payload);
    for(const key of ['version','description','attendees','color','url','created_at','updated_at',
      'timezone','event_type','person_name','recurrence','series_cutover_id','content_version','recurrence_topology_version'])
      assert.deepEqual(event[key],source[key],key);
    assert.equal(event.source,'canonical');
  }
  assert.equal(f.snapshot(),before,'Read-only token and real native query do not mutate any persistent state');
});

test('calendar timeline read: process restart preserves the exact original occurrence IDs and all durable rows',async t=>{
  const f=await fixture(t,'durable_cutover_partitions_lineage',{persistent:true});
  const before=f.snapshot(),first=await f.value();assert.equal(f.snapshot(),before);
  const durable=JSON.stringify(f.rows());await f.restart();
  assert.equal(JSON.stringify(f.rows()),durable);
  const reopened=f.snapshot();assert.deepEqual(await f.value(),first);
  assert.equal(f.snapshot(),reopened);
});

test('calendar timeline read: one account calendar capture excludes unrelated rows and has constant query cost',async t=>{
  const f=await fixture(t);
  const other=f.store.createAccount('other-calendar@example.invalid','Other synthetic calendar password');
  const otherToken=f.store.issueToken(other.id).access_token;
  await f.push(observations.fixtures.find(row=>row.name==='recurring_master_before_window').envelopes,
    otherToken,'other-account-calendar');
  const task=await f.rpc('create_task',{title:'Unrelated canonical task'});
  assert.equal(task.isError,false,JSON.stringify(task));
  const before=f.snapshot(),queries=[],all=f.store.all,get=f.store.get;
  const recording=acknowledgment(t,'process.stdout.write(JSON.stringify(response));');
  f.store.all=function(sql,...args){queries.push({sql,args});return all.call(this,sql,...args);};
  f.store.get=function(sql,...args){queries.push({sql,args});return get.call(this,sql,...args);};
  let result;try{result=await f.value();}finally{f.store.all=all;f.store.get=get;}
  assert.deepEqual(result.events.map(publicFields),f.observed.expected.events);
  assert.ok(queries.length<=4,JSON.stringify(queries));
  const captures=queries.filter(row=>row.sql.includes('FROM accounts a LEFT JOIN entities e'));
  assert.equal(captures.length,1);assert.deepEqual(captures[0].args,[f.account.id]);
  const records=recording.records(1);
  assert.deepEqual(records[0].request.envelopes.map(row=>row.entity_type+':'+row.entity_id).sort(),
    f.observed.envelopes.map(row=>row.entity_type+':'+row.entity_id).sort());
  assert.ok(records[0].request.envelopes.every(row=>['calendar_event','calendar_series_cutover','preference'].includes(row.entity_type)));
  assert.equal(f.snapshot(),before);
});

test('calendar timeline read: an empty canonical account has no helper dependency and no clock write',async t=>{
  const f=await fixture(t,'empty_canonical_window'),before=f.snapshot();
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'absent-empty-calendar-'+process.pid);
  assert.deepEqual(await f.value(),{events:[],truncated:false});
  assert.equal(f.snapshot(),before);
});

test('calendar timeline read: actual future and repair envelopes refuse a partial raw timeline without writes',async t=>{
  for(const variant of [
    {status:409,error:'calendar_timeline_schema_too_new',change:rows=>{rows.find(row=>row.entity_type==='calendar_event').payload_schema_version=8;}},
    {status:409,error:'calendar_timeline_reconciliation_required',change:rows=>{rows.find(row=>row.entity_type==='preference').operation='delete';}},
    {status:422,error:'calendar_timeline_invalid_payload',change:rows=>{
      const row=rows.find(row=>row.entity_type==='calendar_event'),payload=JSON.parse(row.payload);
      payload.start_date='2026-02-31';row.payload=JSON.stringify(payload);
    }}
  ]){
    const f=await fixture(t,'plain_original_timeline_order',{transform:variant.change}),before=f.snapshot();
    await expectError(f,variant.status,variant.error);
    assert.equal(f.snapshot(),before);
  }
});

test('calendar timeline read: original one-generation forward compatibility remains authoritative',async t=>{
  const f=await fixture(t,'plain_original_timeline_order',{transform:rows=>{
    rows.find(row=>row.entity_type==='calendar_event').payload_schema_version=7;
  }});
  const before=f.snapshot(),result=await f.value();
  assert.deepEqual(result.events.map(publicFields),f.observed.expected.events);
  const original=f.observed.envelopes.find(row=>row.payload_schema_version===7);
  const captured=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    f.account.id,original.entity_type,original.entity_id);
  assert.equal(captured.payload_schema_version,7);assert.equal(captured.payload,original.payload);
  assert.equal(f.snapshot(),before);
});

test('calendar timeline read: the exact immutable original helper performs its real control then refuses the new command',async t=>{
  const f=await fixture(t,'plain_original_timeline_order',{pushInitial:false});
  assert.ok(original,'A pinned original helper path is required; refusal cannot be mocked or skipped');
  assert.equal(hash(readFileSync(original)),originalSHA);
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=original;
  const created=await f.rpc('create_task',{title:'Original calendar helper operational control'});
  assert.equal(created.isError,false,JSON.stringify(created));
  const task=JSON.parse(created.content[0].text).task;
  const started=await f.rpc('start_task',{id:task.id,request_id:'calendar-original-helper-control'});
  assert.equal(started.isError,false,JSON.stringify(started));
  assert.equal(JSON.parse(started.content[0].text).task.status,'in_progress');
  // An empty envelope set distinguishes an absent command from the historical
  // helper's separate inability to hydrate newer calendar payload generations.
  await assert.rejects(runCanonicalProcess({action:'read_calendar_timeline',
    command_contract:'calendar_timeline_read_v1',arguments:{id:f.args.from,date:f.args.to},
    device_id:'lorvex-cloud-server',timezone:'UTC',envelopes:[]}),
    error=>error.status===422&&error.code==='canonical_transition_rejected');
  await f.push(f.observed.envelopes);
  const before=f.snapshot();
  await expectError(f,422,'canonical_transition_rejected');
  assert.equal(hash(readFileSync(original)),originalSHA);
  assert.equal(f.snapshot(),before);
});

// Transport faults execute and retain the actual native response first. They
// only corrupt that acknowledgment; no substitute recurrence engine is used.
function acknowledgment(t,body){
  const dir=mkdtempSync(path.join(os.tmpdir(),'lorvex-calendar-reader-transport-'));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const marker=path.join(dir,'actual-native.jsonl'),script=path.join(dir,'fault.mjs');
  const source='#!'+process.execPath+'\n'+
    "import {spawnSync} from 'node:child_process';\nimport {appendFileSync} from 'node:fs';\n"+
    'const chunks=[];for await(const chunk of process.stdin)chunks.push(chunk);\n'+
    'const input=Buffer.concat(chunks),request=JSON.parse(input);\n'+
    'const child=spawnSync('+JSON.stringify(current)+',[],{input,encoding:"utf8",maxBuffer:33554432,timeout:10000});\n'+
    'if(child.error||child.status!==0){process.stderr.write(child.stderr||String(child.error));process.exit(child.status||17);}\n'+
    'const response=JSON.parse(child.stdout);\n'+
    'appendFileSync('+JSON.stringify(marker)+',JSON.stringify({request,response})+"\\n");\n'+body+'\n';
  writeFileSync(script,source,{mode:0o700});process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=script;
  return {records(count){
    const records=readFileSync(marker,'utf8').trim().split('\n').map(JSON.parse);
    assert.equal(records.length,count,'Each transport fault reached the genuine current helper');
    for(const record of records){
      assert.equal(record.request.action,'read_calendar_timeline');
      assert.equal(record.response.command_contract,'calendar_timeline_read_v1');
      assert.equal(record.response.result.status,'materialized');
      assert.equal(record.response.result.reason,null);
      assert.deepEqual(record.response.result.events.map(publicFields),
        observations.fixtures.find(row=>row.name==='plain_original_timeline_order').expected.events);
    }
    return records;
  }};
}
async function expectError(f,status,error,mcpError=error){
  assert.deepEqual(await f.rest(status),{error});
  const result=await f.rpc();assert.equal(result.isError,true);
  assert.equal(result.content[0].text,mcpError);
}

test('calendar timeline transport: altered real acknowledgment contract window timezone identities versions and shape are rejected',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const variants=[
    'response.command_contract="other";',
    'response.result.from="2026-12-03";',
    'response.result.to="2026-12-07";',
    'response.result.request_timezone="UTC";',
    'response.envelopes=[];',
    'response.result.extra="unbound";',
    'delete response.result.reason;',
    'response.result.status="unknown";',
    'response.result.events=null;',
    'response.result.events="invalid";',
    'response.result.events.push(response.result.events[0]);',
    'response.result.events[0].id="";',
    'response.result.events[0].source_row_id="foreign";',
    'response.result.events[0].source_version="unbound";',
    'response.result.events[0].event_id="foreign";',
    'response.result.events[0].event_id=response.result.events[1].event_id;',
    'response.result.events[0].source="provider";',
    'response.result.events[0].title=7;',
    'response.result.events[0].start_date="2026-02-31";',
    'response.result.events[0].end_date="0000-01-01";',
    'response.result.events[0].start_time="24:00";',
    'response.result.events[0].end_time="09:60";',
    'response.result.events[0].all_day=1;',
    'response.result.events[0].series_id="foreign";',
    'response.result.events[0].recurrence_instance_date="2026-02-31";',
    'response.result.events[0].recurrence_generation=7;',
    'response.result.events[0].occurrence_state="cancelled";',
    'response.result.events[0].unexpected=true;',
    'response.result.status="deferred";response.result.events=null;response.result.reason="unknown";'
  ];
  for(const change of variants){
    const recorder=acknowledgment(t,change+'\nprocess.stdout.write(JSON.stringify(response));');
    await expectError(f,502,'invalid_calendar_timeline_response');recorder.records(2);
    assert.equal(f.snapshot(),before);
  }
});

test('calendar timeline transport: SQLite capture failures propagate through both original wrapper error mappings',async t=>{
  const f=await fixture(t),before=f.snapshot(),all=f.store.all;
  f.store.all=function(sql,...args){
    if(sql.includes('FROM accounts a LEFT JOIN entities e'))return all.call(this,'SELECT * FROM calendar_fixture_missing_table');
    return all.call(this,sql,...args);
  };
  try{await expectError(f,500,'internal_error','tool_failed');}
  finally{f.store.all=all;}
  assert.equal(f.snapshot(),before);
});

test('calendar timeline transport: real process spawn exit JSON and output limits stay explicit errors',async t=>{
  const f=await fixture(t),before=f.snapshot();
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'missing-calendar-reader-'+process.pid);
  await expectError(f,503,'canonical_core_unavailable');assert.equal(f.snapshot(),before);
  for(const variant of [
    {status:422,error:'canonical_transition_rejected',body:'process.exit(17);'},
    {status:502,error:'invalid_canonical_response',body:'process.stdout.write("not-json");'},
    {status:502,error:'canonical_error_output_too_large',body:'process.stderr.write("x".repeat(65537));'},
    {status:502,error:'canonical_output_too_large',body:'process.stdout.write(" ".repeat(33554433));'}
  ]){
    const recorder=acknowledgment(t,variant.body);
    await expectError(f,variant.status,variant.error);recorder.records(2);
    assert.equal(f.snapshot(),before);
  }
});

test('calendar timeline transport: the unchanged original fifteen-second deadline propagates from this new read path',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const recorder=acknowledgment(t,'setInterval(()=>{},1000);'),started=performance.now();
  const result=await f.rpc();assert.equal(result.isError,true);
  assert.equal(result.content[0].text,'canonical_transition_timeout');
  assert.ok(performance.now()-started>=14900,'Keep the actual 15000 ms deadline');
  recorder.records(1);assert.equal(f.snapshot(),before);
});
