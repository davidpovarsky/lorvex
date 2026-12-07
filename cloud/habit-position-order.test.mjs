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

// Independent original HabitRows SQL. Only explicit controlled positions are seeded.
// Distinct primary keys determine these expectations without copying native name normalization.
function nativeOrderedIDs(rows){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE habits(id TEXT PRIMARY KEY,name TEXT NOT NULL,position INTEGER NOT NULL,archived INTEGER NOT NULL)');
    const insert=db.prepare('INSERT INTO habits(id,name,position,archived) VALUES(?,?,?,?)');
    for(const row of rows)insert.run(row.id,row.name,row.position,row.archived?1:0);
    return db.prepare('SELECT id FROM habits WHERE archived = ? ORDER BY position ASC, name COLLATE NOCASE ASC, id ASC')
      .all(0).map(row=>row.id);
  }finally{db.close();}
}
function expectedRows(f,ids,completed=new Set(),account=f.owner){
  const stored=new Map(f.store.list(account.id,'habit').map(row=>[row.id,row]));
  return ids.map(id=>({...stored.get(id),completed:completed.has(id)}));
}

test('habit position order: supported distinct positions follow the original SQL before changed order',async t=>{
  const f=await fixture(t),entries=[],rows=[],completed=new Set();
  const positions=[40,0,30,10,20],names=['עברית','العربية','漢字','🌱 Habit','English'];
  for(let i=0;i<5;i++){
    const id=idFor(200+i),schema=i+1,row=habit(id,3,{name:names[i],position:positions[i]});
    rows.push(row);entries.push(f.putHabit(id,3,row,{schema}),f.putCompletion(id,i%2?3:1,day,{}, {schema}));
    if(i%2)completed.add(id);
  }
  await f.push(entries);
  const ids=nativeOrderedIDs(rows);
  assert.notDeepEqual(f.store.list(f.owner.id,'habit').map(row=>row.id),ids,'The fixture must expose the original changed-order mismatch');
  const answer=await f.read();
  console.log('HABIT_POSITION_SQL '+JSON.stringify({expected:ids,actual:answer.habits.map(row=>row.id)}));
  assert.deepEqual(answer,{date:day,habits:expectedRows(f,ids,completed)});
});

test('habit position order: unrelated metadata changes do not override explicit manual positions',async t=>{
  const f=await fixture(t),a=idFor(210),b=idFor(211);
  const rows=[habit(a,3,{position:20}),habit(b,3,{position:10})];
  await f.push(rows.map(row=>f.putHabit(row.id,3,row)));
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(rows))});
  rows[0]={...rows[0],name:'A renamed habit',cue:'Keep exact\n  note'};
  await f.push([f.putHabit(a,3,rows[0]),f.putCompletion(a,3)]);
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(rows),new Set([a]))});
});

test('habit position order: archive unarchive and deletion keep native membership and remaining order',async t=>{
  const f=await fixture(t),a=idFor(220),b=idFor(221),c=idFor(222);
  const rows=[habit(a,3,{position:30}),habit(b,3,{position:10}),habit(c,3,{position:20,archived:true})];
  await f.push([...rows.map(row=>f.putHabit(row.id,3,row)),f.putCompletion(c,3)]);
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(rows),new Set([c]))});
  rows[2]={...rows[2],archived:false};
  await f.push([f.putHabit(c,3,rows[2])]);
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(rows),new Set([c]))});
  await f.push([{kind:'habit',id:a,operation:'delete',payload:{}}]);
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(rows.slice(1)),new Set([c]))});
  assert.equal(f.store.list(f.owner.id,'habit_completion')[0].value,3);
});

test('habit position order: foreign rows with identical IDs and opposite positions stay isolated',async t=>{
  const f=await fixture(t),foreign=f.addAccount('habit-position-foreign@example.invalid'),a=idFor(230),b=idFor(231);
  const own=[habit(a,3,{position:2}),habit(b,3,{position:1})];
  const other=[habit(a,3,{position:1}),habit(b,3,{position:2})];
  await f.push(own.map(row=>f.putHabit(row.id,3,row)));
  await f.push(other.map(row=>f.putHabit(row.id,3,row)),foreign);
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(own))});
  assert.deepEqual(await f.read({date:day},foreign),{date:day,habits:expectedRows(f,nativeOrderedIDs(other),new Set(),foreign)});
});

test('habit position order: supported ties use original SQL while opaque positions preserve captured order',async t=>{
  const variants=[
    {label:'omitted',extra:{position:undefined}},
    {label:'null',extra:{position:null}},
    {label:'string',extra:{position:'7'}},
    {label:'outside-safe-subset',extra:{position:9007199254740992}},
    {label:'duplicate',extra:{position:20}},
    {label:'next-schema',extra:{position:5},options:{schema:SCHEMA_VERSION+1}},
    {label:'further-schema',extra:{position:5},options:{schema:SCHEMA_VERSION+2}},
    {label:'noncanonical-encoding',extra:{position:5},options:{encode:payload=>JSON.stringify(payload,null,2)}}
  ];
  for(let i=0;i<variants.length;i++){
    const variant=variants[i],f=await fixture(t),a=idFor(250+i*3),b=idFor(251+i*3),c=idFor(252+i*3);
    await f.push([f.putHabit(a,3,{position:20}),f.putHabit(b,3,{position:10}),
      f.putHabit(c,3,variant.extra,variant.options),f.putCompletion(a,1)]);
    const stored=f.store.list(f.owner.id,'habit');
    // Tied supported positions now have the original native name/id authority.
    // Every opaque/future fixture still requires the exact captured sequence.
    const expected=variant.label==='duplicate'
      ?expectedRows(f,nativeOrderedIDs(stored))
      :stored.map(row=>({...row,completed:false}));
    assert.deepEqual(await f.read(),{date:day,habits:expected},variant.label);
  }
});

test('habit position order: a real interleaved version change keeps captured order then refreshes',async t=>{
  const f=await fixture(t),a=idFor(290),b=idFor(291);
  const rows=[habit(a,3,{position:20}),habit(b,3,{position:10})];
  await f.push(rows.map(row=>f.putHabit(row.id,3,row)));
  const captured=f.store.list(f.owner.id,'habit'),originalAll=f.store.all;
  let changed=false,afterWrite;
  f.store.all=function(sql,...args){
    if(!changed&&/SELECT entity_type,entity_id,version,payload(?:,payload_schema_version,device_id)? FROM entities/.test(sql)){
      changed=true;
      f.store.writeEntity(f.owner.id,'habit',a,{...captured.find(row=>row.id===a),position:30});
      afterWrite=f.snapshot();
    }
    return originalAll.call(this,sql,...args);
  };
  let answer;
  try{answer=await f.call('list_habits',{date:day});}
  finally{f.store.all=originalAll;}
  assert.equal(changed,true,'A real intervening SQLite write ran; no read result was replaced');
  assert.deepEqual(answer,{date:day,habits:captured.map(row=>({...row,completed:false}))});
  assert.equal(f.snapshot(),afterWrite,'The read adds no write after the deliberate interleaving');
  rows[0]={...rows[0],position:30};
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(rows))});
});

test('habit position order: distinct-position catalogs preserve the constant account read budget',async t=>{
  const f=await fixture(t),entries=[],rows=[],completed=new Set();
  for(let i=0;i<120;i++){
    const id=idFor(2000+i),row=habit(id,3,{position:119-i,archived:i%3===0});
    rows.push(row);entries.push(f.putHabit(id,3,row),f.putCompletion(id,i%2?3:1));
    if(i%2)completed.add(id);
  }
  await f.push(entries);
  const expected={date:day,habits:expectedRows(f,nativeOrderedIDs(rows),completed)};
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
      assert.deepEqual(answer,expected);
    }
  }finally{f.store.all=originalAll;f.store.get=originalGet;}
});

test('habit position order: both wrappers preserve authored text rich state date progress and failures',async t=>{
  const f=await fixture(t),a=idFor(310),b=idFor(311),c=idFor(312);
  const task=(await f.call('create_task',{title:'Existing task',rich_source:'Original content',
    rich_plain_text:'Original summary'})).task;
  const rich=JSON.parse(task.rich_content);rich.snapshot.values={answer:'תשובה محفوظة 😀',checked:true};
  const richBytes=JSON.stringify(rich);
  f.store.writeEntity(f.owner.id,'task',task.id,{...task,rich_content:richBytes});
  const rows=[habit(a,3,{name:'  עברית العربية 漢字 😀  ',position:9,cue:'  Keep\n  every byte'}),
    habit(b,3,{name:'🌱 First',position:2}),habit(c,3,{name:'Keep middle',position:5})];
  await f.push([...rows.map(row=>f.putHabit(row.id,3,row)),
    f.putCompletion(a,1),f.putCompletion(a,3,previousDay),f.putCompletion(b,3)]);
  const before=f.snapshot(),ids=nativeOrderedIDs(rows),current=await f.read(),rest=await f.rest();
  assert.deepEqual(current,{date:day,habits:expectedRows(f,ids,new Set([b]))});
  assert.deepEqual(rest,current);
  assert.deepEqual(await f.read({date:previousDay}),{date:previousDay,habits:expectedRows(f,ids,new Set([a]))});
  await assert.rejects(f.read({date:'not-a-date'}),error=>error.name==='AssertionError');
  assert.equal(f.snapshot(),before);
  assert.equal(f.store.entity(f.owner.id,'task',task.id).rich_content,richBytes);
});
