import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';
import {originalListCatalog,originalListCounts} from './read-contract-sql-fixture.mjs';

const stamp='2026-12-04T18:00:00.000Z';
const idFor=n=>'60000000-0000-4000-8000-'+String(n).padStart(12,'0');
const inbox={id:'inbox',name:'Inbox',color:null,icon:'📥',description:null,ai_notes:null,
  version:'0000000000000_0000_0000000000000000',
  created_at:'1970-01-01T00:00:00.000Z',updated_at:'1970-01-01T00:00:00.000Z',
  archived_at:null,position:0};

async function fixture(t){
  let now=Date.parse(stamp),request=0;
  const app=createCloudServer({dbFile:':memory:',clock:()=>now,
    publicOrigin:'https://list-order.example.invalid/cloud'});
  t.after(()=>app.close());
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);
    app.server.listen(0,'127.0.0.1',()=>{app.server.off('error',reject);resolve();});
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic list catalog password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('list-order-owner@example.invalid'),foreign=account('list-order-foreign@example.invalid');
  const rpc=async(name,args={},acting=owner)=>{
    const id=++request,response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
      body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const body=await response.json();assert.equal(body.id,id);assert.equal(body.error,undefined);
    return body.result;
  };
  const call=async(name,args={},acting=owner)=>{
    const reply=await rpc(name,args,acting);assert.equal(reply.isError,false,JSON.stringify(reply));
    return JSON.parse(reply.content[0].text);
  };
  const snapshot=()=>({
    tables:Object.fromEntries(['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
      'entities','changes','receipts','audit','sqlite_sequence'].map(table=>
      [table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n
  });
  const read=async(name,args={},acting=owner)=>{
    const before=snapshot(),answer=await call(name,args,acting);
    assert.deepEqual(snapshot(),before,'A catalog read cannot write rows, HLC, receipts, audit or sequences');
    return answer;
  };
  const raw=(id,acting=owner)=>app.store.get(
    'SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',acting.id,'list',id);
  const list=(n,patch={},acting=owner)=>{
    const id=idFor(n);now+=1000;
    return app.store.writeEntity(acting.id,'list',id,{id,name:'רשימה قائمة '+n,description:'Authored list\nשורה',
      ai_notes:null,color:'#123456',icon:'📋',position:n,created_at:stamp,updated_at:stamp,
      archived_at:null,...patch}).entity;
  };
  const task=(n,patch={},acting=owner)=>{
    const id=idFor(n);now+=1000;
    return app.store.writeEntity(acting.id,'task',id,{id,title:'משימה '+n,body:'Original body',
      status:'open',list_id:'inbox',priority:2,due_date:null,planned_date:null,available_from:null,
      archived_at:null,defer_count:0,created_at:stamp,updated_at:stamp,...patch}).entity;
  };
  // This uses the existing sync receiver, not a replacement decoder or validator.
  const payload=(id,encode,schema=SCHEMA_VERSION,acting=owner)=>{
    const prior=raw(id,acting);now+=1000;const version=app.store.nextHlc(acting.id);
    const bytes=encode({...JSON.parse(prior.payload),version});
    app.store.receive(acting.id,{...app.store.wire(prior),version,payload:bytes,payload_schema_version:schema});
    assert.equal(raw(id,acting).version,version);
    return app.store.entity(acting.id,'list',id);
  };
  const legacyCatalog=(acting=owner)=>{
    const rows=app.store.list(acting.id,'list');
    if(!rows.some(row=>row.id==='inbox')&&!raw('inbox',acting))rows.push({...inbox});
    return rows.filter(row=>!row.archived_at);
  };
  const counted=(rows,acting=owner)=>rows.map(row=>({...row,
    ...originalListCounts(app.store.list(acting.id,'task'),row.id)}));
  const expected=(acting=owner)=>counted(originalListCatalog(legacyCatalog(acting)),acting);
  return {app,store:app.store,owner,foreign,rpc,call,snapshot,read,raw,list,task,payload,legacyCatalog,counted,expected};
}

test('catalog follows manual position before and after an unrelated list edit instead of changed order',async t=>{
  const f=await fixture(t),a=f.list(1,{position:3}),b=f.list(2,{position:1}),c=f.list(3,{position:2});
  const before=await f.read('list_lists'),expectedBefore=f.expected();
  f.list(1,{...a,description:'Edited only\nתוכן جديد'});
  const after=await f.read('list_lists'),expectedAfter=f.expected();
  console.log('CATALOG_ORDER_EDIT '+JSON.stringify({before:before.lists.map(x=>x.id),after:after.lists.map(x=>x.id),
    expected:expectedAfter.map(x=>x.id)}));
  assert.deepEqual(before.lists,expectedBefore);
  assert.deepEqual(after.lists,expectedAfter);
  assert.deepEqual(after.lists.map(x=>x.id),['inbox',b.id,c.id,a.id]);
});

test('equal positions use original raw creation text and ASCII id tie breakers',async t=>{
  const f=await fixture(t);
  f.list(4,{position:1,created_at:'2026-12-04T18:00:00.200Z'});
  f.list(3,{position:1,created_at:'2026-12-04T18:00:00.100Z'});
  f.list(2,{position:1,created_at:'2026-12-04T18:00:00.100Z'});
  f.list(1,{position:1,created_at:'2026-12-04T18:00:00.100Z'});
  // A repeated edit makes changed DESC disagree with the id tie break.
  f.list(2,{position:1,created_at:'2026-12-04T18:00:00.100Z',description:'Later edit'});
  const answer=await f.read('list_lists');
  assert.deepEqual(answer.lists,f.expected());
  assert.deepEqual(answer.lists.map(x=>x.id),['inbox',idFor(1),idFor(2),idFor(3),idFor(4)]);
});

test('stored customized Inbox obeys its own position and preserves exact metadata and detail',async t=>{
  const f=await fixture(t);f.list(1,{position:1});f.list(2,{position:2});
  f.store.writeEntity(f.owner.id,'list','inbox',{...inbox,position:8,name:'תיבת קבלה خاصة 😀',
    description:'Keep\noriginal',color:'#abcdef',icon:'📬'});
  const stored=f.store.entity(f.owner.id,'list','inbox'),before=f.snapshot();
  const catalog=await f.read('list_lists'),detail=await f.read('get_list_detail',{id:'inbox'});
  assert.deepEqual(catalog.lists,f.expected());
  assert.equal(catalog.lists.at(-1).id,'inbox');
  assert.equal(catalog.lists.filter(x=>x.id==='inbox').length,1);
  assert.deepEqual(detail.list,f.counted([stored])[0]);assert.deepEqual(f.snapshot(),before);
});

test('each original supported schema and safe integer boundary preserves native catalog order',async t=>{
  const f=await fixture(t);
  for(let schema=1;schema<=SCHEMA_VERSION;schema++){
    const row=f.list(schema,{position:SCHEMA_VERSION-schema});
    f.payload(row.id,value=>JSON.stringify(value),schema);
  }
  f.list(20,{position:Number.MAX_SAFE_INTEGER});
  const answer=await f.read('list_lists');
  assert.deepEqual(answer.lists,f.expected());
  assert.equal(answer.lists.at(-1).position,Number.MAX_SAFE_INTEGER);
});

test('sorting preserves active membership account isolation counters rich bytes and direct archived detail',async t=>{
  const f=await fixture(t),a=f.list(1,{position:2}),b=f.list(2,{position:1});
  const archived=f.list(3,{position:0,archived_at:stamp});
  const deleted=f.list(4,{position:0});f.store.writeEntity(f.owner.id,'list',deleted.id,{},'delete');
  f.list(1,{position:0,name:'Foreign same ID'},f.foreign);
  f.task(101,{list_id:a.id});f.task(102,{list_id:a.id,status:'completed',completed_at:stamp});
  f.task(103,{list_id:a.id,status:'cancelled',completed_at:stamp});
  f.task(104,{list_id:a.id,archived_at:stamp});f.task(105,{list_id:b.id,available_from:'2027-01-01'});
  await f.call('create_task',{title:'Authored rich task',list_id:a.id,rich_source:'Original rich document',
    rich_plain_text:'Visible original'});
  const before=f.snapshot(),catalog=await f.read('list_lists'),other=await f.read('list_lists',{},f.foreign);
  assert.deepEqual(catalog.lists,f.expected());assert.deepEqual(other.lists,f.expected(f.foreign));
  assert.equal(catalog.lists.some(x=>x.id===archived.id||x.id===deleted.id),false);
  assert.deepEqual((await f.read('get_list_detail',{id:archived.id})).list,f.counted([archived])[0]);
  assert.deepEqual(f.snapshot(),before);
});

test('future and non-lossless JSON catalog rows retain the whole existing order and authored bytes',async t=>{
  const cases=[
    {label:'next-schema',schema:SCHEMA_VERSION+1,encode:value=>JSON.stringify(value)},
    {label:'schema104',schema:104,encode:value=>JSON.stringify(value)},
    {label:'float token',encode:value=>JSON.stringify({...value,position:1}).replace('"position":1','"position":1.0')},
    {label:'exponent token',encode:value=>JSON.stringify({...value,position:1}).replace('"position":1','"position":1e0')},
    {label:'whitespace encoding',encode:value=>' '+JSON.stringify(value)+'\n'},
    {label:'duplicate position key',encode:value=>'{"position":99,'+JSON.stringify({...value,position:1}).slice(1)}
  ];
  for(const entry of cases){
    const f=await fixture(t);f.list(1,{position:2});const row=f.list(2,{position:1});
    f.payload(row.id,entry.encode,entry.schema??SCHEMA_VERSION);
    const bytes=f.raw(row.id).payload,expected=f.counted(f.legacyCatalog());
    assert.deepEqual((await f.read('list_lists')).lists,expected,entry.label);
    assert.equal(f.raw(row.id).payload,bytes);
    assert.deepEqual((await f.read('get_list_detail',{id:row.id})).list,expected.find(x=>x.id===row.id));
  }
});

test('missing or ambiguous comparison keys keep the entire original catalog without inventing defaults',async t=>{
  const cases=[
    {label:'missing position',change:value=>{delete value.position;}},
    {label:'null position',change:value=>{value.position=null;}},
    {label:'unsafe integer',change:value=>{value.position=9007199254740992;}},
    {label:'missing created time',change:value=>{delete value.created_at;}},
    {label:'null created time',change:value=>{value.created_at=null;}}
  ];
  for(const entry of cases){
    const f=await fixture(t);f.list(1,{position:2});const row=f.list(2,{position:1});
    f.payload(row.id,value=>{entry.change(value);return JSON.stringify(value);});
    const expected=f.counted(f.legacyCatalog()),before=f.snapshot();
    assert.deepEqual((await f.read('list_lists')).lists,expected,entry.label);
    assert.deepEqual(f.snapshot(),before);
  }
});

test('excluded archived or tombstoned opaque rows cannot reorder or block the retained valid catalog',async t=>{
  const f=await fixture(t);f.list(1,{position:1});f.list(2,{position:2});
  const archived=f.list(3,{position:0,archived_at:stamp});
  f.payload(archived.id,value=>{delete value.position;return JSON.stringify(value);},6);
  const deleted=f.list(4,{position:0});f.store.writeEntity(f.owner.id,'list',deleted.id,{},'delete');
  f.store.writeEntity(f.owner.id,'list','inbox',{},'delete');
  const catalog=await f.read('list_lists');
  assert.deepEqual(catalog.lists,f.expected());assert.deepEqual(catalog.lists.map(x=>x.id),[idFor(1),idFor(2)]);
  const absent=await f.rpc('get_list_detail',{id:'inbox'});
  assert.equal(absent.isError,true);assert.equal(absent.content[0].text,'list_not_found');
});

test('a real intervening list version change preserves the captured catalog order and refreshes next call',async t=>{
  const f=await fixture(t),a=f.list(1,{position:1});f.list(2,{position:2});
  const captured=f.counted(f.legacyCatalog()),original=f.store.all;
  let injected=false,afterExternalWrite;
  f.store.all=function(sql,...bindings){
    const rows=original.call(this,sql,...bindings);
    if(!injected&&/FROM entities/.test(sql)&&/ORDER BY changed DESC/.test(sql)&&
       bindings[0]===f.owner.id&&bindings[1]==='list'){
      injected=true;f.list(1,{...a,position:9,description:'Real intervening write'});
      afterExternalWrite=f.snapshot();
    }
    return rows;
  };
  let answer;try{answer=await f.call('list_lists');}finally{f.store.all=original;}
  assert.equal(injected,true);assert.deepEqual(answer.lists,captured);
  assert.deepEqual(f.snapshot(),afterExternalWrite,'Only the deliberate external write may change storage');
  assert.deepEqual((await f.read('list_lists')).lists,f.expected());
});

test('catalog ordering adds at most one account-scoped metadata read with a constant query budget',async t=>{
  const f=await fixture(t);f.list(1,{position:1});f.list(2,{position:2});f.task(100,{list_id:idFor(1)});
  const measure=async()=>{
    const before=f.snapshot(),all=f.store.all,get=f.store.get,list=f.store.list,queries=[],kinds=[];
    f.store.all=function(sql,...args){queries.push({method:'all',sql,args});return all.call(this,sql,...args);};
    f.store.get=function(sql,...args){queries.push({method:'get',sql,args});return get.call(this,sql,...args);};
    f.store.list=function(account,kind){kinds.push({account,kind});return list.call(this,account,kind);};
    let result;
    try{result=await f.call('list_lists');}finally{f.store.all=all;f.store.get=get;f.store.list=list;}
    assert.deepEqual(f.snapshot(),before);
    const entityReads=queries.filter(q=>/FROM entities/.test(q.sql));
    assert.ok(entityReads.every(q=>q.args[0]===f.owner.id));
    const listAll=entityReads.filter(q=>q.method==='all'&&q.args[1]==='list');
    assert.ok(listAll.length-1<=1,'At most one extra metadata batch beyond the existing list collection');
    assert.ok(entityReads.length<=4,'Query count must not grow with the number of lists');
    assert.ok(kinds.filter(q=>q.kind==='list').length<=1);assert.ok(kinds.filter(q=>q.kind==='task').length<=1);
    assert.ok(kinds.every(q=>q.kind==='list'||q.kind==='task'),'No relationship hydration may be added');
    return {result,entityReads:entityReads.length,kinds};
  };
  const small=await measure();
  for(let n=3;n<=25;n++)f.list(n,{position:n});
  const larger=await measure();assert.equal(larger.entityReads,small.entityReads);
  assert.equal(larger.result.lists.length,26);
  for(const row of f.store.list(f.owner.id,'list'))f.store.writeEntity(f.owner.id,'list',row.id,{...row,archived_at:stamp});
  f.store.writeEntity(f.owner.id,'list','inbox',{},'delete');
  const empty=await measure();assert.deepEqual(empty.result,{lists:[]});
  assert.equal(empty.kinds.some(q=>q.kind==='task'),false);
});
