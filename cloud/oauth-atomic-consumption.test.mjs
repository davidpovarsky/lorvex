import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {Worker} from 'node:worker_threads';
import {CloudStore} from './store.mjs';

const resource='https://atomic.example.invalid/cloud/mcp';
const verifier='v'.repeat(64);
const challenge=createHash('sha256').update(verifier).digest('base64url');
const redirect='https://chatgpt.com/aip/atomic-test-callback';
const scopes='lorvex.read lorvex.write offline_access';

function fixture(t){
  const dir=mkdtempSync(join(tmpdir(),'lorvex-oauth-atomic-'));
  const file=join(dir,'test.sqlite');
  const timeBuffer=new SharedArrayBuffer(BigInt64Array.BYTES_PER_ELEMENT);
  const time=new BigInt64Array(timeBuffer);
  Atomics.store(time,0,BigInt(Date.parse('2026-12-04T06:00:00.000Z')));
  const store=new CloudStore(file,{clock:()=>Number(Atomics.load(time,0)),resource});
  t.after(()=>{store.close();rmSync(dir,{recursive:true,force:true});});
  const account=store.createAccount('atomic@example.invalid','Synthetic atomic OAuth password');
  const client=store.registerClient([redirect],'Synthetic atomic OAuth client');
  const pending=()=>store.beginOAuth(client.client_id,redirect,challenge,'synthetic-state',scopes,resource);
  const code=()=>store.approveOAuth(pending(),account.id).code;
  return {store,file,timeBuffer,time,account,client,pending,code};
}

// A separate worker owns a real independent SQLite connection. Pause only the
// scheduling boundary immediately before its original transaction, allowing
// the main connection to consume/revoke the same grant first. No query/result,
// clock validation or transaction implementation is mocked.
async function pausedOperation(t,f,method,args){
  const gateBuffer=new SharedArrayBuffer(Int32Array.BYTES_PER_ELEMENT);
  const gate=new Int32Array(gateBuffer);
  const program=async function(){
    const {parentPort,workerData}=require('node:worker_threads');
    const {CloudStore}=await import(workerData.module);
    const gate=new Int32Array(workerData.gateBuffer);
    const time=new BigInt64Array(workerData.timeBuffer);
    const store=new CloudStore(workerData.file,{
      clock:()=>Number(Atomics.load(time,0)),resource:workerData.resource
    });
    const original=store.tx.bind(store);let first=true;
    store.tx=fn=>{
      if(first){
        first=false;parentPort.postMessage({type:'paused'});
        if(Atomics.wait(gate,0,0,5000)==='timed-out')
          throw new Error('synthetic transaction scheduling timeout');
      }
      return original(fn);
    };
    let outcome;
    try{store[workerData.method](...workerData.args);outcome={ok:true};}
    catch(error){outcome={ok:false,status:error.status??null,code:error.message};}
    finally{store.close();}
    parentPort.postMessage({type:'outcome',outcome});
  };
  const worker=new Worker('('+program.toString()+')()',{
    eval:true,workerData:{module:new URL('./store.mjs',import.meta.url).href,
      file:f.file,resource,timeBuffer:f.timeBuffer,gateBuffer,method,args}
  });
  let readyResolve,readyReject,resultResolve,resultReject,finished=false;
  const ready=new Promise((resolve,reject)=>{readyResolve=resolve;readyReject=reject;});
  const result=new Promise((resolve,reject)=>{resultResolve=resolve;resultReject=reject;});
  // Avoid an unhandled secondary rejection if worker startup fails.
  result.catch(()=>{});
  worker.on('message',message=>{
    if(message.type==='paused')readyResolve();
    if(message.type==='outcome'){finished=true;resultResolve(message.outcome);}
  });
  worker.on('error',error=>{readyReject(error);resultReject(error);});
  worker.on('exit',code=>{
    if(!finished){const error=new Error('synthetic worker exited before outcome: '+code);readyReject(error);resultReject(error);}
  });
  const release=()=>{Atomics.store(gate,0,1);Atomics.notify(gate,0);};
  t.after(async()=>{release();await worker.terminate();});
  await ready;
  return {release,result};
}

function invalid(outcome,code='invalid_grant'){
  assert.equal(outcome.ok,false,'the paused grant must not produce another authorization');
  assert.equal(outcome.status,400);
  assert.equal(outcome.code,code);
}

for(const kind of ['OAuth','native account']){
  test(kind+' refresh is single-use across real SQLite connections',async t=>{
    const f=fixture(t),clientId=kind==='OAuth'?f.client.client_id:null;
    const initial=f.store.issueToken(f.account.id,clientId,scopes,resource);
    const paused=await pausedOperation(t,f,'refresh',[initial.refresh_token,clientId,resource]);
    const winner=f.store.refresh(initial.refresh_token,clientId,resource);
    paused.release();invalid(await paused.result);
    assert.equal(f.store.authenticate(winner.access_token).account_id,f.account.id);
    assert.equal(f.store.get('SELECT COUNT(*) n FROM tokens').n,1);
    assert.throws(()=>f.store.authenticate(initial.access_token),/unauthorized/);
    assert.throws(()=>f.store.refresh(initial.refresh_token,clientId,resource),/invalid_grant/);
  });
}

test('refresh cannot resurrect a grant revoked by another SQLite connection',async t=>{
  const f=fixture(t),clientId=f.client.client_id;
  const initial=f.store.issueToken(f.account.id,clientId,scopes,resource);
  const paused=await pausedOperation(t,f,'refresh',[initial.refresh_token,clientId,resource]);
  f.store.revokeOAuth(initial.refresh_token,clientId);
  paused.release();invalid(await paused.result);
  assert.equal(f.store.get('SELECT COUNT(*) n FROM tokens').n,0);
  assert.throws(()=>f.store.authenticate(initial.access_token),/unauthorized/);
});

test('authorization-code exchange is single-use across real SQLite connections',async t=>{
  const f=fixture(t),code=f.code(),args=[code,f.client.client_id,redirect,verifier,resource];
  const paused=await pausedOperation(t,f,'exchange',args);
  const winner=f.store.exchange(...args);
  paused.release();invalid(await paused.result);
  assert.equal(f.store.authenticate(winner.access_token).account_id,f.account.id);
  assert.equal(f.store.get('SELECT COUNT(*) n FROM tokens').n,1);
  assert.equal(f.store.get('SELECT COUNT(*) n FROM oauth_codes').n,0);
});

test('one pending consent cannot authorize two different accounts across SQLite connections',async t=>{
  const f=fixture(t),request=f.pending();
  const second=f.store.createAccount('second@example.invalid','Synthetic second account password');
  const paused=await pausedOperation(t,f,'approveOAuth',[request,f.account.id]);
  const winner=f.store.approveOAuth(request,second.id);
  paused.release();invalid(await paused.result,'expired_oauth_request');
  assert.equal(f.store.get('SELECT COUNT(*) n FROM oauth_requests').n,0);
  assert.equal(f.store.get('SELECT COUNT(*) n FROM oauth_codes').n,1);
  const token=f.store.exchange(winner.code,f.client.client_id,redirect,verifier,resource);
  assert.equal(f.store.authenticate(token.access_token).account_id,second.id);
});

for(const kind of ['refresh','exchange','approveOAuth']){
  test(kind+' rechecks expiry after acquiring its transaction',async t=>{
    const f=fixture(t);let args,table;
    if(kind==='refresh'){
      const token=f.store.issueToken(f.account.id,f.client.client_id,scopes,resource);
      args=[token.refresh_token,f.client.client_id,resource];table='tokens';
    }else if(kind==='exchange'){
      args=[f.code(),f.client.client_id,redirect,verifier,resource];table='oauth_codes';
    }else{args=[f.pending(),f.account.id];table='oauth_requests';}
    const before=f.store.all('SELECT * FROM '+table);
    const paused=await pausedOperation(t,f,kind,args);
    Atomics.add(f.time,0,BigInt(31*24*60*60*1000));
    paused.release();invalid(await paused.result,kind==='approveOAuth'?'expired_oauth_request':'invalid_grant');
    assert.deepEqual(f.store.all('SELECT * FROM '+table),before);
    if(kind!=='refresh')assert.equal(f.store.get('SELECT COUNT(*) n FROM tokens').n,0);
  });
}

test('token issuance failure rolls back consumed refresh tokens and authorization codes',t=>{
  const f=fixture(t),clientId=f.client.client_id;
  const initial=f.store.issueToken(f.account.id,clientId,scopes,resource),code=f.code();
  const beforeTokens=f.store.all('SELECT * FROM tokens'),beforeCodes=f.store.all('SELECT * FROM oauth_codes');
  f.store.db.exec("CREATE TRIGGER synthetic_token_failure BEFORE INSERT ON tokens BEGIN SELECT RAISE(ABORT,'synthetic token failure'); END");
  assert.throws(()=>f.store.refresh(initial.refresh_token,clientId,resource),/synthetic token failure/);
  assert.throws(()=>f.store.exchange(code,clientId,redirect,verifier,resource),/synthetic token failure/);
  assert.deepEqual(f.store.all('SELECT * FROM tokens'),beforeTokens);
  assert.deepEqual(f.store.all('SELECT * FROM oauth_codes'),beforeCodes);
  f.store.db.exec('DROP TRIGGER synthetic_token_failure');
  assert.equal(f.store.authenticate(f.store.refresh(initial.refresh_token,clientId,resource).access_token).account_id,f.account.id);
  assert.equal(f.store.authenticate(f.store.exchange(code,clientId,redirect,verifier,resource).access_token).account_id,f.account.id);
});
