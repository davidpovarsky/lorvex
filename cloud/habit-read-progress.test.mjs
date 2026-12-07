import test from 'node:test';
import assert from 'node:assert/strict';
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
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://habit-read.example.invalid/cloud',
    clock:()=>clock});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const addAccount=email=>{
    const account=app.store.createAccount(email,'Synthetic habit read test password');
    return {id:account.id,token:app.store.issueToken(account.id).access_token};
  };
  const owner=addAccount('habit-owner@example.invalid');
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
          version,payload_schema_version:entry.schema??SCHEMA_VERSION,device_id:'habit-read-fixture',
          payload:entry.encode?entry.encode({...entry.payload,version}):JSON.stringify({...entry.payload,version})};
      });
      const result=await post('/cloud/v1/sync/push',
        {request_id:'habit-read-push-'+sequence,envelopes},account);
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
  const read=async(args={date:day},account=owner)=>{
    const before=snapshot(),answer=await call('list_habits',args,account);
    assert.equal(snapshot(),before,'Habit browsing must not change any row, HLC, receipt, audit or SQLite sequence');
    return answer;
  };
  return {store:app.store,owner,addAccount,call,push,putHabit,putCompletion,snapshot,read};
}

test('HTTP daily progress remains incomplete below the original daily target',async t=>{
  const f=await fixture(t),first=idFor(1),second=idFor(2);
  await f.push([f.putHabit(first,3),f.putHabit(second,3),
    f.putCompletion(first,1),f.putCompletion(second,2)]);
  const answer=await f.read();
  console.log('HABIT_PARTIAL_HTTP '+JSON.stringify(answer));
  assert.deepEqual(answer,{date:day,habits:f.store.list(f.owner.id,'habit').map(h=>({...h,completed:false}))});
});

test('equal and above-target counts retain the existing completed result and exact fields',async t=>{
  const f=await fixture(t),entries=[],ids=[idFor(3),idFor(4),idFor(5),idFor(6)];
  for(const [index,id] of ids.entries()){
    const target=[3,3,1,1000][index],value=[3,4,1,1000][index];
    entries.push(f.putHabit(id,target),f.putCompletion(id,value));
  }
  await f.push(entries);
  const stored=f.store.list(f.owner.id,'habit'),answer=await f.read();
  assert.deepEqual(answer,{date:day,habits:stored.map(h=>({...h,completed:true}))});
});

test('absence and tombstones remain incomplete and active browsing excludes archived rows',async t=>{
  const f=await fixture(t),empty=idFor(7),removed=idFor(8),archived=idFor(9),deleted=idFor(10);
  await f.push([f.putHabit(empty),f.putHabit(removed),f.putCompletion(removed,3),
    f.putHabit(archived,1,{archived:true}),f.putCompletion(archived,1),
    f.putHabit(deleted),f.putCompletion(deleted,3)]);
  await f.push([{kind:'habit_completion',id:removed+':'+day,operation:'delete',payload:{}},
    {kind:'habit',id:deleted,operation:'delete',payload:{}}]);
  const answer=await f.read(),expected=new Map([[empty,false],[removed,false]]);
  assert.deepEqual(answer.habits,f.store.list(f.owner.id,'habit').filter(h=>expected.has(h.id)).map(h=>({...h,completed:expected.get(h.id)})));
  assert.equal(answer.habits.some(h=>h.id===deleted),false);
  assert.equal(answer.habits.some(h=>h.id===archived),false);
  assert.equal(f.store.entity(f.owner.id,'habit',archived).archived,true);
});

test('only the current composite completion counts, without summing prior changes or other dates',async t=>{
  const f=await fixture(t),id=idFor(11);
  await f.push([f.putHabit(id,3),f.putCompletion(id,3),f.putCompletion(id,3,previousDay)]);
  await f.push([f.putCompletion(id,1)]);
  assert.equal(f.store.list(f.owner.id,'habit_completion').length,2);
  assert.equal(f.store.all('SELECT * FROM changes WHERE entity_type=?','habit_completion').length,3);
  const answer=await f.read();
  assert.equal(answer.habits[0].completed,false);
  assert.equal((await f.read({date:previousDay})).habits[0].completed,true);
});

test('explicit date and the original account timezone select the same existing daily contract',async t=>{
  const f=await fixture(t),id=idFor(12);
  await f.push([f.putHabit(id,3),f.putCompletion(id,1),f.putCompletion(id,3,previousDay),
    {kind:'preference',id:'timezone',payload:{key:'timezone',value:'Pacific/Honolulu',updated_at:instant}}]);
  const implicit=await f.read({}),explicit=await f.read({date:day});
  assert.equal(implicit.date,previousDay);assert.equal(implicit.habits[0].completed,true);
  assert.equal(explicit.date,day);assert.equal(explicit.habits[0].completed,false);
});

test('same habit and composite IDs in another account cannot supply progress or catalog rows',async t=>{
  const f=await fixture(t),other=f.addAccount('habit-other@example.invalid'),id=idFor(13),onlyForeign=idFor(14);
  await f.push([f.putHabit(id,3),f.putCompletion(id,1)]);
  await f.push([f.putHabit(id,1,{name:'Foreign catalog'}),f.putCompletion(id,1),
    f.putHabit(onlyForeign,1),f.putCompletion(onlyForeign,1)],other);
  const own=await f.read(),foreign=await f.read({date:day},other);
  assert.equal(own.habits.length,1);assert.equal(own.habits[0].completed,false);
  assert.notEqual(own.habits[0].name,'Foreign catalog');
  assert.equal(foreign.habits.length,2);assert.ok(foreign.habits.every(h=>h.completed));
});

test('read projection preserves authored text, catalog order and unrelated rich component state',async t=>{
  const f=await fixture(t),ids=[idFor(15),idFor(16),idFor(17)];
  const rich=(await f.call('create_task',{title:'Existing task',
    rich_source:'Original interactive content',rich_plain_text:'Original summary'})).task;
  const document=JSON.parse(rich.rich_content);
  document.snapshot.values={checked:true,answer:'תשובה محفوظة 😀'};
  const richBytes=JSON.stringify(document);
  f.store.writeEntity(f.owner.id,'task',rich.id,{...rich,rich_content:richBytes});
  await f.push(ids.flatMap((id,index)=>[
    f.putHabit(id,3,{name:['עברית 😀','العربية','漢字'][index],position:2-index,
      cue:'Keep exact whitespace  \n  and text',icon:'🌱'}),
    f.putCompletion(id,index+1)]));
  const stored=f.store.list(f.owner.id,'habit'),answer=await f.read();
  assert.deepEqual(answer.habits,[ids[2],ids[1],ids[0]].map(id=>({...stored.find(h=>h.id===id),completed:id===ids[2]})));
  assert.equal(f.store.entity(f.owner.id,'task',rich.id).rich_content,richBytes);
});

test('opaque newer or unsupported progress fields preserve legacy presence without numeric coercion',async t=>{
  const f=await fixture(t),entries=[];
  const cases=[
    {label:'next-schema habit',habitSchema:SCHEMA_VERSION+1},
    {label:'further-schema completion',completionSchema:SCHEMA_VERSION+2},
    {label:'string target',target:'3'},
    {label:'string value',value:'1'},
    {label:'fraction value',value:1.5},
    {label:'null value',value:null},
    {label:'zero value',value:0},
    {label:'negative value',value:-1},
    {label:'unsafe target',target:Number.MAX_SAFE_INTEGER+1},
    {label:'above native completion bound',target:2000,value:1001},
    {label:'legacy date alias',legacyDate:true},
    {label:'noncanonical composite identity',differentId:true},
    {label:'missing value',missingValue:true}
  ];
  for(const [index,item] of cases.entries()){
    const id=idFor(100+index),h=f.putHabit(id,item.target??3,{name:item.label},{schema:item.habitSchema??5});
    const c=f.putCompletion(id,Object.hasOwn(item,'value')?item.value:1,day,{},
      {schema:item.completionSchema??5});
    if(item.legacyDate){delete c.payload.completed_date;c.payload.date=day;}
    if(item.differentId)c.id=id+':legacy-day-key';
    if(item.missingValue)delete c.payload.value;
    entries.push(h,c);
  }
  await f.push(entries);
  const original=f.store.list(f.owner.id,'habit'),answer=await f.read();
  assert.deepEqual(answer.habits,original.map(h=>({...h,completed:true})),
    'This true result deliberately preserves legacy compatibility; it does not assert native acceptance');
});

test('schema support metadata is account scoped and opaque rows retain their original output',async t=>{
  const f=await fixture(t),foreign=f.addAccount('habit-schema-other@example.invalid'),id=idFor(150);
  await f.push([f.putHabit(id,3,{}, {schema:SCHEMA_VERSION+1}),f.putCompletion(id,1,day,{}, {schema:SCHEMA_VERSION+1})]);
  await f.push([f.putHabit(id,3),f.putCompletion(id,1)],foreign);
  const opaque=await f.read(),known=await f.read({date:day},foreign);
  assert.equal(opaque.habits[0].completed,true,'Future owner rows retain legacy presence');
  assert.equal(known.habits[0].completed,false,'Foreign metadata must not affect either account');
});

test('nonpositive stored schema metadata is never treated as a supported progress version',async t=>{
  const f=await fixture(t),entries=[],cases=[
    ['habit',0],['habit',-1],['habit_completion',0],['habit_completion',-1]];
  for(let index=0;index<cases.length;index++){
    const id=idFor(160+index);entries.push(f.putHabit(id),f.putCompletion(id,1));
  }
  await f.push(entries);
  // Existing/corrupt row compatibility only: public ingress correctly rejects these versions.
  for(const [index,[kind,schema]] of cases.entries()){
    const id=idFor(160+index),entityId=kind==='habit'?id:id+':'+day;
    f.store.run('UPDATE entities SET payload_schema_version=? WHERE account_id=? AND entity_type=? AND entity_id=?',
      schema,f.owner.id,kind,entityId);
  }
  const answer=await f.read();
  assert.ok(answer.habits.every(h=>h.completed===true),'Keep existing opaque presence; do not interpret these records');
});

test('noncanonical raw encodings retain legacy compatibility instead of being reinterpreted as native integers',async t=>{
  const f=await fixture(t),entries=[],encodings=[
    {label:'decimal count',kind:'habit_completion',encode:p=>JSON.stringify(p).replace('"value":1','"value":1.0')},
    {label:'exponent count',kind:'habit_completion',encode:p=>JSON.stringify(p).replace('"value":1','"value":1e0')},
    {label:'whitespace',kind:'habit_completion',encode:p=>' '+JSON.stringify(p)+'\n'},
    {label:'duplicate count key',kind:'habit_completion',encode:p=>JSON.stringify(p).replace('"value":1','"value":2,"value":1')},
    {label:'decimal target',kind:'habit',encode:p=>JSON.stringify(p).replace('"target_count":3','"target_count":3.0')}
  ];
  for(const [index,item] of encodings.entries()){
    const id=idFor(180+index),h=f.putHabit(id,3,{name:item.label}),c=f.putCompletion(id,1);
    (item.kind==='habit'?h:c).encode=item.encode;
    entries.push(h,c);
  }
  await f.push(entries);
  const raw=f.store.all('SELECT * FROM entities WHERE account_id=? ORDER BY rowid',f.owner.id);
  assert.equal(raw.filter(row=>row.payload!==JSON.stringify(JSON.parse(row.payload))).length,encodings.length);
  const answer=await f.read();
  assert.ok(answer.habits.every(h=>h.completed===true),
    'This is unchanged legacy presence, not a claim of native integer parsing or acceptance');
  assert.deepEqual(f.store.all('SELECT * FROM entities WHERE account_id=? ORDER BY rowid',f.owner.id),raw);
});

test('existing JSON decoding errors remain errors and never become an empty or completed catalog',async t=>{
  const f=await fixture(t),id=idFor(190);
  await f.push([f.putHabit(id),f.putCompletion(id,1)]);
  f.store.run('UPDATE entities SET payload=? WHERE account_id=? AND entity_type=? AND entity_id=?',
    '{',f.owner.id,'habit_completion',id+':'+day);
  const before=f.snapshot();
  await assert.rejects(f.read(),error=>error.name==='AssertionError'&&error.message.includes('tool_failed'));
  assert.equal(f.snapshot(),before);
});

test('large catalog batches schema metadata once on every HTTP read without a persistent cache',async t=>{
  const f=await fixture(t),entries=[];
  for(let index=0;index<120;index++){
    const id=idFor(1000+index);entries.push(f.putHabit(id,3),f.putCompletion(id,index%2?3:1));
  }
  await f.push(entries);
  const originalAll=f.store.all,originalGet=f.store.get,queries=[];
  f.store.all=function(sql,...args){queries.push({sql,args});return originalAll.call(this,sql,...args);};
  f.store.get=function(sql,...args){queries.push({sql,args});return originalGet.call(this,sql,...args);};
  try{
    for(let invocation=0;invocation<2;invocation++){
      queries.length=0;
      const answer=await f.read();
      const metadata=queries.filter(query=>/\bentities\b/i.test(query.sql)&&/payload_schema_version/i.test(query.sql));
      console.log('HABIT_SCHEMA_QUERY_COUNT '+JSON.stringify({invocation,habits:answer.habits.length,
        metadataQueries:metadata.length,totalReadQueries:queries.length}));
      assert.ok(metadata.length<=1,'At most one metadata query per invocation, independent of habit count');
      for(const query of metadata)assert.ok(query.args.includes(f.owner.id),'Metadata read must be account scoped');
      // Each before/after snapshot reads the fixed tables and total_changes once.
      // The HTTP read itself has a constant four-query budget, independent of catalog size.
      assert.ok(queries.length-2*(tables.length+1)<=4,'HTTP read query count must remain constant');
      assert.equal(answer.habits.length,120);
      assert.equal(answer.habits.filter(h=>h.completed).length,60);
    }
  }finally{f.store.all=originalAll;f.store.get=originalGet;}
});
