import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';

const stamp='2026-12-04T12:00:00.000Z',clock=Date.parse(stamp);
const idFor=n=>'50000000-0000-4000-8000-'+String(n).padStart(12,'0');
const statuses=['open','in_progress','someday','completed','cancelled'];
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const task=(n,status='open',extra={})=>({id:idFor(n),title:'משימה محفوظة '+n,
  body:'Original authored body',status,list_id:'inbox',priority:2,due_date:null,
  planned_date:null,available_from:null,archived_at:null,estimated_minutes:null,
  tags:[],defer_count:0,created_at:stamp,updated_at:stamp,
  completed_at:status==='completed'?stamp:null,...extra});

// Original TaskRepo.Read.countActionableTasks / TaskStatus.isActionable.
// This executes the original count query on controlled current rows. It is not
// Swift decoding, future materialization, or the native host's 200-row sampling.
function originalOpenCount(rows){
  const db=new DatabaseSync(':memory:');
  try{
    db.exec('CREATE TABLE tasks(status TEXT,archived_at TEXT)');
    const insert=db.prepare('INSERT INTO tasks(status,archived_at) VALUES(?,?)');
    for(const row of rows)insert.run(row.status??null,row.archived_at??null);
    return db.prepare("SELECT COUNT(*) AS n FROM tasks WHERE status IN ('open','in_progress') AND archived_at IS NULL").get().n;
  }finally{db.close();}
}

async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',clock:()=>clock,
    publicOrigin:'https://summary-actionable.example.invalid/cloud'});
  const observations=[];
  t.after(async()=>{
    try{
      const directory=process.env.LORVEX_SUMMARY_EVIDENCE_DIR;
      if(directory){
        fs.mkdirSync(directory,{recursive:true});
        fs.writeFileSync(path.join(directory,t.name.replace(/[^a-zA-Z0-9_-]+/g,'_')+'.json'),
          JSON.stringify({name:t.name,observations,final:snapshot()},null,2)+'\n',{flag:'wx'});
      }
    }finally{await app.close();}
  });
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);
    app.server.listen(0,'127.0.0.1',()=>{app.server.off('error',reject);resolve();});
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic summary fixture password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('summary-owner@example.invalid');
  const origin='http://127.0.0.1:'+app.server.address().port;
  let sequence=0,request=0;
  function snapshot(){
    return {rows:Object.fromEntries(tables.map(table=>
      [table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n};
  }
  const envelope=entry=>{
    sequence++;
    const version=entry.version??String(clock-10000)+'_'+String(sequence).padStart(4,'0')+'_1111111111111111';
    return {entity_type:'task',entity_id:entry.payload.id,operation:entry.operation??'upsert',
      version,payload_schema_version:entry.schema??SCHEMA_VERSION,device_id:'summary-fixture',
      payload:JSON.stringify({...entry.payload,version})};
  };
  const push=async(entries,acting=owner)=>{
    for(let start=0;start<entries.length;start+=60){
      const envelopes=entries.slice(start,start+60).map(envelope);
      const response=await fetch(origin+'/cloud/v1/sync/push',{method:'POST',
        headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
        body:JSON.stringify({request_id:'summary-seed-'+(++request),envelopes})});
      assert.equal(response.status,200);
      const body=await response.json();
      assert.equal(body.results.length,envelopes.length);
      assert.ok(body.results.every(row=>row.status==='accepted'),JSON.stringify(body));
    }
  };
  const receive=(entry,acting=owner)=>{
    const value=envelope(entry);
    const result=app.store.tx(()=>app.store.receive(acting.id,value));
    assert.equal(result.status,'accepted');
    observations.push({kind:'explicit_intervening_write',envelope:value,result});
  };
  const read=async(kind='mcp',acting=owner,{checkUnchanged=true}={})=>{
    const before=snapshot();
    let response,answer;
    if(kind==='mcp'){
      const id=++request;
      response=await fetch(origin+'/cloud/mcp',{method:'POST',
        headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
        body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',
          params:{name:'get_summary',arguments:{}}})});
      assert.equal(response.status,200);
      const body=await response.json();
      assert.equal(body.id,id);assert.equal(body.error,undefined);
      assert.equal(body.result.isError,false,JSON.stringify(body));
      answer=JSON.parse(body.result.content[0].text);
    }else{
      response=await fetch(origin+'/cloud/v1/dashboard',{
        headers:{authorization:'Bearer '+acting.token}});
      assert.equal(response.status,200);answer=await response.json();
    }
    const after=snapshot();
    observations.push({kind,account:acting.id,answer,before,after});
    if(checkUnchanged)assert.deepEqual(after,before,
      'Summary reads must preserve all account rows, receipts, audit, sequences and HLC state');
    return answer;
  };
  const both=async(acting=owner)=>{
    const mcp=await read('mcp',acting),dashboard=await read('dashboard',acting);
    assert.deepEqual(dashboard,mcp,'The existing dashboard and MCP share one summary contract');
    return mcp;
  };
  return {store:app.store,owner,account,push,receive,read,both,snapshot,observations,origin};
}

test('Summary actionable: current someday-only tasks are not open on MCP and dashboard',async t=>{
  const f=await fixture(t),rows=Array.from({length:5},(_,i)=>task(i+1,'someday'));
  await f.push(rows.map((payload,i)=>({payload,schema:i+1})));
  const answer=await f.both();
  assert.equal(originalOpenCount(rows),0);
  assert.deepEqual(answer,{totalMatching:5,sampleSize:5,partial:false,open:0,completed:0,
    byStatus:{someday:5},byPriority:{'1':0,'2':5,'3':0}});
});

test('Summary actionable: all five current states preserve every other aggregate field',async t=>{
  const f=await fixture(t),entries=[];
  for(let schema=1;schema<=SCHEMA_VERSION;schema++){
    for(let index=0;index<statuses.length;index++)entries.push({schema,
      payload:task(100+schema*10+index,statuses[index],{priority:[1,2,3,null,2][index]})});
  }
  await f.push(entries);
  const answer=await f.both();
  assert.equal(originalOpenCount(entries.map(row=>row.payload)),2*SCHEMA_VERSION);
  assert.deepEqual(answer,{totalMatching:5*SCHEMA_VERSION,sampleSize:5*SCHEMA_VERSION,partial:false,
    open:2*SCHEMA_VERSION,completed:SCHEMA_VERSION,
    byStatus:{open:SCHEMA_VERSION,in_progress:SCHEMA_VERSION,someday:SCHEMA_VERSION,completed:SCHEMA_VERSION,cancelled:SCHEMA_VERSION},
    byPriority:{'1':SCHEMA_VERSION,'2':2*SCHEMA_VERSION,'3':SCHEMA_VERSION}});
});

test('Summary actionable: archived deleted foreign and rich rows retain read isolation',async t=>{
  const f=await fixture(t),foreign=f.account('summary-foreign@example.invalid');
  const rich=' {\n "source":"Text(\\"Saved document\\")", "plain_text":"Saved document", "state":{"choice":"אבג 😀"} }\n';
  const rows=[task(201,'open',{rich_content:rich}),task(202,'in_progress'),
    task(203,'someday'),task(204,'completed'),task(205,'open',{archived_at:stamp}),
    task(206,'someday',{archived_at:stamp})];
  await f.push(rows.map(payload=>({payload})));
  await f.push([{payload:task(207,'open')}]);
  await f.push([{payload:task(207,'open'),operation:'delete'}]);
  await f.push([{payload:task(201,'someday')},{payload:task(208,'open')}],foreign);
  const before=f.snapshot(),answer=await f.both();
  assert.equal(answer.open,originalOpenCount(rows));
  assert.deepEqual(answer,{totalMatching:4,sampleSize:4,partial:false,open:2,completed:1,
    byStatus:{open:1,in_progress:1,someday:1,completed:1},byPriority:{'1':0,'2':4,'3':0}});
  assert.equal(f.store.entity(f.owner.id,'task',idFor(201)).rich_content,rich);
  assert.deepEqual(f.snapshot(),before);
  const unauthorized=await fetch(f.origin+'/cloud/v1/dashboard');
  assert.equal(unauthorized.status,401);
  assert.deepEqual(f.snapshot(),before,'An unauthenticated read must not change stored state');
});

test('Summary actionable: future and unknown status rows preserve legacy compatibility',async t=>{
  const f=await fixture(t);
  await f.push([
    {payload:task(301,'someday'),schema:SCHEMA_VERSION+1},{payload:task(302,'someday'),schema:SCHEMA_VERSION+2},
    {payload:task(303,'unknown_future_status')},{payload:task(304,undefined,{status:undefined})},
    {payload:task(305,'someday')},{payload:task(306,'completed'),schema:SCHEMA_VERSION+2},
    {payload:task(307,'cancelled')},{payload:task(308,'open'),schema:SCHEMA_VERSION+1},
  ]);
  // Only the represented current-schema someday changes. These opaque controls
  // preserve cloud compatibility; they do not claim native acceptance.
  assert.deepEqual(await f.both(),{totalMatching:8,sampleSize:8,partial:false,open:5,completed:1,
    byStatus:{someday:3,unknown_future_status:1,open:2,completed:1,cancelled:1},
    byPriority:{'1':0,'2':8,'3':0}});
});

test('Summary actionable: a real intervening update retains captured-version compatibility',async t=>{
  const f=await fixture(t),payload=task(401,'someday');
  await f.push([{payload}]);
  const originalList=f.store.list;let fired=false,afterWrite;
  f.store.list=function(accountId,kind){
    const rows=originalList.call(this,accountId,kind);
    if(!fired&&accountId===f.owner.id&&kind==='task'){
      fired=true;f.receive({payload,schema:SCHEMA_VERSION+1});afterWrite=f.snapshot();
    }
    return rows;
  };
  let first;
  try{first=await f.read('mcp',f.owner,{checkUnchanged:false});}
  finally{f.store.list=originalList;}
  assert.equal(fired,true);assert.equal(first.open,1);
  assert.deepEqual(f.snapshot(),afterWrite,'Only the explicit interleaved write may mutate state');
  assert.equal((await f.both()).open,1,'Future schema retains the previous open compatibility');
  f.receive({payload,schema:SCHEMA_VERSION});
  assert.equal((await f.both()).open,0,'The next invocation must refresh current schema metadata');
});

test('Summary actionable: schema metadata is account scoped even for identical IDs and versions',async t=>{
  const f=await fixture(t),foreign=f.account('summary-shared-id@example.invalid');
  const payload=task(501,'someday'),version=String(clock-10000)+'_0001_2222222222222222';
  await f.push([{payload,schema:SCHEMA_VERSION+1,version}]);
  await f.push([{payload,schema:SCHEMA_VERSION,version}],foreign);
  assert.equal((await f.both()).open,1,'Foreign current schema must not reinterpret owner opaque data');
  assert.equal((await f.both(foreign)).open,0);
});

test('Summary actionable: whole-account totals remain uncapped above two hundred tasks',async t=>{
  const f=await fixture(t),rows=Array.from({length:205},(_,i)=>task(600+i,statuses[i%5]));
  await f.push(rows.map(payload=>({payload})));
  assert.equal(originalOpenCount(rows),82);
  assert.deepEqual(await f.both(),{totalMatching:205,sampleSize:205,partial:false,open:82,completed:41,
    byStatus:{open:41,in_progress:41,someday:41,completed:41,cancelled:41},
    byPriority:{'1':0,'2':205,'3':0}});
});

test('Summary actionable: metadata reads stay batched with a constant per-call query budget',async t=>{
  const f=await fixture(t);
  const measure=async kind=>{
    const originalAll=f.store.all,originalGet=f.store.get;
    const calls=[];
    f.store.all=function(sql,...args){calls.push({method:'all',sql,args});return originalAll.call(this,sql,...args);};
    f.store.get=function(sql,...args){calls.push({method:'get',sql,args});return originalGet.call(this,sql,...args);};
    let answer;
    // read() snapshots are deliberately outside the measured helper call.
    try{
      const id=kind==='mcp'?901:902;
      const response=await fetch(f.origin+(kind==='mcp'?'/cloud/mcp':'/cloud/v1/dashboard'),
        kind==='mcp'?{method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+f.owner.token},
          body:JSON.stringify({jsonrpc:'2.0',id,method:'tools/call',params:{name:'get_summary',arguments:{}}})}:
          {headers:{authorization:'Bearer '+f.owner.token}});
      assert.equal(response.status,200);
      const body=await response.json();
      if(kind==='mcp'){
        assert.equal(body.id,id);assert.equal(body.error,undefined);assert.equal(body.result.isError,false);
        answer=JSON.parse(body.result.content[0].text);
      }else answer=body;
    }finally{f.store.all=originalAll;f.store.get=originalGet;}
    const metadata=calls.filter(c=>c.method==='all'&&c.sql.includes('payload_schema_version'));
    assert.ok(metadata.length<=1,'At most one metadata query; original zero is also within the budget');
    assert.ok(calls.filter(c=>c.method==='all').length<=2);
    assert.ok(calls.length<=6,'Read count must not grow per task');
    for(const call of metadata)assert.equal(call.args[0],f.owner.id);
    f.observations.push({kind:'query_budget',transport:kind,calls,answer});
    return {answer,counts:{total:calls.length,all:calls.filter(c=>c.method==='all').length}};
  };
  assert.deepEqual(await f.both(),{totalMatching:0,sampleSize:0,partial:false,open:0,completed:0,
    byStatus:{},byPriority:{'1':0,'2':0,'3':0}});
  await f.push([{payload:task(900,'someday')}]);
  let before=f.snapshot();
  const small=await measure('mcp'),smallDashboard=await measure('dashboard');
  assert.deepEqual(f.snapshot(),before);
  await f.push(Array.from({length:40},(_,i)=>({payload:task(910+i,'someday')})));
  before=f.snapshot();
  const large=await measure('mcp'),dashboard=await measure('dashboard');
  assert.deepEqual(f.snapshot(),before);
  assert.deepEqual(large.counts,small.counts);
  assert.deepEqual(dashboard.counts,smallDashboard.counts);
  assert.equal(small.answer.open,0);assert.equal(large.answer.open,0);
  assert.deepEqual(dashboard.answer,large.answer);
});
