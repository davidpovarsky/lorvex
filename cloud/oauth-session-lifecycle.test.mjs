import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {randomBytes,createHash} from 'node:crypto';
import {createCloudServer} from './server.mjs';

const issuer='https://lorvex.example.com/cloud',resource=issuer+'/mcp';
const user={email:'oauth-session@example.com',password:'Synthetic session test passphrase'};
const digest=value=>createHash('sha256').update(value).digest('hex');
async function fixture(fn){
 const folder=mkdtempSync(path.join(tmpdir(),'lorvex-oauth-session-'));
 const options={dbFile:path.join(folder,'session.sqlite'),publicOrigin:issuer,clock:()=>now};
 let now=Date.now(),app,base;
 const start=async()=>{
  app=createCloudServer(options);
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  base='http://127.0.0.1:'+app.server.address().port;
 };
 await start();
 const request=async(route,body=null,token=null)=>{
  const response=await fetch(base+route,{method:body===null?'GET':'POST',redirect:'manual',
   headers:{...(body!==null?{'Content-Type':'application/json'}:{}),...(token?{Authorization:'Bearer '+token}:{})},
   body:body===null?undefined:JSON.stringify(body)});
  const text=await response.text();let value;try{value=JSON.parse(text);}catch{value=text;}
  return {status:response.status,value,headers:response.headers};
 };
 try{
  const native=await request('/cloud/v1/auth/register',user);assert.equal(native.status,201);
  await fn({request,native:native.value,store:()=>app.store,advance:ms=>{now+=ms;},
   restart:async()=>{await app.close();await start();}});
 }finally{await app.close();rmSync(folder,{recursive:true,force:true});}
}
async function authorize(request,scope){
 const redirect='https://chatgpt.com/connector/oauth/callback';
 const registered=await request('/cloud/oauth/register',{client_name:'Session lifecycle test',redirect_uris:[redirect]});
 assert.equal(registered.status,201);
 const verifier=randomBytes(48).toString('base64url'),clientId=registered.value.client_id;
 const page=await request('/cloud/oauth/authorize?'+new URLSearchParams({
  client_id:clientId,redirect_uri:redirect,response_type:'code',state:'session-state',
  code_challenge:createHash('sha256').update(verifier).digest('base64url'),code_challenge_method:'S256',resource,scope
 }));
 assert.equal(page.status,200);
 const requestId=page.value.match(/name="request" value="([^"]+)"/)[1];
 const approved=await request('/cloud/oauth/approve',{request:requestId,mode:'login',...user});
 assert.equal(approved.status,302);
 const code=new URL(approved.headers.get('location')).searchParams.get('code');
 const exchanged=await request('/cloud/oauth/token',{grant_type:'authorization_code',client_id:clientId,
  code,redirect_uri:redirect,code_verifier:verifier,resource});
 assert.equal(exchanged.status,200);
 return {clientId,...exchanged.value};
}
const refresh=(request,grant,scope)=>request('/cloud/oauth/token',{
 grant_type:'refresh_token',client_id:grant.clientId,refresh_token:grant.refresh_token,resource,
 ...(scope===undefined?{}:{scope})
});

test('OAuth without offline consent expires without issuing a refresh credential',async()=>fixture(async({request,advance})=>{
 const grant=await authorize(request,'lorvex.read');
 assert.equal(grant.scope,'lorvex.read');assert.equal(grant.refresh_token,undefined);
 assert.equal((await request('/cloud/v1/dashboard',null,grant.access_token)).status,200);
 const denied=await request('/cloud/mcp',{jsonrpc:'2.0',id:1,method:'tools/call',
  params:{name:'create_task',arguments:{title:'Denied write'}}},grant.access_token);
 assert.equal(denied.value.result.isError,true);
 assert.match(denied.value.result._meta['mcp/www_authenticate'][0],/insufficient_scope/);
 advance(3600001);
 assert.equal((await request('/cloud/v1/dashboard',null,grant.access_token)).status,401);
}));

test('removing offline consent on refresh ends rotation while preserving the narrowed access grant',async()=>fixture(async({request,restart})=>{
 const original=await authorize(request,'lorvex.read lorvex.write offline_access');
 const narrowed=await refresh(request,original,'lorvex.read');
 assert.equal(narrowed.status,200);assert.equal(narrowed.value.scope,'lorvex.read');
 assert.equal(narrowed.value.refresh_token,undefined);
 assert.equal((await refresh(request,original)).status,400);
 await restart();
 assert.equal((await request('/cloud/v1/dashboard',null,narrowed.value.access_token)).status,200);
 assert.equal((await request('/cloud/v1/dashboard',null,original.access_token)).status,401);
 const revoked=await request('/cloud/oauth/revoke',{token:narrowed.value.access_token,client_id:original.clientId});
 assert.equal(revoked.status,200);
 assert.equal((await request('/cloud/v1/dashboard',null,narrowed.value.access_token)).status,401);
}));

test('legacy OAuth credentials without offline consent cannot renew after an upgrade',async()=>fixture(async({request,native,store,restart})=>{
 const registered=await request('/cloud/oauth/register',{
  client_name:'Legacy session test',redirect_uris:['https://chatgpt.com/connector/oauth/callback']});
 const access=randomBytes(32).toString('base64url'),token=randomBytes(32).toString('base64url'),now=Date.now();
 // Reproduce an existing session written by the old release, without changing its schema.
 store().run('INSERT INTO tokens(access_hash,refresh_hash,account_id,client_id,scopes,access_exp,refresh_exp,created,resource) VALUES(?,?,?,?,?,?,?,?,?)',
  digest(access),digest(token),native.user.id,registered.value.client_id,'lorvex.read',now+3600000,now+2592000000,now,resource);
 await restart();
 assert.equal((await request('/cloud/v1/dashboard',null,access)).status,200);
 const renewed=await refresh(request,{clientId:registered.value.client_id,refresh_token:token});
 assert.equal(renewed.status,400);assert.equal(renewed.value.error,'invalid_grant');
 assert.equal((await request('/cloud/v1/dashboard',null,access)).status,200);
}));

test('approved offline OAuth sessions refresh after restart and revoke the rotated session',async()=>fixture(async({request,restart,advance})=>{
 const grant=await authorize(request,'lorvex.read offline_access');
 assert.equal(typeof grant.refresh_token,'string');
 advance(3600001);await restart();
 const renewed=await refresh(request,grant);
 assert.equal(renewed.status,200);assert.equal(renewed.value.scope,grant.scope);
 assert.notEqual(renewed.value.refresh_token,grant.refresh_token);
 assert.equal((await refresh(request,grant)).status,400);
 assert.equal((await request('/cloud/v1/dashboard',null,renewed.value.access_token)).status,200);
 await request('/cloud/oauth/revoke',{token:renewed.value.refresh_token,client_id:grant.clientId});
 assert.equal((await request('/cloud/v1/dashboard',null,renewed.value.access_token)).status,401);
 assert.equal((await refresh(request,{...renewed.value,clientId:grant.clientId})).status,400);
}));

test('native account login retains durable refresh and logout invalidates the complete session',async()=>fixture(async({request,native,restart,advance})=>{
 const loggedIn=await request('/cloud/v1/auth/login',user);
 assert.equal(loggedIn.status,200);assert.equal(typeof loggedIn.value.refresh_token,'string');
 advance(3600001);await restart();
 const renewed=await request('/cloud/v1/auth/refresh',{refresh_token:loggedIn.value.refresh_token});
 assert.equal(renewed.status,200);assert.equal(typeof renewed.value.refresh_token,'string');
 assert.equal((await request('/cloud/v1/auth/refresh',{refresh_token:loggedIn.value.refresh_token})).status,400);
 assert.equal((await request('/cloud/v1/dashboard',null,renewed.value.access_token)).status,200);
 await request('/cloud/v1/auth/logout',{},renewed.value.access_token);
 assert.equal((await request('/cloud/v1/auth/refresh',{refresh_token:renewed.value.refresh_token})).status,400);
 assert.equal((await request('/cloud/v1/dashboard',null,renewed.value.access_token)).status,401);
 assert.equal((await request('/cloud/v1/auth/refresh',{refresh_token:native.refresh_token})).status,200);
}));
