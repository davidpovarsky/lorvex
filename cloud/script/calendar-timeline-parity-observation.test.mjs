import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {createHash} from 'node:crypto';
import {createCloudServer} from '../server.mjs';
import {SYNC_SCHEMA_HEADER} from '../sync-wire.mjs';

const input=process.env.LORVEX_CALENDAR_PARITY_FIXTURE;
assert.ok(input,'An actual passing original-store observation fixture is required');
const bytes=fs.readFileSync(input);
assert.equal(createHash('sha256').update(bytes).digest('hex'),
  process.env.LORVEX_CALENDAR_PARITY_FIXTURE_SHA256,
  'Bind the exact native-generated fixture; do not infer expected recurrence in JavaScript');
const data=JSON.parse(bytes);
assert.equal(data.format,'original_public_list_events_observation_v1');
assert.equal(data.base_source,'904b41f6a8a7776e500e9ef482a596ab7023844f');
assert.equal(data.fixtures.length,7);

const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
async function serverFixture(t){
  const app=createCloudServer({dbFile:':memory:',
    publicOrigin:'https://calendar-parity.example.invalid/cloud',
    clock:()=>Date.parse('2026-12-04T06:00:00.000Z')});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=app.store.createAccount('calendar-parity@example.invalid',
    'Synthetic calendar observation password');
  const token=app.store.issueToken(account.id).access_token;
  const origin='http://127.0.0.1:'+app.server.address().port;
  let rpcID=0;
  const post=async(path,body)=>{
    const response=await fetch(origin+path,{method:'POST',
      headers:{'content-type':'application/json',authorization:'Bearer '+token,
        [SYNC_SCHEMA_HEADER]:'6'},body:JSON.stringify(body)});
    assert.equal(response.status,200,await response.clone().text());
    assert.equal(response.headers.get('cache-control'),'no-store');
    return response.json();
  };
  const push=async envelopes=>{
    const result=await post('/cloud/v1/sync/push',
      {request_id:'calendar-observation-capture',envelopes});
    assert.equal(result.results.length,envelopes.length);
    assert.ok(result.results.every(row=>row.status==='accepted'),JSON.stringify(result));
    // No transport rewriting: every actual captured payload/schema/version is exact.
    for(const envelope of envelopes){
      const row=app.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
        account.id,envelope.entity_type,envelope.entity_id);
      assert.equal(row.payload,envelope.payload);
      assert.equal(row.version,envelope.version);
      assert.equal(row.payload_schema_version,envelope.payload_schema_version);
    }
  };
  const call=async(from,to,rest=false)=>{
    let result;
    if(rest) result=await post('/cloud/v1/tools/call',
      {name:'list_events',arguments:{from,to}});
    else {
      const id=++rpcID;
      const body=await post('/cloud/mcp',
        {jsonrpc:'2.0',id,method:'tools/call',params:{name:'list_events',arguments:{from,to}}});
      assert.equal(body.id,id);assert.equal(body.error,undefined);
      result=body.result;
    }
    assert.equal(result.isError,false,JSON.stringify(result));
    return JSON.parse(result.content[0].text);
  };
  const snapshot=()=>{
    const rows={};
    for(const table of tables) rows[table]=app.store.all('SELECT * FROM '+table+' ORDER BY rowid');
    return JSON.stringify({rows,previousPhysical:app.store.previousPhysical,counter:app.store.counter,
      totalChanges:app.store.get('SELECT total_changes() AS n').n});
  };
  return {push,call,snapshot};
}

// The two existing public surfaces use different casing. Compare the same nine
// public Hanlin event fields without implementing recurrence, visibility, sorting,
// IDs, time arithmetic, Unicode or native normalization. Cloud calendar_event
// rows are synced canonical entities; no device-local provider mirror is claimed.
function publicFields(row){
  return {id:row.id,title:row.title,startDate:row.start_date,startTime:row.start_time??null,
    endDate:row.end_date??null,endTime:row.end_time??null,allDay:row.all_day,
    source:'canonical',location:row.location??null};
}
for(const fixture of data.fixtures){
  test('original public list_events parity: '+fixture.name,async t=>{
    const f=await serverFixture(t);
    await f.push(fixture.envelopes);
    const before=f.snapshot();
    const actual=await f.call(fixture.from,fixture.to);
    const rest=await f.call(fixture.from,fixture.to,true);
    assert.deepEqual(rest,actual,'Both real authenticated public wrappers share the same result');
    assert.equal(f.snapshot(),before,'Browsing must preserve every database row, receipt, clock and sequence');
    const projected={events:actual.events.map(publicFields),truncated:actual.truncated};
    console.log('CALENDAR_PUBLIC_PARITY '+JSON.stringify({name:fixture.name,
      expected:fixture.expected,actual:projected,rawCloud:actual}));
    assert.deepEqual(projected,fixture.expected,
      'The same public tool must preserve original occurrence visibility, identity, timezone and order');
  });
}
