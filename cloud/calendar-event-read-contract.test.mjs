import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync,mkdtempSync,rmSync} from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {createCloudServer} from './server.mjs';
import {runCanonicalProcess} from './canonical.mjs';
import {SYNC_SCHEMA_HEADER} from './sync-wire.mjs';

const current=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
const hash=data=>createHash('sha256').update(data).digest('hex');
const fixtureBytes=readFileSync(new URL('./fixtures/calendar-event-lookup-parity-observation-v1.json',import.meta.url));
assert.equal(hash(fixtureBytes),'445e3c7acc23f2d4578751452d1106d0abe842ff2f5a17a5001a7d94a77312e4');
const observations=JSON.parse(fixtureBytes);
const timeline=JSON.parse(readFileSync(new URL('./fixtures/calendar-public-parity-observation-v1.json',import.meta.url)));
const publicFields=row=>({id:row.id,title:row.title,startDate:row.start_date,startTime:row.start_time,
  endDate:row.end_date,endTime:row.end_time,allDay:row.all_day,source:row.source,location:row.location});
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const clock=()=>Date.parse('2026-12-04T06:00:00.000Z');

async function fixture(t,{name='ordinary_visible_event',persistent=false,transform,pushInitial=true}={}){
  assert.ok(current,'A source-qualified genuine current helper is required; no silent skip');
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;
  t.after(()=>{process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=current;});
  const observed=structuredClone(observations.fixtures.find(row=>row.name===name));
  assert.ok(observed);
  if(transform)transform(observed);
  const directory=persistent?mkdtempSync(path.join(os.tmpdir(),'lorvex-event-read-persistence-')):null;
  const config={dbFile:directory?path.join(directory,'cloud.sqlite'):':memory:',
    publicOrigin:'https://event-reader.example.invalid/cloud',clock};
  let app=createCloudServer(config),rpcID=0;
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{await app.close();if(directory)rmSync(directory,{recursive:true,force:true});});
  const account=app.store.createAccount('event-reader@example.invalid','Synthetic event reader password');
  const token=app.store.issueToken(account.id).access_token;
  const readonly=app.store.issueToken(account.id,null,'lorvex.read').access_token;
  const post=async(route,body,status=200,useToken=token)=>{
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+route,{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+useToken,
        [SYNC_SCHEMA_HEADER]:'6'},body:JSON.stringify(body),signal:AbortSignal.timeout(25_000)});
    const data=await response.json();
    assert.equal(response.status,status,JSON.stringify(data));
    assert.equal(response.headers.get('cache-control'),'no-store');
    return data;
  };
  const push=async(envelopes,useToken=token,requestID='event-read-capture')=>{
    if(!envelopes.length)return;
    const result=await post('/cloud/v1/sync/push',{request_id:requestID,envelopes},200,useToken);
    assert.equal(result.results.length,envelopes.length);
    assert.ok(result.results.every(row=>row.status==='accepted'),JSON.stringify(result));
  };
  if(pushInitial)await push(observed.envelopes);
  const args={id:observed.lookup_id};
  const rest=(status=200)=>post('/cloud/v1/tools/call',{name:'get_event',arguments:args},status,readonly);
  const rpc=async(name='get_event',input=args)=>{
    const id=++rpcID;
    const body=await post('/cloud/mcp',{jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:input}});
    assert.equal(body.id,id);assert.equal(body.error,undefined);return body.result;
  };
  const rows=()=>Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')]));
  const snapshot=()=>JSON.stringify({rows:rows(),physical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n});
  const value=async()=>{
    const response=await rest();assert.equal(response.isError,false);
    return JSON.parse(response.content[0].text);
  };
  return {observed,account,token,readonly,args,push,post,rest,rpc,rows,snapshot,value,
    get store(){return app.store;},
    async restart(){assert.ok(directory);await app.close();app=createCloudServer(config);
      await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));}};
}

async function expectError(f,status,error,mcpError=error){
  assert.deepEqual(await f.rest(status),{error});
  const response=await f.rpc();
  assert.equal(response.isError,true);assert.equal(response.content[0].text,mcpError);
}

// Faults retain the genuine native request/response before altering the transport.
// No replacement calendar engine or manufactured successful response is used.
function acknowledgment(t,body){
  const dir=mkdtempSync(path.join(os.tmpdir(),'lorvex-event-read-transport-'));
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
    assert.equal(records.length,count,'Every fault first reached the actual original native query');
    for(const r of records){
      assert.equal(r.request.action,'read_calendar_event');
      assert.equal(r.response.command_contract,'calendar_event_read_v1');
      assert.equal(r.response.result.id,r.request.arguments.id);
      assert.equal(r.response.result.status,'materialized');assert.equal(r.response.result.reason,null);
      assert.deepEqual(publicFields(r.response.result.event),observations.fixtures[0].expected);
    }
    return records;
  }};
}

test('event lookup: original nine fields and all authored extras survive a read-only REST/MCP call',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const result=await f.value(),mcp=await f.rpc();
  assert.deepEqual(JSON.parse(mcp.content[0].text),result);
  assert.deepEqual(publicFields(result.event),f.observed.expected);
  const raw=JSON.parse(f.observed.envelopes.find(row=>row.entity_id===f.args.id).payload);
  const projected=new Set(['id','title','start_date','start_time','end_date','end_time','all_day','source','location']);
  for(const [key,value] of Object.entries(raw))if(!projected.has(key))assert.deepEqual(result.event[key],value,key);
  assert.equal(f.snapshot(),before);
});

test('event lookup: restart preserves original visibility fields and every durable row',async t=>{
  const f=await fixture(t,{persistent:true}),before=f.snapshot(),first=await f.value();
  assert.equal(f.snapshot(),before);
  const durable=JSON.stringify(f.rows());await f.restart();assert.equal(JSON.stringify(f.rows()),durable);
  const reopened=f.snapshot();assert.deepEqual(await f.value(),first);assert.equal(f.snapshot(),reopened);
});

test('event lookup: one captured account calendar read excludes preferences tasks and other accounts',async t=>{
  const f=await fixture(t);
  const other=f.store.createAccount('other-event@example.invalid','Other synthetic event password');
  const otherToken=f.store.issueToken(other.id).access_token;
  await f.push(f.observed.envelopes,otherToken,'other-event-account');
  assert.equal((await f.rpc('create_task',{title:'Unrelated task'})).isError,false);
  const before=f.snapshot(),all=f.store.all,queries=[];
  const recorder=acknowledgment(t,'process.stdout.write(JSON.stringify(response));');
  f.store.all=function(sql,...args){queries.push({sql,args});return all.call(this,sql,...args);};
  try{assert.deepEqual(publicFields((await f.value()).event),f.observed.expected);}
  finally{f.store.all=all;}
  const captured=queries.filter(x=>x.sql.includes("entity_type IN ('calendar_event','calendar_series_cutover')"));
  assert.equal(captured.length,1);assert.deepEqual(captured[0].args,[f.account.id]);
  const actual=recorder.records(1)[0].request;
  assert.deepEqual(Object.keys(actual).sort(),['action','arguments','command_contract','device_id','envelopes'].sort());
  assert.deepEqual(actual.envelopes.map(x=>x.entity_type+':'+x.entity_id).sort(),
    f.observed.envelopes.filter(x=>['calendar_event','calendar_series_cutover'].includes(x.entity_type))
      .map(x=>x.entity_type+':'+x.entity_id).sort());
  assert.equal(f.snapshot(),before);
});

test('event lookup: missing and tombstoned IDs keep original404 without a helper dependency',async t=>{
  for(const deleted of [false,true]){
    const f=await fixture(t,{pushInitial:deleted});
    if(deleted){
      const original=f.observed.envelopes.find(x=>x.entity_id===f.args.id);
      const envelope={...original,operation:'delete',version:'1796360390000_0900_1111111111111111',
        payload:JSON.stringify({version:'1796360390000_0900_1111111111111111'})};
      await f.push([envelope],f.token,'event-delete');
    }
    process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'absent-event-reader-'+process.pid);
    const before=f.snapshot();await expectError(f,404,'event_not_found');assert.equal(f.snapshot(),before);
  }
});

test('event lookup: future malformed and missing-cutover captures remain explicit refusals with no raw fallback',async t=>{
  const variants=[
    {status:409,error:'calendar_event_schema_too_new',change:o=>{
      o.envelopes.find(x=>x.entity_id===o.lookup_id).payload_schema_version=8;
    }},
    {status:422,error:'calendar_event_invalid_payload',change:o=>{
      const e=o.envelopes.find(x=>x.entity_id===o.lookup_id),p=JSON.parse(e.payload);
      p.start_date='2026-02-31';e.payload=JSON.stringify(p);
    }},
    {status:409,error:'calendar_event_reconciliation_required',change:o=>{
      const original=structuredClone(timeline.fixtures.find(x=>x.name==='durable_cutover_partitions_lineage'));
      o.envelopes=original.envelopes.filter(x=>x.entity_type!=='calendar_series_cutover');
      o.lookup_id=o.envelopes.find(x=>x.entity_type==='calendar_event'&&JSON.parse(x.payload).series_cutover_id).entity_id;
    }}
  ];
  for(const variant of variants){
    const f=await fixture(t,{transform:variant.change}),before=f.snapshot();
    await expectError(f,variant.status,variant.error);assert.equal(f.snapshot(),before);
  }
});

test('event lookup: the original supported next payload generation remains authoritative without rewriting captured bytes',async t=>{
  const f=await fixture(t,{transform:o=>{o.envelopes.find(x=>x.entity_id===o.lookup_id).payload_schema_version=7;}});
  const before=f.snapshot();assert.deepEqual(publicFields((await f.value()).event),f.observed.expected);
  const row=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    f.account.id,'calendar_event',f.args.id);
  assert.equal(row.payload_schema_version,7);
  assert.equal(row.payload,f.observed.envelopes.find(x=>x.entity_id===f.args.id).payload);
  assert.equal(f.snapshot(),before);
});

const oldHelpers=[
  ['348','LORVEX_CALENDAR_OLD_NATIVE_EXECUTABLE','348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8'],
  ['904','LORVEX_EVENT_904_NATIVE_EXECUTABLE','020e5e385edb87a4a265c3fad576a8a1d35ca875804bb6f08b30623481f9360e'],
  ['784','LORVEX_EVENT_784_NATIVE_EXECUTABLE','8bacfbc76a6b70dbfac1dc6bccd4d6ecf1815772fa716647f5b654b02a88d394']
];
for(const [label,key,expectedSHA] of oldHelpers){
  test('event lookup original x86 helper '+label+': real supported control and genuine new-command refusal',async t=>{
    const f=await fixture(t,{pushInitial:false}),helper=process.env[key];
    assert.ok(helper,'The exact preserved helper is required: '+key);
    assert.equal(hash(readFileSync(helper)),expectedSHA);
    process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=helper;
    const created=await f.rpc('create_task',{title:'Event original helper operational control'});
    assert.equal(created.isError,false);
    const task=JSON.parse(created.content[0].text).task;
    const started=await f.rpc('start_task',{id:task.id,request_id:'original-helper-'+label});
    assert.equal(started.isError,false,JSON.stringify(started));
    assert.equal(JSON.parse(started.content[0].text).task.status,'in_progress');
    await assert.rejects(runCanonicalProcess({action:'read_calendar_event',command_contract:'calendar_event_read_v1',
      arguments:{id:f.args.id},device_id:'lorvex-cloud-server',envelopes:[]}),
      error=>error.status===422&&error.code==='canonical_transition_rejected');
    await f.push(f.observed.envelopes);
    const before=f.snapshot();await expectError(f,422,'canonical_transition_rejected');
    assert.equal(f.snapshot(),before);assert.equal(hash(readFileSync(helper)),expectedSHA);
  });
}

test('event lookup transport: corrupt real contract ID version status and public-field shape fail closed',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const variants=[
    'response.command_contract="other";','response.result.id="foreign";',
    'response.result.source_version="unbound";','response.result.source_version=null;',
    'response.envelopes=[];','response.result.extra=true;','delete response.result.event;',
    'delete response.result.reason;','response.result.status="unknown";',
    'response.result.reason="reconciliation_required";','response.result.event=[];',
    'response.result.event.id="foreign";','response.result.event.title=7;',
    'response.result.event.start_date="2026-02-31";','response.result.event.end_date="0000-01-01";',
    'response.result.event.start_time="24:00";','response.result.event.end_time="09:60";',
    'response.result.event.all_day=1;','response.result.event.source="provider";',
    'response.result.event.location={};','response.result.event.extra=true;',
    'response.result.status="deferred";response.result.event=null;response.result.reason="unknown";'
  ];
  for(const change of variants){
    const recorder=acknowledgment(t,change+'\nprocess.stdout.write(JSON.stringify(response));');
    await expectError(f,502,'invalid_calendar_event_response');recorder.records(2);
    assert.equal(f.snapshot(),before);
  }
});

test('event lookup transport: SQLite capture failures reach existing REST and MCP error mapping',async t=>{
  const f=await fixture(t),before=f.snapshot(),all=f.store.all;
  f.store.all=function(sql,...args){
    if(sql.includes("entity_type IN ('calendar_event','calendar_series_cutover')"))
      return all.call(this,'SELECT * FROM event_fixture_missing_table');
    return all.call(this,sql,...args);
  };
  try{await expectError(f,500,'internal_error','tool_failed');}
  finally{f.store.all=all;}
  assert.equal(f.snapshot(),before);
});

test('event lookup transport: real process spawn exit JSON and output limits propagate',async t=>{
  const f=await fixture(t),before=f.snapshot();
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'absent-event-process-'+process.pid);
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

test('event lookup transport: unchanged original fifteen-second process deadline remains enforced',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const recorder=acknowledgment(t,'setInterval(()=>{},1000);'),started=performance.now();
  const response=await f.rpc();assert.equal(response.isError,true);
  assert.equal(response.content[0].text,'canonical_transition_timeout');
  assert.ok(performance.now()-started>=14900,'Keep the actual original15000ms deadline');
  recorder.records(1);assert.equal(f.snapshot(),before);
});
