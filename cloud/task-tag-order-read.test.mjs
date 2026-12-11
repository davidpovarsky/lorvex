import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync,mkdtempSync,rmSync} from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {createCloudServer} from './server.mjs';
import {SYNC_SCHEMA_HEADER} from './sync-wire.mjs';

const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const inputBytes=readFileSync(new URL('./fixtures/task-tag-order-inputs-v1.json',import.meta.url));
assert.equal(hash(inputBytes),'bd799d82173986bb7785f123e28be13c4c537af980c6e0135da84d7e3bec9727');
const input=JSON.parse(inputBytes);
const observedBytes=readFileSync(new URL('./fixtures/task-tag-order-observation-v1.json',import.meta.url));
assert.equal(hash(observedBytes),'35d4523dfccc64f799f0aaafa92d90b5c7bd0cd971976b950f60c31ffbf39bf2');
const observed=JSON.parse(observedBytes);
assert.equal(observed.format,'original-task-tag-order-observation-v1');
assert.equal(observed.base_source,'422dbaeb458846053330b445173a62446c6f5ef7');
assert.equal(observed.input_sha256,hash(inputBytes));
assert.equal(observed.fixtures.length,7);
const byName=new Map(observed.fixtures.map(row=>[row.name,row]));
assert.equal(byName.size,7);
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];

async function fixture(t,source,{persistent=false}={}){
  const directory=persistent?mkdtempSync(path.join(os.tmpdir(),'lorvex-task-tag-order-')):null;
  let now=Date.parse('2026-12-04T06:00:00.000Z'),request=0;
  const config={dbFile:directory?path.join(directory,'cloud.sqlite'):':memory:',
    publicOrigin:'https://task-tag-order.example.invalid/cloud',clock:()=>now};
  let app=createCloudServer(config);
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(async()=>{await app.close();if(directory)rmSync(directory,{recursive:true,force:true});});
  const account=app.store.createAccount('task-tag-order@example.invalid','Synthetic task tag observation password');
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
    const result=await post('/cloud/v1/sync/push',{request_id:'task-tag-order-'+(++request),envelopes:[envelope]},useToken);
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
  const rest=async(name,args={})=>{
    const response=await post('/cloud/v1/tools/call',{name,arguments:args});
    assert.equal(response.isError,false,JSON.stringify(response));
    return JSON.parse(response.content[0].text);
  };
  const read=async()=>({rest:await rest('get_task',{id:source.task_id}),
    mcp:await rpc('get_task',{id:source.task_id}),restBulk:await rest('list_tasks'),
    mcpBulk:await rpc('list_tasks'),search:await rpc('search_tasks',{query:'Original tag order'})});
  const snapshot=()=>JSON.stringify({
    rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n
  });
  return {read,push,rpc,snapshot,account,get store(){return app.store;},
    async restart(){assert.ok(directory);await app.close();app=createCloudServer(config);
      await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));}};
}

for(const source of input.fixtures){
  test('original task tag order parity: '+source.name,{timeout:60_000},async t=>{
    const expected=byName.get(source.name);assert.ok(expected);
    assert.equal(expected.task_id,source.task_id);
    const f=await fixture(t,source),before=f.snapshot(),actual=await f.read();
    assert.equal(f.snapshot(),before,'Every original read preserves rows, versions, receipts, audit and clocks');
    assert.deepEqual(actual.rest,actual.mcp,'Authenticated REST and MCP return the same captured task');
    const results=[actual.rest.task,actual.mcp.task,
      actual.restBulk.tasks.find(row=>row.id===source.task_id),
      actual.mcpBulk.tasks.find(row=>row.id===source.task_id),
      actual.search.tasks.find(row=>row.id===source.task_id)];
    console.log('ORIGINAL_TASK_TAG_ORDER '+JSON.stringify({name:source.name,
      expected:expected.tags,actual:results.map(row=>row?.tags)}));
    for(const row of results){assert.ok(row);assert.deepEqual(row.tags,expected.tags,
      'Original relationship chronology and original Unicode lookup authority must be preserved');}
    const raw=JSON.parse(source.envelopes.find(row=>row.entity_type==='task').payload);
    for(const [key,value] of Object.entries(raw))assert.deepEqual(actual.rest.task[key],value,key);
    assert.deepEqual(actual.rest.task.depends_on,[]);
    assert.deepEqual(actual.rest.task.reminders,[]);
  });
}

test('task tag read retains account boundaries, later edge changes and restart',
  {timeout:60_000},async t=>{
  const source=input.fixtures.find(row=>row.name==='association_time_precedes_catalog_order');
  const expected=byName.get(source.name).tags,f=await fixture(t,source,{persistent:true});
  assert.deepEqual((await f.read()).rest.task.tags,expected);
  const foreign=f.store.createAccount('other-tag-order@example.invalid','Synthetic other account password');
  const foreignWrite=f.store.issueToken(foreign.id).access_token;
  const foreignRead=f.store.issueToken(foreign.id,null,'lorvex.read').access_token;
  for(const envelope of source.envelopes)await f.push(envelope,foreignWrite);
  const original=source.envelopes.find(row=>row.entity_type==='task_tag');
  const tagID=JSON.parse(original.payload).tag_id;
  const removed=JSON.parse(source.envelopes.find(row=>row.entity_type==='tag'&&row.entity_id===tagID).payload).display_name;
  const deletedVersion='1796364000001_0002_fffffffffffffffe';
  await f.push({...original,operation:'delete',version:deletedVersion,payload:JSON.stringify({version:deletedVersion})});
  let before=f.snapshot();
  assert.deepEqual((await f.read()).rest.task.tags,expected.filter(name=>name!==removed));
  assert.deepEqual((await f.rpc('get_task',{id:source.task_id},foreignRead)).task.tags,expected);
  assert.equal(f.snapshot(),before);
  await f.restart();before=f.snapshot();
  assert.deepEqual((await f.read()).rest.task.tags,expected.filter(name=>name!==removed));
  assert.deepEqual((await f.rpc('get_task',{id:source.task_id},foreignRead)).task.tags,expected);
  assert.equal(f.snapshot(),before);
  const version='1796364000002_0003_fffffffffffffffe';
  await f.push({...original,version,payload:JSON.stringify({...JSON.parse(original.payload),version})});
  before=f.snapshot();assert.deepEqual((await f.read()).rest.task.tags,expected);
  assert.equal(f.snapshot(),before,'A new edge version is read without a persistent normalization/write');
});
