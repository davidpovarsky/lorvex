import test from 'node:test';
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {mkdtempSync,mkdirSync,writeFileSync,existsSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {once} from 'node:events';
import {CloudStore} from './store.mjs';
import {invokeCloudTool} from './tools.mjs';

const origin='https://sync-process.example.invalid/cloud';
const now=Date.parse('2026-12-04T10:00:00.000Z');
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));

// Every child is an independent OS process running the unchanged HTTP server and
// SQLite implementation. Only scheduling immediately before its first original
// transaction is controlled; no SQL result, receipt, envelope or response is mocked.
async function serverProcess(){
  const {writeSync,existsSync}=await import('node:fs');
  const config=JSON.parse(process.argv[1]);
  const {createCloudServer}=await import(config.module);
  const app=createCloudServer({dbFile:config.file,publicOrigin:config.origin,clock:()=>config.now});
  const emit=value=>writeSync(1,JSON.stringify(value)+'\n');
  let armed=config.gated;
  const rendezvous=()=>{
    const end=Date.now()+10000,waiter=new Int32Array(new SharedArrayBuffer(4));
    while(!existsSync(config.release)){
      if(Date.now()>=end)throw new Error('synthetic scheduling barrier timed out');
      Atomics.wait(waiter,0,0,5);
    }
  };
  const original=app.store.tx.bind(app.store);
  app.store.tx=fn=>{
    if(armed===true){armed=false;emit({type:'paused',pid:process.pid});rendezvous();}
    return original(fn);
  };
  // Legacy upgrade originally returns before tx. Observe the real SELECT result
  // without replacing it, and pause only if the read is outside a transaction.
  // Once the implementation protects that read, it can finish normally; this
  // harness never waits for multiple writers to enter one locked transaction.
  const originalGet=app.store.get.bind(app.store);
  app.store.get=(sql,...args)=>{
    const value=originalGet(sql,...args);
    if(armed==='receipt'&&sql==='SELECT response FROM receipts WHERE account_id=? AND request_id=?'){
      armed=false;const inside=app.store.inTransaction===true;
      emit({type:'receipt_checkpoint',pid:process.pid,inside});
      if(!inside)rendezvous();
    }
    return value;
  };
  process.once('SIGTERM',async()=>{
    app.server.closeAllConnections();
    await app.close();emit({type:'closed',pid:process.pid});process.exit(0);
  });
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  emit({type:'ready',pid:process.pid,port:app.server.address().port});
}

function startServer(config,dir,index){
  const child=spawn(process.execPath,['--input-type=module','--eval',
    '('+serverProcess.toString()+')()',JSON.stringify(config)],
    {stdio:['ignore','pipe','pipe']});
  const messages=[],waiters=[];let stdout='',stderr='',pending='',exit;
  child.stdout.setEncoding('utf8');child.stderr.setEncoding('utf8');
  child.stdout.on('data',chunk=>{
    stdout+=chunk;pending+=chunk;
    for(;;){
      const end=pending.indexOf('\n');if(end<0)break;
      const line=pending.slice(0,end);pending=pending.slice(end+1);
      if(!line.trim())continue;
      let message;try{message=JSON.parse(line);}catch{continue;}
      messages.push(message);
      for(const waiter of [...waiters])if(waiter.type===message.type){
        clearTimeout(waiter.timer);waiters.splice(waiters.indexOf(waiter),1);waiter.resolve(message);
      }
    }
  });
  child.stderr.on('data',chunk=>{stderr+=chunk;});
  child.on('exit',(code,signal)=>{
    exit={code,signal};
    for(const waiter of waiters.splice(0)){clearTimeout(waiter.timer);waiter.reject(new Error('server exited before '+waiter.type+': '+JSON.stringify(exit)));}
  });
  child.on('error',error=>{for(const waiter of waiters.splice(0)){clearTimeout(waiter.timer);waiter.reject(error);}});
  const waitFor=type=>{
    const prior=messages.find(message=>message.type===type);if(prior)return Promise.resolve(prior);
    if(exit)return Promise.reject(new Error('server already exited'));
    return new Promise((resolve,reject)=>{
      const waiter={type,resolve,reject,timer:setTimeout(()=>reject(new Error('server did not report '+type)),15000)};
      waiters.push(waiter);
    });
  };
  let stopped=false;
  return {child,waitFor,release:()=>writeFileSync(config.release,'release\n'),
    async stop(){
      if(stopped)return;stopped=true;writeFileSync(config.release,'release\n');
      if(!exit){
        const ended=once(child,'exit');child.kill('SIGTERM');
        const done=await Promise.race([ended.then(()=>true),delay(3000).then(()=>false)]);
        if(!done){child.kill('SIGKILL');await ended;}
      }
      writeFileSync(join(dir,'server-'+index+'.stdout'),stdout);
      writeFileSync(join(dir,'server-'+index+'.stderr'),stderr);
      writeFileSync(join(dir,'server-'+index+'.json'),JSON.stringify({pid:child.pid,messages,exit},null,2)+'\n');
      assert.deepEqual(exit,{code:0,signal:null},'every owned server must close cleanly');
    }};
}

async function fixture(t,count,{gated=true}={}){
  const evidence=process.env.LORVEX_PARALLEL_EVIDENCE_DIR;
  if(evidence)mkdirSync(evidence,{recursive:true,mode:0o700});
  const dir=mkdtempSync(join(evidence||tmpdir(),'sync-process-'));
  const file=join(dir,'synthetic.sqlite');
  const store=new CloudStore(file,{clock:()=>now,resource:origin+'/mcp'});
  const account=store.createAccount('owner@example.invalid','Synthetic process test password');
  const other=store.createAccount('foreign@example.invalid','Synthetic foreign process password');
  const token=store.issueToken(account.id).access_token,otherToken=store.issueToken(other.id).access_token;
  const create=(who,title)=>JSON.parse(invokeCloudTool(store,who,'create_task',{
    title,notes:'עברית العربية 😀',rich_source:'Original task content',rich_plain_text:'Original text'
  }).content[0].text).task;
  const task=create(account.id,'Original task'),foreign=create(other.id,'Foreign task');
  const initial=store.get('SELECT * FROM entities WHERE account_id=? AND entity_id=?',account.id,task.id);
  const foreignBefore=JSON.stringify(store.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',other.id));
  const workers=[];let next=0,closed=false;
  async function launch(n,gate){
    const added=[];
    for(let i=0;i<n;i++){
      const index=next++,worker=startServer({module:new URL('./server.mjs',import.meta.url).href,file,origin,now,
        gated:gate,release:join(dir,'release-'+index)},dir,index);
      workers.push(worker);added.push(worker);
    }
    await Promise.all(added.map(async worker=>{worker.ready=await worker.waitFor('ready');}));
    assert.equal(new Set(added.map(worker=>worker.ready.pid)).size,n);
    return added;
  }
  t.after(async()=>{
    for(const worker of workers)worker.release();
    const stopped=await Promise.allSettled(workers.map(worker=>worker.stop()));
    if(!closed){store.close();closed=true;}
    const reopened=new CloudStore(file,{clock:()=>now,resource:origin+'/mcp'});
    assert.equal(reopened.get('PRAGMA integrity_check').integrity_check,'ok');
    assert.deepEqual(reopened.all('PRAGMA foreign_key_check'),[]);
    reopened.close();
    for(const result of stopped)if(result.status==='rejected')throw result.reason;
    if(!evidence)rmSync(dir,{recursive:true,force:true});
  });
  const active=await launch(count,gated);
  const push=async(worker,body,auth=token,signal)=>{
    const response=await fetch('http://127.0.0.1:'+worker.ready.port+'/cloud/v1/sync/push',{
      method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+auth},
      body:JSON.stringify(body),signal});
    return {status:response.status,body:await response.json()};
  };
  const wire=(label,index=0)=>{
    const version=String(now+100+index)+'_0000_1234567890abcdef';
    return {...store.wire(initial),version,payload:JSON.stringify({...JSON.parse(initial.payload),
      title:label,version,updated_at:new Date(now+100+index).toISOString()}),device_id:'synthetic-process-device'};
  };
  const state=()=>({
    changes:store.all('SELECT * FROM changes WHERE account_id=? ORDER BY seq',account.id),
    receipts:store.all('SELECT * FROM receipts WHERE account_id=? ORDER BY request_id',account.id),
    audit:store.all('SELECT * FROM audit WHERE account_id=? ORDER BY seq',account.id),
    entities:store.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',account.id)
  });
  const record=(label,value)=>{writeFileSync(join(dir,label+'.json'),JSON.stringify(value,null,2)+'\n');
    console.log('SYNC_PROCESS_PROOF '+JSON.stringify({label,processes:active.map(w=>w.ready.pid),...value}));};
  const unchangedForeign=()=>assert.equal(JSON.stringify(store.all(
    'SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id',other.id)),foreignBefore);
  async function together(bodies,auths){
    const pending=active.map((worker,index)=>push(worker,bodies[index],auths?.[index]??token));
    // Keep rejection handlers attached while waiting for the deterministic rendezvous.
    const settled=Promise.all(pending);settled.catch(()=>{});
    await Promise.all(active.map(worker=>worker.waitFor(gated==='receipt'?'receipt_checkpoint':'paused')));
    active.forEach(worker=>worker.release());
    return settled;
  }
  return {store,dir,account,other,token,otherToken,task,foreign,initial,active,workers,launch,push,wire,state,record,unchangedForeign,together};
}

for(const count of [2,3,4]){
  test(count+' real HTTP processes replay one simultaneous identical sync request exactly',async t=>{
    const f=await fixture(t,count),before=f.state();
    const body={request_id:'identical-process-request-'+count,envelopes:[f.wire('One accepted edit')]};
    const outcomes=await f.together(Array.from({length:count},()=>body));
    const after=f.state();
    f.record('identical',{outcomes,changeDelta:after.changes.length-before.changes.length,
      receiptDelta:after.receipts.length-before.receipts.length,auditDelta:after.audit.length-before.audit.length});
    assert.equal(after.changes.length-before.changes.length,1);
    assert.equal(after.receipts.length-before.receipts.length,1);
    assert.equal(after.audit.length,before.audit.length);f.unchangedForeign();
    assert.ok(outcomes.every(outcome=>outcome.status===200),'every identical request must replay successfully');
    for(const outcome of outcomes)assert.deepEqual(outcome,outcomes[0]);
    assert.equal(outcomes[0].body.results[0].status,'accepted');
    const replay=await f.push(f.active[0],body);assert.deepEqual(replay,outcomes[0]);
    assert.deepEqual(f.state(),after);
  });

  test(count+' real HTTP processes reject conflicting payload reuse with the original public conflict',async t=>{
    const f=await fixture(t,count),before=f.state();
    const bodies=Array.from({length:count},(_,index)=>({
      request_id:'conflicting-process-request-'+count,envelopes:[f.wire('Contender '+index,index)]
    }));
    const outcomes=await f.together(bodies),after=f.state();
    f.record('conflict',{outcomes,changeDelta:after.changes.length-before.changes.length,
      receiptDelta:after.receipts.length-before.receipts.length});
    assert.equal(after.changes.length-before.changes.length,1);
    assert.equal(after.receipts.length-before.receipts.length,1);f.unchangedForeign();
    assert.equal(outcomes.filter(outcome=>outcome.status===200).length,1);
    assert.equal(outcomes.filter(outcome=>outcome.status===409&&outcome.body.error==='idempotency_conflict').length,count-1);
    const winner=outcomes.findIndex(outcome=>outcome.status===200);
    assert.equal(f.store.entity(f.account.id,'task',f.task.id).title,'Contender '+winner);
  });

  test(count+' real HTTP processes preserve guarded-write winners and old-client rich content',async t=>{
    const f=await fixture(t,count),before=f.state(),originalRich=JSON.parse(f.initial.payload).rich_content;
    const bodies=Array.from({length:count},(_,index)=>{
      const envelope=f.wire('Guarded '+index,index),payload=JSON.parse(envelope.payload);
      delete payload.rich_content;envelope.payload=JSON.stringify(payload);envelope.payload_schema_version=3;
      return {request_id:'guarded-process-request-'+count+'-'+index,envelopes:[envelope],
        expected_versions:{['task:'+f.task.id]:f.initial.version}};
    });
    const outcomes=await f.together(bodies),after=f.state();
    f.record('guarded',{outcomes,changeDelta:after.changes.length-before.changes.length,
      receiptDelta:after.receipts.length-before.receipts.length});
    assert.ok(outcomes.every(outcome=>outcome.status===200));
    assert.equal(outcomes.filter(outcome=>outcome.body.results[0].status==='accepted').length,1);
    assert.equal(outcomes.filter(outcome=>outcome.body.results[0].status==='stale').length,count-1);
    assert.equal(after.changes.length-before.changes.length,1);
    assert.equal(after.receipts.length-before.receipts.length,count);
    const current=f.store.entity(f.account.id,'task',f.task.id);
    assert.equal(current.rich_content,originalRich);f.unchangedForeign();
    for(const outcome of outcomes.filter(outcome=>outcome.body.results[0].status==='stale')){
      assert.equal(outcome.body.results[0].winner.version,current.version);
      assert.equal(JSON.parse(outcome.body.results[0].winner.payload).rich_content,originalRich);
    }
  });
}

test('legacy accepted sync receipts upgrade and replay through four independent HTTP processes',async t=>{
  const f=await fixture(t,4,{gated:'receipt'}),envelope=f.wire('Legacy accepted edit');
  const request={request_id:'legacy-process-request',envelopes:[envelope]};
  const original=f.store.push(f.account.id,request.envelopes,request.request_id);
  f.store.run('UPDATE receipts SET response=? WHERE account_id=? AND request_id=?',
    JSON.stringify(original),f.account.id,request.request_id);
  const before=f.state();
  const outcomes=await f.together(f.active.map(()=>request));
  f.record('legacy',{outcomes});
  for(const outcome of outcomes)assert.deepEqual(outcome,{status:200,body:original});
  const after=f.state();
  assert.deepEqual(after.changes,before.changes);assert.deepEqual(after.entities,before.entities);
  assert.deepEqual(after.audit,before.audit);assert.equal(after.receipts.length,before.receipts.length);
  const stored=JSON.parse(after.receipts[0].response);
  assert.ok(stored.request_fingerprint);assert.deepEqual(stored.sync_response,original);
  f.unchangedForeign();
});

test('lost HTTP response is recovered from the same receipt after all server processes restart',async t=>{
  const f=await fixture(t,2),before=f.state(),controller=new AbortController();
  const body={request_id:'lost-response-process-request',envelopes:[f.wire('Persist after disconnect')]};
  const pending=f.push(f.active[0],body,f.token,controller.signal).then(value=>({value}),error=>({error:error.name}));
  await f.active[0].waitFor('paused');controller.abort();f.active[0].release();
  assert.equal((await pending).error,'AbortError');
  const deadline=Date.now()+5000;
  while(!f.store.get('SELECT 1 present FROM receipts WHERE account_id=? AND request_id=?',f.account.id,body.request_id)){
    assert.ok(Date.now()<deadline,'original server must finish the consumed request');await delay(10);
  }
  const committed=f.state();
  assert.equal(committed.changes.length-before.changes.length,1);
  assert.equal(committed.receipts.length-before.receipts.length,1);
  const original=JSON.parse(committed.receipts[0].response).sync_response;
  await Promise.all(f.active.map(worker=>worker.stop()));
  const restarted=await f.launch(2,false);
  const outcomes=await Promise.all(restarted.map(worker=>f.push(worker,body)));
  for(const outcome of outcomes)assert.deepEqual(outcome,{status:200,body:original});
  assert.deepEqual(f.state(),committed);f.unchangedForeign();
  f.record('lost-response-restart',{outcomes,initialPids:f.active.map(w=>w.ready.pid),restartedPids:restarted.map(w=>w.ready.pid)});
});

test('account-scoped request IDs remain independent across four real HTTP processes',async t=>{
  const f=await fixture(t,4),sameId='account-scoped-process-request';
  const own=f.wire('Owner scoped edit');
  const foreignRow=f.store.get('SELECT * FROM entities WHERE account_id=? AND entity_id=?',f.other.id,f.foreign.id);
  const foreignPayload=JSON.parse(foreignRow.payload),foreignVersion=String(now+200)+'_0000_1234567890abcdef';
  const foreign={...f.store.wire(foreignRow),version:foreignVersion,
    payload:JSON.stringify({...foreignPayload,title:'Foreign scoped edit',version:foreignVersion})};
  const bodies=[{request_id:sameId,envelopes:[own]},{request_id:sameId,envelopes:[foreign]},
    {request_id:'independent-owner-request',envelopes:[own]},{request_id:'independent-foreign-request',envelopes:[foreign]}];
  const outcomes=await f.together(bodies,[f.token,f.otherToken,f.token,f.otherToken]);
  f.record('accounts',{outcomes});
  assert.ok(outcomes.every(outcome=>outcome.status===200));
  assert.equal(f.store.entity(f.account.id,'task',f.task.id).title,'Owner scoped edit');
  assert.equal(f.store.entity(f.other.id,'task',f.foreign.id).title,'Foreign scoped edit');
  assert.equal(f.store.entity(f.account.id,'task',f.foreign.id),null);
  assert.equal(f.store.entity(f.other.id,'task',f.task.id),null);
  assert.equal(f.store.get('SELECT count(*) n FROM receipts WHERE request_id=?',sameId).n,2);
});

test('simultaneous legacy receipt upgrades bind one expected-version fingerprint',async t=>{
  const f=await fixture(t,4,{gated:'receipt'}),envelope=f.wire('Legacy guarded edit');
  const requestId='legacy-fingerprint-process-request';
  const accepted=f.store.push(f.account.id,[envelope],requestId);
  f.store.run('UPDATE receipts SET response=? WHERE account_id=? AND request_id=?',
    JSON.stringify(accepted),f.account.id,requestId);
  const before=f.state();
  const bodies=f.active.map((_,index)=>({request_id:requestId,envelopes:[envelope],
    expected_versions:{['task:'+f.task.id]:index===0?null:String(now+index)+'_0000_1234567890abcdef'}}));
  const outcomes=await f.together(bodies);
  f.record('legacy-fingerprint',{outcomes});
  assert.deepEqual(f.state().changes,before.changes);
  assert.deepEqual(f.state().entities,before.entities);
  assert.equal(f.state().receipts.length,before.receipts.length);
  assert.equal(outcomes.filter(outcome=>outcome.status===200).length,1);
  assert.equal(outcomes.filter(outcome=>outcome.status===409&&outcome.body.error==='idempotency_conflict').length,3);
  const winner=outcomes.findIndex(outcome=>outcome.status===200);
  assert.deepEqual(await f.push(f.active[0],bodies[winner]),outcomes[winner]);f.unchangedForeign();
});

test('unverifiable legacy receipts retain reconciliation refusal without writes across processes',async t=>{
  const f=await fixture(t,4,{gated:false}),envelope=f.wire('Never accepted');
  const request={request_id:'unverified-legacy-process-request',envelopes:[envelope]};
  f.store.run('INSERT INTO receipts(account_id,request_id,response,created) VALUES(?,?,?,?)',
    f.account.id,request.request_id,JSON.stringify({results:[{status:'accepted',seq:99999999}]}),now);
  const before=f.state();
  const outcomes=await Promise.all(f.active.map(worker=>f.push(worker,request)));
  f.record('legacy-unverified',{outcomes});
  for(const outcome of outcomes)assert.deepEqual(outcome,{status:409,body:{error:'idempotency_reconciliation_required'}});
  assert.deepEqual(f.state(),before);f.unchangedForeign();
});
