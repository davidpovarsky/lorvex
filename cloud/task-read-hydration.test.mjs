import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {hydrateCloudTask} from './task-result.mjs';
import {taskRichSummary,richContentPlainText} from './rich-content.mjs';
import {seedReadAccount,readNow,readID} from './read-hydration-fixtures.mjs';
import {originalReadRows,originalListCounts} from './read-contract-sql-fixture.mjs';

async function fixture(t,{count=24}={}){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://read.example.invalid/cloud',
    clock:()=>Date.parse(readNow)});
  t.after(()=>app.close());
  const owner=app.store.createAccount('reader@example.invalid','Synthetic reader account password');
  const other=app.store.createAccount('other-reader@example.invalid','Synthetic other reader password');
  app.store.run('UPDATE accounts SET timezone=?','UTC');
  const data=seedReadAccount(app.store,owner.id,count,{diverse:true,label:'Owner'});
  const foreign=seedReadAccount(app.store,other.id,count,{diverse:true,label:'FOREIGN'});
  const tokens=new Map([owner,other].map(a=>[a.id,app.store.issueToken(a.id).access_token]));
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  let rpcID=0;
  const call=async(name,args={},accountId=owner.id)=>{
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+tokens.get(accountId)},
      body:JSON.stringify({jsonrpc:'2.0',id:++rpcID,method:'tools/call',params:{name,arguments:args}})
    });
    assert.equal(response.status,200);const rpc=await response.json();
    assert.equal(rpc.error,undefined);assert.equal(rpc.result.isError,false,JSON.stringify(rpc.result));
    return JSON.parse(rpc.result.content[0].text);
  };
  const snapshot=()=>JSON.stringify({
    entities:app.store.all('SELECT * FROM entities ORDER BY account_id,entity_type,entity_id'),
    changes:app.store.all('SELECT * FROM changes ORDER BY seq'),
    receipts:app.store.all('SELECT * FROM receipts ORDER BY account_id,request_id'),
    audit:app.store.all('SELECT * FROM audit ORDER BY seq')
  });
  return {store:app.store,owner:owner.id,other:other.id,data,foreign,call,snapshot};
}

const publicTask=t=>({...t,notes:t.body??t.notes??null,priority:t.priority??2,
  dueDate:t.due_date??null,plannedDate:t.planned_date??null});
const originalRows=(f,account=f.owner)=>f.store.list(account,'task').filter(t=>!t.archived_at)
  .map(t=>hydrateCloudTask(f.store,account,t));
const page=(rows,{limit=100,offset=0}={})=>({
  tasks:rows.slice(offset,offset+limit).map(t=>taskRichSummary(publicTask(t))),
  totalMatching:rows.length,truncated:rows.length>offset+limit,
  nextOffset:rows.length>offset+limit?offset+limit:null
});
const relatedKinds=['task_tag','tag','task_dependency','task_reminder'];

for(const tool of ['list_tasks','search_tasks','get_list_detail','get_today']){
  test(tool+' scans each account relationship collection at most once per public read',async t=>{
    const f=await fixture(t),counts=new Map(),original=f.store.list.bind(f.store);
    f.store.list=(account,kind)=>{counts.set(kind,(counts.get(kind)??0)+1);return original(account,kind);};
    const args=tool==='search_tasks'?{query:'notes'}:tool==='get_list_detail'?{id:f.data.listId}:{};
    await f.call(tool,args);
    for(const kind of relatedKinds)assert.ok((counts.get(kind)??0)<=1,
      kind+' was scanned '+counts.get(kind)+' times for a single public read');
  });
}

test('bulk public reads exactly match the preserved single-task hydration oracle, including ordering and rich summaries',async t=>{
  const f=await fixture(t),rows=originalRows(f),before=f.snapshot();
  assert.deepEqual(await f.call('list_tasks',{limit:5,offset:4}),page(originalReadRows(rows),{limit:5,offset:4}));
  const filtered=rows.filter(r=>!['completed','cancelled','someday'].includes(r.status))
    .filter(r=>r.list_id===f.data.listId&&r.priority===2);
  assert.deepEqual(await f.call('list_tasks',{status:'actionable',list_id:f.data.listId,priority:2,limit:2}),
    page(originalReadRows(filtered),{limit:2}));
  const listRows=originalReadRows(rows,{kind:'listDetail',listId:f.data.listId}),list=f.store.entity(f.owner,'list',f.data.listId);
  assert.deepEqual(await f.call('get_list_detail',{id:f.data.listId,limit:3,offset:2}),
    {list:{...list,...originalListCounts(rows,list.id)},...page(listRows,{limit:3,offset:2})});
  const needle=rows.filter(r=>r.reminders.some(reminder=>richContentPlainText(reminder.rich_content).includes('reminder-needle')));
  assert.deepEqual(await f.call('search_tasks',{query:'reminder-needle',limit:2,offset:1}),
    page(needle,{limit:2,offset:1}));
  const today=originalReadRows(rows,{kind:'todayPool',today:'2026-12-04'});
  const openCount=rows.filter(r=>r.status==='open'||r.status==='in_progress').length;
  assert.deepEqual(await f.call('get_today'),{summary:openCount===0?'All clear.':openCount===1?'1 open task.':String(openCount)+' open tasks.',
    briefing:null,logicalDay:'2026-12-04',tasks:today.map(r=>taskRichSummary(publicTask(r)))});
  assert.equal(f.snapshot(),before);
  // Raw documents/component state remain exact and the single-task API remains unchanged.
  const task=f.store.entity(f.owner,'task',readID(1,12));
  const exact=hydrateCloudTask(f.store,f.owner,task);
  assert.deepEqual((await f.call('get_task',{id:task.id})).task,publicTask(exact));
  assert.equal((await f.call('get_task',{id:task.id})).task.rich_content,task.rich_content);
});

test('invocation-local hydration isolates identical IDs across accounts and sees later relation changes',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const own=await f.call('list_tasks'),foreign=await f.call('list_tasks',{},f.other);
  assert.deepEqual(own,page(originalReadRows(originalRows(f))));
  assert.deepEqual(foreign,page(originalReadRows(originalRows(f,f.other))));
  assert.ok(!JSON.stringify(own).includes('FOREIGN'));
  assert.ok(JSON.stringify(foreign).includes('FOREIGN'));
  assert.equal(f.snapshot(),before);
  const reminder=f.store.entity(f.owner,'task_reminder',readID(4,12));
  const document=JSON.parse(reminder.rich_content);document.snapshot.values.answer='ערך חדש';
  f.store.writeEntity(f.owner,'task_reminder',reminder.id,{...reminder,rich_content:JSON.stringify(document)});
  const tag=f.store.entity(f.owner,'tag',readID(3,10));
  f.store.writeEntity(f.owner,'tag',tag.id,{...tag,display_name:'Changed tag'});
  const after=f.snapshot();
  assert.deepEqual(await f.call('list_tasks'),page(originalReadRows(originalRows(f))));
  const task=(await f.call('get_task',{id:readID(1,12)})).task;
  assert.equal(task.reminders.find(r=>r.id===reminder.id).rich_content,JSON.stringify(document));
  assert.ok(task.tags.includes('Changed tag'));
  assert.deepEqual(await f.call('list_tasks',{},f.other),foreign);
  assert.equal(f.snapshot(),after);
});

test('empty task accounts do not scan relationship collections and pagination beyond the end stays exact',async t=>{
  const f=await fixture(t,{count:0}),counts=new Map(),original=f.store.list.bind(f.store);
  f.store.list=(account,kind)=>{counts.set(kind,(counts.get(kind)??0)+1);return original(account,kind);};
  assert.deepEqual(await f.call('list_tasks',{offset:10}),page([],{offset:10}));
  for(const kind of relatedKinds)assert.equal(counts.get(kind)??0,0);
});
