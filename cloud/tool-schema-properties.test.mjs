import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createCloudServer} from './server.mjs';

// Real JSON HTTP requests, disposable accounts and the original SQLite store.
// No object prototype is modified; these are ordinary own JSON properties.
async function fixture(t) {
  const app=createCloudServer({dbFile:':memory:',
    publicOrigin:'https://schema-arguments.example.invalid/cloud',
    clock:()=>Date.parse('2026-12-04T11:00:00.000Z')});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const account=email=>{
    const row=app.store.createAccount(email,'Synthetic MCP schema passphrase');
    return {id:row.id,token:app.store.issueToken(row.id).access_token};
  };
  const owner=account('schema-owner@example.invalid');
  const foreign=account('schema-foreign@example.invalid');
  const origin='http://127.0.0.1:'+app.server.address().port;
  let serial=0;
  const request=async(route,body,token=owner.token)=>{
    const headers={'content-type':'application/json'};
    if(token)headers.authorization='Bearer '+token;
    const response=await fetch(origin+route,{method:'POST',headers,body:JSON.stringify(body)});
    return {status:response.status,body:await response.json()};
  };
  const invoke=async(protocol,name,args={},token=owner.token)=>{
    if(protocol==='rest')return request('/cloud/v1/tools/call',{name,arguments:args},token);
    const id=++serial,result=await request('/cloud/mcp',
      {jsonrpc:'2.0',id,method:'tools/call',params:{name,arguments:args}},token);
    assert.equal(result.status,200);
    assert.equal(result.body.id,id);
    assert.equal(result.body.error,undefined);
    return {status:result.status,body:result.body.result};
  };
  const call=async(name,args={},token=owner.token)=>{
    const result=await invoke('mcp',name,args,token);
    assert.equal(result.body.isError,false);
    return JSON.parse(result.body.content[0].text);
  };
  const snapshot=()=>{
    const tables={};
    for(const name of ['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
      'entities','changes','receipts','audit','sqlite_sequence'])
      tables[name]=app.store.all('SELECT * FROM '+name+' ORDER BY rowid');
    return createHash('sha256').update(JSON.stringify({
      tables,previousPhysical:app.store.previousPhysical,counter:app.store.counter,
      totalChanges:app.store.get('SELECT total_changes() AS n').n
    })).digest('hex');
  };
  const counts=()=>Object.fromEntries(['entities','changes','receipts','audit']
    .map(name=>[name,app.store.get('SELECT COUNT(*) AS n FROM '+name).n]));
  await call('create_task',{title:'Foreign task retained',request_id:'foreign-seed'},foreign.token);
  return {app,owner,foreign,request,invoke,call,snapshot,counts};
}

const errorCode=result=>result.body.error??result.body.content?.[0]?.text;
async function rejectedWithoutEffects(f,protocol,name,args,code) {
  const before=f.snapshot(),countsBefore=f.counts();
  const result=await f.invoke(protocol,name,args);
  const after=f.snapshot(),countsAfter=f.counts();
  console.log('SCHEMA_HTTP_RESULT '+JSON.stringify({
    protocol,name,expected:code,status:result.status,
    error:result.body.isError===true||typeof result.body.error==='string',
    code:result.body.isError===true||result.body.error?errorCode(result):null,
    changed:before!==after,
    rowDeltas:Object.fromEntries(Object.keys(countsBefore)
      .map(key=>[key,countsAfter[key]-countsBefore[key]]))
  }));
  assert.equal(after,before,'Rejected input must preserve every row, sequence, HLC, receipt and audit');
  assert.equal(result.status,protocol==='rest'?422:200);
  if(protocol==='mcp')assert.equal(result.body.isError,true);
  assert.equal(errorCode(result),code);
  return result;
}

const cases=[
  {protocol:'mcp',name:'create_task',key:'constructor',value:{ignored:true},
    args:{title:'Must not create a task',request_id:'schema-constructor'}},
  {protocol:'rest',name:'create_task',key:'__proto__',value:{ignored:true},
    args:{title:'Must not create a task',request_id:'schema-proto'}},
  {protocol:'mcp',name:'update_task',key:'toString',value:'extra',
    args:{title:'Must not replace the current title',request_id:'schema-update'}},
  {protocol:'rest',name:'create_list',key:'hasOwnProperty',value:null,
    args:{name:'Must not create a list',request_id:'schema-list'}},
  {protocol:'mcp',name:'create_event',key:'valueOf',value:7,
    args:{title:'Must not create an event',start_date:'2026-12-04',
      start_time:'09:00',end_time:'10:00',request_id:'schema-event'}},
  {protocol:'mcp',name:'list_tasks',key:'toLocaleString',value:false,args:{limit:10}}
];
for(const item of cases)test(item.protocol+' '+item.name+' rejects undeclared JSON field '+item.key,
  async t=>{
    const f=await fixture(t),args={...item.args};
    if(item.name==='update_task'){
      const task=(await f.call('create_task',{title:'Current title',notes:'Retained notes',
        rich_source:'Retained interactive document',rich_plain_text:'Retained summary'})).task;
      args.id=task.id;
    }
    // A computed key creates an ordinary own "__proto__" data property too.
    const wire={...args,[item.key]:item.value};
    assert.equal(Object.hasOwn(JSON.parse(JSON.stringify(wire)),item.key),true);
    await rejectedWithoutEffects(f,item.protocol,item.name,wire,'unknown_argument_'+item.key);
  });

test('ordinary undeclared fields keep the existing errors on both HTTP surfaces',async t=>{
  const f=await fixture(t);
  for(const protocol of ['mcp','rest'])
    await rejectedWithoutEffects(f,protocol,'create_task',
      {title:'No write',unexpected_field:true},'unknown_argument_unexpected_field');
});

test('declared fields and keyword strings remain accepted, with the original catalog contract',async t=>{
  const f=await fixture(t);
  const catalog=await f.request('/cloud/mcp',{jsonrpc:'2.0',id:'catalog',method:'tools/list'});
  assert.equal(catalog.status,200);
  for(const tool of catalog.body.result.tools)assert.equal(tool.inputSchema.additionalProperties,false);
  const task=(await f.call('create_task',{title:'constructor',notes:'__proto__ toString',
    priority:1,tags:['valueOf'],rich_source:'Original document',rich_plain_text:'Original summary',
    request_id:'valid-schema-values'})).task;
  assert.equal(task.title,'constructor');
  assert.equal(task.body,'__proto__ toString');
  assert.deepEqual(task.tags,['valueOf']);
  assert.equal(task.priority,1);
  const updated=(await f.call('update_task',{id:task.id,title:'hasOwnProperty',
    request_id:'valid-schema-update'})).task;
  assert.equal(updated.title,'hasOwnProperty');
  assert.equal(updated.rich_content,task.rich_content);
  assert.equal((await f.call('get_task',{id:task.id})).task.title,'hasOwnProperty');
  assert.equal(f.app.store.list(f.foreign.id,'task').length,1);
});

test('an undeclared field is rejected before receipt reconciliation and valid replay is unchanged',async t=>{
  const f=await fixture(t),args={title:'Original receipt',request_id:'schema-replay'};
  const first=await f.invoke('mcp','create_task',args),before=f.snapshot();
  const replay=await f.invoke('mcp','create_task',args);
  assert.deepEqual(replay,first);
  assert.equal(f.snapshot(),before);
  await rejectedWithoutEffects(f,'mcp','create_task',
    {...args,constructor:'undeclared'},'unknown_argument_constructor');
  assert.deepEqual(await f.invoke('mcp','create_task',args),first);
  assert.equal(f.snapshot(),before);
});

test('existing required and typed-field errors keep their evaluation order',async t=>{
  const f=await fixture(t);
  await rejectedWithoutEffects(f,'mcp','create_task',
    {constructor:'extra'},'missing_required_title');
  await rejectedWithoutEffects(f,'rest','create_task',
    {title:'No write',priority:4,constructor:'extra'},'invalid_argument_priority');
});

test('authentication still precedes argument validation with no data effects',async t=>{
  const f=await fixture(t),before=f.snapshot();
  const result=await f.invoke('mcp','create_task',{title:'No write',constructor:'extra'},null);
  assert.equal(result.status,200);
  assert.equal(result.body.isError,true);
  assert.ok(result.body._meta?.['mcp/www_authenticate']?.length);
  assert.match(result.body.content[0].text,/Connect your Lorvex account/);
  assert.equal(f.snapshot(),before);
});
