import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync} from 'node:fs';
import {createCloudServer} from './server.mjs';

const instant=new Date().toISOString(),clock=Date.parse(instant);
const originalDay='2026-12-04',otherDay='2026-12-05';
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const helper=process.env.LORVEX_PLANNED_TIME_NATIVE_EXECUTABLE;
const evidence=process.env.LORVEX_PLANNED_TIME_EVIDENCE;
const digest=bytes=>createHash('sha256').update(bytes).digest('hex');

async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://planned-time.example.invalid/cloud',
    clock:()=>clock});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic planned time fixture password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('planned-owner@example.invalid'),foreign=account('planned-foreign@example.invalid');
  let rpcId=0,mutationId=0,seedId=0;
  const rpc=async(name,args,acting=owner)=>{
    const id=++rpcId,response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
      body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}})});
    assert.equal(response.status,200);
    const body=await response.json();assert.equal(body.id,id);assert.equal(body.error,undefined);
    return body.result;
  };
  const call=async(name,args,acting=owner)=>{
    const result=await rpc(name,args,acting);
    assert.equal(result.isError,false,JSON.stringify(result));
    return JSON.parse(result.content[0].text);
  };
  const snapshot=()=>({
    rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n
  });
  const seed=async({date=originalDay,time=[540,600],rich=true,acting=owner}={})=>{
    const args={title:'משימה מתוכננת محفوظة 😀',notes:'Keep original body',due_date:'2026-12-10',
      request_id:'seed-'+(++seedId)};
    if(date!==null)args.planned_date=date;
    if(rich)Object.assign(args,{rich_source:'Original rich document',rich_plain_text:'טקסט محفوظ'});
    const {task}=await call('create_task',args,acting);
    const raw=app.store.entity(acting.id,'task',task.id);
    let richContent=raw.rich_content;
    if(rich){
      const doc=JSON.parse(richContent);doc.snapshot.values={checked:true,answer:'שמור محفوظ 😀'};
      richContent=JSON.stringify(doc);
    }
    app.store.writeEntity(acting.id,'task',task.id,{...raw,rich_content:richContent,
      planned_start_minutes:time[0],planned_end_minutes:time[1]});
    return app.store.entity(acting.id,'task',task.id);
  };
  const mutate=async(name,args,{date,time,scheduleChanged=true,changed=[]})=>{
    const input={...args,request_id:args.request_id??'mutation-'+(++mutationId)};
    const before=snapshot(),old=app.store.entity(owner.id,'task',args.id);
    const answer=await call(name,input),after=snapshot(),row=app.store.entity(owner.id,'task',args.id);
    assert.equal(row.planned_date,date);
    assert.deepEqual([row.planned_start_minutes,row.planned_end_minutes],time);
    assert.equal(answer.task.planned_date,date);
    assert.deepEqual([answer.task.planned_start_minutes,answer.task.planned_end_minutes],time);
    const allowed=new Set(['version','updated_at','planned_date','planned_start_minutes',
      'planned_end_minutes','schedule_version',...changed]);
    for(const [key,value] of Object.entries(old))
      if(!allowed.has(key))assert.deepEqual(row[key],value,'Unchanged task field '+key);
    assert.equal(row.schedule_version,scheduleChanged?row.version:old.schedule_version);
    assert.notEqual(row.version,old.version);
    assert.equal(row.rich_content,old.rich_content,'Original document/component bytes must remain exact');
    assert.equal(after.rows.entities.length,before.rows.entities.length);
    const other=rows=>rows.filter(item=>!(item.account_id===owner.id&&item.entity_type==='task'&&item.entity_id===args.id));
    assert.deepEqual(other(after.rows.entities),other(before.rows.entities),'Other records/accounts must remain exact');
    for(const table of ['changes','receipts','audit']){
      assert.equal(after.rows[table].length,before.rows[table].length+1,table+' gains exactly one record');
      assert.deepEqual(after.rows[table].slice(0,-1),before.rows[table]);
      assert.equal(after.rows[table].at(-1).account_id,owner.id);
    }
    for(const table of ['accounts','oauth_clients','oauth_requests','oauth_codes','tokens'])
      assert.deepEqual(after.rows[table],before.rows[table]);
    assert.equal(after.previousPhysical,clock);
    assert.equal(after.counter,before.counter+1,'One original HLC increment');
    assert.deepEqual(await call(name,input),answer,'Exact request replay returns its original response');
    assert.deepEqual(snapshot(),after,'Replay must not change state or HLC');
    return {row,answer,input};
  };
  const reject=async(name,args,code)=>{
    const before=snapshot(),result=await rpc(name,args);
    assert.equal(result.isError,true);assert.equal(result.content[0].text,code);
    assert.deepEqual(snapshot(),before,'Rejected request must not change DB, receipt, audit or HLC');
  };
  const envelopes=()=>app.store.all(
    'SELECT entity_type,entity_id,operation,version,payload_schema_version,device_id,payload FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',owner.id);
  return {store:app.store,owner,foreign,rpc,call,snapshot,seed,mutate,reject,envelopes};
}

test('clear_planned removes both existing minute fields while preserving rich and due data',async t=>{
  const f=await fixture(t),task=await f.seed();
  const foreign=await f.seed({acting:f.foreign});
  f.store.writeEntity(f.foreign.id,'task',task.id,{...foreign,id:task.id,title:'Same ID in foreign account'});
  await f.mutate('update_task',{id:task.id,clear_planned:true},{date:null,time:[null,null]});
});

test('update_task moving to a different day removes the prior day time',async t=>{
  const f=await fixture(t),task=await f.seed();
  await f.mutate('update_task',{id:task.id,planned_date:otherDay},{date:otherDay,time:[null,null]});
});

test('plan_task moving to a different day uses the same original planned-date contract',async t=>{
  const f=await fixture(t),task=await f.seed();
  await f.mutate('plan_task',{id:task.id,date:otherDay},{date:otherDay,time:[null,null]});
});

test('both same-day update paths preserve the existing minute pair and original schedule clock',async t=>{
  const f=await fixture(t),task=await f.seed();
  await f.mutate('update_task',{id:task.id,planned_date:originalDay},
    {date:originalDay,time:[540,600],scheduleChanged:false});
  await f.mutate('plan_task',{id:task.id,date:originalDay},
    {date:originalDay,time:[540,600],scheduleChanged:false});
});

test('omitted planned date and unrelated content or due-date edits preserve the existing time',async t=>{
  const f=await fixture(t),task=await f.seed();
  await f.mutate('update_task',{id:task.id,title:'כותרת جديدة',notes:'New readable body',clear_planned:false},
    {date:originalDay,time:[540,600],scheduleChanged:false,changed:['title','body','content_version']});
  await f.mutate('update_task',{id:task.id,clear_due:true},
    {date:originalDay,time:[540,600],changed:['due_date']});
});

test('clear_planned retains precedence over a supplied date and clears the whole planned time',async t=>{
  const f=await fixture(t),task=await f.seed();
  await f.mutate('update_task',{id:task.id,clear_planned:true,planned_date:'0000-01-01'},
    {date:null,time:[null,null]});
});

test('already untimed tasks retain null time fields when planning or clearing a day',async t=>{
  const f=await fixture(t),task=await f.seed({date:null,time:[null,null]});
  await f.mutate('plan_task',{id:task.id,date:otherDay},{date:otherDay,time:[null,null]});
  await f.mutate('update_task',{id:task.id,clear_planned:true},{date:null,time:[null,null]});
  await f.mutate('update_task',{id:task.id,clear_planned:true},
    {date:null,time:[null,null],scheduleChanged:false});
});

test('invalid dates and unavailable IDs preserve state, and corrected request IDs remain usable',async t=>{
  const f=await fixture(t),task=await f.seed(),foreign=await f.seed({acting:f.foreign});
  await f.reject('update_task',{id:task.id,planned_date:'2026-02-31',request_id:'retry-update-date'},'invalid_date');
  await f.mutate('update_task',{id:task.id,planned_date:otherDay,request_id:'retry-update-date'},
    {date:otherDay,time:[null,null]});
  await f.reject('plan_task',{id:task.id,date:'2026-02-31',request_id:'retry-plan-date'},'invalid_date');
  await f.mutate('plan_task',{id:task.id,date:originalDay,request_id:'retry-plan-date'},
    {date:originalDay,time:[null,null]});
  await f.reject('update_task',{id:foreign.id,clear_planned:true,request_id:'foreign-plan-attempt'},'task_not_found');
  await f.reject('plan_task',{id:'missing-task',date:'2026-02-31'},'task_not_found');
});

test('replay after a later scheduling change returns the cached response without undoing the later row',async t=>{
  const f=await fixture(t),task=await f.seed();
  const first=await f.mutate('update_task',{id:task.id,clear_planned:true,request_id:'earlier-clear'},
    {date:null,time:[null,null]});
  await f.mutate('plan_task',{id:task.id,date:otherDay},{date:otherDay,time:[null,null]});
  const before=f.snapshot();
  assert.deepEqual(await f.call('update_task',first.input),first.answer);
  assert.deepEqual(f.snapshot(),before);
  assert.equal(f.store.entity(f.owner.id,'task',task.id).planned_date,otherDay);
});

test('the immutable original native core accepts the actual HTTP-cleared payload', {skip:!helper},async t=>{
  const f=await fixture(t),task=await f.seed({rich:false});
  const helperSha=digest(readFileSync(helper));
  assert.equal(helperSha,'348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8');
  const run=(label,envelopes)=>{
    const request=JSON.stringify({envelopes,action:'start_task',arguments:{id:task.id},
      now:instant,timezone:'UTC',device_id:'lorvex-cloud-server'});
    const before=f.snapshot();
    const result=spawnSync(helper,[],{input:request,encoding:'utf8',timeout:15000,maxBuffer:2*1024*1024});
    if(evidence){
      writeFileSync(evidence+'/'+label+'.input.json',request+'\n');
      writeFileSync(evidence+'/'+label+'.stdout',result.stdout??'');
      writeFileSync(evidence+'/'+label+'.stderr',result.stderr??'');
    }
    console.log('PLANNED_TIME_NATIVE '+JSON.stringify({label,status:result.status,helperSha256:helperSha,
      inputSha256:digest(request+'\n'),stdoutSha256:digest(result.stdout??''),stderrSha256:digest(result.stderr??'')}));
    assert.deepEqual(f.snapshot(),before,'Native inspection must not mutate cloud account state');
    assert.equal(result.error,undefined,result.error?.message);
    assert.equal(result.status,0,label+' '+result.stderr);
    return JSON.parse(result.stdout);
  };
  run('valid-timed-before',f.envelopes());
  await f.call('update_task',{id:task.id,clear_planned:true,request_id:'native-clear'});
  const actual=f.envelopes();
  const repaired=actual.map(row=>row.entity_type==='task'&&row.entity_id===task.id
    ?{...row,payload:JSON.stringify({...JSON.parse(row.payload),planned_start_minutes:null,planned_end_minutes:null})}:row);
  if(JSON.stringify(repaired)!==JSON.stringify(actual))run('two-field-repair-control',repaired);
  else console.log('PLANNED_TIME_REPAIR_CONTROL identical to actual payload; no duplicate native invocation');
  const result=run('actual-http-cleared',actual);
  assert.equal(result.result.task.planned_date,null);
  assert.equal(result.result.task.planned_start_minutes,null);
  assert.equal(result.result.task.planned_end_minutes,null);
  assert.equal(digest(readFileSync(helper)),helperSha);
});
