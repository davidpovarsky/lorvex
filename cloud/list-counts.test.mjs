import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';
import {richContentPatch} from './rich-content.mjs';
import {originalListCounts,originalListCatalog} from './read-contract-sql-fixture.mjs';

const stamp='2026-12-04T16:00:00.000Z';
const idFor=n=>'50000000-0000-4000-8000-'+String(n).padStart(12,'0');
const canonicalInbox={id:'inbox',name:'Inbox',color:null,icon:'📥',description:null,ai_notes:null,
  version:'0000000000000_0000_0000000000000000',created_at:'1970-01-01T00:00:00.000Z',
  updated_at:'1970-01-01T00:00:00.000Z',archived_at:null,position:0};
const countKeys=['openCount','completedCount','totalCount'];
const counts=row=>Object.fromEntries(countKeys.map(key=>[key,row[key]]));
const withoutCounts=row=>Object.fromEntries(Object.entries(row).filter(([key])=>!countKeys.includes(key)));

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

test('fresh Inbox advertises the three original public zero counters without seeding or changing metadata',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const catalog=await f.read('list_lists'),detail=await f.read('get_list_detail',{id:'inbox'});
  console.log('LIST_COUNTERS_FRESH '+JSON.stringify({catalog,detail}));
  assert.deepEqual(catalog,{lists:[{...canonicalInbox,openCount:0,completedCount:0,totalCount:0}]});
  assert.deepEqual(detail.list,catalog.lists[0]);
  assert.deepEqual(Object.keys(detail).sort(),['list','nextOffset','tasks','totalMatching','truncated']);
  assert.deepEqual(detail.tasks,[]);assert.equal(detail.totalMatching,0);
  assert.equal('cancelledCount' in detail.list,false);
  assert.equal(f.store.entity(f.owner.id,'list','inbox'),null);
  assert.deepEqual(f.snapshot(),before);
});

test('catalog and detail counters follow original status and archive SQL including deferred work and all history',async t=>{
  const f=await fixture(t),list=f.list(900),other=f.list(901);
  const rows=[
    f.task(1,{list_id:list.id,status:'open'}),
    f.task(2,{list_id:list.id,status:'in_progress'}),
    f.task(3,{list_id:list.id,status:'open',available_from:'2027-01-01'}),
    f.task(4,{list_id:list.id,status:'completed',completed_at:stamp}),
    f.task(5,{list_id:list.id,status:'cancelled',completed_at:stamp}),
    f.task(6,{list_id:list.id,status:'someday'}),
    f.task(7,{list_id:list.id,status:'open',archived_at:stamp}),
    f.task(8,{list_id:list.id,status:'completed',completed_at:stamp,archived_at:stamp}),
    f.task(9,{list_id:other.id,status:'open'}),
    f.task(10,{list_id:list.id,status:'open'})
  ];
  f.store.writeEntity(f.owner.id,'task',rows[9].id,{},'delete');
  const expected=originalListCounts(f.store.list(f.owner.id,'task'),list.id);
  assert.deepEqual(expected,{openCount:3,completedCount:1,totalCount:6});
  const catalog=await f.read('list_lists'),detail=await f.read('get_list_detail',{id:list.id});
  assert.deepEqual(counts(catalog.lists.find(row=>row.id===list.id)),expected);
  assert.deepEqual(counts(detail.list),expected);
  assert.deepEqual(withoutCounts(detail.list),f.store.entity(f.owner.id,'list',list.id));
  assert.equal(detail.totalMatching,3);assert.equal(detail.tasks.length,3);
  assert.ok(detail.tasks.some(row=>row.available_from==='2027-01-01'));
  assert.deepEqual(counts(catalog.lists.find(row=>row.id===other.id)),{openCount:1,completedCount:0,totalCount:1});
});

test('detail counters cover the whole list before actionable filtering and pagination including an empty page',async t=>{
  const f=await fixture(t),list=f.list(900);
  for(let n=1;n<=5;n++)f.task(n,{list_id:list.id,status:n===5?'in_progress':'open',priority:n%3+1});
  for(let n=10;n<=12;n++)f.task(n,{list_id:list.id,status:'completed',completed_at:stamp});
  f.task(20,{list_id:list.id,status:'cancelled',completed_at:stamp});
  f.task(21,{list_id:list.id,status:'someday'});
  const expected=f.expected(f.store.entity(f.owner.id,'list',list.id));
  assert.deepEqual(counts(expected),{openCount:5,completedCount:3,totalCount:10});
  for(const offset of [0,2,5,50000]){
    const page=await f.read('get_list_detail',{id:list.id,limit:2,offset});
    assert.deepEqual(page.list,expected);
    assert.equal(page.totalMatching,5);
    assert.equal(page.tasks.length,Math.min(2,Math.max(0,5-offset)));
    assert.equal(page.nextOffset,offset+2<5?offset+2:null);
    assert.equal(page.truncated,offset+2<5);
  }
});

test('counter grouping remains account isolated for identical list and task IDs and the virtual Inbox',async t=>{
  const f=await fixture(t),own=f.list(900),other=f.list(900,{name:'Foreign list'},f.foreign);
  f.task(1,{list_id:own.id,status:'open'});
  f.task(1,{list_id:other.id,status:'completed',completed_at:stamp},f.foreign);
  f.task(2,{list_id:other.id,status:'completed',completed_at:stamp},f.foreign);
  f.task(3,{list_id:'inbox',status:'in_progress'},f.foreign);
  const a=await f.read('list_lists'),b=await f.read('list_lists',{},f.foreign);
  assert.deepEqual(a.lists.find(row=>row.id===own.id),f.expected(own));
  assert.deepEqual(b.lists.find(row=>row.id===other.id),f.expected(other,f.foreign));
  assert.deepEqual(counts(a.lists.find(row=>row.id==='inbox')),{openCount:0,completedCount:0,totalCount:0});
  assert.deepEqual(counts(b.lists.find(row=>row.id==='inbox')),{openCount:1,completedCount:0,totalCount:1});
  const detail=await f.read('get_list_detail',{id:own.id},f.foreign);
  assert.deepEqual(counts(detail.list),{openCount:0,completedCount:2,totalCount:2});
  assert.deepEqual(detail.tasks,[]);assert.equal(detail.totalMatching,0);
});

test('current cloud projection keeps opaque metadata and rich bytes while reserved response counts are derived only',async t=>{
  const f=await fixture(t),list=f.list(900,{name:'עברית العربية 東京 😀',description:'שורה ראשונה\nSecond line',archived_at:stamp});
  let task=f.task(1,{list_id:list.id,body:'Original authored notes'});
  const doc=JSON.parse(richContentPatch(task,{source:'Original content',plain_text:'תוכן محفوظ'}).rich_content);
  doc.snapshot.values={checked:true,answer:'בחירה'};
  task=f.store.writeEntity(f.owner.id,'task',task.id,{...task,rich_content:JSON.stringify(doc)}).entity;
  const makeOpaque=(kind,id,extra)=>{
    const row=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',f.owner.id,kind,id);
    f.store.run('UPDATE entities SET payload=?,payload_schema_version=? WHERE account_id=? AND entity_type=? AND entity_id=?',
      JSON.stringify({...JSON.parse(row.payload),...extra}),SCHEMA_VERSION+2,f.owner.id,kind,id);
  };
  makeOpaque('list',list.id,{openCount:91,completedCount:92,totalCount:93,future_list_state:{layout:'Keep exactly'}});
  makeOpaque('task',task.id,{future_task_state:{value:'Preserve'}});
  const rawList=f.store.entity(f.owner.id,'list',list.id),before=f.snapshot();
  const catalog=await f.read('list_lists'),detail=await f.read('get_list_detail',{id:list.id});
  assert.deepEqual(detail.list,f.expected(rawList));
  assert.equal(catalog.lists.find(row=>row.id===list.id),undefined,'The original active catalog excludes the archived list while direct detail remains readable');
  assert.deepEqual(counts(detail.list),{openCount:1,completedCount:0,totalCount:1});
  assert.deepEqual(withoutCounts(detail.list),withoutCounts(rawList));
  assert.equal(detail.tasks[0].notes,'Original authored notes');
  assert.equal(detail.tasks[0].has_rich_content,true);assert.equal('rich_content' in detail.tasks[0],false);
  assert.equal(f.store.entity(f.owner.id,'task',task.id).rich_content,JSON.stringify(doc));
  assert.deepEqual(f.store.entity(f.owner.id,'list',list.id),rawList);
  assert.deepEqual(f.snapshot(),before);
});

test('catalog counts use a constant bounded account read budget and detail reuses its existing task collection',async t=>{
  const f=await fixture(t);
  for(let n=900;n<925;n++){const list=f.list(n,{position:925-n});f.task(n-899,{list_id:list.id});}
  const catalogOrder=originalListCatalog([...f.store.list(f.owner.id,'list'),canonicalInbox]).map(row=>row.id);
  const original=f.store.list,seen=[];
  f.store.list=function(account,kind){seen.push({account,kind});return original.call(this,account,kind);};
  let catalog,detail;
  const before=f.snapshot();
  try{
    catalog=await f.call('list_lists');
    const catalogReads=[...seen];seen.length=0;
    detail=await f.call('get_list_detail',{id:idFor(900)});
    assert.ok(catalogReads.filter(row=>row.kind==='task').length<=1);
    assert.ok(catalogReads.filter(row=>row.kind==='list').length<=1);
    assert.ok(catalogReads.length<=2,'Catalog must not hydrate relationships or read per list');
    for(const kind of ['task','task_tag','tag','task_dependency','task_reminder'])
      assert.ok(seen.filter(row=>row.kind===kind).length<=1,'Detail scanned '+kind+' repeatedly');
    assert.ok([...catalogReads,...seen].every(row=>row.account===f.owner.id));
  }finally{f.store.list=original;}
  assert.deepEqual(catalog.lists.map(row=>row.id),catalogOrder);
  for(const row of catalog.lists)assert.deepEqual(row,f.expected(withoutCounts(row)));
  assert.deepEqual(counts(detail.list),{openCount:1,completedCount:0,totalCount:1});
  assert.deepEqual(f.snapshot(),before);
});

test('derived counters refresh after task status archive move and tombstone changes without changing list versions',async t=>{
  const f=await fixture(t),list=f.list(900),other=f.list(901);
  let task=f.task(1,{list_id:list.id}),second=f.task(2,{list_id:list.id,status:'completed',completed_at:stamp});
  const originalList=f.store.entity(f.owner.id,'list',list.id);
  const check=async expected=>{
    const page=await f.read('get_list_detail',{id:list.id});
    assert.deepEqual(counts(page.list),expected);
    assert.deepEqual(page.list,f.expected(originalList));
    assert.deepEqual(f.store.entity(f.owner.id,'list',list.id),originalList);
  };
  await check({openCount:1,completedCount:1,totalCount:2});
  task=f.store.writeEntity(f.owner.id,'task',task.id,{...task,status:'completed',completed_at:stamp}).entity;
  await check({openCount:0,completedCount:2,totalCount:2});
  second=f.store.writeEntity(f.owner.id,'task',second.id,{...second,archived_at:stamp}).entity;
  await check({openCount:0,completedCount:1,totalCount:1});
  task=f.store.writeEntity(f.owner.id,'task',task.id,{...task,list_id:other.id}).entity;
  await check({openCount:0,completedCount:0,totalCount:0});
  f.store.writeEntity(f.owner.id,'task',task.id,{},'delete');
  assert.deepEqual(counts((await f.read('get_list_detail',{id:other.id})).list),{openCount:0,completedCount:0,totalCount:0});
});

test('original missing-list tombstone schema and list-read errors remain unchanged and leave every table intact',async t=>{
  const f=await fixture(t),foreign=f.list(900,{},f.foreign);
  for(const id of ['missing-list',foreign.id]){
    const result=await f.readRaw('get_list_detail',{id});
    assert.equal(result.isError,true);assert.equal(result.content[0].text,'list_not_found');
  }
  f.store.writeEntity(f.owner.id,'list','inbox',{},'delete');
  assert.deepEqual(await f.read('list_lists'),{lists:[]});
  const deleted=await f.readRaw('get_list_detail',{id:'inbox'});
  assert.equal(deleted.isError,true);assert.equal(deleted.content[0].text,'list_not_found');
  const invalid=await f.readRaw('get_list_detail',{id:'inbox',limit:0});
  assert.equal(invalid.isError,true);assert.equal(invalid.content[0].text,'invalid_argument_limit');
  const original=f.store.list;
  f.store.list=function(account,kind){
    if(account===f.owner.id&&kind==='list')throw new Error('Synthetic list read failure');
    return original.call(this,account,kind);
  };
  try{
    const error=await f.readRaw('list_lists');assert.equal(error.isError,true);assert.equal(error.content[0].text,'tool_failed');
  }finally{f.store.list=original;}
});

test('counter reads cannot enter create_list positions HLC receipts or exact response replay',async t=>{
  const f=await fixture(t);
  await f.read('list_lists');await f.read('get_list_detail',{id:'inbox'});
  const args={name:'First stored list',request_id:'list-count-write-once'};
  const first=(await f.call('create_list',args)).list;
  assert.equal(first.position,0);for(const key of countKeys)assert.equal(key in first,false);
  const afterWrite=f.snapshot();
  await f.read('list_lists');await f.read('get_list_detail',{id:first.id});
  assert.deepEqual(f.snapshot(),afterWrite);
  assert.deepEqual((await f.call('create_list',args)).list,first);
  assert.deepEqual(f.snapshot(),afterWrite);
  const second=(await f.call('create_list',{name:'Second stored list',request_id:'list-count-write-second'})).list;
  assert.equal(second.position,1);for(const key of countKeys)assert.equal(key in second,false);
  assert.equal(f.store.list(f.owner.id,'list').length,2);
  for(const table of ['changes','receipts','audit'])
    assert.equal(f.store.get('SELECT count(*) AS n FROM '+table+' WHERE account_id=?',f.owner.id).n,2);
});
