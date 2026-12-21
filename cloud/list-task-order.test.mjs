import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {createCloudServer} from './server.mjs';
import {richContentPatch} from './rich-content.mjs';

const stamp='2026-12-04T12:00:00.000Z';
const idFor=n=>'30000000-0000-4000-8000-'+String(n).padStart(12,'0');
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];

// Original Hanlin list_tasks -> CoreService.listTasks -> ListTasksQuery defaults
// priorityDue/asc. Execute the original SQL order independently of JS sorting.
// This is a SQL ordering reference, not a compiled Swift row-decoding claim.
function originalListIDs(tasks){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE tasks(id TEXT PRIMARY KEY,priority INTEGER,due_date TEXT,archived_at TEXT,'+
      'priority_effective INTEGER GENERATED ALWAYS AS (COALESCE(priority,4)) VIRTUAL)');
    const insert=db.prepare('INSERT INTO tasks(id,priority,due_date,archived_at) VALUES(?,?,?,?)');
    for(const task of tasks)insert.run(task.id,task.priority??null,task.due_date??null,task.archived_at??null);
    return db.prepare('SELECT id FROM tasks WHERE tasks.archived_at IS NULL '+
      'ORDER BY NULLIF(priority_effective, 4) ASC NULLS LAST, due_date ASC NULLS LAST, id ASC')
      .all().map(row=>row.id);
  }finally{db.close();}
}

async function fixture(t){
  let clock=Date.parse(stamp);
  const app=createCloudServer({dbFile:':memory:',clock:()=>clock,
    publicOrigin:'https://list-order.example.invalid/cloud'});
  t.after(()=>app.close());
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);
    app.server.listen(0,'127.0.0.1',()=>{app.server.off('error',reject);resolve();});
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic list ordering password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('list-order-owner@example.invalid');
  const foreign=account('list-order-foreign@example.invalid');
  const advance=()=>{clock+=1000;};
  let rpcId=0;
  const call=async(name,args={},acting=owner)=>{
    const id=++rpcId;
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
      body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const body=await response.json();
    assert.equal(body.id,id);assert.equal(body.error,undefined);
    assert.equal(body.result.isError,false,JSON.stringify(body.result));
    return JSON.parse(body.result.content[0].text);
  };
  const snapshot=()=>({
    rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n,
  });
  const seed=(n,patch={},acting=owner)=>{
    advance();
    const id=idFor(n);
    return app.store.writeEntity(acting.id,'task',id,{
      id,title:'משימה محفوظة '+n,body:'Original body',status:'open',list_id:'inbox',
      priority:2,due_date:null,planned_date:null,available_from:null,archived_at:null,
      estimated_minutes:null,tags:[],defer_count:0,created_at:stamp,updated_at:stamp,...patch,
    }).entity;
  };
  const read=async(name,args={},acting=owner)=>{
    const before=snapshot(),answer=await call(name,args,acting);
    assert.deepEqual(snapshot(),before,'A read must not change any table, receipt, audit, HLC or SQLite counter');
    assert.deepEqual(Object.keys(answer).sort(),['nextOffset','tasks','totalMatching','truncated']);
    const offset=args.offset??0,limit=args.limit??100;
    assert.equal(answer.truncated,answer.totalMatching>offset+limit);
    assert.equal(answer.nextOffset,answer.truncated?offset+limit:null);
    assert.equal(answer.tasks.length,Math.min(limit,Math.max(0,answer.totalMatching-offset)));
    return answer;
  };
  return {app,store:app.store,owner,foreign,call,read,snapshot,seed,advance};
}

test('list_tasks uses native priorityDue, null-last due dates and ID order before pagination',async t=>{
  const f=await fixture(t);
  const tasks=[
    f.seed(30,{priority:1,due_date:'2026-12-04'}),
    f.seed(20,{priority:1,due_date:'2026-12-04'}),
    f.seed(10,{priority:1,due_date:null}),
    f.seed(40,{priority:2,due_date:'2026-12-03'}),
    f.seed(50,{priority:3,due_date:'2026-12-02'}),
    f.seed(60,{priority:null,due_date:'2026-12-01'}),
    f.seed(70,{priority:null,due_date:null}),
    f.seed(80,{status:'in_progress',priority:3,due_date:'2026-12-02'}),
  ];
  const expected=[20,30,10,40,50,80,60,70].map(idFor);
  assert.deepEqual(originalListIDs(tasks),expected);
  const answer=await f.read('list_tasks');
  assert.deepEqual(answer.tasks.map(row=>row.id),expected);
  // Preserve the public formatter's existing default, while sorting raw NULL last.
  assert.equal(answer.tasks.find(row=>row.id===idFor(60)).priority,2);
  assert.equal(answer.totalMatching,8);
  const page=await f.read('list_tasks',{limit:2,offset:2});
  assert.deepEqual(page.tasks.map(row=>row.id),expected.slice(2,4));
});

test('body-only HTTP edits keep offset pages stable while a priority edit changes the native order',async t=>{
  const f=await fixture(t);
  const tasks=[f.seed(1,{priority:1}),f.seed(2,{priority:2}),f.seed(3,{priority:3}),f.seed(4,{priority:null})];
  const expected=originalListIDs(tasks);
  const before=await f.read('list_tasks',{limit:2});
  f.advance();
  await f.call('update_task',{id:idFor(2),notes:'Edited body בלבד محفوظ',request_id:'list-body-edit'});
  const after=await f.read('list_tasks',{limit:2});
  t.diagnostic(JSON.stringify({before:before.tasks.map(row=>row.id),after:after.tasks.map(row=>row.id)}));
  assert.deepEqual(after.tasks.map(row=>row.id),before.tasks.map(row=>row.id),
    'Changing only body must not move priority/due/ID page boundaries');
  const rest=await f.read('list_tasks',{limit:2,offset:2});
  assert.deepEqual([...after.tasks,...rest.tasks].map(row=>row.id),expected);
  assert.equal(new Set([...after.tasks,...rest.tasks].map(row=>row.id)).size,4);
  const empty=await f.read('list_tasks',{limit:2,offset:4});
  assert.deepEqual(empty.tasks,[]);
  f.advance();
  await f.call('update_task',{id:idFor(4),priority:1,request_id:'list-priority-edit'});
  const current=f.store.list(f.owner.id,'task');
  assert.deepEqual((await f.read('list_tasks')).tasks.map(row=>row.id),originalListIDs(current));
});

test('list_tasks preserves existing filters, totalMatching and constant relationship reads',async t=>{
  const f=await fixture(t),listId=idFor(900);
  f.store.writeEntity(f.owner.id,'list',listId,{id:listId,name:'Original list',description:null,position:1,
    created_at:stamp,updated_at:stamp,archived_at:null});
  const tasks=[
    f.seed(1,{priority:1,list_id:listId,title:'Needle first'}),
    f.seed(2,{priority:3,list_id:listId,title:'Needle started',status:'in_progress'}),
    f.seed(3,{priority:2,list_id:listId,title:'Needle completed',status:'completed',completed_at:stamp}),
    f.seed(4,{priority:null,list_id:listId,title:'Needle someday',status:'someday'}),
    f.seed(5,{priority:1,title:'Needle other list'}),
    f.seed(6,{priority:1,list_id:listId,title:'Needle archived',archived_at:stamp}),
    f.seed(7,{priority:2,list_id:listId,title:'Different title',available_from:'2026-12-10'}),
  ];
  const cases=[
    [{list_id:listId},[1,2,3,4,7]],
    [{list_id:listId,status:'open'},[1,7]],
    [{list_id:listId,status:'actionable'},[1,2,7]],
    [{list_id:listId,status:'completed'},[3]],
    [{list_id:listId,status:'someday'},[4]],
    [{list_id:listId,priority:1},[1]],
    [{list_id:listId,text:'needle'},[1,2,3,4]],
  ];
  const list=f.store.list;
  for(const [args,numbers] of cases){
    let reads=0;
    f.store.list=function(...values){reads++;return list.apply(this,values);};
    let answer;
    try{answer=await f.read('list_tasks',args);}finally{f.store.list=list;}
    const selected=tasks.filter(row=>numbers.map(idFor).includes(row.id));
    assert.deepEqual(answer.tasks.map(row=>row.id),originalListIDs(selected),JSON.stringify(args));
    assert.equal(answer.totalMatching,numbers.length);
    assert.ok(reads<=5,'Read sorting must retain batched task/relationship hydration');
  }
});

test('list_tasks keeps rich/component bytes, hydrated relationships and same-ID account isolation',async t=>{
  const f=await fixture(t);
  let task=f.seed(1,{priority:3,title:'עברית العربية 東京 😀',body:'Exact authored note'});
  const prerequisite=f.seed(2,{priority:1});
  const patch=richContentPatch(task,{source:'Original task document',plain_text:'תוכן محفوظ'});
  const document=JSON.parse(patch.rich_content);
  document.snapshot.values={checked:true,answer:'שמור محفوظ'};
  f.advance();
  task=f.store.writeEntity(f.owner.id,'task',task.id,{...task,rich_content:JSON.stringify(document)}).entity;
  const reminderId=idFor(101),reminder={id:reminderId,task_id:task.id,reminder_at:stamp,created_at:stamp,updated_at:stamp};
  f.store.writeEntity(f.owner.id,'task_reminder',reminderId,{...reminder,
    ...richContentPatch(task,{source:'Original reminder document',plain_text:'תזכורת'},reminder)});
  const tagId=idFor(102);
  f.store.writeEntity(f.owner.id,'tag',tagId,{id:tagId,display_name:'תג מקורי',created_at:stamp,updated_at:stamp});
  f.store.writeEntity(f.owner.id,'task_tag',task.id+':'+tagId,{task_id:task.id,tag_id:tagId,created_at:stamp});
  f.store.writeEntity(f.owner.id,'task_dependency',task.id+':'+prerequisite.id,
    {task_id:task.id,depends_on_task_id:prerequisite.id,created_at:stamp});
  f.seed(1,{priority:1,title:'Foreign task'},f.foreign);
  const before=f.snapshot(),answer=await f.read('list_tasks',{limit:1,offset:1});
  assert.deepEqual(answer.tasks.map(row=>row.id),[task.id]);
  const row=answer.tasks[0];
  assert.equal(row.title,task.title);assert.equal(row.notes,'Exact authored note');
  assert.equal(row.has_rich_content,true);assert.equal('rich_content' in row,false);
  assert.deepEqual(row.tags,['תג מקורי']);assert.deepEqual(row.depends_on,[prerequisite.id]);
  assert.equal(row.reminders.length,1);assert.equal(row.reminders[0].id,reminderId);
  assert.equal(row.reminders[0].has_rich_content,true);
  assert.equal('rich_content' in row.reminders[0],false);
  assert.equal((await f.read('list_tasks',{},f.foreign)).tasks[0].title,'Foreign task');
  assert.deepEqual(f.snapshot(),before,'Authored rich state and foreign rows must remain exact');
});

test('search_tasks retains its existing changed-order behavior and is outside list ordering repair',async t=>{
  const f=await fixture(t);
  f.seed(1,{title:'Needle older',priority:1});
  f.seed(2,{title:'Needle newer',priority:3});
  f.seed(3,{title:'Unrelated title',priority:2});
  const answer=await f.read('search_tasks',{query:'needle',limit:1});
  assert.deepEqual(answer.tasks.map(row=>row.id),[idFor(2)]);
  assert.equal(answer.totalMatching,2);
  const second=await f.read('search_tasks',{query:'needle',limit:1,offset:1});
  assert.deepEqual(second.tasks.map(row=>row.id),[idFor(1)]);
});
