import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,mkdtempSync,rmSync} from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {createCloudServer} from './server.mjs';
import {SYNC_SCHEMA_HEADER} from './sync-wire.mjs';

const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const inputBytes=readFileSync(new URL('./fixtures/task-active-reminder-inputs-v1.json',import.meta.url));
assert.equal(hash(inputBytes),'0d33bf363abe91fdfd2d396eb964a7f665e8704a64b673383e30732d1aa374b6');
const input=JSON.parse(inputBytes);
const observedBytes=readFileSync(new URL('./fixtures/task-active-reminder-observation-v1.json',import.meta.url));
assert.equal(hash(observedBytes),'f309f3b5df3e2cdb34f509e1a611b3b726d090957e1aad5cad64c3ba1bcc36c6');
const observed=JSON.parse(observedBytes);
assert.equal(observed.format,'original-task-active-reminder-observation-v1');
assert.equal(observed.base_source,'ce354edb427b61662d9f5bac2095d229f513e7e3');
assert.equal(observed.input_sha256,hash(inputBytes));
assert.equal(observed.fixtures.length,7);
const byName=new Map(observed.fixtures.map(row=>[row.name,row]));
assert.equal(byName.size,7);
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const project=row=>({id:row.id,reminder_at:row.reminder_at,rich_content:row.rich_content??null});
const summary=row=>({id:row.id,reminder_at:row.reminder_at,has_rich_content:Boolean(row.rich_content)});

async function fixture(t,source,{persistent=false}={}){
  const directory=persistent?mkdtempSync(path.join(os.tmpdir(),'lorvex-active-reminder-')):null;
  let now=Date.parse('2026-12-04T06:00:00.000Z'),request=0;
  const config={dbFile:directory?path.join(directory,'cloud.sqlite'):':memory:',
    publicOrigin:'https://active-reminder.example.invalid/cloud',clock:()=>now};
  let app=createCloudServer(config);
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{await app.close();if(directory)rmSync(directory,{recursive:true,force:true});});
  const account=app.store.createAccount('active-reminder@example.invalid','Synthetic reminder observation password');
  const token=app.store.issueToken(account.id).access_token;
  const readonly=app.store.issueToken(account.id,null,'lorvex.read').access_token;
  const post=async(route,body,useToken=readonly)=>{
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+route,{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+useToken,
        [SYNC_SCHEMA_HEADER]:'6'},body:JSON.stringify(body),signal:AbortSignal.timeout(20_000)});
    const data=await response.json();
    assert.equal(response.status,200,JSON.stringify(data));
    assert.equal(response.headers.get('cache-control'),'no-store');
    return data;
  };
  const push=async(envelope,useToken=token)=>{
    now+=1;
    const result=await post('/cloud/v1/sync/push',{request_id:'active-reminder-'+(++request),envelopes:[envelope]},useToken);
    assert.equal(result.results.length,1);
    assert.equal(result.results[0].status,'accepted',JSON.stringify(result));
  };
  for(const envelope of source.envelopes)await push(envelope);
  for(const envelope of source.envelopes){
    const row=app.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
      account.id,envelope.entity_type,envelope.entity_id);
    assert.equal(row.payload,envelope.payload);
    assert.equal(row.version,envelope.version);
    assert.equal(row.payload_schema_version,5);
  }
  const rpc=async(name,args={},useToken=readonly)=>{
    const id=++request;
    const response=await post('/cloud/mcp',{jsonrpc:'2.0',id,method:'tools/call',
      params:{name,arguments:args}},useToken);
    assert.equal(response.id,id);assert.equal(response.error,undefined);
    assert.equal(response.result.isError,false,JSON.stringify(response.result));
    return JSON.parse(response.result.content[0].text);
  };
  const read=async()=>{
    const rest=await post('/cloud/v1/tools/call',{name:'get_task',arguments:{id:source.task_id}});
    assert.equal(rest.isError,false,JSON.stringify(rest));
    return {rest:JSON.parse(rest.content[0].text),mcp:await rpc('get_task',{id:source.task_id}),
      bulk:await rpc('list_tasks')};
  };
  const snapshot=()=>JSON.stringify({
    rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n
  });
  return {read,push,rpc,post,snapshot,account,
    get store(){return app.store;},
    async restart(){assert.ok(directory);await app.close();app=createCloudServer(config);
      await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));}};
}

for(const source of input.fixtures){
  test('original get_task reminder parity: '+source.name,{timeout:45_000},async t=>{
    const expected=byName.get(source.name);
    assert.ok(expected);assert.equal(expected.task_id,source.task_id);
    const f=await fixture(t,source),before=f.snapshot(),actual=await f.read();
    assert.equal(f.snapshot(),before,'REST/MCP/single/bulk reads preserve all rows, receipts, clock, audit and sequence');
    assert.deepEqual(actual.rest,actual.mcp,'Actual authenticated REST and MCP use the same task result');
    const bulk=actual.bulk.tasks.find(task=>task.id===source.task_id);
    assert.ok(bulk);
    console.log('ORIGINAL_REMINDER_PARITY '+JSON.stringify({name:source.name,
      expected:expected.expected.map(r=>r.id),rest:actual.rest.task.reminders.map(r=>r.id),
      mcp:actual.mcp.task.reminders.map(r=>r.id),bulk:bulk.reminders.map(r=>r.id)}));
    assert.deepEqual(actual.rest.task.reminders.map(r=>r.id),source.expected_active_ids,
      'The original native active-only visibility and reminder_at order must be preserved');
    assert.deepEqual(actual.rest.task.reminders.map(project),expected.expected,
      'Original public reminder fields and rich component state remain exact');
    assert.equal(actual.rest.task.rich_content,source.task_rich_content);
    assert.deepEqual(bulk.reminders.map(r=>({id:r.id,reminder_at:r.reminder_at,has_rich_content:r.has_rich_content})),
      expected.expected.map(summary),'Original batch projection preserves the same active reminders and order');
    assert.equal(f.store.list(f.account.id,'task_reminder').length,
      source.envelopes.filter(e=>e.entity_type==='task_reminder').length,'Hidden rows remain available for sync');
  });
}

test('active-reminder read sees a later lifecycle change, remains account isolated and survives restart',
  {timeout:45_000},async t=>{
  const source=input.fixtures.find(row=>row.name==='explicit_null_lifecycle_control');
  const f=await fixture(t,source,{persistent:true}),expected=byName.get(source.name).expected;
  assert.deepEqual((await f.read()).rest.task.reminders.map(project),expected);
  const foreign=f.store.createAccount('other-reminder@example.invalid','Synthetic other account password');
  const foreignWrite=f.store.issueToken(foreign.id).access_token;
  const foreignRead=f.store.issueToken(foreign.id,null,'lorvex.read').access_token;
  for(const envelope of source.envelopes)await f.push(envelope,foreignWrite);
  const original=source.envelopes.find(row=>row.entity_type==='task_reminder');
  const version='1796364000001_0002_fffffffffffffffe';
  const payload={...JSON.parse(original.payload),cancelled_at:'2026-12-04T06:00:01.000Z',version};
  await f.push({...original,version,payload:JSON.stringify(payload)});
  const before=f.snapshot();
  assert.deepEqual((await f.read()).rest.task.reminders,[]);
  assert.deepEqual((await f.rpc('get_task',{id:source.task_id},foreignRead)).task.reminders.map(project),expected);
  assert.equal(f.snapshot(),before);
  assert.equal(f.store.entity(f.account.id,'task_reminder',original.entity_id).cancelled_at,payload.cancelled_at);
  await f.restart();
  const afterRestart=f.snapshot();
  assert.deepEqual((await f.read()).rest.task.reminders,[]);
  assert.deepEqual((await f.rpc('get_task',{id:source.task_id},foreignRead)).task.reminders.map(project),expected);
  assert.equal(f.snapshot(),afterRestart,'Reopened SQLite retains lifecycle and account boundaries');
});
