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

// Independent original HabitRows SQL. Fixture names below are already native-canonical
// and have distinct lookup keys. This oracle does not implement Unicode normalization.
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

test('habit tied order: native-canonical names from every supported script follow original SQL through both HTTP wrappers',async t=>{
  const f=await fixture(t),names=['Zeta','alpha','Énergie','日本語','עברית','العربية','🌱 Habit','Łódź','Ωμέγα','हिन्दी'];
  const rows=names.map((name,index)=>habit(idFor(12000+index),3,{name,position:index%3===0?9:0}));
  const completed=new Set([rows[1].id,rows[4].id]);
  await f.push(rows.flatMap((row,index)=>[
    f.putHabit(row.id,3,row,{schema:index%SCHEMA_VERSION+1}),
    f.putCompletion(row.id,completed.has(row.id)?3:1,day,{}, {schema:index%SCHEMA_VERSION+1})
  ]));
  const ids=nativeOrderedIDs(rows),before=f.snapshot();
  assert.notDeepEqual(f.store.list(f.owner.id,'habit').map(row=>row.id),ids,
    'The fixture must expose the captured changed-order mismatch');
  const actual=await f.read(),rest=await f.rest();
  console.log('HABIT_TIED_NATIVE_SQL '+JSON.stringify({expected:ids,actual:actual.habits.map(row=>row.id)}));
  assert.deepEqual(actual,{date:day,habits:expectedRows(f,ids,completed)});
  assert.deepEqual(rest,actual);
  assert.equal(f.snapshot(),before,'Both wrappers preserve every row and clock');
});

test('habit tied order: a canonical rename changes tie ordering without changing authored content or completion state',async t=>{
  const f=await fixture(t),rows=[
    habit(idFor(12020),3,{name:'Zebra',position:0,cue:'Keep exact\n  authored note'}),
    habit(idFor(12021),3,{name:'日本語',position:0}),
    habit(idFor(12022),3,{name:'Alpha',position:-5})
  ];
  await f.push([...rows.map(row=>f.putHabit(row.id,3,row)),f.putCompletion(rows[0].id,3),
    f.putCompletion(rows[1].id,3,previousDay)]);
  rows[0]={...rows[0],name:'Ωμέγα'};
  await f.push([f.putHabit(rows[0].id,3,rows[0])]);
  const ids=nativeOrderedIDs(rows);
  assert.notDeepEqual(f.store.list(f.owner.id,'habit').map(row=>row.id),ids);
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,ids,new Set([rows[0].id]))});
  assert.deepEqual(await f.read({date:previousDay}),{date:previousDay,
    habits:expectedRows(f,ids,new Set([rows[1].id]))});
  assert.equal(f.store.entity(f.owner.id,'habit',rows[0].id).cue,'Keep exact\n  authored note');
});

test('habit tied order: archived rows and the same foreign IDs cannot alter the original account order',async t=>{
  const f=await fixture(t),other=f.addAccount('habit-tie-foreign@example.invalid');
  const a=idFor(12030),b=idFor(12031),c=idFor(12032);
  const own=[habit(a,3,{name:'Zulu',position:0}),habit(b,3,{name:'Álgebra',position:0}),
    habit(c,3,{name:'A hidden row',position:0,archived:true})];
  const foreign=[habit(a,3,{name:'日本語',position:0}),habit(b,3,{name:'Alpha',position:0}),
    habit(c,3,{name:'Zeta',position:0})];
  await f.push(own.map(row=>f.putHabit(row.id,3,row)));
  await f.push(foreign.map(row=>f.putHabit(row.id,3,row)),other);
  assert.deepEqual(await f.read(),{date:day,habits:expectedRows(f,nativeOrderedIDs(own))});
  assert.deepEqual(await f.read({date:day},other),{date:day,
    habits:expectedRows(f,nativeOrderedIDs(foreign),new Set(),other)});
});

test('habit tied order: future and opaque rows preserve captured order and exact bytes',async t=>{
  for(const options of [{schema:SCHEMA_VERSION+1},{encode:payload=>JSON.stringify(payload,null,2)}]){
    const f=await fixture(t),rows=[
      habit(idFor(12040),3,{name:'Zulu',position:0}),
      habit(idFor(12041),3,{name:'Alpha',position:0})
    ];
    await f.push([f.putHabit(rows[0].id,3,rows[0]),f.putHabit(rows[1].id,3,rows[1],options)]);
    const captured=f.store.list(f.owner.id,'habit'),before=f.snapshot();
    assert.deepEqual(await f.read(),{date:day,habits:captured.map(row=>({...row,completed:false}))});
    assert.equal(f.snapshot(),before);
  }
});
