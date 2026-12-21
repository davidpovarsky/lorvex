import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {createCloudServer} from './server.mjs';
import {richContentPatch} from './rich-content.mjs';

const day='2026-12-04',past='2026-12-03',future='2026-12-05';
const stamp='2026-12-04T12:00:00.000Z';
const idFor=n=>'20000000-0000-4000-8000-'+String(n).padStart(12,'0');
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];

// Independent SQLite reference: the original TaskReadBuckets predicates,
// TaskRepo.Read.getTodayPoolTasks WHERE/ORDER BY and generated priority column.
// This tests that query's membership/order, not compiled Swift row decoding.
function originalTodayIDs(tasks,date){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE tasks(id TEXT PRIMARY KEY,status TEXT NOT NULL,archived_at TEXT,'+
      'priority INTEGER,priority_effective INTEGER GENERATED ALWAYS AS (COALESCE(priority,4)) VIRTUAL,'+
      'planned_date TEXT,due_date TEXT,available_from TEXT)');
    const insert=db.prepare('INSERT INTO tasks(id,status,archived_at,priority,planned_date,due_date,available_from) VALUES(?,?,?,?,?,?,?)');
    for(const task of tasks)insert.run(task.id,task.status,task.archived_at??null,task.priority??null,
      task.planned_date??null,task.due_date??null,task.available_from??null);
    return db.prepare("SELECT id FROM tasks WHERE status IN ('open','in_progress') AND tasks.archived_at IS NULL "+
      "AND (tasks.due_date < :today "+
      "OR ((COALESCE(tasks.planned_date,tasks.due_date) <= :today "+
      "AND (tasks.due_date IS NULL OR tasks.due_date >= :today)) "+
      "AND (tasks.available_from IS NULL OR tasks.available_from <= :today "+
      "OR (tasks.due_date IS NOT NULL AND tasks.due_date < :today))) "+
      "OR tasks.status = 'in_progress') "+
      "ORDER BY tasks.status = 'in_progress' DESC, priority_effective ASC, due_date ASC NULLS LAST, id ASC")
      .all({today:date}).map(row=>row.id);
  }finally{db.close();}
}

// Original workspace-wide headline count; this independent SQL adds no store reads.
function originalOpenCount(rows){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE tasks(status TEXT,archived_at TEXT)');
    const insert=db.prepare('INSERT INTO tasks(status,archived_at) VALUES(?,?)');
    for(const row of rows)insert.run(row.status??null,row.archived_at??null);
    return db.prepare("SELECT COUNT(*) AS n FROM tasks WHERE status IN ('open','in_progress') AND archived_at IS NULL").get().n;
  }finally{db.close();}
}

async function fixture(t,{clock=Date.parse(stamp)}={}){
  const app=createCloudServer({dbFile:':memory:',clock:()=>clock,
    publicOrigin:'https://today.example.invalid/cloud'});
  t.after(()=>app.close());
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);
    app.server.listen(0,'127.0.0.1',()=>{app.server.off('error',reject);resolve();});
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic Today fixture password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('today-owner@example.invalid'),foreign=account('today-foreign@example.invalid');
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
    const id=idFor(n);
    return app.store.writeEntity(acting.id,'task',id,{
      id,title:'משימה محفوظة '+n,body:'Original body',status:'open',list_id:'inbox',
      priority:2,due_date:null,planned_date:null,available_from:null,archived_at:null,
      estimated_minutes:null,tags:[],defer_count:0,created_at:stamp,updated_at:stamp,
      ...patch,
    }).entity;
  };
  const today=async(acting=owner)=>{
    const before=snapshot(),answer=await call('get_today',{},acting);
    assert.deepEqual(snapshot(),before,'A Today read must not mutate any table, HLC or SQLite counter');
    assert.deepEqual(Object.keys(answer).sort(),['briefing','logicalDay','summary','tasks']);
    const openCount=originalOpenCount(before.rows.entities
      .filter(row=>row.account_id===acting.id&&row.entity_type==='task'&&row.operation==='upsert')
      .map(row=>JSON.parse(row.payload)));
    assert.equal(answer.summary,openCount===0?'All clear.':openCount===1?'1 open task.':String(openCount)+' open tasks.');
    assert.equal(answer.briefing,null,'This task-list fix does not implement daily briefing parity');
    return answer;
  };
  return {app,store:app.store,owner,foreign,call,snapshot,seed,today};
}

test('Today matches original actionable buckets, overdue precedence and availability',async t=>{
  const f=await fixture(t);
  const cases=[
    [1,{status:'in_progress'},true],
    [2,{status:'in_progress',planned_date:future,available_from:future},true],
    [3,{due_date:past,planned_date:future,available_from:future},true],
    [4,{planned_date:past},true],
    [5,{planned_date:past,due_date:future},true],
    [6,{due_date:day},true],
    [7,{planned_date:day,due_date:future},true],
    [8,{planned_date:day,available_from:day},true],
    [9,{planned_date:day,available_from:past},true],
    [10,{planned_date:day,available_from:future},false],
    [11,{due_date:day,available_from:future},false],
    [12,{planned_date:future,due_date:day},false],
    [13,{},false],
    [14,{planned_date:future},false],
    [15,{due_date:future},false],
    [16,{status:'someday',planned_date:day},false],
    [17,{status:'someday',due_date:past},false],
    [18,{status:'completed',due_date:day,completed_at:stamp},false],
    [19,{status:'cancelled',planned_date:day},false],
    [20,{status:'in_progress',archived_at:stamp},false],
    [21,{planned_date:day,archived_at:stamp},false],
    [22,{planned_date:day,due_date:past,available_from:future},true],
  ];
  const tasks=cases.map(([n,patch])=>f.seed(n,patch));
  const expected=cases.filter(([, ,included])=>included).map(([n])=>idFor(n));
  const reference=originalTodayIDs(tasks,day);
  assert.deepEqual(new Set(reference),new Set(expected),'Original SQL agrees with named semantic cases');
  const answer=await f.today();
  assert.equal(answer.logicalDay,day);
  assert.deepEqual(answer.tasks.map(task=>task.id),reference);
});

test('Today ordering uses started state, raw nullable priority, null-last due date and stable ID',async t=>{
  const f=await fixture(t);
  const tasks=[
    f.seed(30,{planned_date:day,priority:1,due_date:day}),
    f.seed(20,{planned_date:day,priority:1,due_date:day}),
    f.seed(10,{planned_date:day,priority:1,due_date:null}),
    f.seed(50,{planned_date:day,priority:3,due_date:past}),
    f.seed(60,{planned_date:day,priority:null,due_date:past}),
    f.seed(90,{status:'in_progress',priority:3}),
    f.seed(80,{status:'in_progress',priority:1}),
  ];
  const expected=[80,90,20,30,10,50,60].map(idFor);
  assert.deepEqual(originalTodayIDs(tasks,day),expected);
  assert.deepEqual((await f.today()).tasks.map(task=>task.id),expected);
  // Changing an authored field moves the cloud storage row's changed order,
  // but must not alter the original native ordering keys.
  const changed=f.store.entity(f.owner.id,'task',idFor(60));
  f.store.writeEntity(f.owner.id,'task',changed.id,{...changed,body:'A later body edit'});
  assert.deepEqual((await f.today()).tasks.map(task=>task.id),expected);
});

test('Today preserves rich summary, dependency membership and same-ID foreign isolation',async t=>{
  const f=await fixture(t);
  let task=f.seed(1,{planned_date:day,title:'עברית العربية 東京 😀',body:'Exact ordinary notes'});
  const patch=richContentPatch(task,{source:'Original task document',plain_text:'תוכן محفوظ'});
  const document=JSON.parse(patch.rich_content);
  document.snapshot.values={checked:true,answer:'שמור محفوظ'};
  task=f.store.writeEntity(f.owner.id,'task',task.id,{...task,rich_content:JSON.stringify(document)}).entity;
  const prerequisite=f.seed(2);
  const reminderId=idFor(101);
  const reminder={id:reminderId,task_id:task.id,reminder_at:stamp,created_at:stamp,updated_at:stamp};
  const reminderRich=richContentPatch(task,{source:'Original reminder document',plain_text:'תזכורת'},reminder);
  f.store.writeEntity(f.owner.id,'task_reminder',reminderId,{...reminder,...reminderRich});
  const tagId=idFor(102);
  f.store.writeEntity(f.owner.id,'tag',tagId,{id:tagId,display_name:'תג מקורי',created_at:stamp,updated_at:stamp});
  f.store.writeEntity(f.owner.id,'task_tag',task.id+':'+tagId,{task_id:task.id,tag_id:tagId,created_at:stamp});
  f.store.writeEntity(f.owner.id,'task_dependency',task.id+':'+prerequisite.id,
    {task_id:task.id,depends_on_task_id:prerequisite.id,created_at:stamp});
  f.seed(1,{planned_date:day,title:'Foreign task stays foreign'},f.foreign);
  const before=f.snapshot(),answer=await f.today();
  assert.deepEqual(answer.tasks.map(row=>row.id),[task.id]);
  const result=answer.tasks[0];
  assert.equal(result.title,task.title);assert.equal(result.notes,'Exact ordinary notes');
  assert.equal(result.has_rich_content,true);assert.equal('rich_content' in result,false);
  assert.deepEqual(result.tags,['תג מקורי']);
  assert.deepEqual(result.depends_on,[prerequisite.id],'Blocked tasks remain in the native Today pool');
  assert.equal(result.reminders.length,1);assert.equal(result.reminders[0].id,reminderId);
  assert.equal(result.reminders[0].has_rich_content,true);
  assert.equal('rich_content' in result.reminders[0],false);
  assert.equal((await f.today(f.foreign)).tasks[0].title,'Foreign task stays foreign');
  assert.deepEqual(f.snapshot(),before,'Rich component bytes and foreign rows remain exact');
});

test('Today keeps the canonical timezone preference across the UTC day boundary',async t=>{
  const f=await fixture(t,{clock:Date.parse('2026-12-04T23:30:00.000Z')});
  f.store.run('UPDATE accounts SET timezone=? WHERE id=?','Pacific/Kiritimati',f.owner.id);
  const first=f.seed(1,{planned_date:day}),second=f.seed(2,{planned_date:future});
  f.store.writeEntity(f.owner.id,'preference','timezone',{key:'timezone',value:'Pacific/Honolulu',updated_at:stamp});
  let answer=await f.today();
  assert.equal(answer.logicalDay,day);assert.deepEqual(answer.tasks.map(row=>row.id),[first.id]);
  f.store.writeEntity(f.owner.id,'preference','timezone',{key:'timezone',value:'Pacific/Kiritimati',updated_at:stamp});
  answer=await f.today();
  assert.equal(answer.logicalDay,future);
  assert.deepEqual(answer.tasks.map(row=>row.id),originalTodayIDs([first,second],future));
});

test('Today remains uncapped above 500 tasks and performs a constant number of collection reads',async t=>{
  const f=await fixture(t);
  const tasks=[];
  for(let n=1;n<=501;n++)tasks.push(f.seed(n,{planned_date:day,priority:1+(n%3)}));
  const list=f.store.list;
  let reads=0;
  f.store.list=function(...args){reads++;return list.apply(this,args);};
  let answer;
  try{answer=await f.today();}finally{f.store.list=list;}
  assert.equal(answer.tasks.length,501);
  assert.equal(new Set(answer.tasks.map(row=>row.id)).size,501);
  assert.deepEqual(answer.tasks.map(row=>row.id),originalTodayIDs(tasks,day));
  assert.ok(reads<=5,'Today must retain batched task/relationship reads rather than query per task');
});

test('An empty Today preserves the existing public wire shape and performs no writes',async t=>{
  const f=await fixture(t);
  assert.deepEqual(await f.today(),{
    summary:'All clear.',briefing:null,logicalDay:day,tasks:[],
  });
});
