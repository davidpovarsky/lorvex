import test from 'node:test';
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createHash} from 'node:crypto';
import {mkdtempSync,mkdirSync,writeFileSync,existsSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {CloudStore,normalEmail} from './store.mjs';
import {invokeCloudTool} from './tools.mjs';

const origin='https://registration-process.example.invalid/cloud';
const now=Date.now();
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];
const digest=value=>createHash('sha256').update(value).digest('hex');
// Derive case variants from visibly reserved synthetic email constants.
const sameEmail='same@example.invalid';
const caseVariant=email=>email.replace(/(^|[@.])[a-z]/g,part=>part.toUpperCase());

// Each child runs the original HTTP server with its own original SQLite connection.
// Only scheduling after a real account SELECT returns absent is controlled.
// The SELECT, scrypt, INSERT, uniqueness constraint, response and session are real.
async function serverProcess(){
  const {writeSync,existsSync}=await import('node:fs');
  const config=JSON.parse(process.argv[1]);
  const {createCloudServer}=await import(config.module);
  const app=createCloudServer({dbFile:config.file,publicOrigin:config.origin,clock:()=>config.now});
  const emit=value=>writeSync(1,JSON.stringify(value)+'\n');
  const initialChanges=app.store.get('SELECT total_changes() AS n').n;
  let armed=config.gated;
  const original=app.store.account.bind(app.store);
  app.store.account=email=>{
    const account=original(email);
    if(armed&&!account){
      armed=false;
      emit({type:'absent',pid:process.pid,email,insideTransaction:app.store.inTransaction===true});
      const end=Date.now()+10000,waiter=new Int32Array(new SharedArrayBuffer(4));
      while(!existsSync(config.release)){
        if(Date.now()>=end)throw new Error('synthetic registration scheduling barrier timed out');
        Atomics.wait(waiter,0,0,5);
      }
    }
    return account;
  };
  process.once('SIGTERM',async()=>{
    const stats={totalChanges:app.store.get('SELECT total_changes() AS n').n-initialChanges,
      previousPhysical:app.store.previousPhysical,counter:app.store.counter};
    app.server.closeAllConnections();
    await app.close();emit({type:'closed',pid:process.pid,stats});process.exit(0);
  });
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  emit({type:'ready',pid:process.pid,port:app.server.address().port});
}

function startServer(config,dir,index){
  const child=spawn(process.execPath,['--input-type=module','--eval',
    '('+serverProcess.toString()+')()',JSON.stringify(config)],{stdio:['ignore','pipe','pipe']});
  const messages=[],waiters=[];let stdout='',stderr='',pending='',exit,stopped=false;
  child.stdout.setEncoding('utf8');child.stderr.setEncoding('utf8');
  child.stdout.on('data',chunk=>{
    stdout+=chunk;pending+=chunk;
    for(;;){
      const end=pending.indexOf('\n');if(end<0)break;
      const line=pending.slice(0,end);pending=pending.slice(end+1);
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
    for(const waiter of waiters.splice(0)){
      clearTimeout(waiter.timer);waiter.reject(new Error('server exited before '+waiter.type));
    }
  });
  child.on('error',error=>{
    for(const waiter of waiters.splice(0)){clearTimeout(waiter.timer);waiter.reject(error);}
  });
  const waitFor=type=>{
    const prior=messages.find(message=>message.type===type);if(prior)return Promise.resolve(prior);
    if(exit)return Promise.reject(new Error('server already exited'));
    return new Promise((resolve,reject)=>{
      const waiter={type,resolve,reject,timer:setTimeout(()=>reject(new Error('server did not report '+type)),15000)};
      waiters.push(waiter);
    });
  };
  return {child,messages,waitFor,release:()=>writeFileSync(config.release,'release\n'),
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
      assert.deepEqual(exit,{code:0,signal:null},'Every owned server must close cleanly');
    }};
}

async function fixture(t,count,{gated=true}={}){
  const evidence=process.env.LORVEX_REGISTRATION_EVIDENCE_DIR;
  if(evidence)mkdirSync(evidence,{recursive:true,mode:0o700});
  const dir=mkdtempSync(join(evidence||tmpdir(),'registration-')),file=join(dir,'synthetic.sqlite');
  const store=new CloudStore(file,{clock:()=>now,resource:origin+'/mcp'});
  const workers=[];let closed=false;
  const closeWorkers=async()=>{
    for(const worker of workers)worker.release();
    const stopped=await Promise.allSettled(workers.map(worker=>worker.stop()));
    for(const result of stopped)if(result.status==='rejected')throw result.reason;
  };
  t.after(async()=>{
    await closeWorkers();
    if(!closed){store.close();closed=true;}
    const reopened=new CloudStore(file,{clock:()=>now,resource:origin+'/mcp'});
    assert.equal(reopened.get('PRAGMA integrity_check').integrity_check,'ok');
    assert.deepEqual(reopened.all('PRAGMA foreign_key_check'),[]);
    reopened.close();
    if(!evidence)rmSync(dir,{recursive:true,force:true});
  });
  for(let i=0;i<count;i++){
    const worker=startServer({module:new URL('./server.mjs',import.meta.url).href,file,origin,now,
      gated,release:join(dir,'release-'+i)},dir,i);
    workers.push(worker);worker.ready=await worker.waitFor('ready');
  }
  assert.equal(new Set(workers.map(worker=>worker.ready.pid)).size,count);
  const post=async(worker,email,password)=>{
    const response=await fetch('http://127.0.0.1:'+worker.ready.port+'/cloud/v1/auth/register',{
      method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({email,password}),
      signal:AbortSignal.timeout(20000)});
    return {status:response.status,body:await response.json()};
  };
  const me=async(worker,token)=>{
    const response=await fetch('http://127.0.0.1:'+worker.ready.port+'/cloud/v1/account/me',{
      headers:{authorization:'Bearer '+token},signal:AbortSignal.timeout(20000)});
    return {status:response.status,body:await response.json()};
  };
  const snapshot=()=>({
    rows:Object.fromEntries(tables.map(name=>[name,store.all('SELECT * FROM '+name+' ORDER BY rowid')])),
    previousPhysical:store.previousPhysical,counter:store.counter
  });
  const releaseAfterRealAbsentReads=async()=>{
    const observed=await Promise.all(workers.map(worker=>worker.waitFor('absent')));
    for(const row of observed)assert.equal(row.insideTransaction,false);
    for(const worker of workers)worker.release();
    return observed;
  };
  return {dir,store,workers,post,me,snapshot,closeWorkers,releaseAfterRealAbsentReads};
}
function unchangedOutsideRegistration(before,after){
  for(const name of tables.filter(name=>!['accounts','tokens'].includes(name)))
    assert.deepEqual(after.rows[name],before.rows[name],name+' must remain exact');
  assert.equal(after.previousPhysical,before.previousPhysical);
  assert.equal(after.counter,before.counter);
}

for(const count of [2,3,4])for(const normalizedCollision of [false,true]){
  test(count+' actual HTTP processes register one '+(normalizedCollision?'case/whitespace-normalized':'identical')+' account',async t=>{
    const f=await fixture(t,count),before=f.snapshot();
    const variants=[sameEmail,' '+caseVariant(sameEmail)+' ',sameEmail.toUpperCase(),'\t'+caseVariant(sameEmail).replace(/^Same/,'same')+'\n'];
    const passwords=Array.from({length:count},(_,i)=>'Synthetic registration password '+i);
    const emails=Array.from({length:count},(_,i)=>normalizedCollision?variants[i]:variants[0]);
    const requests=f.workers.map((worker,i)=>f.post(worker,emails[i],passwords[i]));
    const absent=await f.releaseAfterRealAbsentReads();
    assert.ok(absent.every(row=>row.email==='same@example.invalid'));
    const answers=await Promise.all(requests),after=f.snapshot();
    const winners=answers.map((answer,i)=>({answer,i})).filter(row=>row.answer.status===201);
    assert.equal(winners.length,1,'Exactly one original registration must succeed');
    assert.equal(after.rows.accounts.length,1);assert.equal(after.rows.tokens.length,1);
    const {answer:winner,i}=winners[0],account=after.rows.accounts[0],token=after.rows.tokens[0];
    assert.equal(account.email,'same@example.invalid');assert.equal(account.id,winner.body.user.id);
    assert.equal(token.account_id,account.id);assert.equal(token.client_id,null);
    assert.equal(token.scopes,'lorvex.read lorvex.write offline_access');
    assert.equal(token.access_hash,digest(winner.body.access_token));
    assert.equal(token.refresh_hash,digest(winner.body.refresh_token));
    assert.equal(Buffer.from(account.salt,'base64url').length,24);
    assert.equal(Buffer.from(account.verifier,'base64url').length,64);
    assert.equal(f.store.login(' '+caseVariant(sameEmail).replace('Example','EXAMPLE')+' ',passwords[i]).id,account.id);
    assert.deepEqual(await f.me(f.workers[i],winner.body.access_token),{
      status:200,body:{user:{id:account.id,email:account.email,timezone:account.timezone},sync:'ready'}});
    unchangedOutsideRegistration(before,after);
    await f.closeWorkers();
    for(let n=0;n<count;n++){
      const stats=f.workers[n].messages.find(message=>message.type==='closed').stats;
      assert.equal(stats.totalChanges,n===i?2:0,'Only winning account and its session may be inserted');
    }
    const summary={count,normalizedCollision,pids:f.workers.map(worker=>worker.ready.pid),
      observedAbsent:absent.length,statuses:answers.map(answer=>answer.status),
      errorCodes:answers.filter(answer=>answer.status!==201).map(answer=>answer.body.error),
      accounts:after.rows.accounts.length,sessions:after.rows.tokens.length};
    writeFileSync(join(f.dir,'outcome.json'),JSON.stringify(summary,null,2)+'\n');
    console.log('REGISTRATION_PROCESS '+JSON.stringify(summary));
    for(const [n,answer] of answers.entries())if(n!==i){
      assert.equal(answer.status,409,'Concurrent duplicate is the existing account_exists conflict');
      assert.deepEqual(answer.body,{error:'account_exists'});
    }
  });
}

test('four independently registered accounts remain separate with one session each',async t=>{
  const f=await fixture(t,4),before=f.snapshot();
  const requests=f.workers.map((worker,i)=>f.post(worker,'person'+i+'@example.invalid','Distinct synthetic password '+i));
  await f.releaseAfterRealAbsentReads();
  const answers=await Promise.all(requests),after=f.snapshot();
  assert.ok(answers.every(answer=>answer.status===201));
  assert.equal(after.rows.accounts.length,4);assert.equal(after.rows.tokens.length,4);
  assert.equal(new Set(after.rows.accounts.map(row=>row.id)).size,4);
  for(let i=0;i<4;i++){
    assert.equal(answers[i].body.user.email,'person'+i+'@example.invalid');
    const session=after.rows.tokens.find(row=>row.access_hash===digest(answers[i].body.access_token));
    assert.equal(session.account_id,answers[i].body.user.id);
    const me=await f.me(f.workers[i],answers[i].body.access_token);
    assert.equal(me.status,200);assert.equal(me.body.user.id,answers[i].body.user.id);
  }
  unchangedOutsideRegistration(before,after);
  await f.closeWorkers();
  for(const worker of f.workers)assert.equal(worker.messages.find(message=>message.type==='closed').stats.totalChanges,2);
  console.log('REGISTRATION_DISTINCT '+JSON.stringify({pids:f.workers.map(w=>w.ready.pid),accounts:4,sessions:4}));
});

test('existing account, verifier, session and rich rows remain exact on ordinary normalized duplicates',async t=>{
  const f=await fixture(t,1,{gated:false});
  const old=f.store.createAccount(caseVariant('existing@example.invalid'),'Original synthetic account password');
  const session=f.store.issueToken(old.id);
  invokeCloudTool(f.store,old.id,'create_task',{title:'משימה محفوظة 😀',rich_source:'Original document',
    rich_plain_text:'שמור محفوظ',request_id:'protected-rich-seed'});
  const before=f.snapshot();
  const answer=await f.post(f.workers[0],'  EXISTING@example.invalid  ','Different synthetic registration password');
  assert.deepEqual(answer,{status:409,body:{error:'account_exists'}});
  assert.deepEqual(f.snapshot(),before);
  assert.equal(f.store.login('existing@example.invalid','Original synthetic account password').id,old.id);
  assert.equal((await f.me(f.workers[0],session.access_token)).body.user.id,old.id);
  await f.closeWorkers();
  assert.equal(f.workers[0].messages.find(message=>message.type==='closed').stats.totalChanges,0);
});

test('original signup validation rejects invalid ordinary inputs without any database writes',async t=>{
  const f=await fixture(t,1,{gated:false}),before=f.snapshot();
  for(const [email,password] of [
    ['not-an-email','Synthetic valid password'],[null,'Synthetic valid password'],
    ['x'.repeat(251)+'@example.invalid','Synthetic valid password'],
    ['valid@example.invalid','short'],['valid@example.invalid','x'.repeat(257)],
    ['valid@example.invalid',null]
  ]){
    const answer=await f.post(f.workers[0],email,password);
    assert.deepEqual(answer,{status:422,body:{error:'invalid_signup'}});
    assert.deepEqual(f.snapshot(),before);
  }
  await f.closeWorkers();
  assert.equal(f.workers[0].messages.find(message=>message.type==='closed').stats.totalChanges,0);
});

test('an unrelated original SQLite account-insert failure is not reported as a duplicate',async t=>{
  const f=await fixture(t,1,{gated:false});
  f.store.run("CREATE TRIGGER synthetic_registration_failure BEFORE INSERT ON accounts BEGIN SELECT RAISE(ABORT,'synthetic storage failure'); END");
  const before=f.snapshot(),answer=await f.post(f.workers[0],'ordinary@example.invalid','Synthetic valid password');
  assert.deepEqual(answer,{status:500,body:{error:'internal_error'}});
  assert.deepEqual(f.snapshot(),before);
  await f.closeWorkers();
  assert.equal(f.workers[0].messages.find(message=>message.type==='closed').stats.totalChanges,0);
});
