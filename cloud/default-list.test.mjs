import test from 'node:test';
import assert from 'node:assert/strict';
import {createCloudServer} from './server.mjs';
import {SCHEMA_VERSION} from './store.mjs';

const instant='2026-12-04T09:40:00.000Z';
const clock=Date.parse(instant);
const ids={
  first:'01966a3f-7c8b-7d4e-8f3a-00000000e101',
  second:'01966a3f-7c8b-7d4e-8f3a-00000000e102',
  foreign:'01966a3f-7c8b-7d4e-8f3a-00000000e103',
  missing:'01966a3f-7c8b-7d4e-8f3a-00000000e104'
};
const listPayload=(id,extra={})=>({
  id,name:'רשימה '+id.slice(-4),description:null,ai_notes:null,color:null,icon:'📥',
  created_at:instant,updated_at:instant,position:0,archived_at:null,...extra
});
const tables=['accounts','oauth_clients','oauth_requests','oauth_codes','tokens',
  'entities','changes','receipts','audit','sqlite_sequence'];

async function fixture(t){
  const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://default-list.example.invalid/cloud',
    clock:()=>clock});
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const addAccount=email=>{
    const account=app.store.createAccount(email,'Synthetic default list test password');
    return {id:account.id,token:app.store.issueToken(account.id).access_token};
  };
  const owner=addAccount('default-owner@example.invalid');
  const origin='http://127.0.0.1:'+app.server.address().port;
  let rpcId=0,pushId=0,createId=0;
  const post=async(path,body,account=owner)=>{
    const response=await fetch(origin+path,{method:'POST',
      headers:{'content-type':'application/json',authorization:'Bearer '+account.token},
      body:JSON.stringify(body)});
    assert.equal(response.status,200);
    return response.json();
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
  // Native PayloadLoaders.preferenceUpsertPayload decodes JSON-in-TEXT once.
  // The wire value here is the logical list-ID string, not quoted JSON text.
  const push=async(kind,id,payload,{operation='upsert',account=owner,schema=SCHEMA_VERSION}={})=>{
    const sequence=++pushId;
    const version=String(clock-10_000)+'_'+String(sequence).padStart(4,'0')+'_1111111111111111';
    const result=await post('/cloud/v1/sync/push',{
      request_id:'fixture-push-'+sequence,
      envelopes:[{entity_type:kind,entity_id:id,operation,version,payload_schema_version:schema,
        device_id:'default-list-fixture',payload:JSON.stringify({...payload,version})}]
    },account);
    assert.equal(result.results.length,1);
    assert.equal(result.results[0].status,'accepted',JSON.stringify(result));
    return version;
  };
  const list=(id,extra={},options={})=>push('list',id,listPayload(id,extra),options);
  const preference=(value,options={})=>push('preference','default_list_id',
    {key:'default_list_id',value,updated_at:instant},options);
  const snapshot=()=>{
    const rows={};
    for(const name of tables)rows[name]=app.store.all('SELECT * FROM '+name+' ORDER BY rowid');
    return {rows,previousPhysical:app.store.previousPhysical,counter:app.store.counter,
      totalChanges:app.store.get('SELECT total_changes() AS n').n};
  };
  const create=async(args,expectedList,account=owner)=>{
    const input={...args,request_id:args.request_id??'create-'+(++createId)};
    const before=snapshot(),answer=await call('create_task',input,account),after=snapshot();
    const task=answer.task;
    const added=after.rows.entities.filter(row=>row.account_id===account.id&&
      row.entity_type==='task'&&row.entity_id===task.id);
    assert.equal(added.length,1);
    assert.equal(after.rows.entities.length,before.rows.entities.length+1);
    assert.deepEqual(after.rows.entities.filter(row=>!added.includes(row)),before.rows.entities,
      'List/preference/foreign-account and existing task rows must remain exact');
    for(const name of ['changes','receipts','audit']){
      assert.equal(after.rows[name].length,before.rows[name].length+1,name+' must gain one row');
      assert.deepEqual(after.rows[name].slice(0,-1),before.rows[name],name+' prior bytes remain exact');
      assert.equal(after.rows[name].at(-1).account_id,account.id);
    }
    for(const name of ['accounts','oauth_clients','oauth_requests','oauth_codes','tokens'])
      assert.deepEqual(after.rows[name],before.rows[name],name+' must remain unchanged');
    assert.equal(after.previousPhysical,clock);
    assert.equal(after.counter,before.previousPhysical===clock?before.counter+1:0,
      'Only one HLC tick is minted for the task');
    assert.equal(JSON.parse(added[0].payload).list_id,expectedList);
    assert.equal(task.list_id,expectedList);
    assert.equal(added[0].version,task.version);
    assert.equal(after.rows.changes.at(-1).entity_id,task.id);
    assert.equal(after.rows.audit.at(-1).entity_id,task.id);
    return {task,answer,input};
  };
  return {store:app.store,owner,addAccount,rpc,call,push,list,preference,snapshot,create};
}

test('HTTP create_task uses the original synced custom default without changing preference or rich content',async t=>{
  const f=await fixture(t);
  await f.list(ids.first);
  await f.preference(ids.first);
  const before=f.store.entity(f.owner.id,'preference','default_list_id');
  assert.equal(before.value,ids.first);
  const made=await f.create({title:'משימה חדשה 😀',notes:'שורה ראשונה\nسطر ثانٍ\n正文',
    rich_source:'Original interactive content',rich_plain_text:'תקציר محفوظ'},ids.first);
  assert.equal(made.task.body,'שורה ראשונה\nسطر ثانٍ\n正文');
  assert.equal(typeof made.task.rich_content,'string');
  const read=await f.call('get_task',{id:made.task.id});
  assert.equal(read.task.rich_content,made.task.rich_content);
  assert.deepEqual(f.store.entity(f.owner.id,'preference','default_list_id'),before);
  console.log('DEFAULT_LIST_HTTP '+JSON.stringify({expected:ids.first,actual:made.task.list_id,
    preferenceVersion:before.version,taskVersion:made.task.version}));
});

test('an archived default remains the original native creation target',async t=>{
  const f=await fixture(t);
  await f.list(ids.first,{archived_at:instant,name:'Archived but still present'});
  await f.preference(ids.first);
  await f.create({title:'Capture into configured archived list'},ids.first);
  assert.equal(f.store.entity(f.owner.id,'list',ids.first).archived_at,instant);
});

test('explicit existing list and Inbox take precedence over the configured default',async t=>{
  const f=await fixture(t);
  await f.list(ids.first);await f.list(ids.second);await f.preference(ids.first);
  await f.create({title:'Explicit list',list_id:ids.second},ids.second);
  await f.create({title:'Explicit Inbox',list_id:'inbox'},'inbox');
  assert.equal(f.store.entity(f.owner.id,'preference','default_list_id').value,ids.first);
});

test('absent, Inbox, dangling, deleted-preference and deleted-list defaults fall back without repair writes',async t=>{
  const f=await fixture(t);
  await f.create({title:'Fresh account'},'inbox');
  await f.preference('inbox');
  await f.create({title:'Configured Inbox'},'inbox');
  await f.preference(ids.missing);
  await f.create({title:'Missing default list'},'inbox');
  await f.preference(ids.first,{operation:'delete'});
  await f.create({title:'Deleted preference'},'inbox');
  await f.list(ids.first);await f.preference(ids.first);
  await f.push('list',ids.first,{id:ids.first},{operation:'delete'});
  await f.create({title:'Deleted default list'},'inbox');
  assert.equal(f.store.entity(f.owner.id,'list','inbox'),null,'Fallback must not seed an Inbox row');
  assert.equal(f.store.get('SELECT operation FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    f.owner.id,'list',ids.first).operation,'delete');
});

test('default lookup and target existence are account scoped, even for matching list IDs',async t=>{
  const f=await fixture(t),other=f.addAccount('default-foreign@example.invalid');
  await f.list(ids.first,{name:'Owner list'});
  await f.list(ids.first,{name:'Foreign list with same ID'},{account:other});
  await f.list(ids.foreign,{name:'Foreign only'},{account:other});
  await f.preference(ids.first);
  await f.preference(ids.foreign,{account:other});
  await f.create({title:'Owner default'},ids.first);
  await f.create({title:'Foreign default'},ids.foreign,other);
  await f.preference(ids.foreign);
  await f.create({title:'Owner cannot target foreign default'},'inbox');
});

test('replay remains bound to its first task after the preference changes; fresh creation reads the new value',async t=>{
  const f=await fixture(t);
  await f.list(ids.first);await f.list(ids.second);await f.preference(ids.first);
  const first=await f.create({title:'Stable capture',request_id:'stable-request'},ids.first);
  await f.preference(ids.second);
  const before=f.snapshot(),replay=await f.call('create_task',first.input);
  assert.deepEqual(replay,first.answer);
  assert.deepEqual(f.snapshot(),before,'Replay must not reread into a new write or advance HLC');
  await f.create({title:'Stable capture',request_id:'fresh-request'},ids.second);
  const prior=f.snapshot(),conflict=await f.rpc('create_task',{...first.input,list_id:ids.second});
  assert.equal(conflict.isError,true);assert.equal(conflict.content[0].text,'idempotency_conflict');
  assert.deepEqual(f.snapshot(),prior);
});

test('ordinary absent or opaque preference values are not double-decoded into a list ID',async t=>{
  const f=await fixture(t);
  await f.list(ids.first);
  for(const value of [null,{future_default:{id:ids.first}},JSON.stringify(ids.first)]){
    await f.preference(value);
    await f.create({title:'Unresolved preference fallback'},'inbox');
  }
  await f.preference({future_default:{id:ids.first}},{schema:SCHEMA_VERSION+1});
  await f.create({title:'Opaque future preference fallback'},'inbox');
});

test('existing explicit missing, empty, null and foreign list errors remain mutation free',async t=>{
  const f=await fixture(t),other=f.addAccount('explicit-foreign@example.invalid');
  await f.list(ids.first);await f.preference(ids.first);
  await f.list(ids.foreign,{}, {account:other});
  for(const [list_id,code] of [[ids.missing,'list_not_found'],[ids.foreign,'list_not_found'],
    ['', 'invalid_argument_list_id'],[null,'invalid_argument_list_id']]){
    const before=f.snapshot();
    const result=await f.rpc('create_task',{title:'Explicit control',list_id,request_id:'reject-'+String(list_id)});
    assert.equal(result.isError,true);assert.equal(result.content[0].text,code);
    assert.deepEqual(f.snapshot(),before);
  }
});


test('cloud schema policy honors a supported earlier-schema preference and list',async t=>{
  const f=await fixture(t);
  await f.list(ids.first,{}, {schema:1});
  await f.preference(ids.first,{schema:1});
  await f.create({title:'Supported original schema'},ids.first);
});

test('cloud schema policy preserves Inbox fallback for an opaque next-schema string preference',async t=>{
  const f=await fixture(t);
  await f.list(ids.first);
  await f.push('preference','default_list_id',
    {key:'default_list_id',value:ids.first,updated_at:instant,future_preference_note:'Preserve'},
    {schema:SCHEMA_VERSION+1});
  await f.create({title:'Opaque next-schema preference'},'inbox');
  assert.equal(f.store.entity(f.owner.id,'preference','default_list_id').future_preference_note,'Preserve');
});

test('cloud schema policy preserves Inbox fallback for an opaque next-schema target list',async t=>{
  const f=await fixture(t);
  await f.list(ids.first,{future_list_note:'Preserve unknown field'},{schema:SCHEMA_VERSION+1});
  await f.preference(ids.first);
  await f.create({title:'Opaque next-schema target'},'inbox');
  assert.equal(f.store.entity(f.owner.id,'list',ids.first).future_list_note,'Preserve unknown field');
});

test('cloud schema policy leaves a farther-future string preference opaque',async t=>{
  const f=await fixture(t);
  await f.list(ids.first);
  await f.preference(ids.first,{schema:SCHEMA_VERSION+2});
  await f.create({title:'Farther-future preference'},'inbox');
  assert.equal(f.store.entity(f.owner.id,'preference','default_list_id').value,ids.first);
});

test('cloud schema policy leaves a farther-future target list opaque',async t=>{
  const f=await fixture(t);
  await f.list(ids.first,{future_list_note:'Deferred original native schema'},
    {schema:SCHEMA_VERSION+2});
  await f.preference(ids.first);
  await f.create({title:'Farther-future target'},'inbox');
  assert.equal(f.store.entity(f.owner.id,'list',ids.first).future_list_note,'Deferred original native schema');
});
