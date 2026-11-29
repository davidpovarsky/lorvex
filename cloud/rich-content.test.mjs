import test from 'node:test';
import assert from 'node:assert/strict';
import {CloudStore} from './store.mjs';
import {invokeCloudTool} from './tools.mjs';

const decode = result => JSON.parse(result.content[0].text);
function fixture(t) {
  const store = new CloudStore(':memory:'); t.after(() => store.close());
  const account = store.createAccount('rich@example.invalid','Rich content contract password');
  const call = (name,args={}) => decode(invokeCloudTool(store,account.id,name,args));
  return {store,account:account.id,call};
}
test('task documents travel with the canonical content HLC and survive unrelated edits', t => {
  const f = fixture(t), task = f.call('create_task',{title:'Existing notes',notes:'Keep these notes'}).task;
  const raw = '{"schemaVersion":99,"future":"preserve"}';
  const rich = f.store.writeEntity(f.account,'task',task.id,{...task,rich_content:raw}).entity;
  assert.equal(rich.rich_content,raw);
  assert.notEqual(rich.content_version,task.content_version);
  const updated = f.call('update_task',{id:task.id,title:'New title'}).task;
  assert.equal(updated.rich_content,raw);
  assert.equal(updated.body,'Keep these notes');
});
test('a legacy incoming payload cannot erase a newer rich document', t => {
  const f = fixture(t), task = f.call('create_task',{title:'Existing'}).task;
  const first = f.store.changes(f.account,0).envelopes[0];
  const raw = '{"schemaVersion":99,"future":"still here"}';
  const richVersion = '1999999999990_0000_abcdabcdabcdabcd';
  f.store.receive(f.account,{...first,version:richVersion,payload_schema_version:5,
    payload:JSON.stringify({...JSON.parse(first.payload),rich_content:raw,version:richVersion,content_version:richVersion})});
  const nextVersion = '1999999999991_0000_abcdabcdabcdabcd';
  const legacy = {...first,version:nextVersion,payload_schema_version:4,
    payload:JSON.stringify({...JSON.parse(first.payload),title:'Legacy edit',version:nextVersion,content_version:nextVersion})};
  assert.equal(f.store.receive(f.account,legacy).status,'accepted');
  assert.equal(f.store.entity(f.account,'task',task.id).rich_content,raw);
  assert.equal(f.store.entity(f.account,'task',task.id).title,'Legacy edit');
});
test('MCP authoring uses the original SDK and explicit clear without altering normal notes', t => {
  const f = fixture(t), task = f.call('create_task',{title:'Interactive',notes:'Original notes'}).task;
  const source = 'שלום\n\n```openui-lang renderTarget=swiftui\nroot = Stack([Table([Col("Item", ["Documents"]), Col("Quantity", [1], "number")])])\n```';
  const updated = f.call('set_rich_content',{id:task.id,source,plain_text:'Documents: 1'}).task;
  const document = JSON.parse(updated.rich_content);
  assert.equal(document.source,source);
  assert.equal(document.snapshot.identity.appID,'lorvex');
  assert.equal(document.snapshot.identity.messageID,task.id.toUpperCase());
  assert.equal(updated.body,'Original notes');
  assert.ok(f.call('get_rich_content_catalog').catalogs[0].componentNames.includes('Table'));
  assert.equal(f.call('set_rich_content',{id:task.id,clear:true}).task.rich_content,null);
});
test('reminder documents retain their own identity and HLC without changing the task clock', t => {
  const f=fixture(t),task=f.call('create_task',{title:'Reminder parent'}).task;
  const id='00000000-0000-7000-8000-000000000010';
  f.store.writeEntity(f.account,'task_reminder',id,{id,task_id:task.id,
    created_at:'2026-11-29T12:00:00.000Z',reminder_at:'2026-11-30T12:00:00.000Z'});
  const updated=f.call('set_rich_content',{id:task.id,reminder_id:id,source:'Bring documents',plain_text:'Documents'}).task;
  assert.equal(updated.version,task.version);
  const reminder=updated.reminders.find(r=>r.id===id),document=JSON.parse(reminder.rich_content);
  assert.equal(document.snapshot.identity.conversationID,task.id.toUpperCase());
  assert.equal(document.snapshot.identity.messageID,id.toUpperCase());
  assert.equal(reminder.reminder_at,'2026-11-30T12:00:00.000Z');
  assert.notEqual(reminder.version,task.version);
  const other=f.call('create_task',{title:'Other parent'}).task;
  assert.throws(()=>f.call('set_rich_content',{id:other.id,reminder_id:id,clear:true}),/reminder_not_found/);
  const cleared=f.call('set_rich_content',{id:task.id,reminder_id:id,clear:true}).task.reminders[0];
  assert.equal(cleared.rich_content,null);
  assert.equal(cleared.id,id);
});
test('legacy preservation remains idempotent under conditional outbox replay and explicit clear', t => {
  const f=fixture(t),task=f.call('create_task',{title:'Initial'}).task;
  const rich=f.call('set_rich_content',{id:task.id,source:'Rich',plain_text:'Rich'}).task;
  const current=f.store.changes(f.account,0).envelopes.at(-1),key='task:'+task.id;
  const value=JSON.parse(current.payload); delete value.rich_content;
  const version='1999999999995_0000_abcdabcdabcdabcd';
  const legacy={...current,payload_schema_version:4,version,
    payload:JSON.stringify({...value,title:'Legacy rename',version,content_version:version})};
  const args=[f.account,[legacy],'legacy-rich-upload-01',{[key]:current.version}];
  assert.equal(f.store.push(...args).results[0].status,'accepted');
  assert.equal(f.store.entity(f.account,'task',task.id).rich_content,rich.rich_content);
  assert.deepEqual(f.store.push(...args).results,[{status:'accepted',seq:f.store.changes(f.account,0).cursor}]);
  assert.equal(f.store.push(f.account,[legacy],'legacy-rich-replay-02',{[key]:current.version}).results[0].status,'duplicate');
  const clearVersion='1999999999996_0000_abcdabcdabcdabcd';
  f.store.receive(f.account,{...legacy,version:clearVersion,payload:JSON.stringify({...value,version:clearVersion,rich_content:null})});
  assert.equal(f.store.entity(f.account,'task',task.id).rich_content,null);
});
test('oversized combined content rejects atomically without truncating notes or adding a receipt', t => {
  const f=fixture(t),task=f.call('create_task',{title:'Large existing notes'}).task;
  f.store.writeEntity(f.account,'task',task.id,{...task,body:'b'.repeat(119999),ai_notes:'a'.repeat(79999)});
  const before=f.store.changes(f.account,0).cursor;
  assert.throws(()=>f.call('set_rich_content',{id:task.id,source:'Rich',plain_text:'Summary',request_id:'oversize-rich-001'}),/rich_content_budget_exceeded/);
  assert.equal(f.store.changes(f.account,0).cursor,before);
  const row=f.store.entity(f.account,'task',task.id);
  assert.equal(row.body.length,119999);assert.equal(row.ai_notes.length,79999);
  assert.equal(row.rich_content,undefined);
  assert.equal(f.store.get('SELECT count(*) AS n FROM receipts WHERE request_id=?','oversize-rich-001').n,0);
});
test('list projections remain bounded while exact task reads retain the document and live state', t => {
  const f=fixture(t),task=f.call('create_task',{title:'Interactive'}).task;
  const rich=f.call('set_rich_content',{id:task.id,source:'Rich',plain_text:'Summary'}).task;
  const doc=JSON.parse(rich.rich_content);doc.snapshot.values.checked=true;
  f.store.writeEntity(f.account,'task',task.id,{...rich,rich_content:JSON.stringify(doc)});
  const changed=f.call('set_rich_content',{id:task.id,source:'Updated content',plain_text:'Updated'}).task;
  assert.equal(JSON.parse(changed.rich_content).snapshot.values.checked,true);
  const summary=f.call('list_tasks').tasks[0];
  assert.equal(summary.has_rich_content,true);assert.equal(summary.rich_content,undefined);
  assert.equal(f.call('get_task',{id:task.id}).task.rich_content,changed.rich_content);
  const reset=f.call('set_rich_content',{id:task.id,source:'Fresh',plain_text:'Fresh',reset_state:true}).task;
  assert.deepEqual(JSON.parse(reset.rich_content).snapshot.values,{});
});
test('search finds the human content of rich tasks and reminders without indexing the component source', t => {
  const f=fixture(t),task=f.call('create_task',{title:'Task'}).task;
  f.call('set_rich_content',{id:task.id,source:'ComponentSourceOnly',plain_text:'מטריה ייחודית'});
  assert.equal(f.call('search_tasks',{query:'מטריה'}).tasks[0].id,task.id);
  assert.equal(f.call('search_tasks',{query:'ComponentSourceOnly'}).tasks.length,0);
  const reminderID='00000000-0000-7000-8000-000000000011';
  f.store.writeEntity(f.account,'task_reminder',reminderID,{id:reminderID,task_id:task.id,
    created_at:'2026-11-29T12:00:00.000Z',reminder_at:'2026-11-30T12:00:00.000Z'});
  f.call('set_rich_content',{id:task.id,reminder_id:reminderID,source:'ReminderComponentOnly',plain_text:'Remember the passport'});
  const found=f.call('search_tasks',{query:'passport'}).tasks[0];
  assert.equal(found.id,task.id);assert.equal(found.rich_content,undefined);
  assert.equal(found.reminders[0].rich_content,undefined);
});
