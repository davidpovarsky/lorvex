import { randomUUID } from 'node:crypto';
import { CloudError, SCHEMA_VERSION } from './store.mjs';
import {executeCanonicalTransition,executeCanonicalHabitCommand} from './canonical.mjs';
import {readDailyBriefing} from './daily-briefing-read.mjs';
import {readHabitOrder} from './habit-order-read.mjs';
import {readCalendarTimeline} from './calendar-timeline-read.mjs';
import {readCalendarEvent} from './calendar-event-read.mjs';
import {readTaskTags} from './task-tags-read.mjs';
import {requestFingerprint} from './request-fingerprint.mjs';
import {hydrateCloudTask,hydrateCloudTasks} from './task-result.mjs';
import {richContentPatch,optionalRichContentPatch,taskRichSummary,richDocumentCatalog,richContentPlainText} from './rich-content.mjs';

const field=(type,more={})=>({type,...more});
const str=max=>field('string',{maxLength:max,minLength:1});
const nullable=max=>field('string',{maxLength:max});
const date=str(10);
const int=(min,max)=>field('integer',{minimum:min,maximum:max});
const commonID={id:str(128)};
const richFields={rich_source:nullable(65536),rich_plain_text:nullable(65536),rich_reset_state:field('boolean')};
// Presence follows native ValidationText.isVisuallyEmpty and
// UnicodeHygiene.isInvisibleCodepoint. Inspect only: preserve authored text.
const visuallyEmptyText=/^[\p{White_Space}\u0000-\u001f\u007f-\u009f\u061c\u180e\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u2069\ufeff\u{e0001}\u{e0020}-\u{e007f}]*$/u;
// ApplyTask scrubs with original UnicodeHygiene before validateBody. These
// whitespace scalars survive that scrub; invisible-only input can become empty.
const bodyWhitespaceAfterScrub=/[\t\n\r \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]/u;
const definitions=[
  ['list_tasks','List tasks with optional filters and pagination',false,{status:field('string',{enum:['all','open','actionable','completed','cancelled','someday']}),list_id:str(128),priority:int(1,3),text:nullable(250),limit:int(1,200),offset:int(0,50000)},[]],
  ['get_task','Read a task by its exact ID',false,commonID,['id']],
  ['list_dependencies','Read the exact dependency edges for a task',false,commonID,['id']],
  ['search_tasks','Search tasks by title, text and notes',false,{query:str(250),status:field('string',{enum:['all','open','completed','cancelled','someday']}),limit:int(1,200),offset:int(0,50000)},['query']],
  ['get_summary','Task status and priority dashboard',false,{},[]],
  ['get_today','Today actionable tasks and schedule',false,{},[]],
  ['list_lists','Browse task lists',false,{},[]],
  ['get_list_detail','Read list with its tasks',false,{...commonID,limit:int(1,200),offset:int(0,50000)},['id']],
  ['list_events','List calendar events in inclusive day range',false,{from:str(10),to:str(10)},['from','to']],
  ['get_event','Read one event',false,commonID,['id']],
  ['list_habits','Read habits and daily completions',false,{date:str(10)},[]],
  ['create_task','Create a task in Lorvex Cloud. Optional rich_source/rich_plain_text use the original Hanlin catalog.',true,{title:str(500),notes:nullable(8000),priority:int(1,3),list_id:str(128),due_date:date,planned_date:date,estimated_minutes:int(1,1440),tags:field('array',{maxItems:50,items:str(80)}),...richFields,request_id:str(128)},['title']],
  ['update_task','Update specified task fields; omit rich fields to preserve existing interactive content.',true,{...commonID,title:str(500),notes:nullable(8000),priority:int(1,3),due_date:date,planned_date:date,clear_due:field('boolean'),clear_planned:field('boolean'),estimated_minutes:int(1,1440),tags:field('array',{maxItems:50,items:str(80)}),...richFields,clear_rich_content:field('boolean'),request_id:str(128)},['id']],
  ['get_rich_content_catalog','Read original Hanlin SDK component signatures, render targets and limits before authoring interactive task/reminder content.',false,{},[]],
  ['set_rich_content','Set original Hanlin rich content inside an existing task or its reminder. Supply source and plain_text together, or clear=true; reminder_id targets an existing reminder belonging to this task. State is retained by default. Set reset_state=true only to deliberately reset existing interactive answers; otherwise use a fresh variable key for changed defaults. Ordinary notes are preserved.',true,{...commonID,reminder_id:str(128),source:nullable(65536),plain_text:nullable(65536),clear:field('boolean'),reset_state:field('boolean'),request_id:str(128)},['id']],
  ['complete_task','Complete a task',true,{...commonID,request_id:str(128)},['id']],
  ['reopen_task','Reopen a task',true,{...commonID,request_id:str(128)},['id']],
  ['start_task','Start a task',true,{...commonID,request_id:str(128)},['id']],
  ['pause_task','Pause a task',true,{...commonID,request_id:str(128)},['id']],
  ['cancel_task','Cancel a task',true,{...commonID,request_id:str(128)},['id']],
  ['add_dependency','Add a prerequisite using the canonical task workflow; cycles and unavailable endpoints are rejected',true,{...commonID,depends_on_id:str(128),request_id:str(128)},['id','depends_on_id']],
  ['remove_dependency','Remove a prerequisite using the canonical task workflow',true,{...commonID,depends_on_id:str(128),request_id:str(128)},['id','depends_on_id']],
  ['delete_task','Move a task to Trash using the canonical archive workflow. The task remains recoverable in Lorvex.',true,{...commonID,request_id:str(128)},['id']],
  ['plan_task','Schedule a task for a date',true,{...commonID,date:str(10),request_id:str(128)},['id','date']],
  ['create_event','Create a Lorvex calendar event. Set all_day=true for an all-day event; otherwise start_time is required. A timed event ending after start_date also requires end_time.',true,{title:str(500),start_date:str(10),end_date:str(10),start_time:str(8),end_time:str(8),all_day:field('boolean'),location:nullable(500),notes:nullable(8000),request_id:str(128)},['title','start_date']],
  ['create_list','Create a Lorvex task list',true,{name:str(150),description:nullable(3000),request_id:str(128)},['name']],
  ['complete_habit','Record a habit completion on a date',true,{...commonID,date:str(10),request_id:str(128)},['id','date']],
  ['uncomplete_habit','Clear a habit completion on a date',true,{...commonID,date:str(10),request_id:str(128)},['id','date']]
];
export const CLOUD_TOOLS=definitions.map(([name,description,writes,properties,required])=>({
  name,description,inputSchema:{type:'object',properties,required,additionalProperties:false},
  annotations:{readOnlyHint:!writes,destructiveHint:['cancel_task','delete_task'].includes(name),
               openWorldHint:false},writes
}));
export function validateTool(name,args) {
  const spec=CLOUD_TOOLS.find(t=>t.name===name);
  if(!spec||!args||typeof args!=='object'||Array.isArray(args)||
     Buffer.byteLength(JSON.stringify(args),'utf8')>256*1024)throw new CloudError(422,'invalid_tool');
  const props=spec.inputSchema.properties;
  for(const k of spec.inputSchema.required){
    if(!(k in args))throw new CloudError(422,'missing_required_'+k);
  }
  for(const [key,value] of Object.entries(args)) {
    if(!Object.hasOwn(props,key))throw new CloudError(422,'unknown_argument_'+key);
    const shape=props[key];
    if(shape.type==='string') {
      if(typeof value!=='string'||(shape.minLength&&value.length<shape.minLength)||
         value.length>shape.maxLength||(shape.enum&&!shape.enum.includes(value)))
        throw new CloudError(422,'invalid_argument_'+key);
    } else if(shape.type==='integer') {
      if(!Number.isInteger(value)||value<shape.minimum||value>shape.maximum)throw new CloudError(422,'invalid_argument_'+key);
    } else if(shape.type==='boolean'){
      if(typeof value!=='boolean')throw new CloudError(422,'invalid_argument_'+key);
    } else if(shape.type==='array'){
      if(!Array.isArray(value)||value.length>shape.maxItems||
         value.some(x=>typeof x!=='string'||x.length>shape.items.maxLength))
        throw new CloudError(422,'invalid_argument_'+key);
    }
  }
  const requiredText=name==='create_list'?'name':['create_task','update_task','create_event'].includes(name)?'title':null;
  if(requiredText&&requiredText in args&&visuallyEmptyText.test(args[requiredText]))
    throw new CloudError(422,'invalid_argument_'+requiredText);
  if(['create_task','update_task'].includes(name)&&'notes' in args&&
     visuallyEmptyText.test(args.notes)&&bodyWhitespaceAfterScrub.test(args.notes))
    throw new CloudError(422,'invalid_argument_notes');
  return spec;
}
const taskFor=t=>({...t,notes:t.body??t.notes??null,priority:t.priority??2,dueDate:t.due_date??null,plannedDate:t.planned_date??null});
const dayPattern=/^\d{4}-\d{2}-\d{2}$/;
function validDay(day) {
  // Original IsoDate's Gregorian round-trip rejects year zero; JavaScript Date accepts it.
  if(typeof day!=='string'||!dayPattern.test(day)||day.startsWith('0000-')||Number.isNaN(Date.parse(day+'T00:00:00Z'))||new Date(day+'T00:00:00Z').toISOString().slice(0,10)!==day)throw new CloudError(422,'invalid_date');
  return day;
}
function accountDay(store,accountId){
  const account=store.get('SELECT timezone FROM accounts WHERE id=?',accountId);
  // PreferenceKeys.prefTimezone is the canonical entity id/key "timezone".
  const preference=store.entity(accountId,'preference','timezone');
  const timezone=preference?preference.value:(account?.timezone||'Asia/Jerusalem');
  if(typeof timezone!=='string')throw new CloudError(422,'invalid_timezone_preference');
  try{
    return new Intl.DateTimeFormat('en-CA',{timeZone:timezone,year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(store.clock()));
  }catch{throw new CloudError(422,'invalid_timezone_preference');}
}
const now=()=>new Date().toISOString().replace(/\.\d{3}Z$/,'.000Z');
const paginate=(list,args)=>{const offset=args.offset??0,limit=args.limit??100;return {
  tasks:list.slice(offset,offset+limit).map(task=>taskRichSummary(taskFor(task))),totalMatching:list.length,
  truncated:list.length>offset+limit,nextOffset:list.length>offset+limit?offset+limit:null}};
const compareTaskListRows=(a,b)=>{
      // Original priorityDue ASC: NULLIF(priority_effective,4), then due/ID.
      const aPriority=a.priority==null||a.priority===4?null:a.priority;
      const bPriority=b.priority==null||b.priority===4?null:b.priority;
      if(aPriority!==bPriority){
        if(aPriority===null)return 1;
        if(bPriority===null)return -1;
        return aPriority-bPriority;
      }
      const aDue=a.due_date??null,bDue=b.due_date??null;
      if(aDue!==bDue){
        if(aDue===null)return 1;
        if(bDue===null)return -1;
        return aDue<bDue?-1:1;
      }
      return a.id<b.id?-1:a.id>b.id?1:0;
};
export function invokeCloudTool(store,accountId,name,args={}) {
  const spec=validateTool(name,args);
  const old=args.id?store.entity(accountId,'task',args.id):null;
  const canonical=['add_dependency','remove_dependency','delete_task','complete_habit','uncomplete_habit'].includes(name)||
    (['complete_task','reopen_task','start_task','pause_task','cancel_task'].includes(name)&&
      (process.env.LORVEX_CANONICAL_CORE_EXECUTABLE||old?.recurrence||
       (old?.recurrence_rollover_state&&old.recurrence_rollover_state!=='none')||old?.recurrence_successor_id));
  if(!spec.writes||canonical)return invokeValidatedTool(store,accountId,name,args);
  return store.tx(()=>{
    const requestId=args.request_id,fingerprint=requestFingerprint(name,args);
    if(requestId){
      const row=store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',accountId,requestId);
      if(row){
        const prior=JSON.parse(row.response);
        if(!prior.request_fingerprint)throw new CloudError(409,'idempotency_reconciliation_required');
        if(prior.mcp_tool!==name||prior.request_fingerprint!==fingerprint||!prior.mcp_response)
          throw new CloudError(409,'idempotency_conflict');
        return prior.mcp_response;
      }
    }
    const result=invokeValidatedTool(store,accountId,name,args);
    if(requestId){
      const row=store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',accountId,requestId);
      if(!row)throw new CloudError(500,'missing_write_receipt');
      const receipt={...JSON.parse(row.response),mcp_tool:name,request_fingerprint:fingerprint,mcp_response:result};
      store.run('UPDATE receipts SET response=? WHERE account_id=? AND request_id=?',JSON.stringify(receipt),accountId,requestId);
    }
    return result;
  });
}
// The original schema seeds this built-in row on every managed native open.
// Cloud browsing exposes the same baseline only when no account row exists.
const inboxBaseline=Object.freeze({
  id:'inbox',name:'Inbox',color:null,icon:'📥',description:null,ai_notes:null,
  version:'0000000000000_0000_0000000000000000',
  created_at:'1970-01-01T00:00:00.000Z',updated_at:'1970-01-01T00:00:00.000Z',
  archived_at:null,position:0
});
// Counts describe this invocation's current cloud rows; future records retain
// the existing cloud projection, without claiming native materialization.
const withListCounts=(catalog,taskRows)=>{
  const byList=new Map();
  for(const task of taskRows){
    if(task.archived_at)continue;
    let count=byList.get(task.list_id);
    if(!count){
      count={openCount:0,completedCount:0,totalCount:0};
      byList.set(task.list_id,count);
    }
    count.totalCount++;
    if(task.status==='open'||task.status==='in_progress')count.openCount++;
    if(task.status==='completed')count.completedCount++;
  }
  return catalog.map(list=>({...list,...(byList.get(list.id)??
    {openCount:0,completedCount:0,totalCount:0})}));
};
// Original ListRepo orders active lists by position, raw created_at, then id.
// Only a losslessly represented current row is comparable here. If any retained
// row is opaque or ambiguous, preserve the complete existing catalog order.
const orderListCatalog=(store,accountId,catalog)=>{
  if(catalog.length<2)return catalog;
  const metadata=new Map(store.all(
    'SELECT entity_id,version,operation,payload_schema_version,payload FROM entities WHERE account_id=? AND entity_type=?',
    accountId,'list').map(row=>[row.entity_id,row]));
  const asciiKey=value=>typeof value==='string'&&/^[\x20-\x7e]+$/.test(value);
  for(const list of catalog){
    const row=metadata.get(list.id);
    if(!row){
      if(list.id==='inbox'&&Object.keys(inboxBaseline).every(key=>list[key]===inboxBaseline[key]))continue;
      return catalog;
    }
    if(row.operation!=='upsert'||row.version!==list.version||
       !Number.isInteger(row.payload_schema_version)||row.payload_schema_version<1||
       row.payload_schema_version>SCHEMA_VERSION)return catalog;
    let value;
    // The original list read already parsed its payloads. A changed metadata
    // snapshot may only retain compatibility order, never add a new read error.
    try{value=JSON.parse(row.payload);}catch{return catalog;}
    if(!value||typeof value!=='object'||Array.isArray(value)||
       row.payload!==JSON.stringify(value)||value.id!==list.id||
       value.position!==list.position||value.created_at!==list.created_at||
       !Number.isSafeInteger(list.position)||list.position<0||
       !asciiKey(list.created_at)||!asciiKey(list.id))return catalog;
  }
  const textOrder=(a,b)=>a<b?-1:a>b?1:0;
  return [...catalog].sort((a,b)=>a.position-b.position||
    textOrder(a.created_at,b.created_at)||textOrder(a.id,b.id));
};
function invokeValidatedTool(store,accountId,name,args) {
  const hydrateTask=task=>hydrateCloudTask(store,accountId,task);
  const tasks=()=>hydrateCloudTasks(store,accountId,store.list(accountId,'task').filter(t=>!t.archived_at));
  // A tombstone or any stored row remains authoritative; it is not absence.
  const unstoredInbox=()=>store.get(
    'SELECT 1 AS present FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    accountId,'list','inbox')?null:{...inboxBaseline};
  const listById=id=>store.entity(accountId,'list',id)??(id==='inbox'?unstoredInbox():null);
  const lists=()=>store.list(accountId,'list');
  const listCatalog=()=>{
    const stored=lists();
    if(stored.some(list=>list.id==='inbox'))return stored;
    const inbox=unstoredInbox();
    return inbox?[...stored,inbox]:stored;
  };
  const events=()=>store.list(accountId,'calendar_event');
  const habits=()=>store.list(accountId,'habit');
  const requestId=args.request_id??null;
  const writeTask=(id,payload)=>store.tx(()=>{
    if(requestId){const cached=store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',accountId,requestId);if(cached)return JSON.parse(cached.response).entity;}
    const result=store.writeEntity(accountId,'task',id,payload,'upsert',requestId,name).entity;
    if(args.tags!==undefined){
      const wanted=new Set();
      for(const label of [...new Set(args.tags.map(t=>t.trim()).filter(Boolean))]){
        let tag=store.list(accountId,'tag').find(t=>t.display_name.toLowerCase()===label.toLowerCase());
        if(!tag){const tagId=randomUUID();tag=store.writeEntity(accountId,'tag',tagId,{id:tagId,display_name:label,color:null,created_at:now(),updated_at:now()},'upsert',null,'tag_task').entity;}
        wanted.add(tag.id);
        const linkId=id+':'+tag.id;
        if(!store.entity(accountId,'task_tag',linkId))store.writeEntity(accountId,'task_tag',linkId,{task_id:id,tag_id:tag.id,created_at:now()},'upsert',null,'tag_task');
      }
      for(const link of store.list(accountId,'task_tag').filter(l=>l.task_id===id&&!wanted.has(l.tag_id)))store.writeEntity(accountId,'task_tag',link.id,{},'delete',null,'untag_task');
    }
    return result;
  });
  let answer;
  if(name==='get_rich_content_catalog'){
    answer=richDocumentCatalog();
  } else if(name==='set_rich_content'){
    const task=store.entity(accountId,'task',args.id);
    if(!task)throw new CloudError(404,'task_not_found');
    if(args.reminder_id){
      const reminder=store.entity(accountId,'task_reminder',args.reminder_id);
      if(!reminder||reminder.task_id!==task.id)throw new CloudError(404,'reminder_not_found');
      store.writeEntity(accountId,'task_reminder',reminder.id,{...reminder,...richContentPatch(task,args,reminder)},'upsert',requestId,name);
      answer={task:taskFor(hydrateTask(task))};
    }else answer={task:taskFor(hydrateTask(writeTask(task.id,{...task,...richContentPatch(task,args)})))};
  } else if(name==='list_tasks'||name==='search_tasks'){
    let list=tasks();
    if(args.status&&args.status!=='all')list=list.filter(t=>
      args.status==='actionable'? !['completed','cancelled','someday'].includes(t.status) : t.status===args.status);
    if(args.list_id)list=list.filter(t=>t.list_id===args.list_id);
    if(args.priority)list=list.filter(t=>t.priority===args.priority);
    const term=(name==='search_tasks'?args.query:args.text)?.trim().toLowerCase();
    if(term)list=list.filter(t=>[t.title,t.body,t.notes,richContentPlainText(t.rich_content),
      ...(t.reminders??[]).map(r=>richContentPlainText(r.rich_content))].some(x=>typeof x==='string'&&x.toLowerCase().includes(term)));
    if(name==='list_tasks')list.sort(compareTaskListRows);
    answer=paginate(list,args);
  } else if(name==='get_task'){
    const t=store.entity(accountId,'task',args.id);
    if(!t)throw new CloudError(404,'task_not_found');
    answer={task:taskFor(hydrateTask(t))};
  } else if(name==='list_dependencies'){
    if(!store.entity(accountId,'task',args.id))throw new CloudError(404,'task_not_found');
    answer={task_id:args.id,dependencies:store.list(accountId,'task_dependency').filter(edge=>edge.task_id===args.id)};
  } else if(['add_dependency','remove_dependency','delete_task'].includes(name)){
    if(!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE)throw new CloudError(503,'canonical_core_required');
    return executeCanonicalTransition(store,accountId,name,args).then(task=>({
      content:[{type:'text',text:JSON.stringify({task:taskFor(task)})}],isError:false
    }));
  } else if(name==='get_summary') {
    answer=store.summary(accountId);
  } else if(name==='get_today'){
    const date=accountDay(store,accountId);
    const allTasks=tasks();
    // Original countActionableTasks counts the workspace, independently of the day pool.
    const openCount=allTasks.reduce((count,t)=>count+Number(t.status==='open'||t.status==='in_progress'),0);
    // Original TaskRepo.Read.getTodayPoolTasks: overdue wins over availability;
    // started work remains in the day independently of its dates.
    const relevant=allTasks.filter(t=>{
      if(t.status!=='open'&&t.status!=='in_progress')return false;
      if(t.status==='in_progress')return true;
      const overdue=t.due_date!=null&&t.due_date<date;
      const actionDate=t.planned_date??t.due_date;
      const todayPool=actionDate!=null&&actionDate<=date&&
        (t.due_date==null||t.due_date>=date);
      const visible=t.available_from==null||t.available_from<=date||overdue;
      return overdue||(todayPool&&visible);
    }).sort((a,b)=>{
      if(a.status!==b.status)return a.status==='in_progress'?-1:1;
      const priority=(a.priority??4)-(b.priority??4);
      if(priority)return priority;
      const aDue=a.due_date??null,bDue=b.due_date??null;
      if(aDue!==bDue){
        if(aDue===null)return 1;
        if(bDue===null)return -1;
        return aDue<bDue?-1:1;
      }
      return a.id<b.id?-1:a.id>b.id?1:0;
    });
    answer={summary:openCount===0?'All clear.':openCount===1?'1 open task.':String(openCount)+' open tasks.',briefing:null,logicalDay:date,tasks:relevant.map(task=>taskRichSummary(taskFor(task)))};
    if(process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT){
      return readDailyBriefing(store,accountId,date).then(briefing=>({
        content:[{type:'text',text:JSON.stringify({...answer,briefing})}],isError:false
      }));
    }
  } else if(name==='list_lists'){
    const catalog=orderListCatalog(store,accountId,listCatalog().filter(list=>!list.archived_at));
    answer={lists:catalog.length?withListCounts(catalog,store.list(accountId,'task')):catalog};
  } else if(name==='get_list_detail'){
    const list=listById(args.id);
    if(!list)throw new CloudError(404,'list_not_found');
    const allTasks=tasks(),listTasks=allTasks.filter(t=>t.list_id===args.id&&
      (t.status==='open'||t.status==='in_progress')).sort(compareTaskListRows);
    answer={list:withListCounts([list],allTasks)[0],...paginate(listTasks,args)};
  } else if(name==='list_events'){
    const from=validDay(args.from),to=validDay(args.to);
    if(from>to)throw new CloudError(422,'invalid_date_range');
    return readCalendarTimeline(store,accountId,from,to).then(answer=>({
      content:[{type:'text',text:JSON.stringify(answer)}],isError:false}));
  } else if(name==='get_event'){
    return readCalendarEvent(store,accountId,args.id).then(answer=>({
      content:[{type:'text',text:JSON.stringify(answer)}],isError:false
    }));
  } else if(name==='list_habits'){
    const day=validDay(args.date??accountDay(store,accountId));
    const records=store.list(accountId,'habit_completion'),catalog=habits();
    // Keep the original read errors/order. One account-scoped metadata batch
    // admits only lossless encodings of this cloud's supported schema versions.
    const metadata=new Map(store.all(
      'SELECT entity_type,entity_id,version,payload,payload_schema_version,device_id FROM entities WHERE account_id=? AND entity_type IN (?,?) AND operation=? AND payload_schema_version BETWEEN ? AND ?',
      accountId,'habit','habit_completion','upsert',1,SCHEMA_VERSION
    ).filter(row=>row.payload===JSON.stringify(JSON.parse(row.payload)))
      .map(row=>[row.entity_type+':'+row.entity_id,row]));
    const supported=new Map([...metadata].map(([id,row])=>[id,row.version]));
    const comparable=(h,c)=>supported.get('habit:'+h.id)===h.version&&
      supported.get('habit_completion:'+c.id)===c.version&&
      Number.isSafeInteger(h.target_count)&&h.target_count>=1&&
      // Original ApplyEdge / ValidationLimits.maxHabitTargetCount: 1...1000.
      Number.isSafeInteger(c.value)&&c.value>=1&&c.value<=1000&&
      c.completed_date===day&&c.id===h.id+':'+day;
    // Opaque rows retain legacy presence semantics, without asserting native
    // acceptance or normalizing their stored values. Only represented counts compare.
    const activeCatalog=catalog.filter(h=>!(supported.get('habit:'+h.id)===h.version&&h.archived===true));
    const explicitPositions=activeCatalog.every(h=>supported.get('habit:'+h.id)===h.version&&Number.isSafeInteger(h.position));
    const distinctPositions=explicitPositions&&new Set(activeCatalog.map(h=>h.position)).size===activeCatalog.length;
    const habitAnswer=orderedCatalog=>({date:day,habits:orderedCatalog.map(h=>({...h,completed:records.some(c=>
      c.habit_id===h.id&&(c.completed_date??c.date)===day&&
      (comparable(h,c)?c.value>=h.target_count:true))}))});
    if(explicitPositions&&!distinctPositions){
      return readHabitOrder(day,activeCatalog,metadata).then(({catalog:orderedCatalog})=>({
        content:[{type:'text',text:JSON.stringify(habitAnswer(orderedCatalog))}],isError:false
      }));
    }
    answer=habitAnswer(distinctPositions?[...activeCatalog].sort((a,b)=>a.position-b.position):activeCatalog);
  } else if(name==='create_task'){
    const id=randomUUID(),date=now();
    if(!args.title.trim())throw new CloudError(422,'invalid_argument_title');
    if(args.list_id&&args.list_id!=='inbox'&&!store.entity(accountId,'list',args.list_id))throw new CloudError(404,'list_not_found');
    if(args.due_date)validDay(args.due_date);
    if(args.planned_date)validDay(args.planned_date);
    let listId=args.list_id??'inbox';
    if(args.list_id==null){
      // Keep opaque newer schemas on the existing Inbox fallback. This reader
      // does not implement the native engine's next-schema materialization.
      const supportedEntity=(kind,entityId)=>{
        const row=store.get('SELECT payload_schema_version FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
          accountId,kind,entityId);
        return row&&row.payload_schema_version<=SCHEMA_VERSION?store.entity(accountId,kind,entityId):null;
      };
      // The original wire value is already the logical list-ID string.
      const defaultListId=supportedEntity('preference','default_list_id')?.value;
      if(typeof defaultListId==='string'&&supportedEntity('list',defaultListId))
        listId=defaultListId;
    }
    const entity={
      id,title:args.title.trim(),body:args.notes??null,status:'open',
      list_id:listId,priority:args.priority??2,
      due_date:args.due_date??null,planned_date:args.planned_date??null,
      estimated_minutes:args.estimated_minutes??null,tags:args.tags??[],
      defer_count:0,created_at:date,updated_at:date
    };
    Object.assign(entity,optionalRichContentPatch(entity,args));
    answer={task:taskFor(hydrateTask(writeTask(id,entity)))};
  } else if(name==='update_task'||['complete_task','reopen_task','start_task','pause_task','cancel_task','plan_task'].includes(name)){
    const old=store.entity(accountId,'task',args.id);
    if(!old)throw new CloudError(404,'task_not_found');
    if((process.env.LORVEX_CANONICAL_CORE_EXECUTABLE||old.recurrence||(old.recurrence_rollover_state&&old.recurrence_rollover_state!=='none')||old.recurrence_successor_id)&&
       ['complete_task','reopen_task','start_task','pause_task','cancel_task'].includes(name)){
      if(!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE)throw new CloudError(503,'recurring_transition_requires_canonical_core');
      return executeCanonicalTransition(store,accountId,name,args).then(task=>({
        content:[{type:'text',text:JSON.stringify({task:taskFor(task)})}],isError:false
      }));
    }
    const patch={};
    if(name==='update_task'){
      Object.assign(patch,optionalRichContentPatch(old,args));
      for(const key of ['title','priority','estimated_minutes'])if(key in args)patch[key]=args[key];
      if('notes' in args)patch.body=args.notes;
      if('tags' in args)patch.tags=args.tags;
      if(args.clear_due)patch.due_date=null;
      else if(args.due_date){validDay(args.due_date);patch.due_date=args.due_date;}
      if(args.clear_planned)patch.planned_date=null;
      else if(args.planned_date){validDay(args.planned_date);patch.planned_date=args.planned_date;}
    }
    if(name==='complete_task')Object.assign(patch,{status:'completed',completed_at:now()});
    if(name==='reopen_task')Object.assign(patch,{status:'open',completed_at:null,cancelled_at:null});
    if(name==='cancel_task')Object.assign(patch,{status:'cancelled',completed_at:null});
    if(name==='start_task')Object.assign(patch,{status:'in_progress'});
    if(name==='pause_task')Object.assign(patch,{status:'open'});
    if(name==='plan_task'){patch.planned_date=validDay(args.date);}
    // Original TaskRepo.Write binds a planned time to its day.
    if(Object.hasOwn(patch,'planned_date')&&
       (patch.planned_date===null||patch.planned_date!==old.planned_date)){
      patch.planned_start_minutes=null;
      patch.planned_end_minutes=null;
    }
    answer={task:taskFor(hydrateTask(writeTask(args.id,{...old,...patch})))};
  } else if(name==='create_list'){
    const id=randomUUID(),date=now();
    // Original ListValidation.normalizeOptionalText clears a blank description.
    // Preserve visible authored bytes; only the native blank-to-null rule applies.
    const rawDescription=args.description??null;
    const description=rawDescription===null||visuallyEmptyText.test(rawDescription)?null:rawDescription;
    const entity={id,name:args.name.trim(),description,position:lists().length,created_at:date,updated_at:date};
    answer={list:store.writeEntity(accountId,'list',id,entity,'upsert',requestId,name).entity};
  } else if(name==='create_event'){
    const start=validDay(args.start_date),end=validDay(args.end_date??args.start_date);
    // Match the original native MCP boundary: explicit all-day events discard
    // clocks; otherwise CalendarEventTiming requires a start and a valid span.
    const allDay=args.all_day??false;
    const startTime=allDay?null:args.start_time??null,endTime=allDay?null:args.end_time??null;
    for(const t of [startTime,endTime])if(t!==null&&!/^([01]\d|2[0-3]):[0-5]\d$/.test(t))throw new CloudError(422,'invalid_time');
    if(end<start)throw new CloudError(422,'invalid_date_range');
    if(!allDay){
      if(startTime===null)throw new CloudError(422,'missing_start_time');
      if(end>start&&endTime===null)throw new CloudError(422,'missing_end_time');
      if(end===start&&endTime!==null&&endTime<startTime)throw new CloudError(422,'invalid_time_range');
    }
    const id=randomUUID(),date=now();
    const entity={
      id,title:args.title,start_date:start,end_date:end,start_time:startTime,
      end_time:endTime,all_day:allDay,
      location:args.location??null,description:args.notes??null,event_type:'event',
      recurrence:null,created_at:date,updated_at:date
    };
    answer={event:store.writeEntity(accountId,'calendar_event',id,entity,'upsert',requestId,name).entity};
  } else if(name==='complete_habit'||name==='uncomplete_habit'){
    return executeCanonicalHabitCommand(store,accountId,name,args,{validateDate:validDay});
  } else throw new CloudError(404,'unknown_tool');
  if(['get_task','list_tasks','search_tasks'].includes(name)){
    const projected=readTaskTags(store,accountId,name==='get_task'?[answer.task]:answer.tasks);
    if(projected)return projected.then(tasks=>({
      content:[{type:'text',text:JSON.stringify(name==='get_task'?{...answer,task:tasks[0]}:{...answer,tasks})}],
      isError:false
    }));
  }
  return {content:[{type:'text',text:JSON.stringify(answer)}],isError:false};
}
