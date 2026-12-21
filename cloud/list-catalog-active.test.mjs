import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';
import {originalListCounts} from './read-contract-sql-fixture.mjs';

const stamp='2026-12-04T16:00:00.000Z';
const idFor=n=>'50000000-0000-4000-8000-'+String(n).padStart(12,'0');
const canonicalInbox={id:'inbox',name:'Inbox',color:null,icon:'📥',description:null,ai_notes:null,
  version:'0000000000000_0000_0000000000000000',created_at:'1970-01-01T00:00:00.000Z',
  updated_at:'1970-01-01T00:00:00.000Z',archived_at:null,position:0};
const countKeys=['openCount','completedCount','totalCount'];
const counts=row=>Object.fromEntries(countKeys.map(key=>[key,row[key]]));

async function fixture(t){
  let now=Date.parse(stamp),request=0;
  const app=createCloudServer({dbFile:':memory:',clock:()=>now,
    publicOrigin:'https://list-counts.example.invalid/cloud'});
  t.after(()=>app.close());
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);
    app.server.listen(0,'127.0.0.1',()=>{app.server.off('error',reject);resolve();});
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic list counter account password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('list-count-owner@example.invalid'),foreign=account('list-count-foreign@example.invalid');
  const rpc=async(name,args={},acting=owner)=>{
    const id=++request,response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
      body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const body=await response.json();assert.equal(body.id,id);assert.equal(body.error,undefined);
    return body.result;
  };
  const call=async(name,args={},acting=owner)=>{
    const r=await rpc(name,args,acting);assert.equal(r.isError,false,JSON.stringify(r));
    return JSON.parse(r.content[0].text);
  };
  const snapshot=()=>({
    tables:Object.fromEntries(['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
      'entities','changes','receipts','audit','sqlite_sequence'].map(table=>
        [table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n
  });
  const readRaw=async(name,args={},acting=owner)=>{
    const before=snapshot(),result=await rpc(name,args,acting);
    assert.deepEqual(snapshot(),before,'A list read must preserve all rows, sequences, receipt/audit and HLC state');
    return result;
  };
  const read=async(name,args={},acting=owner)=>{
    const r=await readRaw(name,args,acting);assert.equal(r.isError,false,JSON.stringify(r));
    return JSON.parse(r.content[0].text);
  };
  const list=(n,patch={},acting=owner)=>{
    const id=idFor(n);now+=1000;
    return app.store.writeEntity(acting.id,'list',id,{id,name:'רשימה قائمة '+n,description:null,
      ai_notes:null,color:'#123456',icon:'📋',position:n,created_at:stamp,updated_at:stamp,
      archived_at:null,...patch}).entity;
  };
  const task=(n,patch={},acting=owner)=>{
    const id=idFor(n);now+=1000;
    return app.store.writeEntity(acting.id,'task',id,{id,title:'משימה '+n,body:'Original body',
      status:'open',list_id:'inbox',priority:2,due_date:null,planned_date:null,available_from:null,
      archived_at:null,defer_count:0,created_at:stamp,updated_at:stamp,...patch}).entity;
  };
  const expected=(row,acting=owner)=>({...row,...originalListCounts(app.store.list(acting.id,'task'),row.id)});
  return {app,store:app.store,owner,foreign,call,read,readRaw,snapshot,list,task,expected};
}


test('active catalog excludes archived custom lists while preserving direct detail and complete counters',async t=>{
  const f=await fixture(t),visible=f.list(900),archived=f.list(901,{archived_at:stamp});
  f.task(1,{list_id:archived.id});f.task(2,{list_id:archived.id,status:'completed',completed_at:stamp});
  const result=await f.read('list_lists');
  assert.deepEqual(result.lists.map(row=>row.id).sort(),[visible.id,'inbox'].sort());
  assert.deepEqual(result.lists.find(row=>row.id===visible.id),f.expected(visible));
  const detail=await f.read('get_list_detail',{id:archived.id});
  assert.deepEqual(detail.list,f.expected(archived));
  assert.deepEqual(counts(detail.list),{openCount:1,completedCount:1,totalCount:2});
  assert.equal(detail.tasks.length,1);
});

test('stored archived Inbox remains authoritative without a virtual replacement or a task read for an empty catalog',async t=>{
  const f=await fixture(t);
  const stored=f.store.writeEntity(f.owner.id,'list','inbox',{...canonicalInbox,name:'ארכיון محفوظ',archived_at:stamp}).entity;
  const original=f.store.list;let taskReads=0;
  f.store.list=function(account,kind){if(kind==='task')taskReads++;return original.call(this,account,kind);};
  let result;try{result=await f.read('list_lists');}finally{f.store.list=original;}
  assert.deepEqual(result,{lists:[]});assert.equal(taskReads,0);
  assert.deepEqual((await f.read('get_list_detail',{id:'inbox'})).list,f.expected(stored));
  const restored=f.store.writeEntity(f.owner.id,'list','inbox',{...stored,archived_at:null}).entity;
  assert.deepEqual((await f.read('list_lists')).lists,[f.expected(restored)]);
});

test('active catalog membership is account scoped even when stored list IDs match',async t=>{
  const f=await fixture(t),own=f.list(900),other=f.list(900,{archived_at:stamp},f.foreign);
  const a=await f.read('list_lists'),b=await f.read('list_lists',{},f.foreign);
  assert.deepEqual(a.lists.map(row=>row.id).sort(),[own.id,'inbox'].sort());
  assert.deepEqual(b.lists.map(row=>row.id),['inbox']);
  assert.deepEqual((await f.read('get_list_detail',{id:other.id},f.foreign)).list,f.expected(other,f.foreign));
  const hidden=f.list(901,{archived_at:stamp}),foreignOnly=f.list(902,{},f.foreign);
  assert.equal((await f.read('list_lists')).lists.some(row=>row.id===hidden.id),false);
  const absent=await f.readRaw('get_list_detail',{id:foreignOnly.id});
  assert.equal(absent.isError,true);assert.equal(absent.content[0].text,'list_not_found');
});

test('current opaque cloud list metadata stays stored and directly readable while its valid archive timestamp hides it from the active catalog',async t=>{
  const f=await fixture(t),list=f.list(900,{archived_at:stamp,description:'שמור\nKeep authored bytes'});
  const payload={...list,future_list_state:{view:'Keep exactly',settings:[1,'אבג',null]},openCount:999,completedCount:999,totalCount:999};
  f.store.run('UPDATE entities SET payload=?,payload_schema_version=? WHERE account_id=? AND entity_type=? AND entity_id=?',
    JSON.stringify(payload),SCHEMA_VERSION+1,f.owner.id,'list',list.id);
  const stored=f.store.entity(f.owner.id,'list',list.id);
  const before=f.snapshot(),catalog=await f.read('list_lists');
  assert.equal(catalog.lists.some(row=>row.id===list.id),false);
  const detail=await f.read('get_list_detail',{id:list.id});
  assert.deepEqual(detail.list,f.expected(stored));assert.deepEqual(detail.list.future_list_state,payload.future_list_state);
  assert.deepEqual(f.snapshot(),before);
});

test('archived custom rows and an explicit Inbox tombstone leave the active catalog empty without consuming task reads',async t=>{
  const f=await fixture(t);f.list(900,{archived_at:stamp});f.list(901,{archived_at:stamp});
  f.store.writeEntity(f.owner.id,'list','inbox',{},'delete');
  const original=f.store.list;let taskReads=0;
  f.store.list=function(account,kind){if(kind==='task')taskReads++;return original.call(this,account,kind);};
  let result;try{result=await f.read('list_lists');}finally{f.store.list=original;}
  assert.deepEqual(result,{lists:[]});assert.equal(taskReads,0);
  const detail=await f.readRaw('get_list_detail',{id:'inbox'});
  assert.equal(detail.isError,true);assert.equal(detail.content[0].text,'list_not_found');
});

test('active catalog reads cannot alter stored-list creation positions or exact write replay',async t=>{
  const f=await fixture(t);f.list(900,{archived_at:stamp,position:50});f.list(901,{position:90});
  await f.read('list_lists');
  const args={name:'New list after archive',request_id:'active-catalog-create'},first=await f.call('create_list',args);
  assert.equal(first.list.position,2);
  await f.read('list_lists');const before=f.snapshot(),again=await f.call('create_list',args);
  assert.deepEqual(again,first);assert.deepEqual(f.snapshot(),before);
});

test('active catalog preserves schema errors and propagated storage exceptions without seeding or writes',async t=>{
  const f=await fixture(t),bad=await f.readRaw('list_lists',{extra:true});
  assert.equal(bad.isError,true);assert.equal(bad.content[0].text,'unknown_argument_extra');
  const original=f.store.list;
  f.store.list=function(account,kind){if(kind==='list')throw Error('Original synthetic read failure');return original.call(this,account,kind);};
  try{const result=await f.readRaw('list_lists');assert.equal(result.isError,true);assert.equal(result.content[0].text,'tool_failed');}
  finally{f.store.list=original;}
  assert.deepEqual((await f.read('list_lists')).lists,[f.expected(canonicalInbox)]);
});
