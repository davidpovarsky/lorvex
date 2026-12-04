import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {createCloudServer} from './server.mjs';
import {richContentPatch,taskRichSummary} from './rich-content.mjs';
import {hydrateCloudTask} from './task-result.mjs';
import {originalReadRows} from './read-contract-sql-fixture.mjs';

const day='2026-12-04',past='2026-12-03',future='2026-12-05';
const stamp='2026-12-04T12:00:00.000Z';
const idFor=n=>'50000000-0000-4000-8000-'+String(n).padStart(12,'0');
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];

// Original TaskRepo.Read.countActionableTasks, executed independently in SQLite.
// This is a query-contract reference for ordinary canonical rows, not Swift decoding.
function originalOpenCount(rows){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE tasks(status TEXT,archived_at TEXT)');
    const insert=db.prepare('INSERT INTO tasks(status,archived_at) VALUES(?,?)');
    for(const row of rows)insert.run(row.status??null,row.archived_at??null);
    return db.prepare("SELECT COUNT(*) AS n FROM tasks WHERE status IN ('open','in_progress') AND archived_at IS NULL").get().n;
  }finally{db.close();}
}
const headline=count=>count===0?'All clear.':count===1?'1 open task.':String(count)+' open tasks.';
const publicTask=t=>({...t,notes:t.body??t.notes??null,priority:t.priority??2,
  dueDate:t.due_date??null,plannedDate:t.planned_date??null});

async function fixture(t,{clock=Date.parse(stamp)}={}){
  const app=createCloudServer({dbFile:':memory:',clock:()=>clock,
    publicOrigin:'https://headline.example.invalid/cloud'});
  t.after(()=>app.close());
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);
    app.server.listen(0,'127.0.0.1',()=>{app.server.off('error',reject);resolve();});
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic headline fixture password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('headline-owner@example.invalid');
  const foreign=account('headline-foreign@example.invalid');
  let rpcID=0,requests=0;
  const snapshot=()=>({
    rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n,
  });
  const rows=(acting=owner)=>app.store.list(acting.id,'task');
  const seed=(n,patch={},acting=owner)=>{
    const id=idFor(n);
    return app.store.writeEntity(acting.id,'task',id,{
      id,title:'כותרת محفوظة '+n,body:'Original authored body',status:'open',list_id:'inbox',
      priority:2,due_date:null,planned_date:null,available_from:null,archived_at:null,
      estimated_minutes:null,tags:[],defer_count:0,created_at:stamp,updated_at:stamp,...patch,
    }).entity;
  };
  const update=(task,patch,acting=owner)=>app.store.writeEntity(acting.id,'task',task.id,{...task,...patch}).entity;
  const today=async(acting=owner)=>{
    const before=snapshot(),list=app.store.list,reads=[];
    app.store.list=function(accountID,kind){reads.push({accountID,kind});return list.call(this,accountID,kind);};
    let answer;
    try{
      const id=++rpcID;requests++;
      const response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
        method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
        body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name:'get_today',arguments:{}}})});
      assert.equal(response.status,200);
      const body=await response.json();
      assert.equal(body.id,id);assert.equal(body.error,undefined);
      assert.equal(body.result.isError,false,JSON.stringify(body.result));
      answer=JSON.parse(body.result.content[0].text);
    }finally{app.store.list=list;}
    assert.deepEqual(snapshot(),before,'Today must preserve all ten tables, SQLite changes and HLC');
    assert.deepEqual(Object.keys(answer).sort(),['briefing','logicalDay','summary','tasks']);
    assert.equal(answer.briefing,null,'Daily briefing remains a separate scope');
    assert.equal(reads.filter(r=>r.kind==='task').length,1,'One existing account task collection supplies both headline and pool');
    assert.ok(reads.every(r=>r.accountID===acting.id),'No foreign-account collection read');
    assert.ok(reads.length<=5,'The original task plus four relationship batches remain bounded');
    return {answer,reads};
  };
  t.after(()=>t.diagnostic('Actual local HTTP requests: '+requests));
  return {app,store:app.store,owner,foreign,seed,update,rows,snapshot,today};
}

test('Today headline reports the original zero wording without writes',async t=>{
  const f=await fixture(t);
  const {answer}=await f.today();
  assert.equal(originalOpenCount(f.rows()),0);
  assert.equal(answer.summary,'All clear.');
  assert.deepEqual(answer.tasks,[]);
});

test('Today headline counts one undated open backlog outside the day pool',async t=>{
  const f=await fixture(t);f.seed(1);
  const {answer}=await f.today();
  assert.equal(originalOpenCount(f.rows()),1);
  assert.deepEqual(answer.tasks,[]);
  assert.equal(answer.summary,'1 open task.');
});

test('Today headline counts future and deferred work independently of day membership',async t=>{
  const f=await fixture(t);
  const rows=[
    f.seed(1),f.seed(2,{planned_date:future}),f.seed(3,{due_date:future}),
    f.seed(4,{planned_date:day,available_from:future}),
    f.seed(5,{status:'in_progress'}),
    f.seed(6,{status:'in_progress',planned_date:future,available_from:future}),
    f.seed(7,{due_date:past,available_from:future}),
    f.seed(8,{status:'completed',planned_date:day,completed_at:stamp}),
    f.seed(9,{status:'cancelled',planned_date:day}),
    f.seed(10,{status:'someday',planned_date:day}),
    f.seed(11,{archived_at:stamp,planned_date:day}),
    f.seed(12,{status:'in_progress',archived_at:stamp}),
  ];
  assert.equal(originalOpenCount(rows),7);
  const {answer}=await f.today();
  assert.deepEqual(answer.tasks.map(r=>r.id),originalReadRows(rows,{kind:'todayPool',today:day}).map(r=>r.id));
  assert.equal(answer.tasks.length,3);
  assert.equal(answer.summary,'7 open tasks.');
});

test('Today headline excludes tombstones and identical IDs belonging to another account',async t=>{
  const f=await fixture(t);
  f.seed(1);f.seed(2,{status:'completed',completed_at:stamp});
  f.seed(3,{status:'someday'});f.seed(4,{status:'cancelled'});
  f.seed(5,{archived_at:stamp});
  const deleted=f.seed(6);
  f.store.writeEntity(f.owner.id,'task',deleted.id,{},'delete');
  f.seed(1,{planned_date:future,title:'Foreign backlog'},f.foreign);
  f.seed(2,{status:'in_progress',title:'Foreign started'},f.foreign);
  const own=await f.today(),other=await f.today(f.foreign);
  assert.equal(originalOpenCount(f.rows()),1);
  assert.equal(originalOpenCount(f.rows(f.foreign)),2);
  assert.equal(own.answer.summary,'1 open task.');
  assert.equal(other.answer.summary,'2 open tasks.');
  assert.deepEqual(own.answer.tasks,[]);
  assert.deepEqual(other.answer.tasks.map(r=>r.title),['Foreign started']);
});

test('Today headline refreshes after original status archive and deletion writes',async t=>{
  const f=await fixture(t);let task=f.seed(1,{planned_date:day});
  const check=async(expectedCount,expectedIDs)=>{
    const rows=f.rows();assert.equal(originalOpenCount(rows),expectedCount);
    const {answer}=await f.today();
    assert.equal(answer.summary,headline(expectedCount));
    assert.deepEqual(answer.tasks.map(r=>r.id),expectedIDs);
  };
  await check(1,[task.id]);
  task=f.update(task,{status:'in_progress'});await check(1,[task.id]);
  task=f.update(task,{status:'completed',completed_at:stamp});await check(0,[]);
  task=f.update(task,{status:'open',completed_at:null,archived_at:stamp});await check(0,[]);
  task=f.update(task,{archived_at:null});await check(1,[task.id]);
  f.store.writeEntity(f.owner.id,'task',task.id,{},'delete');await check(0,[]);
});

test('Today headline counts all 503 actionable rows using one existing task read',async t=>{
  const f=await fixture(t);
  for(let n=1;n<=501;n++)f.seed(n,n%2?{}:{planned_date:future,available_from:future});
  f.seed(502,{planned_date:day});f.seed(503,{status:'in_progress'});
  f.seed(504,{status:'completed',planned_date:day,completed_at:stamp});
  const rows=f.rows();assert.equal(originalOpenCount(rows),503);
  const first=await f.today(),second=await f.today();
  assert.deepEqual(second.answer,first.answer,'A repeated read has no persistent cache or mutations');
  assert.equal(first.answer.summary,'503 open tasks.');
  assert.equal(first.answer.tasks.length,2);
  assert.deepEqual(first.answer.tasks.map(r=>r.id),originalReadRows(rows,{kind:'todayPool',today:day}).map(r=>r.id));
  assert.equal(first.reads.length,second.reads.length);
});

test('Today headline preserves rich task reminder and relationship bytes',async t=>{
  const f=await fixture(t);
  let task=f.seed(1,{planned_date:day,title:'עברית العربية 東京 😀',body:'Exact ordinary notes'});
  const patch=richContentPatch(task,{source:'Original task document',plain_text:'תוכן محفوظ'});
  const document=JSON.parse(patch.rich_content);
  document.snapshot.values={checked:true,answer:'שמור محفوظ'};
  task=f.update(task,{rich_content:JSON.stringify(document)});
  const prerequisite=f.seed(2);
  const reminderID=idFor(101);
  const reminder={id:reminderID,task_id:task.id,reminder_at:stamp,created_at:stamp,updated_at:stamp};
  f.store.writeEntity(f.owner.id,'task_reminder',reminderID,{...reminder,
    ...richContentPatch(task,{source:'Original reminder document',plain_text:'תזכורת'},reminder)});
  const tagID=idFor(102);
  f.store.writeEntity(f.owner.id,'tag',tagID,{id:tagID,display_name:'תג מקורי',created_at:stamp,updated_at:stamp});
  f.store.writeEntity(f.owner.id,'task_tag',task.id+':'+tagID,{task_id:task.id,tag_id:tagID,created_at:stamp});
  f.store.writeEntity(f.owner.id,'task_dependency',task.id+':'+prerequisite.id,
    {task_id:task.id,depends_on_task_id:prerequisite.id,created_at:stamp});
  const expected=taskRichSummary(publicTask(hydrateCloudTask(f.store,f.owner.id,task)));
  const before=f.snapshot(),{answer}=await f.today();
  assert.deepEqual(answer.tasks,[expected]);
  assert.equal(originalOpenCount(f.rows()),2);
  assert.equal(answer.summary,'2 open tasks.');
  assert.deepEqual(f.snapshot(),before);
});

test('Today headline stays workspace wide when timezone changes the selected day',async t=>{
  const f=await fixture(t,{clock:Date.parse('2026-12-04T23:30:00.000Z')});
  const first=f.seed(1,{planned_date:day}),second=f.seed(2,{planned_date:future});
  f.store.writeEntity(f.owner.id,'preference','timezone',{key:'timezone',value:'Pacific/Honolulu',updated_at:stamp});
  const early=await f.today();
  f.store.writeEntity(f.owner.id,'preference','timezone',{key:'timezone',value:'Pacific/Kiritimati',updated_at:stamp});
  const later=await f.today();
  assert.equal(early.answer.logicalDay,day);
  assert.equal(later.answer.logicalDay,future);
  assert.deepEqual(early.answer.tasks.map(r=>r.id),[first.id]);
  assert.deepEqual(later.answer.tasks.map(r=>r.id),[first.id,second.id]);
  assert.equal(early.answer.summary,'2 open tasks.');
  assert.equal(later.answer.summary,'2 open tasks.');
});

test('Headline fixture retains original Today membership order and public shape',async t=>{
  const f=await fixture(t);
  const rows=[f.seed(1,{status:'in_progress',priority:3}),
    f.seed(2,{due_date:past,priority:1}),f.seed(3,{planned_date:day,priority:2}),
    f.seed(4),f.seed(5,{planned_date:future}),
    f.seed(6,{planned_date:day,status:'completed',completed_at:stamp})];
  const {answer}=await f.today();
  assert.equal(typeof answer.summary,'string');
  assert.equal(answer.logicalDay,day);
  assert.deepEqual(answer.tasks.map(r=>r.id),originalReadRows(rows,{kind:'todayPool',today:day}).map(r=>r.id));
  assert.deepEqual(answer.tasks.map(r=>r.id),[1,2,3].map(idFor));
});
