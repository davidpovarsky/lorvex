import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';

const instant='2026-12-04T05:00:00.000Z';
const day='2026-12-04',previousDay='2026-12-03';
const clock=Date.parse(instant);
const idFor=n=>'01966a3f-7c8b-7d4e-8f3a-'+n.toString(16).padStart(12,'0');
const habit=(id,target=3,extra={})=>({id,name:'הרגל '+id.slice(-4),icon:'💧',color:null,
  cue:'שורה ראשונה\nسطر ثانٍ',frequency_type:'daily',weekdays:[],per_period_target:1,
  day_of_month:null,target_count:target,milestone_target:null,archived:false,position:0,
  created_at:instant,updated_at:instant,...extra});
const completion=(id,value,date=day,extra={})=>({habit_id:id,completed_date:date,value,
  note:'Keep authored note 😀',created_at:instant,updated_at:instant,...extra});
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];

async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://habit-active.example.invalid/cloud',
    clock:()=>clock});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const addAccount=email=>{
    const account=app.store.createAccount(email,'Synthetic habit read test password');
    return {id:account.id,token:app.store.issueToken(account.id).access_token};
  };
  const owner=addAccount('habit-active-owner@example.invalid');
  const origin='http://127.0.0.1:'+app.server.address().port;
  let sequence=0,rpcId=0;
  const post=async(path,body,account=owner)=>{
    const response=await fetch(origin+path,{method:'POST',
      headers:{'content-type':'application/json',authorization:'Bearer '+account.token},
      body:JSON.stringify(body)});
    assert.equal(response.status,200);return response.json();
  };
  const rpc=async(name,args={},account=owner)=>{
    const id=++rpcId,body=await post('/cloud/mcp',
      {jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}},account);
    assert.equal(body.id,id);assert.equal(body.error,undefined);
    return body.result;
  };
  const call=async(name,args={},account=owner)=>{
    const result=await rpc(name,args,account);
    assert.equal(result.isError,false,JSON.stringify(result));
    return JSON.parse(result.content[0].text);
  };
  const push=async(entries,account=owner)=>{
    for(let index=0;index<entries.length;index+=60){
      const envelopes=entries.slice(index,index+60).map(entry=>{
        const version=String(clock-10000)+'_'+String(++sequence).padStart(4,'0')+'_1111111111111111';
        return {entity_type:entry.kind,entity_id:entry.id,operation:entry.operation??'upsert',
          version,payload_schema_version:entry.schema??SCHEMA_VERSION,device_id:'habit-active-fixture',
          payload:entry.encode?entry.encode({...entry.payload,version}):JSON.stringify({...entry.payload,version})};
      });
      const result=await post('/cloud/v1/sync/push',
        {request_id:'habit-active-push-'+sequence,envelopes},account);
      assert.equal(result.results.length,envelopes.length);
      assert.ok(result.results.every(row=>row.status==='accepted'),JSON.stringify(result));
    }
  };
  const putHabit=(id,target=3,extra={},options={})=>({kind:'habit',id,
    payload:habit(id,target,extra),...options});
  const putCompletion=(id,value,date=day,extra={},options={})=>({kind:'habit_completion',
    id:id+':'+date,payload:completion(id,value,date,extra),...options});
  const snapshot=()=>{
    const rows={};
    for(const table of tables)rows[table]=app.store.all('SELECT * FROM '+table+' ORDER BY rowid');
    return JSON.stringify({rows,previousPhysical:app.store.previousPhysical,counter:app.store.counter,
      totalChanges:app.store.get('SELECT total_changes() AS n').n});
  };
  const rest=async(args={date:day},account=owner)=>{
    const result=await post('/cloud/v1/tools/call',{name:'list_habits',arguments:args},account);
    assert.equal(result.isError,false,JSON.stringify(result));
    return JSON.parse(result.content[0].text);
  };
  const read=async(args={date:day},account=owner)=>{
    const before=snapshot(),answer=await call('list_habits',args,account);
    assert.equal(snapshot(),before,'Habit browsing must not change any row, HLC, receipt, audit or SQLite sequence');
    return answer;
  };
  return {store:app.store,owner,addAccount,call,push,putHabit,putCompletion,snapshot,read,rest};
}

// Independent original HabitRows SQL oracle. Boolean -> 0/1 is the original
// ApplyJSON.optionalBoolAsInt64 storage mapping; all inputs here are explicit
// synthetic current-contract rows. The supported-schema case has distinct
// explicit positions, so the original primary position key decides its order.
function nativeActiveIDs(rows){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE habits(id TEXT PRIMARY KEY,name TEXT NOT NULL,position INTEGER NOT NULL,archived INTEGER NOT NULL)');
    const insert=db.prepare('INSERT INTO habits(id,name,position,archived) VALUES(?,?,?,?)');
    for(const row of rows)insert.run(row.id,row.name??row.id,row.position??0,row.archived);
    return new Set(db.prepare('SELECT id FROM habits WHERE archived = ? ORDER BY position ASC, name COLLATE NOCASE ASC, id ASC')
      .all(0).map(row=>row.id));
  }finally{db.close();}
}

test('active catalog: schemas one through five exclude archived rows using the original SQL membership',async t=>{
  const f=await fixture(t),entries=[],sqlRows=[],progress=new Map();
  for(let schema=1;schema<=5;schema++){
    for(const archived of [false,true]){
      const id=idFor(schema*10+Number(archived));
      entries.push(f.putHabit(id,3,{name:'עברית العربية 漢字 '+schema+' '+archived,
        archived,position:6-schema,cue:'Keep exact\n  authored text'},{schema}),
      f.putCompletion(id,archived?3:1,day,{}, {schema}));
      sqlRows.push({id,archived:archived?1:0,position:6-schema});
      progress.set(id,archived);
    }
  }
  await f.push(entries);
  const stored=f.store.list(f.owner.id,'habit'),ids=nativeActiveIDs(sqlRows),answer=await f.read();
  console.log('ACTIVE_HABIT_NATIVE_SQL '+JSON.stringify({expected:[...ids],actual:answer.habits.map(h=>h.id)}));
  assert.deepEqual(answer,{date:day,habits:[...ids].map(id=>({...stored.find(h=>h.id===id),completed:progress.get(id)}))});
  assert.equal(answer.habits.length,5);
});

test('active catalog: all archived rows yield an empty catalog while histories remain byte exact',async t=>{
  const f=await fixture(t),a=idFor(61),b=idFor(62);
  await f.push([f.putHabit(a,3,{archived:true}),f.putHabit(b,1,{archived:true}),
    f.putCompletion(a,2),f.putCompletion(b,1)]);
  const before=f.snapshot();
  assert.deepEqual(await f.read(),{date:day,habits:[]});
  assert.equal(f.snapshot(),before);
  assert.equal(f.store.list(f.owner.id,'habit').length,2);
  assert.equal(f.store.list(f.owner.id,'habit_completion').length,2);
});

test('active catalog: archive unarchive and deletion are observed on the next ordinary read',async t=>{
  const f=await fixture(t),id=idFor(70);
  await f.push([f.putHabit(id,3),f.putCompletion(id,2)]);
  assert.equal((await f.read()).habits[0].completed,false);
  await f.push([f.putHabit(id,3,{archived:true})]);
  assert.deepEqual((await f.read()).habits,[]);
  await f.push([f.putHabit(id,3,{archived:false})]);
  assert.equal((await f.read()).habits[0].id,id);
  assert.equal((await f.read()).habits[0].completed,false);
  await f.push([{kind:'habit',id,operation:'delete',payload:{}}]);
  assert.deepEqual((await f.read()).habits,[]);
  assert.equal(f.store.list(f.owner.id,'habit_completion').length,1,
    'Browsing must not erase retained completion history');
});

test('active catalog: identical foreign IDs with opposite archive flags cannot affect membership',async t=>{
  const f=await fixture(t),foreign=f.addAccount('habit-active-other@example.invalid');
  const ownActive=idFor(80),ownArchived=idFor(81),foreignOnly=idFor(82);
  await f.push([f.putHabit(ownActive,3),f.putCompletion(ownActive,1),
    f.putHabit(ownArchived,1,{archived:true}),f.putCompletion(ownArchived,1)]);
  await f.push([f.putHabit(ownActive,1,{archived:true}),f.putCompletion(ownActive,1),
    f.putHabit(ownArchived,3,{name:'Foreign active'}),f.putCompletion(ownArchived,1),
    f.putHabit(foreignOnly,1)],foreign);
  const owner=await f.read(),other=await f.read({date:day},foreign);
  assert.deepEqual(owner.habits.map(h=>h.id),[ownActive]);
  assert.equal(owner.habits[0].completed,false);
  assert.deepEqual(new Set(other.habits.map(h=>h.id)),new Set([ownArchived,foreignOnly]));
  assert.equal(other.habits.find(h=>h.id===ownArchived).completed,false);
});

test('active catalog: opaque future and noncanonical rows retain legacy inclusion without reinterpreting data',async t=>{
  const f=await fixture(t),entries=[],keep=[];
  for(const [index,options] of [
    {schema:SCHEMA_VERSION+1},{schema:SCHEMA_VERSION+2},
    {encode:p=>' '+JSON.stringify(p)+'\n'},
    {encode:p=>JSON.stringify(p).replace('"target_count":3','"target_count":3.0')},
    {encode:p=>JSON.stringify(p).replace('"archived":true','"archived":false,"archived":true')}
  ].entries()){
    const id=idFor(100+index);keep.push(id);
    entries.push(f.putHabit(id,3,{archived:true},options),f.putCompletion(id,1));
  }
  const current=idFor(109);
  entries.push(f.putHabit(current,3,{archived:true}),f.putCompletion(current,1));
  await f.push(entries);
  const stored=f.store.list(f.owner.id,'habit'),before=f.snapshot(),answer=await f.read();
  assert.deepEqual(answer.habits,stored.filter(h=>keep.includes(h.id)).map(h=>({...h,completed:true})),
    'Opaque inclusion and completion are retained compatibility, not native acceptance');
  assert.equal(f.snapshot(),before);
});

test('active catalog: metadata from a later version cannot reinterpret an already captured catalog row',async t=>{
  const f=await fixture(t),id=idFor(120);
  await f.push([f.putHabit(id,3,{archived:true}),f.putCompletion(id,1)]);
  const captured=f.store.list(f.owner.id,'habit')[0],originalAll=f.store.all;
  let changed=false,afterWrite;
  f.store.all=function(sql,...args){
    if(!changed&&/SELECT entity_type,entity_id,version,payload(?:,payload_schema_version,device_id)? FROM entities/.test(sql)){
      changed=true;
      f.store.writeEntity(f.owner.id,'habit',id,{...captured,archived:false});
      afterWrite=f.snapshot();
    }
    return originalAll.call(this,sql,...args);
  };
  let answer;
  try{answer=await f.call('list_habits',{date:day});}
  finally{f.store.all=originalAll;}
  assert.equal(changed,true,'An actual intervening SQLite write ran, without replacing read results');
  assert.deepEqual(answer,{date:day,habits:[{...captured,completed:true}]},
    'Version mismatch retains the captured legacy row instead of admitting it through later metadata');
  assert.equal(f.snapshot(),afterWrite,'The read adds no mutation after the one deliberately interleaved writer');
  const next=await f.read();
  assert.equal(next.habits.length,1);
  assert.equal(next.habits[0].archived,false);
  assert.equal(next.habits[0].completed,false);
});

test('active catalog: membership adds no query and batching remains bounded for mixed catalogs',async t=>{
  const f=await fixture(t),entries=[];
  for(let i=0;i<120;i++){
    const id=idFor(1000+i);
    entries.push(f.putHabit(id,3,{archived:i%3===0}),f.putCompletion(id,i%2?3:1));
  }
  await f.push(entries);
  const originalAll=f.store.all,originalGet=f.store.get,queries=[];
  f.store.all=function(sql,...args){queries.push({sql,args});return originalAll.call(this,sql,...args);};
  f.store.get=function(sql,...args){queries.push({sql,args});return originalGet.call(this,sql,...args);};
  try{
    for(let invocation=0;invocation<2;invocation++){
      queries.length=0;
      const answer=await f.read(),metadata=queries.filter(q=>/\bentities\b/i.test(q.sql)&&/payload_schema_version/i.test(q.sql));
      assert.ok(metadata.length<=1);
      for(const q of metadata)assert.ok(q.args.includes(f.owner.id));
      assert.ok(queries.length-2*(tables.length+1)<=4,'The original constant read budget is unchanged');
      assert.equal(answer.habits.length,80);
      assert.equal(answer.habits.filter(h=>h.completed).length,40);
    }
  }finally{f.store.all=originalAll;f.store.get=originalGet;}
});

test('active catalog: both HTTP wrappers preserve authored metadata rich state date and failed-read state',async t=>{
  const f=await fixture(t),active=idFor(130),archived=idFor(131);
  const task=(await f.call('create_task',{title:'Existing task',rich_source:'Original content',
    rich_plain_text:'Original summary'})).task;
  const rich=JSON.parse(task.rich_content);rich.snapshot.values={answer:'תשובה محفوظة 😀',checked:true};
  const richBytes=JSON.stringify(rich);
  f.store.writeEntity(f.owner.id,'task',task.id,{...task,rich_content:richBytes});
  await f.push([f.putHabit(active,3,{name:'  שפה العربية 漢字 😀  ',cue:'  Keep\n  every byte',
    icon:'🌱',position:19}),f.putHabit(archived,1,{archived:true}),
    f.putCompletion(active,1),f.putCompletion(active,3,previousDay)]);
  const before=f.snapshot(),current=await f.read(),rest=await f.rest();
  assert.deepEqual(rest,current);
  assert.equal(current.habits.length,1);
  assert.equal(current.habits[0].name,'  שפה العربية 漢字 😀  ');
  assert.equal(current.habits[0].completed,false);
  assert.equal((await f.read({date:previousDay})).habits[0].completed,true);
  await assert.rejects(f.read({date:'not-a-date'}),error=>error.name==='AssertionError');
  assert.equal(f.snapshot(),before);
  assert.equal(f.store.entity(f.owner.id,'task',task.id).rich_content,richBytes);
});
