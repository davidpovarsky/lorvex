import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {createHash} from 'node:crypto';
import {createCloudServer} from '../server.mjs';
import {SYNC_SCHEMA_HEADER} from '../sync-wire.mjs';

const input=process.env.LORVEX_EVENT_LOOKUP_FIXTURE;
assert.ok(input,'An actual passing original get_event query observation is required');
const bytes=fs.readFileSync(input);
assert.equal(createHash('sha256').update(bytes).digest('hex'),
  process.env.LORVEX_EVENT_LOOKUP_FIXTURE_SHA256,'Bind the actual native-generated fixture');
const data=JSON.parse(bytes);
assert.equal(data.format,'original_public_get_event_observation_v1');
assert.equal(data.base_source,'784b84cfb3114d97754843d11bae89dc9e0e8318');
assert.equal(data.fixtures.length,9);
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];

async function serverFixture(t){
  const app=createCloudServer({dbFile:':memory:',
    publicOrigin:'https://event-lookup-parity.example.invalid/cloud',
    clock:()=>Date.parse('2026-12-04T06:00:00.000Z')});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=app.store.createAccount('event-lookup@example.invalid',
    'Synthetic event lookup observation password');
  const token=app.store.issueToken(account.id).access_token;
  const origin='http://127.0.0.1:'+app.server.address().port;
  const post=async(path,body)=>{
    const response=await fetch(origin+path,{method:'POST',
      headers:{'content-type':'application/json',authorization:'Bearer '+token,
        [SYNC_SCHEMA_HEADER]:'6'},body:JSON.stringify(body),
      signal:AbortSignal.timeout(20_000)});
    assert.equal(response.headers.get('cache-control'),'no-store');
    return {status:response.status,body:await response.json()};
  };
  const push=async envelopes=>{
    const result=await post('/cloud/v1/sync/push',
      {request_id:'event-lookup-observation-capture',envelopes});
    assert.equal(result.status,200,JSON.stringify(result));
    assert.equal(result.body.results.length,envelopes.length);
    assert.ok(result.body.results.every(row=>row.status==='accepted'),JSON.stringify(result.body));
    for(const envelope of envelopes){
      const row=app.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
        account.id,envelope.entity_type,envelope.entity_id);
      assert.equal(row.payload,envelope.payload);
      assert.equal(row.version,envelope.version);
      assert.equal(row.payload_schema_version,envelope.payload_schema_version);
    }
  };
  const read=async id=>{
    const rest=await post('/cloud/v1/tools/call',{name:'get_event',arguments:{id}});
    const mcp=await post('/cloud/mcp',
      {jsonrpc:'2.0',id:1,method:'tools/call',params:{name:'get_event',arguments:{id}}});
    assert.equal(mcp.status,200);
    assert.equal(mcp.body.id,1);
    assert.equal(mcp.body.error,undefined);
    return {rest,mcp:mcp.body.result};
  };
  const snapshot=()=>{
    const rows={};
    for(const table of tables) rows[table]=app.store.all('SELECT * FROM '+table+' ORDER BY rowid');
    return JSON.stringify({rows,previousPhysical:app.store.previousPhysical,counter:app.store.counter,
      totalChanges:app.store.get('SELECT total_changes() AS n').n});
  };
  return {push,read,snapshot};
}

// Field casing only: the native fixture already supplies visibility and the
// original getter's stored-row projection. No recurrence, query or decision policy.
function publicFields(row){
  return {id:row.id,title:row.title,startDate:row.start_date,startTime:row.start_time??null,
    endDate:row.end_date??null,endTime:row.end_time??null,allDay:row.all_day,
    source:'canonical',location:row.location??null};
}
for(const fixture of data.fixtures){
  test('original public get_event parity: '+fixture.name,{timeout:45_000},async t=>{
    const f=await serverFixture(t);
    if(fixture.envelopes.length) await f.push(fixture.envelopes);
    const before=f.snapshot();
    const actual=await f.read(fixture.lookup_id);
    assert.equal(f.snapshot(),before,
      'Both reads preserve every database row, receipt, clock, audit and sequence');
    console.log('CALENDAR_GET_EVENT_PARITY '+JSON.stringify({
      name:fixture.name,stored:fixture.stored,expected:fixture.expected,actual}));
    if(fixture.expected===null){
      assert.equal(actual.rest.status,404,'The original public getter has no visible event');
      assert.deepEqual(actual.rest.body,{error:'event_not_found'});
      assert.equal(actual.mcp.isError,true);
      assert.deepEqual(actual.mcp.content,[{type:'text',text:'event_not_found'}]);
    }else{
      assert.equal(actual.rest.status,200,JSON.stringify(actual.rest));
      assert.equal(actual.rest.body.isError,false);
      assert.equal(actual.mcp.isError,false);
      const rest=JSON.parse(actual.rest.body.content[0].text);
      const mcp=JSON.parse(actual.mcp.content[0].text);
      assert.deepEqual(rest,mcp,'Authenticated REST and MCP share the same actual getter');
      assert.deepEqual(publicFields(rest.event),fixture.expected,
        'The public getter preserves the original visible canonical event fields');
    }
  });
}
