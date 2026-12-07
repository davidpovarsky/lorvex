import test from 'node:test';
import assert from 'node:assert/strict';
import {CloudStore,SCHEMA_VERSION} from './store.mjs';
import {canonicalSnapshot} from './canonical.mjs';
import {projectServerPayload,payloadContract} from './payload.mjs';

const date='2026-12-07T00:00:00.000Z';
const ids=['019ad4b2-0000-7000-8000-000000000111','019ad4b2-0000-7000-8000-000000000112','019ad4b2-0000-7000-8000-000000000113'];
const clock=n=>String(Date.parse(date)+n).padStart(13,'0')+'_0000_abcdefabcdefabcd';
const release=(id,n)=>({authorized_through:clock(n),successor_id:id});
function fixture(t){
 const store=new CloudStore(':memory:',{clock:()=>Date.parse(date)});
 t.after(()=>store.close());
 const account=store.createAccount('rolling-schema@example.invalid','Synthetic rolling version fixture password').id;
 const other=store.createAccount('other-schema@example.invalid','Synthetic account isolation fixture password').id;
 const wire=(n,schema,patch={})=>{
   const version=clock(n);
   const payload=projectServerPayload('task',{title:'Synthetic recurrence',status:'open',list_id:'inbox',defer_count:0,created_at:date},ids[0],version);
   return {entity_type:'task',entity_id:ids[0],operation:'upsert',version,
     payload_schema_version:schema,device_id:'rolling-schema-test',payload:JSON.stringify({...payload,...patch,version})};
 };
 const row=(owner=account)=>store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',owner,'task',ids[0]);
 return {store,account,other,wire,row};
}
test('v6 support does not stamp ordinary new writes as v6',t=>{
 const f=fixture(t);assert.equal(SCHEMA_VERSION,6);assert.equal(payloadContract.payload_schema_version,6);
 const result=f.store.writeEntity(f.account,'task',ids[0],{title:'Ordinary task',status:'open',list_id:'inbox',defer_count:0,created_at:date});
 assert.equal(result.status,'accepted');assert.equal(f.row().payload_schema_version,5);
 assert.equal(Object.hasOwn(JSON.parse(f.row().payload),'recurrence_release_versions'),false);
});
test('legacy v5 edit retains v6 history, v6 join is monotone, rich data and account remain isolated',t=>{
 const f=fixture(t),rich='{"source":"Keep me"}';
 assert.equal(f.store.receive(f.account,f.wire(20,6,{rich_content:rich,recurrence_release_versions:[release(ids[1],10)]})).status,'accepted');
 f.store.receive(f.other,f.wire(21,5,{title:'Independent account'}));
 const legacy=f.wire(30,5,{title:'Legacy edit'});
 const expected={[legacy.entity_type+':'+legacy.entity_id]:clock(20)};
 const args=[f.account,[legacy],'legacy-release-preserve-01',expected];
 const first=f.store.push(...args);
 assert.equal(first.results[0].status,'accepted');
 assert.deepEqual(f.store.push(...args),first);
 assert.equal(f.store.receive(f.account,legacy).status,'duplicate');
 assert.equal(f.row().payload_schema_version,6);
 assert.deepEqual(JSON.parse(f.row().payload).recurrence_release_versions,[release(ids[1],10)]);
 assert.equal(JSON.parse(f.row().payload).rich_content,rich);
 assert.equal(JSON.parse(f.row().payload).title,'Legacy edit');
 f.store.receive(f.account,f.wire(40,6,{recurrence_release_versions:[release(ids[1],5),release(ids[2],32)]}));
 assert.deepEqual(JSON.parse(f.row().payload).recurrence_release_versions,[release(ids[1],10),release(ids[2],32)]);
 f.store.receive(f.account,f.wire(50,6,{recurrence_release_versions:[]}));
 assert.deepEqual(JSON.parse(f.row().payload).recurrence_release_versions,[release(ids[1],10),release(ids[2],32)]);
 const update=f.store.writeEntity(f.account,'task',ids[0],{...f.store.entity(f.account,'task',ids[0]),title:'Cloud edit'});
 assert.deepEqual(update.entity.recurrence_release_versions,[release(ids[1],10),release(ids[2],32)]);
 assert.equal(f.row().payload_schema_version,6);
 assert.equal(f.row(f.other).payload_schema_version,5);
 assert.equal(JSON.parse(f.row(f.other).payload).title,'Independent account');
});
test('invalid release clocks and mislabeled versions are rejected atomically',t=>{
 const f=fixture(t);
 f.store.receive(f.account,f.wire(20,6,{recurrence_release_versions:[release(ids[1],10)]}));
 const previous=f.row(),cursor=f.store.changes(f.account,0).cursor;
 for(const [schema,patch] of [[5,{recurrence_release_versions:[release(ids[2],10)]}],
 [6,{recurrence_release_versions:[release(ids[2],200)]}],[6,{recurrence_release_versions:null}]]){
   assert.throws(()=>f.store.receive(f.account,f.wire(30,schema,patch)),/invalid_recurrence_release/);
   assert.deepEqual(f.row(),previous);assert.equal(f.store.changes(f.account,0).cursor,cursor);
 }
 const stale=f.store.receive(f.account,f.wire(5,5));assert.equal(stale.status,'stale');
 assert.equal(stale.winner.payload_schema_version,6);
});
test('v6 and ambiguous history use full canonical hydration; plain v5 projection stays intact',t=>{
 const f=fixture(t);
 const target=f.wire(20,5),other={...f.wire(21,5),entity_id:ids[1]};
 other.payload=JSON.stringify({...JSON.parse(other.payload),id:ids[1]});
 assert.deepEqual(canonicalSnapshot([target,other],'start_task',ids[0]).envelopes,[target]);
 const history=f.wire(30,6,{recurrence_release_versions:[release(ids[1],10)]});
 const rows=[history,other];
 assert.deepEqual(canonicalSnapshot(rows,'start_task',ids[0]),{envelopes:rows});
 const ambiguous=[{...history,payload_schema_version:5},other];
 assert.deepEqual(canonicalSnapshot(ambiguous,'start_task',ids[0]),{envelopes:ambiguous});
});
