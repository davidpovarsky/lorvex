import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {createCloudServer} from './server.mjs';

const instant=new Date().toISOString(),clock=Date.parse(instant);
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const helper=process.env.LORVEX_CIVIL_DATE_NATIVE_EXECUTABLE;
const nativeOptions={skip:!helper};
const evidence=process.env.LORVEX_CIVIL_DATE_EVIDENCE;
const helperHash=()=>createHash('sha256').update(readFileSync(helper)).digest('hex');

async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://civil-date.example.invalid/cloud',
    clock:()=>clock});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic civil date fixture password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('civil-owner@example.invalid'),foreign=account('civil-foreign@example.invalid');
  let rpcId=0;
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
    rows:Object.fromEntries(tables.map(name=>[name,app.store.all('SELECT * FROM '+name+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n
  });
  const seed=async()=>{
    const {task}=await call('create_task',{title:'משימה محفوظة 😀',due_date:'2026-12-04',
      planned_date:'2026-12-04',rich_source:'Original rich document',rich_plain_text:'טקסט محفوظ',
      request_id:'seed-owner'});
    await call('create_task',{title:'Foreign task',request_id:'seed-foreign'},foreign);
    return task;
  };
  const habit=()=>{
    const id='01966a3f-7c8b-7d4e-8f3a-00000000d101';
    app.store.writeEntity(owner.id,'habit',id,{id,name:'Water',frequency_type:'daily',weekdays:[],
      target_count:1,per_period_target:1,position:0,archived:false,created_at:instant,updated_at:instant});
    return id;
  };
  const envelopes=()=>app.store.all(
    'SELECT entity_type,entity_id,operation,version,payload_schema_version,device_id,payload FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',owner.id);
  return {store:app.store,owner,foreign,rpc,call,snapshot,seed,habit,envelopes};
}

async function rejected(f,name,args,code='invalid_date'){
  const before=f.snapshot(),result=await f.rpc(name,args),after=f.snapshot();
  assert.equal(result.isError,true,JSON.stringify({name,args,result}));
  assert.equal(result.content[0].text,code);
  assert.deepEqual(after,before,'Rejected date must not change any row, receipt, audit or HLC');
}
async function correctedThenReplay(f,name,args,{nativeClock=false}={}){
  const before=f.snapshot(),answer=await f.call(name,args),after=f.snapshot();
  for(const table of ['changes','receipts','audit']){
    assert.equal(after.rows[table].length,before.rows[table].length+1);
    assert.deepEqual(after.rows[table].slice(0,-1),before.rows[table]);
  }
  assert.deepEqual(after.rows.entities.filter(row=>row.account_id===f.foreign.id),
    before.rows.entities.filter(row=>row.account_id===f.foreign.id));
  for(const table of ['accounts','oauth_clients','oauth_requests','oauth_codes','tokens'])
    assert.deepEqual(after.rows[table],before.rows[table]);
  if(nativeClock){
    const change=after.rows.changes.at(-1);
    assert.equal(change.entity_type,'habit_completion');
    assert.equal(change.account_id,f.owner.id);
    assert.match(change.version,/^[0-9]{13}_[0-9]{4}_[0-9a-f]{16}$/);
    assert.ok(Number(change.version.slice(0,13))>=clock);
    assert.equal(after.previousPhysical,before.previousPhysical);
    assert.equal(after.counter,before.counter);
  }else{
    assert.equal(after.previousPhysical,clock);
    assert.equal(after.counter,before.previousPhysical===clock?before.counter+1:0);
  }
  assert.deepEqual(await f.call(name,args),answer);
  assert.deepEqual(f.snapshot(),after,'Exact replay must not create another write or HLC tick');
  return answer;
}

for(const field of ['due_date','planned_date']){
  test('HTTP create_task rejects year zero in '+field+' before writes and permits corrected request-ID reuse',async t=>{
    const f=await fixture(t),existing=await f.seed();
    const before=f.store.entity(f.owner.id,'task',existing.id);
    const request_id='invalid-create-'+field;
    await rejected(f,'create_task',{title:'New date', [field]:'0000-01-01',request_id});
    const answer=await correctedThenReplay(f,'create_task',{title:'New date',[field]:'0001-01-01',request_id});
    assert.equal(answer.task[field],'0001-01-01');
    assert.deepEqual(f.store.entity(f.owner.id,'task',existing.id),before);
  });
  test('HTTP update_task rejects year zero in '+field+' and preserves existing rich bytes',async t=>{
    const f=await fixture(t),task=await f.seed(),request_id='invalid-update-'+field;
    await rejected(f,'update_task',{id:task.id,[field]:'0000-12-31',request_id});
    const answer=await correctedThenReplay(f,'update_task',{id:task.id,[field]:'9999-12-31',request_id});
    assert.equal(answer.task[field],'9999-12-31');
    assert.equal(answer.task.rich_content,task.rich_content);
  });
}

test('HTTP plan_task uses the same date boundary and keeps a rejected request reusable',async t=>{
  const f=await fixture(t),task=await f.seed(),request_id='invalid-plan';
  await rejected(f,'plan_task',{id:task.id,date:'0000-02-29',request_id});
  const answer=await correctedThenReplay(f,'plan_task',{id:task.id,date:'2000-02-29',request_id});
  assert.equal(answer.task.planned_date,'2000-02-29');
  assert.equal(answer.task.rich_content,task.rich_content);
});

for(const field of ['start_date','end_date']){
  test('HTTP create_event rejects year zero in '+field+' without reserving its request ID',async t=>{
    const f=await fixture(t);await f.seed();
    const args={title:'Civil calendar boundary',start_date:'0001-01-01',end_date:'0001-01-01',
      all_day:true,request_id:'invalid-event-'+field};
    await rejected(f,'create_event',{...args,[field]:'0000-01-01'});
    const answer=await correctedThenReplay(f,'create_event',args);
    assert.equal(answer.event.start_date,'0001-01-01');
    assert.equal(answer.event.end_date,'0001-01-01');
  });
}
for(const name of ['complete_habit','uncomplete_habit']){
  test('HTTP '+name+' rejects a zero-year completion key before any mutation',async t=>{
    const f=await fixture(t);await f.seed();const id=f.habit(),request_id='invalid-'+name;
    const date='0001-01-01';
    if(name==='uncomplete_habit')await f.call('complete_habit',{id,date});
    await rejected(f,name,{id,date:'0000-01-01',request_id});
    await correctedThenReplay(f,name,{id,date,request_id},{nativeClock:true});
    const last=f.snapshot().rows.changes.at(-1);
    const payload=JSON.parse(last.payload);
    assert.equal(last.operation,name==='complete_habit'?'upsert':'delete');
    assert.equal(payload.completed_date,date);
  });
}
for(const [label,name,args] of [
  ['event range start','list_events',{from:'0000-01-01',to:'0001-01-01'}],
  ['event range end','list_events',{from:'0001-01-01',to:'0000-12-31'}],
  ['habit day','list_habits',{date:'0000-01-01'}]
]){
  test('HTTP read rejects year zero in '+label+' without state changes',async t=>{
    const f=await fixture(t);await f.seed();await rejected(f,name,args);
  });
}

test('supported positive years and leap dates preserve exact authored dates',async t=>{
  const f=await fixture(t);
  for(const date of ['0001-01-01','0004-02-29','0099-12-31','0999-01-01','2000-02-29','9999-12-31']){
    const {task}=await f.call('create_task',{title:'תאריך '+date,due_date:date,planned_date:date});
    assert.equal(task.due_date,date);assert.equal(task.planned_date,date);
    const {event}=await f.call('create_event',{title:'אירוע '+date,start_date:date,end_date:date,all_day:true});
    assert.equal(event.start_date,date);assert.equal(event.end_date,date);
  }
  const before=f.snapshot();
  const read=await f.call('list_events',{from:'0001-01-01',to:'9999-12-31'});
  assert.equal(read.events.length,6);
  assert.deepEqual(f.snapshot(),before);
});

test('existing impossible-day, month, shape and public type errors retain their codes',async t=>{
  const f=await fixture(t);
  for(const date of ['1900-02-29','2026-02-31','2026-13-01','2026-00-01','2026-01-00','2026-1-01'])
    await rejected(f,'create_task',{title:'Invalid date control',due_date:date});
  await rejected(f,'create_task',{title:'Too many year digits',due_date:'10000-01-01'},'invalid_argument_due_date');
  await rejected(f,'create_task',{title:'Null date control',due_date:null},'invalid_argument_due_date');
});

test('existing clear precedence still ignores a supplied date while omitted fields remain exact',async t=>{
  const f=await fixture(t),task=await f.seed();
  const updated=await f.call('update_task',{id:task.id,clear_due:true,due_date:'0000-01-01',
    clear_planned:true,planned_date:'0000-01-01',request_id:'clear-original-precedence'});
  assert.equal(updated.task.due_date,null);assert.equal(updated.task.planned_date,null);
  assert.equal(updated.task.rich_content,task.rich_content);
  const unchanged=await f.call('update_task',{id:task.id,title:'כותרת جديدة 😀'});
  assert.equal(unchanged.task.due_date,null);assert.equal(unchanged.task.planned_date,null);
  assert.equal(unchanged.task.rich_content,task.rich_content);
});

test('original immutable native core accepts positive boundaries and rejects only the changed zero-year date',nativeOptions,async t=>{
  const f=await fixture(t);
  const first=await f.call('create_task',{title:'Original native date authority',due_date:'0001-01-01',planned_date:'9999-12-31'});
  await f.call('create_task',{title:'Original native leap authority',due_date:'0004-02-29',planned_date:'2000-02-29'});
  const event=await f.call('create_event',{title:'Original native calendar authority',start_date:'0001-01-01',
    end_date:'0001-01-01',all_day:true});
  const rows=f.envelopes(),digest=helperHash();
  const execute=(label,envelopes,status)=>{
    const request={envelopes,action:'start_task',arguments:{id:first.task.id},now:instant,
      timezone:'UTC',device_id:'lorvex-cloud-server'};
    const input=JSON.stringify(request),result=spawnSync(helper,[],{input,encoding:'utf8',timeout:15000,maxBuffer:2*1024*1024});
    if(evidence){
      writeFileSync(evidence+'/'+label+'.input.json',input+'\n');
      writeFileSync(evidence+'/'+label+'.stdout',result.stdout??'');
      writeFileSync(evidence+'/'+label+'.stderr',result.stderr??'');
    }
    assert.equal(result.error,undefined,result.error?.message);
    assert.equal(result.status,status,label+' '+result.stderr);
    console.log('CIVIL_DATE_NATIVE '+JSON.stringify({label,status:result.status,helperSha256:digest,
      inputSha256:createHash('sha256').update(input+'\n').digest('hex')}));
    return result;
  };
  execute('positive-native-control',rows,0);
  for(const [label,id,field] of [
    ['zero-native-due',first.task.id,'due_date'],
    ['zero-native-planned',first.task.id,'planned_date'],
    ['zero-native-event',event.event.id,'start_date']
  ]){
    const changed=rows.map(row=>row.entity_id===id
      ?{...row,payload:JSON.stringify({...JSON.parse(row.payload),[field]:'0000-01-01'})}:row);
    execute(label,changed,1);
  }
  assert.equal(helperHash(),digest,'The original helper must remain unchanged');
});
