import test from 'node:test';
import assert from 'node:assert/strict';
import {CloudStore} from './store.mjs';
import {CLOUD_TOOLS,invokeCloudTool,validateTool} from './tools.mjs';
import {originalReadRows} from './read-contract-sql-fixture.mjs';

function fixture(t){
 let clock=Date.parse('2026-12-04T06:00:00.000Z');
 const store=new CloudStore(':memory:',{clock:()=>++clock});t.after(()=>store.close());
 const account=store.createAccount('rich-reader@example.invalid','Synthetic rich read password');
 const other=store.createAccount('other-reader@example.invalid','Synthetic other read password');
 const call=(name,args={},owner=account.id)=>JSON.parse(invokeCloudTool(store,owner,name,args).content[0].text);
 const list=call('create_list',{name:'Rich list'}).list;
 const snapshot=()=>JSON.stringify({
  entities:store.all('SELECT * FROM entities ORDER BY account_id,entity_type,entity_id'),
  changes:store.all('SELECT * FROM changes ORDER BY seq'),
  receipts:store.all('SELECT * FROM receipts ORDER BY account_id,request_id'),
  audit:store.all('SELECT * FROM audit ORDER BY seq')
 });
 return {store,account:account.id,other:other.id,call,list,snapshot};
}
const assertBounded=task=>{
 assert.equal(task.rich_content,undefined);
 for(const reminder of task.reminders??[])assert.equal(reminder.rich_content,undefined);
};

test('list detail preserves task/reminder rich presence while keeping exact documents and component state untouched',t=>{
 const f=fixture(t);
 const parent=f.call('create_task',{title:'Interactive',list_id:f.list.id,rich_source:'Original document',rich_plain_text:'Summary'}).task;
 const document=JSON.parse(parent.rich_content);document.snapshot.values={contact:'דוד כהן',checked:true,quantity:3};
 f.store.writeEntity(f.account,'task',parent.id,{...parent,rich_content:JSON.stringify(document)});
 const reminderID='00000000-0000-7000-8000-000000000040';
 f.store.writeEntity(f.account,'task_reminder',reminderID,{id:reminderID,task_id:parent.id,
  created_at:'2026-12-04T06:00:00.000Z',reminder_at:'2026-12-05T06:00:00.000Z'});
 f.call('set_rich_content',{id:parent.id,reminder_id:reminderID,source:'Reminder document',plain_text:'Remember'});
 const future=f.call('create_task',{title:'Future document',list_id:f.list.id}).task;
 const futureRaw='{"schemaVersion":99,"future":{"answer":"retain exactly"}}';
 f.store.writeEntity(f.account,'task',future.id,{...future,rich_content:futureRaw});
 const plain=f.call('create_task',{title:'Plain',list_id:f.list.id}).task;
 const exactBefore=f.call('get_task',{id:parent.id}).task,before=f.snapshot();
 const detail=f.call('get_list_detail',{id:f.list.id}),rows=new Map(detail.tasks.map(row=>[row.id,row]));
 assert.equal(rows.get(parent.id).has_rich_content,true);
 assert.equal(rows.get(parent.id).reminders.find(row=>row.id===reminderID).has_rich_content,true);
 assert.equal(rows.get(future.id).has_rich_content,true);
 assert.equal(rows.get(plain.id).has_rich_content,false);
 detail.tasks.forEach(assertBounded);
 assert.deepEqual(f.call('get_task',{id:parent.id}).task,exactBefore);
 assert.equal(f.call('get_task',{id:future.id}).task.rich_content,futureRaw);
 assert.equal(f.snapshot(),before);
 f.call('set_rich_content',{id:parent.id,clear:true});
 f.call('set_rich_content',{id:parent.id,reminder_id:reminderID,clear:true});
 const cleared=f.call('get_list_detail',{id:f.list.id}).tasks.find(row=>row.id===parent.id);
 assert.equal(cleared.has_rich_content,false);
 assert.equal(cleared.reminders.find(row=>row.id===reminderID).has_rich_content,false);
});

test('list detail follows its advertised continuation without missing tasks or crossing list/account boundaries',t=>{
 const f=fixture(t);
 for(let i=0;i<5;i++)f.call('create_task',{title:'Listed '+i,list_id:f.list.id,rich_source:'Document '+i,rich_plain_text:'Listed '+i});
 const otherList=f.call('create_list',{name:'Unrelated'}).list;
 f.call('create_task',{title:'Outside list',list_id:otherList.id});
 f.call('create_task',{title:'Foreign account'},f.other);
 const expected=originalReadRows(f.store.list(f.account,'task'),{kind:'listDetail',listId:f.list.id})
   .map(row=>row.id),before=f.snapshot(),ids=[];
 let page=f.call('get_list_detail',{id:f.list.id,limit:2});
 assert.equal(page.nextOffset,2);
 for(let count=0;count<4;count++){
  assert.equal(page.list.id,f.list.id);assert.equal(page.totalMatching,5);assert.ok(page.tasks.length<=2);
  page.tasks.forEach(row=>{assert.equal(row.has_rich_content,true);assertBounded(row);ids.push(row.id);});
  if(page.nextOffset===null)break;
  page=f.call('get_list_detail',{id:f.list.id,limit:2,offset:page.nextOffset});
 }
 assert.deepEqual(ids,expected);assert.equal(new Set(ids).size,5);
 assert.equal(page.truncated,false);assert.equal(page.nextOffset,null);
 const beyond=f.call('get_list_detail',{id:f.list.id,limit:2,offset:5});
 assert.deepEqual(beyond.tasks,[]);assert.equal(beyond.totalMatching,5);assert.equal(beyond.nextOffset,null);
 assert.throws(()=>f.call('get_list_detail',{id:f.list.id},f.other),/list_not_found/);
 assert.equal(f.snapshot(),before);
});

test('rich-text search continuation retains all matches and respects account isolation',t=>{
 const f=fixture(t);
 for(let i=0;i<5;i++)f.call('create_task',{title:'Document '+i,rich_source:'Component markup '+i,rich_plain_text:'Needle '+i});
 f.call('create_task',{title:'Foreign needle'},f.other);
 const expected=f.call('search_tasks',{query:'needle'}).tasks.map(row=>row.id),before=f.snapshot(),ids=[];
 let page=f.call('search_tasks',{query:'needle',limit:2});
 assert.equal(page.nextOffset,2);
 for(let count=0;count<4;count++){
  assert.equal(page.totalMatching,5);assert.ok(page.tasks.length<=2);
  page.tasks.forEach(row=>{assert.equal(row.has_rich_content,true);assertBounded(row);ids.push(row.id);});
  if(page.nextOffset===null)break;
  page=f.call('search_tasks',{query:'needle',limit:2,offset:page.nextOffset});
 }
 assert.deepEqual(ids,expected);assert.equal(new Set(ids).size,5);
 assert.equal(page.nextOffset,null);assert.equal(page.truncated,false);
 assert.deepEqual(f.call('search_tasks',{query:'Component markup'}).tasks,[]);
 assert.equal(f.snapshot(),before);
});

test('both read descriptors expose the same bounded offset contract as list_tasks',()=>{
 const offset=CLOUD_TOOLS.find(tool=>tool.name==='list_tasks').inputSchema.properties.offset;
 for(const name of ['get_list_detail','search_tasks']){
  const tool=CLOUD_TOOLS.find(tool=>tool.name===name),args=name==='get_list_detail'?{id:'synthetic-list'}:{query:'needle'};
  assert.equal(tool.writes,false);assert.deepEqual(tool.inputSchema.properties.offset,offset);
  assert.equal(validateTool(name,{...args,offset:0}).name,name);
  assert.equal(validateTool(name,{...args,offset:50000}).name,name);
  for(const invalid of [-1,50001,0.5,'1',null])assert.throws(()=>validateTool(name,{...args,offset:invalid}),/invalid_argument_offset/);
 }
});
