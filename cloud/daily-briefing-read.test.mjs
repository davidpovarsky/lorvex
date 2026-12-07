import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import childProcess from 'node:child_process';
import {syncBuiltinESMExports} from 'node:module';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';
import {invokeCloudTool} from './tools.mjs';
import {richContentPatch} from './rich-content.mjs';

const contract='daily_briefing_read_v1';
const day='2026-12-04',nextDay='2026-12-05',stamp='2026-12-04T12:00:00.000Z';
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const executable=process.env.LORVEX_BRIEFING_TEST_EXECUTABLE;
const oldExecutable=process.env.LORVEX_BRIEFING_OLD_EXECUTABLE;
const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const idFor=n=>'70000000-0000-4000-8000-'+String(n).padStart(12,'0');

function observeHelpers(){
  const original=childProcess.spawn,records=[];
  childProcess.spawn=function(file,...args){
    const child=original.call(this,file,...args);
    const record={file,pid:child.pid??null,input:'',stdout:'',stderr:'',closed:false,
      code:null,signal:null,errors:[],cleanup:[]};
    records.push(record);
    const end=child.stdin.end;
    child.stdin.end=function(chunk,...rest){
      if(typeof chunk==='string'||Buffer.isBuffer(chunk))record.input+=Buffer.from(chunk).toString('utf8');
      return end.call(this,chunk,...rest);
    };
    child.stdout.on('data',chunk=>{record.stdout+=chunk.toString('utf8');});
    child.stderr.on('data',chunk=>{record.stderr+=chunk.toString('utf8');});
    child.on('error',error=>record.errors.push({name:error.name,code:error.code??null}));
    record.closedPromise=new Promise(resolve=>child.once('close',(code,signal)=>{
      record.closed=true;record.code=code;record.signal=signal;resolve();
    }));
    record.child=child;
    return child;
  };
  syncBuiltinESMExports();
  const publicRecords=()=>records.map(({child,closedPromise,...record})=>record);
  return {records,publicRecords,async finish(){
    childProcess.spawn=original;syncBuiltinESMExports();
    // Let the product-owned exit/timeout close event arrive before fixture cleanup.
    await Promise.race([Promise.all(records.map(record=>record.closedPromise)),wait(500)]);
    for(const record of records){
      if(!record.closed){
        record.cleanup.push('SIGTERM');record.child.kill('SIGTERM');
        await Promise.race([record.closedPromise,wait(1500)]);
      }
      if(!record.closed){
        record.cleanup.push('SIGKILL');record.child.kill('SIGKILL');
        await Promise.race([record.closedPromise,wait(1500)]);
      }
    }
  }};
}

async function fixture(t,{clock=Date.parse(stamp),enabled=true,helper=executable}={}){
  assert.ok(typeof helper==='string'&&helper.length,'A pinned test executable is required');
  const previous={contract:process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT,
    helper:process.env.LORVEX_CANONICAL_CORE_EXECUTABLE};
  const observer=observeHelpers(),temp=fs.mkdtempSync(path.join(os.tmpdir(),'lorvex-briefing-read-'));
  let app,requests=0,serial=0,rpcID=0;
  const reads=[],snapshots=[];
  t.after(async()=>{
    let closeError;
    try{if(app)await app.close();}catch(error){closeError=String(error);}
    try{await observer.finish();}finally{
      for(const [name,value] of [['LORVEX_DAILY_BRIEFING_READ_CONTRACT',previous.contract],
          ['LORVEX_CANONICAL_CORE_EXECUTABLE',previous.helper]]){
        if(value===undefined)delete process.env[name];else process.env[name]=value;
      }
      const evidence={name:t.name,requests,reads,snapshots,processes:observer.publicRecords(),closeError:closeError??null};
      if(process.env.LORVEX_BRIEFING_TEST_EVIDENCE){
        const destination=path.join(process.env.LORVEX_BRIEFING_TEST_EVIDENCE,t.name.replace(/[^a-zA-Z0-9_-]/g,'_'));
        fs.mkdirSync(destination,{recursive:true});fs.writeFileSync(path.join(destination,'case.json'),JSON.stringify(evidence,null,2)+'\n');
      }
      fs.rmSync(temp,{recursive:true,force:true});
    }
    assert.equal(closeError,undefined,'The owned local HTTP server must close');
    assert.ok(observer.records.every(record=>record.closed),'Every observed helper must be reaped');
    assert.ok(observer.records.every(record=>record.cleanup.length===0),'A normal case must not need fixture cleanup signals');
    t.diagnostic('Local HTTP requests '+requests+'; actual subprocesses '+observer.records.length);
  });
  process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT=enabled?contract:'';
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=helper;
  app=createCloudServer({dbFile:':memory:',clock:()=>clock,
    publicOrigin:'https://briefing.example.invalid/cloud'});
  await new Promise((resolve,reject)=>{
    app.server.once('error',reject);app.server.listen(0,'127.0.0.1',()=>{
      app.server.off('error',reject);resolve();
    });
  });
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic briefing fixture password');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('briefing-owner@example.invalid'),foreign=account('briefing-foreign@example.invalid');
  const snapshot=()=>({
    rows:Object.fromEntries(tables.map(table=>[table,app.store.all('SELECT * FROM '+table+' ORDER BY rowid')])),
    previousPhysical:app.store.previousPhysical,counter:app.store.counter,
    totalChanges:app.store.get('SELECT total_changes() AS n').n,
  });
  async function request(route,body,acting=owner){
    requests++;
    const response=await fetch('http://127.0.0.1:'+app.server.address().port+route,{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+acting.token},
      body:JSON.stringify(body)});
    return {status:response.status,body:await response.json()};
  }
  async function push(text,{date=day,acting=owner,schema=5,operation='upsert',patch={}}={}){
    const version=String(Date.parse(stamp)).padStart(13,'0')+'_'+String(++serial).padStart(4,'0')+'_0000000000000041';
    const payload=operation==='delete'?{version}:{date,briefing:text,timezone:'UTC',version,
      created_at:stamp,updated_at:stamp,...patch};
    const envelope={entity_type:'daily_briefing',entity_id:date,operation,version,
      payload_schema_version:schema,payload:JSON.stringify(payload),device_id:'briefing-fixture-device'};
    const result=await request('/cloud/v1/sync/push',{envelopes:[envelope],request_id:'briefing-push-'+String(serial).padStart(8,'0')},acting);
    assert.equal(result.status,200,JSON.stringify(result.body));assert.equal(result.body.results[0].status,'accepted');
    return envelope;
  }
  async function today({acting=owner,error=null,route='mcp'}={}){
    const before=snapshot(),start=observer.records.length,get=app.store.get;
    const localReads=[];
    app.store.get=function(sql,...args){
      const row=get.call(this,sql,...args);
      if(sql.includes('FROM entities')&&args[1]==='daily_briefing'){
        localReads.push({sql,args,row:row?{...row}:null});
      }
      return row;
    };
    let response;
    try{
      const id=++rpcID;
      response=await request(route==='mcp'?'/cloud/mcp':'/cloud/v1/tools/call',
        route==='mcp'?{jsonrpc:'2.0',id,method:'tools/call',params:{name:'get_today',arguments:{}}}:
          {name:'get_today',arguments:{}},acting);
      if(route==='mcp'){
        assert.equal(response.status,200);assert.equal(response.body.id,id);assert.equal(response.body.error,undefined);
        response.result=response.body.result;
      }else response.result=response.body;
    }finally{app.store.get=get;}
    const after=snapshot();snapshots.push({before,after});
    assert.deepEqual(after,before,'Every briefing read must preserve all ten tables, HLC, receipts, audit and SQLite counters');
    assert.ok(localReads.length<=1,'At most one indexed briefing row lookup per invocation');
    assert.ok(localReads.every(r=>r.args[0]===acting.id),'The briefing lookup is account scoped');
    const processes=observer.records.slice(start);reads.push({acting:acting.id,route,error,lookups:localReads,
      processIndexes:processes.map(record=>observer.records.indexOf(record))});
    if(error){
      if(route==='mcp'){assert.equal(response.result.isError,true);assert.equal(response.result.content[0].text,error);}
      else{assert.ok(response.status>=400);assert.equal(response.body.error,error);}
      return {response,processes,lookups:localReads};
    }
    assert.equal(response.status,200);assert.equal(response.result.isError,false,JSON.stringify(response.result));
    const answer=JSON.parse(response.result.content[0].text);
    assert.deepEqual(Object.keys(answer).sort(),['briefing','logicalDay','summary','tasks']);
    return {answer,processes,lookups:localReads};
  }
  function assertInput(call,envelope,date=day){
    assert.equal(call.processes.length,1,'Exactly the captured daily row reaches the actual helper');
    const input=JSON.parse(call.processes[0].input);
    assert.deepEqual(input,{action:'read_daily_briefing',command_contract:contract,
      arguments:{id:date},device_id:'lorvex-cloud-server',envelopes:[envelope]});
    assert.equal(call.processes[0].code,0);assert.equal(call.processes[0].stderr,'');
    const output=JSON.parse(call.processes[0].stdout);
    assert.deepEqual(Object.keys(output).sort(),['command_contract','result']);
    assert.equal(output.command_contract,contract);assert.equal(output.result.date,date);
    return output.result;
  }
  const fake=source=>{
    const file=path.join(temp,'protocol-helper-'+String(++serial)+'.mjs');
    fs.writeFileSync(file,'#!'+process.execPath+'\n'+source+'\n',{mode:0o700});
    return file;
  };
  return {app,store:app.store,owner,foreign,push,today,snapshot,assertInput,observer,fake};
}

test('Briefing actual: stored multilingual text is materialized and trimmed by the original engine',async t=>{
  const f=await fixture(t),text=' \tשלום العربية 東京 😀 e\u0301\nSecond line\r\n ';
  const envelope=await f.push(text),call=await f.today();
  assert.equal(call.answer.briefing,'שלום العربية 東京 😀 é\nSecond line');
  assert.equal(call.answer.logicalDay,day);assert.equal(call.answer.summary,'All clear.');
  assert.deepEqual(call.answer.tasks,[]);
  assert.deepEqual(f.assertInput(call,envelope),{date:day,status:'materialized',
    briefing:'שלום العربية 東京 😀 é\nSecond line',reason:null});
});

test('Briefing actual: the resolved timezone day selects one row and ignores other days',async t=>{
  const f=await fixture(t,{clock:Date.parse('2026-12-04T23:30:00.000Z')});
  await f.push('Yesterday');const next=await f.push(' Tomorrow text ',{date:nextDay});
  const later=await f.today();assert.equal(later.answer.logicalDay,nextDay);
  assert.equal(later.answer.briefing,'Tomorrow text');f.assertInput(later,next,nextDay);
  f.store.writeEntity(f.owner.id,'preference','timezone',{key:'timezone',value:'Pacific/Honolulu',updated_at:stamp});
  const early=await f.today();assert.equal(early.answer.logicalDay,day);assert.equal(early.answer.briefing,'Yesterday');
});

test('Briefing actual: identical day identities remain isolated between accounts',async t=>{
  const f=await fixture(t),first=await f.push('Owner text'),second=await f.push('Foreign text',{acting:f.foreign});
  const owner=await f.today(),foreign=await f.today({acting:f.foreign});
  assert.equal(owner.answer.briefing,'Owner text');assert.equal(foreign.answer.briefing,'Foreign text');
  f.assertInput(owner,first);f.assertInput(foreign,second);
});

test('Briefing actual: next-call refresh and a preserved tombstone use current wire bytes',async t=>{
  const f=await fixture(t);await f.push('First note');assert.equal((await f.today()).answer.briefing,'First note');
  const second=await f.push(' Updated note '),updated=await f.today();
  assert.equal(updated.answer.briefing,'Updated note');f.assertInput(updated,second);
  const deleted=await f.push(null,{operation:'delete'}),absent=await f.today();
  assert.equal(absent.answer.briefing,null);
  assert.deepEqual(f.assertInput(absent,deleted),{date:day,status:'absent',briefing:null,reason:null});
});

test('Briefing actual: valid next schema materializes and further future schema stays explicitly deferred',async t=>{
  const f=await fixture(t),forward=await f.push('Forward known text',{schema:SCHEMA_VERSION+1,patch:{future_note:'Opaque untouched'}});
  const read=await f.today();assert.equal(read.answer.briefing,'Forward known text');f.assertInput(read,forward);
  const later=await f.push('Further future',{schema:SCHEMA_VERSION+2}),deferred=await f.today();
  assert.equal(deferred.answer.briefing,null);
  assert.deepEqual(f.assertInput(deferred,later),{date:day,status:'deferred',briefing:null,reason:'schema_too_new'});
});

test('Briefing actual: absent rows and default opt-out avoid subprocesses and preserve synchronous callers',async t=>{
  const f=await fixture(t),empty=await f.today();
  assert.equal(empty.answer.briefing,null);assert.equal(empty.processes.length,0);
  await f.push('Stored but not activated');
  process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT='';
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'unconfigured-briefing-helper');
  const before=f.snapshot(),direct=invokeCloudTool(f.store,f.owner.id,'get_today',{});
  assert.equal(typeof direct?.then,'undefined');assert.equal(direct.isError,false);
  assert.equal(JSON.parse(direct.content[0].text).briefing,null);assert.deepEqual(f.snapshot(),before);
  const optOut=await f.today();assert.equal(optOut.answer.briefing,null);
  assert.equal(optOut.processes.length,0);assert.equal(optOut.lookups.length,0);
});

test('Briefing actual: the read adds only briefing and preserves rich task state and both HTTP wrappers',async t=>{
  const f=await fixture(t);
  let task=f.store.writeEntity(f.owner.id,'task',idFor(1),{id:idFor(1),title:'Rich task',body:'Exact notes',
    status:'open',list_id:'inbox',priority:2,due_date:null,planned_date:day,available_from:null,
    archived_at:null,estimated_minutes:null,tags:[],defer_count:0,created_at:stamp,updated_at:stamp}).entity;
  const rich=JSON.parse(richContentPatch(task,{source:'Original document',plain_text:'שמור محفوظ'}).rich_content);
  rich.snapshot.values={answer:'Preserved answer',checked:true};
  task=f.store.writeEntity(f.owner.id,'task',task.id,{...task,rich_content:JSON.stringify(rich)}).entity;
  process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT='';
  const baseline=await f.today();assert.equal(baseline.answer.briefing,null);
  process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT=contract;
  await f.push('Visible briefing');
  const call=await f.today(),rest=await f.today({route:'rest'});
  assert.equal(call.answer.briefing,'Visible briefing');
  assert.deepEqual({...call.answer,briefing:null},baseline.answer);
  assert.deepEqual(rest.answer,call.answer);
  assert.equal(f.store.entity(f.owner.id,'task',task.id).rich_content,task.rich_content);
});

test('Briefing actual: original blank payload refusal is typed and never rewrites stored data',async t=>{
  const f=await fixture(t),envelope=await f.push(' \t\n '),call=await f.today();
  assert.equal(call.answer.briefing,null);
  assert.deepEqual(f.assertInput(call,envelope),{date:day,status:'refused',briefing:null,reason:'invalid_payload'});
});

test('Briefing transport: explicit configuration failures surface before the optional lookup',async t=>{
  const f=await fixture(t);
  process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT='not-an-enabled-contract';
  const wrong=await f.today({error:'daily_briefing_contract_unavailable'});
  assert.equal(wrong.lookups.length,0);assert.equal(wrong.processes.length,0);
  process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT=contract;
  delete process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
  const missing=await f.today({error:'daily_briefing_core_required',route:'rest'});
  assert.equal(missing.lookups.length,0);assert.equal(missing.processes.length,0);
});

test('Briefing transport: an explicitly mispaired old helper surfaces its real refusal',async t=>{
  assert.ok(oldExecutable,'A pinned original helper path is required');
  const f=await fixture(t,{helper:oldExecutable});await f.push('Ordinary stored text');
  const result=await f.today({error:'canonical_transition_rejected'});
  assert.equal(result.processes.length,1);assert.notEqual(result.processes[0].code,0);
});

test('Briefing transport: wrong acknowledgment day status and exported mutation fields are rejected',async t=>{
  const f=await fixture(t);await f.push('Stored text');
  const valid={command_contract:contract,result:{date:day,status:'materialized',briefing:'Protocol fixture',reason:null}};
  const variants=[
    {...valid,command_contract:'other_contract'},
    {...valid,result:{...valid.result,date:nextDay}},
    {...valid,result:{...valid.result,status:'unknown'}},
    {...valid,result:{...valid.result,status:'absent'}},
    {...valid,result:{...valid.result,status:'deferred',briefing:null,reason:'unrecognized_reason'}},
    {...valid,envelopes:[]},
    {...valid,result:{...valid.result,version:'unexpected'}},
  ];
  for(const response of variants){
    process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=f.fake('process.stdin.resume();process.stdin.on("end",()=>process.stdout.write('+JSON.stringify(JSON.stringify(response))+'));');
    const rejected=await f.today({error:'invalid_daily_briefing_response'});
    assert.equal(rejected.processes.length,1);
  }
});

test('Briefing transport: missing executable and invalid process output never become absence',async t=>{
  const f=await fixture(t);await f.push('Stored text');
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=path.join(os.tmpdir(),'missing-briefing-executable-'+process.pid);
  await f.today({error:'canonical_core_unavailable'});
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=f.fake('process.stdin.resume();process.stdin.on("end",()=>process.stdout.write("not-json"));');
  await f.today({error:'invalid_canonical_response'});
});

test('Briefing transport: the original fifteen-second timeout remains an error',async t=>{
  const f=await fixture(t);await f.push('Stored text');
  process.env.LORVEX_CANONICAL_CORE_EXECUTABLE=f.fake('process.stdin.resume();setInterval(()=>{},1000);');
  const call=await f.today({error:'canonical_transition_timeout'});
  assert.equal(call.processes.length,1);
});
