import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {richContentPatch} from './rich-content.mjs';
import {originalReadRows,originalListCounts} from './read-contract-sql-fixture.mjs';

const stamp='2026-12-04T12:00:00.000Z';
const idFor=n=>'40000000-0000-4000-8000-'+String(n).padStart(12,'0');
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const canonicalInbox={id:'inbox',name:'Inbox',color:null,icon:'📥',description:null,ai_notes:null,
  version:'0000000000000_0000_0000000000000000',created_at:'1970-01-01T00:00:00.000Z',
  updated_at:'1970-01-01T00:00:00.000Z',archived_at:null,position:0};

async function fixture(t){
  let clock=Date.parse(stamp),rpcId=0;
  const app=createCloudServer({dbFile:':memory:',clock:()=>clock,
    publicOrigin:'https://list-detail.example.invalid/cloud'});
  t.after(()=>app.close());
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);
    app.server.listen(0,'127.0.0.1',()=>{app.server.off('error',reject);resolve();});
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic list detail account password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('detail-owner@example.invalid'),foreign=account('detail-foreign@example.invalid');
  const advance=()=>{clock+=1000;};
  const rpc=async(name,args={},acting=owner)=>{
    const id=++rpcId,response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
      body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const body=await response.json();assert.equal(body.id,id);assert.equal(body.error,undefined);
    return body.result;
  };
  const call=async(name,args={},acting=owner)=>{
    const result=await rpc(name,args,acting);
    assert.equal(result.isError,false,JSON.stringify(result));
    return JSON.parse(result.content[0].text);
  };
  const snapshot=()=>({
    rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n
  });
  const readRaw=async(args,acting=owner)=>{
    const before=snapshot(),answer=await rpc('get_list_detail',args,acting);
    assert.deepEqual(snapshot(),before,'Reading detail must preserve every table, receipt, audit, HLC and SQLite counter');
    return answer;
  };
  const read=async(args,acting=owner)=>{
    const result=await readRaw(args,acting);
    assert.equal(result.isError,false,JSON.stringify(result));
    const answer=JSON.parse(result.content[0].text),offset=args.offset??0,limit=args.limit??100;
    assert.deepEqual(Object.keys(answer).sort(),['list','nextOffset','tasks','totalMatching','truncated']);
    assert.equal(answer.truncated,answer.totalMatching>offset+limit);
    assert.equal(answer.nextOffset,answer.truncated?offset+limit:null);
    assert.equal(answer.tasks.length,Math.min(limit,Math.max(0,answer.totalMatching-offset)));
    return answer;
  };
  const list=(n,patch={},acting=owner)=>{
    advance();const id=idFor(n);
    return app.store.writeEntity(acting.id,'list',id,{id,name:'רשימה محفوظة '+n,
      description:null,ai_notes:null,color:'#123456',icon:'📋',position:1,
      created_at:stamp,updated_at:stamp,archived_at:null,...patch}).entity;
  };
  const seed=(n,patch={},acting=owner)=>{
    advance();const id=idFor(n);
    return app.store.writeEntity(acting.id,'task',id,{id,title:'משימה '+n,body:'Authored body',
      status:'open',list_id:'inbox',priority:2,due_date:null,planned_date:null,available_from:null,
      archived_at:null,estimated_minutes:null,tags:[],defer_count:0,created_at:stamp,updated_at:stamp,
      ...patch}).entity;
  };
  return {app,store:app.store,owner,foreign,call,read,readRaw,snapshot,list,seed,advance};
}
const expectedIDs=(rows,listId)=>originalReadRows(rows,{kind:'listDetail',listId}).map(row=>row.id);
const ids=page=>page.tasks.map(row=>row.id);
const countedList=(f,list,account=f.owner)=>({...list,
  ...originalListCounts(f.store.list(account.id,'task'),list.id)});

test('list detail uses only the original open and started working set without imposing Today availability',async t=>{
  const f=await fixture(t),list=f.list(900),other=f.list(901);
  const rows=[
    f.seed(1,{list_id:list.id,status:'open',priority:2}),
    f.seed(2,{list_id:list.id,status:'in_progress',priority:1}),
    f.seed(3,{list_id:list.id,status:'open',priority:3,available_from:'2026-12-20'}),
    f.seed(4,{list_id:list.id,status:'completed',completed_at:stamp}),
    f.seed(5,{list_id:list.id,status:'cancelled',completed_at:stamp}),
    f.seed(6,{list_id:list.id,status:'someday'}),
    f.seed(7,{list_id:list.id,status:'open',archived_at:stamp}),
    f.seed(8,{list_id:other.id,status:'open',priority:1}),
  ];
  const expected=[2,1,3].map(idFor);
  assert.deepEqual(expectedIDs(rows,list.id),expected);
  const page=await f.read({id:list.id});
  assert.deepEqual(page.list,countedList(f,f.store.entity(f.owner.id,'list',list.id)));
  assert.deepEqual(ids(page),expected);assert.equal(page.totalMatching,3);
  assert.equal(page.tasks[2].available_from,'2026-12-20');
});

test('list detail applies priorityDue null-last order before pagination and body-only edits keep page boundaries',async t=>{
  const f=await fixture(t),list=f.list(900);
  const rows=[
    f.seed(30,{list_id:list.id,priority:1,due_date:'2026-12-04'}),
    f.seed(20,{list_id:list.id,priority:1,due_date:'2026-12-04'}),
    f.seed(10,{list_id:list.id,priority:1,due_date:null}),
    f.seed(40,{list_id:list.id,priority:2,due_date:'2026-12-03'}),
    f.seed(50,{list_id:list.id,priority:3,due_date:'2026-12-02'}),
    f.seed(60,{list_id:list.id,priority:null,due_date:'2026-12-01'}),
    f.seed(70,{list_id:list.id,priority:null,due_date:null}),
    f.seed(80,{list_id:list.id,priority:3,due_date:'2026-12-02',status:'in_progress'}),
  ];
  const expected=[20,30,10,40,50,80,60,70].map(idFor);
  assert.deepEqual(expectedIDs(rows,list.id),expected);
  const first=await f.read({id:list.id,limit:2});assert.deepEqual(ids(first),expected.slice(0,2));
  f.advance();await f.call('update_task',{id:idFor(70),notes:'Body edit בלבד',request_id:'detail-body-edit'});
  const unchanged=await f.read({id:list.id,limit:2});
  assert.deepEqual(ids(unchanged),ids(first));
  const all=[];
  for(let offset=0;offset<8;offset+=2)all.push(...(await f.read({id:list.id,limit:2,offset})).tasks);
  assert.deepEqual(all.map(row=>row.id),expected);assert.equal(new Set(all.map(row=>row.id)).size,8);
  assert.equal(all.find(row=>row.id===idFor(60)).priority,2,'Public display fallback remains unchanged');
  const end=await f.read({id:list.id,limit:2,offset:8});
  assert.deepEqual(end.tasks,[]);assert.equal(end.totalMatching,8);
});

test('list detail preserves exact rich state, relationships, metadata and same-ID foreign isolation with bounded reads',async t=>{
  const f=await fixture(t),list=f.list(900,{description:'שורה ראשונה\nسطر ثانٍ',ai_notes:'Original list note'});
  f.list(900,{name:'FOREIGN list'},f.foreign);
  let task=f.seed(1,{list_id:list.id,priority:3,title:'עברית العربية 東京 😀',body:'Exact authored note'});
  const prerequisite=f.seed(2,{list_id:list.id,priority:1});
  const document=JSON.parse(richContentPatch(task,{source:'Original document',plain_text:'שמור'}).rich_content);
  document.snapshot.values={checked:true,answer:'תוכן محفوظ'};
  task=f.store.writeEntity(f.owner.id,'task',task.id,{...task,rich_content:JSON.stringify(document)}).entity;
  const reminderId=idFor(101),reminder={id:reminderId,task_id:task.id,reminder_at:stamp,created_at:stamp,updated_at:stamp};
  f.store.writeEntity(f.owner.id,'task_reminder',reminderId,{...reminder,
    ...richContentPatch(task,{source:'Reminder original',plain_text:'תזכורת'},reminder)});
  const tagId=idFor(102);
  f.store.writeEntity(f.owner.id,'tag',tagId,{id:tagId,display_name:'תג מקורי',created_at:stamp,updated_at:stamp});
  f.store.writeEntity(f.owner.id,'task_tag',task.id+':'+tagId,{task_id:task.id,tag_id:tagId,created_at:stamp});
  f.store.writeEntity(f.owner.id,'task_dependency',task.id+':'+prerequisite.id,
    {task_id:task.id,depends_on_task_id:prerequisite.id,created_at:stamp});
  f.seed(1,{list_id:list.id,priority:1,title:'FOREIGN task'},f.foreign);
  const before=f.snapshot(),original=f.store.list,counts=new Map();
  f.store.list=function(account,kind){counts.set(kind,(counts.get(kind)??0)+1);return original.call(this,account,kind);};
  let page;try{page=await f.read({id:list.id,limit:1,offset:1});}finally{f.store.list=original;}
  assert.deepEqual(ids(page),[task.id]);assert.deepEqual(page.list,countedList(f,f.store.entity(f.owner.id,'list',list.id)));
  for(const kind of ['task','task_tag','tag','task_dependency','task_reminder'])assert.ok((counts.get(kind)??0)<=1,kind);
  const row=page.tasks[0];assert.equal(row.title,task.title);assert.equal(row.notes,'Exact authored note');
  assert.equal(row.has_rich_content,true);assert.equal('rich_content' in row,false);
  assert.deepEqual(row.tags,['תג מקורי']);assert.deepEqual(row.depends_on,[prerequisite.id]);
  assert.equal(row.reminders.length,1);assert.equal(row.reminders[0].id,reminderId);
  assert.equal(row.reminders[0].has_rich_content,true);assert.equal('rich_content' in row.reminders[0],false);
  const foreign=await f.read({id:list.id},f.foreign);
  assert.equal(foreign.list.name,'FOREIGN list');assert.equal(foreign.tasks[0].title,'FOREIGN task');
  const raw=await f.call('get_task',{id:task.id});assert.equal(raw.task.rich_content,JSON.stringify(document));
  assert.deepEqual(f.snapshot(),before);
});

test('list detail keeps absent and stored Inbox metadata, default task routing and tombstone refusal unchanged',async t=>{
  const f=await fixture(t),empty=await f.read({id:'inbox'});
  assert.deepEqual(empty.list,countedList(f,canonicalInbox));assert.deepEqual(empty.tasks,[]);
  assert.equal(f.store.entity(f.owner.id,'list','inbox'),null);
  const first=(await f.call('create_task',{title:'Default Inbox'})).task;
  const second=(await f.call('create_task',{title:'Explicit Inbox',list_id:'inbox'})).task;
  const detail=await f.read({id:'inbox'});
  assert.deepEqual(ids(detail),expectedIDs([first,second],'inbox'));assert.deepEqual(detail.list,countedList(f,canonicalInbox));
  f.store.writeEntity(f.owner.id,'list','inbox',{...canonicalInbox,name:'תיבת קבלה خاصة',position:7});
  const stored=f.store.entity(f.owner.id,'list','inbox');
  assert.deepEqual((await f.read({id:'inbox'})).list,countedList(f,stored));
  assert.deepEqual((await f.read({id:'inbox'},f.foreign)).list,countedList(f,canonicalInbox,f.foreign));
  f.store.writeEntity(f.owner.id,'list','inbox',{},'delete');
  const refused=await f.readRaw({id:'inbox'});
  assert.equal(refused.isError,true);assert.equal(refused.content[0].text,'list_not_found');
});

test('archived-list lookup, missing and foreign errors, schema bounds and empty pages retain their existing behavior',async t=>{
  const f=await fixture(t),list=f.list(900,{archived_at:stamp}),foreign=f.list(901,{},f.foreign);
  const task=f.seed(1,{list_id:list.id,status:'in_progress'});
  f.seed(2,{list_id:list.id,status:'completed',completed_at:stamp});
  const page=await f.read({id:list.id});
  assert.deepEqual(page.list,countedList(f,f.store.entity(f.owner.id,'list',list.id)));assert.deepEqual(ids(page),[task.id]);
  const empty=f.list(902);
  assert.deepEqual((await f.read({id:empty.id,offset:50000,limit:200})).tasks,[]);
  for(const args of [{id:'missing-list'},{id:foreign.id}]){
    const r=await f.readRaw(args);assert.equal(r.isError,true);assert.equal(r.content[0].text,'list_not_found');
  }
  for(const [args,error] of [[{id:list.id,limit:0},'invalid_argument_limit'],
    [{id:list.id,limit:201},'invalid_argument_limit'],[{id:list.id,offset:-1},'invalid_argument_offset'],
    [{id:'missing-list',offset:0.5},'invalid_argument_offset']]){
    const r=await f.readRaw(args);assert.equal(r.isError,true);assert.equal(r.content[0].text,error);
  }
});

test('list detail retains all matching work across the existing 200-row page bound',async t=>{
  const f=await fixture(t),list=f.list(900),rows=[];
  for(let n=1;n<=201;n++)rows.push(f.seed(n,{list_id:list.id,priority:n%3+1}));
  f.seed(250,{list_id:list.id,status:'someday'});
  const expected=expectedIDs(rows,list.id),first=await f.read({id:list.id,limit:200});
  assert.equal(first.totalMatching,201);assert.equal(first.nextOffset,200);
  const last=await f.read({id:list.id,limit:200,offset:first.nextOffset});
  assert.equal(last.totalMatching,201);assert.equal(last.tasks.length,1);assert.equal(last.nextOffset,null);
  const combined=[...ids(first),...ids(last)];
  assert.deepEqual(combined,expected);assert.equal(new Set(combined).size,201);
});
