import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';
import {originalListCounts,originalListCatalog} from './read-contract-sql-fixture.mjs';

const epoch='1970-01-01T00:00:00.000Z';
const canonicalInbox={id:'inbox',name:'Inbox',color:null,icon:'📥',description:null,ai_notes:null,
  version:'0000000000000_0000_0000000000000000',created_at:epoch,updated_at:epoch,
  archived_at:null,position:0};

const countedList=(f,list,account=f.owner)=>({...list,
  ...originalListCounts(f.store.list(account.id,'task'),list.id)});

async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://inbox.example.invalid/cloud',
    clock:()=>Date.parse('2026-12-04T09:00:00.000Z')});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const addAccount=email=>{
    const account=app.store.createAccount(email,'Synthetic Inbox navigation password');
    return {id:account.id,token:app.store.issueToken(account.id).access_token};
  };
  const owner=addAccount('inbox-owner@example.invalid');
  const url='http://127.0.0.1:'+app.server.address().port+'/cloud/mcp';let request=0;
  const rpc=async(name,args={},account=owner)=>{
    const id=++request,response=await fetch(url,{method:'POST',
      headers:{'content-type':'application/json',authorization:'Bearer '+account.token},
      body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const body=await response.json();assert.equal(body.id,id);assert.equal(body.error,undefined);
    return body.result;
  };
  const call=async(name,args={},account=owner)=>{
    const reply=await rpc(name,args,account);assert.equal(reply.isError,false,JSON.stringify(reply));
    return JSON.parse(reply.content[0].text);
  };
  const snapshot=()=>{
    const tables={};
    for(const name of ['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
      'entities','changes','receipts','audit','sqlite_sequence'])
      tables[name]=app.store.all('SELECT * FROM '+name+' ORDER BY rowid');
    return JSON.stringify({tables,previousPhysical:app.store.previousPhysical,counter:app.store.counter,
      totalChanges:app.store.get('SELECT total_changes() AS n').n});
  };
  const read=async(name,args={},account=owner)=>{
    const before=snapshot(),reply=await rpc(name,args,account);
    assert.equal(snapshot(),before,'Browsing must not change rows, sequence, receipt, HLC or audit');
    return reply;
  };
  const readValue=async(name,args={},account=owner)=>{
    const reply=await read(name,args,account);assert.equal(reply.isError,false,JSON.stringify(reply));
    return JSON.parse(reply.content[0].text);
  };
  return {store:app.store,owner,addAccount,rpc,call,snapshot,read,readValue};
}

test('fresh account exposes canonical Inbox through both existing HTTP read tools without seeding a row',async t=>{
  const f=await fixture(t);
  assert.equal(f.store.list(f.owner.id,'list').length,0);
  const catalog=await f.read('list_lists'),detail=await f.read('get_list_detail',{id:'inbox'});
  console.log('INBOX_FRESH_HTTP '+JSON.stringify({catalog,detail}));
  assert.equal(catalog.isError,false);assert.equal(detail.isError,false);
  assert.deepEqual(JSON.parse(catalog.content[0].text),{lists:[countedList(f,canonicalInbox)]});
  const page=JSON.parse(detail.content[0].text);
  assert.deepEqual(page.list,countedList(f,canonicalInbox));
  assert.deepEqual(page.tasks,[]);assert.equal(page.totalMatching,0);
  assert.equal(page.truncated,false);assert.equal(page.nextOffset,null);
  assert.equal(f.store.list(f.owner.id,'list').length,0);
});

test('default and explicit Inbox tasks retain filtering pagination and rich bytes in HTTP list detail',async t=>{
  const f=await fixture(t),custom=(await f.call('create_list',{name:'Another list'})).list;
  const tasks=[];
  tasks.push((await f.call('create_task',{title:'ברירת מחדל',notes:'שורה ראשונה\nسطر ثانٍ',
    rich_source:'Original interactive content',rich_plain_text:'Original summary'})).task);
  tasks.push((await f.call('create_task',{title:'Explicit 😀',list_id:'inbox'})).task);
  tasks.push((await f.call('create_task',{title:'Another default'})).task);
  const hidden=(await f.call('create_task',{title:'Archived Inbox task'})).task;
  f.store.writeEntity(f.owner.id,'task',hidden.id,{...hidden,archived_at:'2026-12-04T09:01:00.000Z'});
  await f.call('create_task',{title:'Outside Inbox',list_id:custom.id});
  const rich=JSON.parse(tasks[0].rich_content);rich.snapshot.values={checked:true,answer:'דוד כהן'};
  const richBytes=JSON.stringify(rich);
  f.store.writeEntity(f.owner.id,'task',tasks[0].id,{...tasks[0],rich_content:richBytes});
  assert.ok(tasks.every(task=>task.list_id==='inbox'));
  const reference=await f.readValue('list_tasks',{list_id:'inbox',limit:200});
  assert.equal(reference.totalMatching,3);
  let page=await f.readValue('get_list_detail',{id:'inbox',limit:2});
  const ids=[];
  for(let n=0;n<3;n++){
    assert.deepEqual(page.list,countedList(f,canonicalInbox));assert.equal(page.totalMatching,3);
    assert.ok(page.tasks.length<=2);
    for(const task of page.tasks){assert.equal(task.list_id,'inbox');ids.push(task.id);}
    if(page.nextOffset===null)break;
    page=await f.readValue('get_list_detail',{id:'inbox',limit:2,offset:page.nextOffset});
  }
  assert.deepEqual(ids,reference.tasks.map(task=>task.id));assert.equal(new Set(ids).size,3);
  const beyond=await f.readValue('get_list_detail',{id:'inbox',limit:2,offset:3});
  assert.deepEqual(beyond.tasks,[]);assert.equal(beyond.totalMatching,3);assert.equal(beyond.nextOffset,null);
  const exact=await f.readValue('get_task',{id:tasks[0].id});
  assert.equal(exact.task.rich_content,richBytes);
  assert.equal(exact.task.body,'שורה ראשונה\nسطر ثانٍ');
  const catalog=await f.readValue('list_lists');
  assert.deepEqual(catalog.lists.map(list=>list.id),originalListCatalog([custom,canonicalInbox]).map(list=>list.id));
  const customPage=await f.readValue('get_list_detail',{id:custom.id});
  assert.equal(customPage.tasks.length,1);assert.equal(customPage.tasks[0].title,'Outside Inbox');
});

test('persisted customized Inbox wins exactly and never appears twice or stays cached as the seed',async t=>{
  const f=await fixture(t);
  await f.read('list_lists');
  const customA=(await f.call('create_list',{name:'Custom A'})).list;
  const customB=(await f.call('create_list',{name:'Custom B'})).list;
  f.store.writeEntity(f.owner.id,'list','inbox',{...canonicalInbox,name:'תיבת קבלה خاصة 😀',
    color:'#123456',icon:'📬',description:'First line\nSecond line',ai_notes:'Stored list notes',position:8});
  const actual=f.store.entity(f.owner.id,'list','inbox');
  const persistedOrder=originalListCatalog(f.store.list(f.owner.id,'list'));
  const catalog=await f.readValue('list_lists'),page=await f.readValue('get_list_detail',{id:'inbox'});
  assert.deepEqual(catalog.lists,persistedOrder.map(list=>countedList(f,list)));assert.deepEqual(page.list,countedList(f,actual));
  assert.equal(catalog.lists.filter(row=>row.id==='inbox').length,1);
  assert.ok(catalog.lists.some(row=>row.id===customA.id));assert.ok(catalog.lists.some(row=>row.id===customB.id));
});

test('Inbox fallback and list tasks remain account isolated and unknown custom IDs keep their errors',async t=>{
  const f=await fixture(t),foreign=f.addAccount('inbox-foreign@example.invalid');
  f.store.writeEntity(foreign.id,'list','inbox',{...canonicalInbox,name:'Foreign customized Inbox'});
  const foreignList=(await f.call('create_list',{name:'Foreign custom list'},foreign)).list;
  await f.call('create_task',{title:'Foreign task'},foreign);
  const own=(await f.call('create_task',{title:'Own task'})).task;
  const ownCatalog=await f.readValue('list_lists');
  assert.deepEqual(ownCatalog.lists,[countedList(f,canonicalInbox)]);
  const ownDetail=await f.readValue('get_list_detail',{id:'inbox'});
  assert.deepEqual(ownDetail.tasks.map(row=>row.id),[own.id]);
  const other=await f.readValue('get_list_detail',{id:'inbox'},foreign);
  assert.equal(other.list.name,'Foreign customized Inbox');assert.equal(other.tasks[0].title,'Foreign task');
  for(const id of [foreignList.id,'missing-list']){
    const reply=await f.read('get_list_detail',{id});
    assert.equal(reply.isError,true);assert.equal(reply.content[0].text,'list_not_found');
  }
});

test('explicit Inbox tombstone is preserved instead of being hidden by a virtual seed',async t=>{
  const f=await fixture(t);
  f.store.writeEntity(f.owner.id,'list','inbox',{},'delete');
  const before=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    f.owner.id,'list','inbox');
  assert.equal(before.operation,'delete');
  const catalog=await f.readValue('list_lists'),detail=await f.read('get_list_detail',{id:'inbox'});
  assert.deepEqual(catalog.lists,[]);
  assert.equal(detail.isError,true);assert.equal(detail.content[0].text,'list_not_found');
  assert.deepEqual(f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    f.owner.id,'list','inbox'),before);
});

test('stored future-schema Inbox keeps original cloud read behavior and exact opaque metadata',async t=>{
  const f=await fixture(t);
  f.store.writeEntity(f.owner.id,'list','inbox',{...canonicalInbox,name:'Stored future Inbox'});
  const row=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    f.owner.id,'list','inbox');
  const payload={...JSON.parse(row.payload),future_list_state:{view:'Keep exactly'}};
  f.store.run('UPDATE entities SET payload=?,payload_schema_version=? WHERE account_id=? AND entity_type=? AND entity_id=?',
    JSON.stringify(payload),SCHEMA_VERSION+1,f.owner.id,'list','inbox');
  const original=f.store.entity(f.owner.id,'list','inbox');
  const catalog=await f.readValue('list_lists'),page=await f.readValue('get_list_detail',{id:'inbox'});
  assert.deepEqual(catalog.lists,[countedList(f,original)]);assert.deepEqual(page.list,countedList(f,original));
  assert.deepEqual(page.list.future_list_state,{view:'Keep exactly'});
  assert.equal(f.store.get('SELECT payload_schema_version FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    f.owner.id,'list','inbox').payload_schema_version,SCHEMA_VERSION+1);
});

test('original read exceptions propagate through HTTP and are never treated as missing Inbox',async t=>{
  const f=await fixture(t);
  const entity=f.store.entity,list=f.store.list;
  try{
    f.store.entity=function(account,kind,id){
      if(account===f.owner.id&&kind==='list'&&id==='inbox')throw new Error('Synthetic list read fault');
      return entity.call(this,account,kind,id);
    };
    const detail=await f.read('get_list_detail',{id:'inbox'});
    assert.equal(detail.isError,true);assert.equal(detail.content[0].text,'tool_failed');
    f.store.entity=entity;
    f.store.list=function(account,kind){
      if(account===f.owner.id&&kind==='list')throw new Error('Synthetic list catalog fault');
      return list.call(this,account,kind);
    };
    const catalog=await f.read('list_lists');
    assert.equal(catalog.isError,true);assert.equal(catalog.content[0].text,'tool_failed');
  } finally {f.store.entity=entity;f.store.list=list;}
});

test('read navigation preserves create_list positions HLC receipt counts and exact replay',async t=>{
  const f=await fixture(t);
  await f.read('list_lists');
  await f.read('get_list_detail',{id:'inbox'});
  const firstArgs={name:'First persisted list',request_id:'inbox-position-first'};
  const first=(await f.call('create_list',firstArgs)).list;
  assert.equal(first.position,0,'The virtual read baseline must not enter the stored-list write count');
  await f.read('list_lists');
  await f.read('get_list_detail',{id:'inbox'});
  const second=(await f.call('create_list',{name:'Second persisted list',request_id:'inbox-position-second'})).list;
  assert.equal(second.position,1);
  const physical=String(Date.parse('2026-12-04T09:00:00.000Z'));
  assert.equal(first.version,physical+'_0000_fffffffffffffffe');
  assert.equal(second.version,physical+'_0001_fffffffffffffffe');
  assert.equal(f.store.list(f.owner.id,'list').length,2);
  for(const table of ['changes','receipts','audit'])
    assert.equal(f.store.get('SELECT count(*) AS n FROM '+table+' WHERE account_id=?',f.owner.id).n,2);
  const before=f.snapshot();
  assert.deepEqual((await f.call('create_list',firstArgs)).list,first);
  assert.equal(f.snapshot(),before);
});
