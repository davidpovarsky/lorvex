import {spawn} from 'node:child_process';
import {CloudError,validateEnvelope,SCHEMA_VERSION} from './store.mjs';
import {requestFingerprint} from './request-fingerprint.mjs';
import {hydrateCloudTask} from './task-result.mjs';
import {payloadContract,SERVER_WRITE_SCHEMA_VERSION,RECURRENCE_RELEASE_SCHEMA_VERSION} from './payload.mjs';

const MAX_BYTES=32*1024*1024;
const MAX_ENTITIES=50000;

// Keep the original workflow as the only mutation engine. Retain the complete
// recognized non-task graph and every task it references; omit only proven
// independent plain task roots. This inventory is pinned to payload schema 005.
const SNAPSHOT_SCOPE='independent_tasks_v2';
const HABIT_SNAPSHOT_SCOPE='independent_tasks_for_habits_v1';
const PROJECTION_SCHEMA_VERSION=SERVER_WRITE_SCHEMA_VERSION;
const PROJECTABLE_KINDS=new Set(['task','list','preference','tag','task_tag',
  'task_dependency','task_calendar_event_link','task_delegation','task_reminder',
  'task_checklist_item','habit','habit_completion','habit_skip','habit_reminder_policy',
  'calendar_event','calendar_series_cutover','memory','daily_review','daily_briefing']);
// The original ApplyFk.requiredDependencies is the hard-reference authority.
// Keep both dependency endpoints, including edges unrelated to the action.
const TASK_REFERENCES=new Map([
  ['task_tag',['task_id']],['task_dependency',['task_id','depends_on_task_id']],
  ['task_calendar_event_link',['task_id']],['task_delegation',['task_id']],
  ['task_reminder',['task_id']],['task_checklist_item',['task_id']]
]);
const LIFECYCLE_ACTIONS=new Set(['start_task','pause_task','complete_task','cancel_task','reopen_task']);
const HABIT_ACTIONS=new Set(['complete_habit','uncomplete_habit']);
const RECURRENCE_FIELDS=['recurrence','recurrence_group_id','canonical_occurrence_date',
  'recurrence_instance_key','recurrence_successor_id','spawned_from','spawned_from_version'];

// This is deliberately an omission allowlist, not a second mutation/validation
// engine. Ambiguous records stay in the native snapshot and are validated by
// the original Apply boundary. Use the existing immutable payload contract.
const taskContract=payloadContract.entities.task;
const taskKeys=new Set([...taskContract.operations.upsert.required_keys,
  ...taskContract.operations.upsert.optional_keys]);
const canonicalHlc=/^\d{13}_\d{4}_[0-9a-f]{16}$/;
const canonicalUuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const loneSurrogate=/[\uD800-\uDFFF]/u;
function omissionEnvelopeIsLossless(row,payload){
  // Original SyncEnvelope bounds device IDs by UTF-8 bytes, and its JSON
  // parser preserves numeric spelling and scans discarded duplicate values.
  // Keep noncanonical/ambiguous encodings for that original parser. Current
  // admitted task/checklist payloads are flat; never invent a second parser.
  return Buffer.byteLength(row.device_id)<=128&&!loneSurrogate.test(row.device_id)&&
    row.payload===JSON.stringify(payload)&&Object.entries(payload).every(([key,value])=>
      !loneSurrogate.test(key)&&(value===null||typeof value==='number'||typeof value==='boolean'||
      (typeof value==='string'&&!loneSurrogate.test(value))));
}
function plainTaskCanBeOmitted(row,payload,liveListIds){
  // The original recurrence engine can address a detached successor solely by
  // its reserved deterministic UUIDv8 identity, without an explicit lineage FK.
  // Keep that entire namespace; never duplicate native successor-ID generation.
  if(row.operation!=='upsert'||row.entity_id[14]==='8'||!omissionEnvelopeIsLossless(row,payload))return false;
  if(row.payload_schema_version!==PROJECTION_SCHEMA_VERSION||payload.version!==row.version||
     payload.id!==row.entity_id||
     (payload.list_id!=='inbox'&&!liveListIds.has(payload.list_id))||payload.rich_content!=null||
     RECURRENCE_FIELDS.some(key=>payload[key]!=null)||
     (payload.recurrence_exceptions!=null&&payload.recurrence_exceptions!=='[]')||
     !['none','ended'].includes(payload.recurrence_rollover_state))return false;
  if(taskContract.operations.upsert.required_keys.some(key=>!(key in payload))||
     Object.keys(payload).some(key=>!taskKeys.has(key)))return false;
  for(const [key,value] of Object.entries(payload)){
    const field=taskContract.fields[key];
    const type=value===null?'null':Number.isSafeInteger(value)?'integer':typeof value;
    if(!field?.types.includes(type))return false;
    if(value===null)continue;
    if(field.enum&&!field.enum.includes(value))return false;
    if(typeof value==='number'&&((field.minimum!==undefined&&value<field.minimum)||
       (field.maximum!==undefined&&value>field.maximum)))return false;
    if(field.format){
      switch(field.format){
        case 'hlc':if(!canonicalHlc.test(value)||value>row.version)return false;break;
        case 'uuid':if(!canonicalUuid.test(value))return false;break;
        case 'uuid-or-inbox':if(value!=='inbox'&&!canonicalUuid.test(value))return false;break;
        case 'civil-date':
          if(!/^[1-9]\d{3}-\d{2}-\d{2}$/.test(value)||
             new Date(value+'T00:00:00.000Z').toISOString().slice(0,10)!==value)return false;
          break;
        case 'rfc3339-utc':
          if(!/^[1-9]\d{3}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(value)||
             new Date(value).toISOString()!==value)return false;
          break;
        case 'json-array-string':if(value!=='[]')return false;break;
        default:return false;
      }
    }
  }
  // Small visible text is a strict subset of the native text/byte budgets.
  // Retain larger/unusual text for canonical validation rather than duplicating
  // the Unicode sanitizer or rich-document engine here.
  for(const key of ['title','body','raw_input','ai_notes']){
    const value=payload[key];
    if(value==null)continue;
    if(Buffer.byteLength(JSON.stringify(value))>1000||
       /[\uD800-\uDFFF]/u.test(value)||
       (value!==''&&!/[\p{L}\p{N}\p{P}\p{S}]/u.test(value))||
       (key==='title'&&value===''))return false;
  }
  if((payload.status==='completed')!==(payload.completed_at!=null))return false;
  if(payload.recurrence_rollover_state==='ended'&&
     !['completed','cancelled'].includes(payload.status))return false;
  const start=payload.planned_start_minutes,end=payload.planned_end_minutes;
  if(!(start===null&&end===null)&&
     !(payload.planned_date!=null&&start!==null&&end!==null&&start<end))return false;
  return true;
}

const checklistContract=payloadContract.entities.task_checklist_item;
const checklistKeys=new Set(checklistContract.operations.upsert.required_keys);
function plainChecklistCanBeOmitted(row,payload){
  if(row.operation!=='upsert'||!omissionEnvelopeIsLossless(row,payload)||
     row.payload_schema_version!==PROJECTION_SCHEMA_VERSION||payload.id!==row.entity_id||payload.version!==row.version||
     checklistContract.operations.upsert.required_keys.some(key=>!(key in payload))||
     Object.keys(payload).some(key=>!checklistKeys.has(key)))return false;
  for(const [key,value] of Object.entries(payload)){
    const field=checklistContract.fields[key];
    const type=value===null?'null':Number.isSafeInteger(value)?'integer':typeof value;
    if(!field?.types.includes(type))return false;
    if(value===null)continue;
    if(typeof value==='number'&&field.minimum!==undefined&&value<field.minimum)return false;
    switch(field.format){
      case undefined:break;
      case 'uuid':if(!canonicalUuid.test(value))return false;break;
      case 'hlc':if(!canonicalHlc.test(value)||value>row.version)return false;break;
      case 'rfc3339-utc':
        if(!/^[1-9]\d{3}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(value)||
           new Date(value).toISOString()!==value)return false;
        break;
      default:return false;
    }
  }
  // A small visible NFC subset is unchanged by the original Unicode scrubber.
  // Retain controls, joiners, unusual text and larger values for original Apply.
  const text=payload.text;
  return Buffer.byteLength(JSON.stringify(text))<=1000&&text===text.trim()&&
    text===text.normalize('NFC')&&/[\p{L}\p{N}\p{P}\p{S}]/u.test(text)&&
    /^[\p{L}\p{M}\p{N}\p{P}\p{S}\p{Zs}]+$/u.test(text);
}

function checklistComponentsAreIndependent(action,target,payload){
  if(!['complete_task','cancel_task'].includes(action))return true;
  // Native recurrence completion/cancel may INSERT newly minted checklist IDs.
  // Keep every existing checklist in that case, including uniqueness barriers.
  return target?.operation==='upsert'&&target.payload_schema_version===PROJECTION_SCHEMA_VERSION&&
    target.entity_id[14]!=='8'&&payload&&RECURRENCE_FIELDS.every(key=>payload[key]===null)&&
    (payload.recurrence_exceptions===null||payload.recurrence_exceptions==='[]')&&
    ['none','ended'].includes(payload.recurrence_rollover_state);
}

export function canonicalSnapshot(rows,action,id){
  return selectCanonicalSnapshot(rows,action,id,false);
}

export function canonicalHabitSnapshot(rows,action,id){
  return selectCanonicalSnapshot(rows,action,id,true);
}

function selectCanonicalSnapshot(rows,action,id,habit){
  const full={envelopes:rows};
  if(!(habit?HABIT_ACTIONS:LIFECYCLE_ACTIONS).has(action)||SCHEMA_VERSION!==RECURRENCE_RELEASE_SCHEMA_VERSION)return full;
  // The original shared habit command reads only the retained habit graph.
  // An equal textual task ID is not a relationship to the habit being changed.
  // Keep the same original Apply/recurrence/repair closure and omission guards.
  const parsed=new Map(),requiredTaskIds=new Set(habit?[]:[id]),taskIds=new Set(),checklists=[],lists=new Map();
  try{
    for(const row of rows){
      if(!PROJECTABLE_KINDS.has(row.entity_type)||
         row.payload_schema_version>PROJECTION_SCHEMA_VERSION)return full;
      validateEnvelope(row);
      const payload=JSON.parse(row.payload);
      parsed.set(row,payload);
      if(row.entity_type==='list')lists.set(row.entity_id,lists.has(row.entity_id)?null:row);
      if(row.entity_type==='task'){
        // Release history may reference a detached successor. Never omit it or
        // project a newer schema through the audited v5 optimization.
        if(Object.hasOwn(payload,'recurrence_release_versions'))return full;
        // Keep every death barrier and its original recurrence/child closure.
        // Only an independent live plain task can ever be omitted below.
        taskIds.add(row.entity_id);
        // Retain lineage endpoints even when that endpoint is otherwise plain.
        // Every task carrying recurrence metadata also fails the omission guard.
        for(const key of ['spawned_from','recurrence_successor_id']){
          if(payload[key]!=null){
            if(typeof payload[key]!=='string')return full;
            requiredTaskIds.add(payload[key]);
          }
        }
      }else{
        for(const key of TASK_REFERENCES.get(row.entity_type)??[]){
          // Ownerless child/edge tombstones use the original full path.
          if(typeof payload[key]!=='string')return full;
          if(row.entity_type==='task_checklist_item')checklists.push([row,payload[key]]);
          else requiredTaskIds.add(payload[key]);
        }
        if(row.entity_type==='daily_review'){
          // These soft links are materialized by ApplyDayScoped, independently
          // of the hard FK preflight inventory.
          if(!Array.isArray(payload.linked_task_ids)||
             payload.linked_task_ids.some(taskId=>typeof taskId!=='string'))return full;
          for(const taskId of payload.linked_task_ids)requiredTaskIds.add(taskId);
        }
      }
    }
    // All list rows stay in the original native snapshot. A unique current
    // live parent materializes before tasks in the original topological Apply.
    // Keep missing/deleted/ambiguous parents' tasks for native fallback/repair.
    const liveListIds=new Set([...lists].filter(([listId,row])=>row&&
      canonicalUuid.test(listId)&&row.operation==='upsert'&&
      row.payload_schema_version===PROJECTION_SCHEMA_VERSION&&
      parsed.get(row).id===listId&&parsed.get(row).version===row.version).map(([listId])=>listId));
    const target=rows.find(row=>row.entity_type==='task'&&row.entity_id===id);
    const allowChecklistComponents=checklistComponentsAreIndependent(action,target,parsed.get(target));
    const optionalChecklists=new Map();
    for(const [row,owner] of checklists){
      if(!taskIds.has(owner))return full;
      if(allowChecklistComponents&&plainChecklistCanBeOmitted(row,parsed.get(row)))
        optionalChecklists.set(row,owner);
      else requiredTaskIds.add(owner);
    }
    if([...requiredTaskIds].some(taskId=>!taskIds.has(taskId)))return full;
    const omittedTaskIds=new Set(rows.filter(row=>row.entity_type==='task'&&
      !requiredTaskIds.has(row.entity_id)&&plainTaskCanBeOmitted(row,parsed.get(row),liveListIds)).map(row=>row.entity_id));
    const selected=rows.filter(row=>row.entity_type==='task'? !omittedTaskIds.has(row.entity_id):
      !optionalChecklists.has(row)||!omittedTaskIds.has(optionalChecklists.get(row)));
    if(selected.length===rows.length)return full;
    return {envelopes:selected,snapshot_scope:habit?HABIT_SNAPSHOT_SCOPE:SNAPSHOT_SCOPE,
      observed_versions:rows.map(row=>row.version)};
  }catch{return full;}
}


// This boundary calls the existing Swift workflow and sync engine. It contains
// no recurrence rules and creates no second persistent database.
export function runCanonicalProcess(input,{
  executable=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE,
  timeoutMs=15000,maxBytes=MAX_BYTES
}={}){
  if(!executable)throw new CloudError(503,'recurring_transition_requires_canonical_core');
  const encoded=JSON.stringify(input);
  if(Buffer.byteLength(encoded)>maxBytes)throw new CloudError(413,'canonical_snapshot_too_large');
  return new Promise((resolve,reject)=>{
    let settled=false,stdout=[],size=0,stderrSize=0,timer;
    const child=spawn(executable,[],{stdio:['pipe','pipe','pipe'],env:{
      PATH:process.env.PATH,LANG:'C.UTF-8',TZ:input.timezone,
      ...(process.env.LD_LIBRARY_PATH?{LD_LIBRARY_PATH:process.env.LD_LIBRARY_PATH}:{})
    }});
    const finish=(error,value)=>{
      if(settled)return;
      settled=true;clearTimeout(timer);
      if(error){child.kill('SIGKILL');reject(error);}else resolve(value);
    };
    timer=setTimeout(()=>finish(new CloudError(503,'canonical_transition_timeout')),timeoutMs);
    child.on('error',()=>finish(new CloudError(503,'canonical_core_unavailable')));
    child.stdin.on('error',()=>{});
    child.stdout.on('data',chunk=>{
      if(settled)return;
      size+=chunk.length;
      if(size>maxBytes)return finish(new CloudError(502,'canonical_output_too_large'));
      stdout.push(chunk);
    });
    child.stderr.on('data',chunk=>{
      stderrSize+=chunk.length;
      if(stderrSize>65536)finish(new CloudError(502,'canonical_error_output_too_large'));
    });
    child.on('close',code=>{
      if(settled)return;
      if(code!==0)return finish(new CloudError(422,'canonical_transition_rejected'));
      try{finish(null,JSON.parse(Buffer.concat(stdout).toString('utf8')));}
      catch{finish(new CloudError(502,'invalid_canonical_response'));}
    });
    child.stdin.end(encoded);
  });
}

function receipt(store,accountId,requestId,action,id,fingerprint){
  if(!requestId)return null;
  const row=store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',accountId,requestId);
  if(!row)return null;
  const prior=JSON.parse(row.response);
  if(!prior.request_fingerprint)throw new CloudError(409,'idempotency_reconciliation_required');
  if(prior.canonical_tool!==action||prior.entity_id!==id||prior.request_fingerprint!==fingerprint||!prior.entity)
    throw new CloudError(409,'idempotency_conflict');
  return prior.entity;
}
const checkpoint=(store,accountId)=>Number(store.get('SELECT coalesce(max(seq),0) AS seq FROM changes WHERE account_id=?',accountId).seq);
const retry=Symbol('retry_canonical_snapshot');

const HABIT_COMMAND_CONTRACT='habit_completion_v1';
function habitReceipt(store,accountId,requestId,action,id,fingerprint){
  if(!requestId)return null;
  const row=store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?',accountId,requestId);
  if(!row)return null;
  const prior=JSON.parse(row.response);
  if(!prior.request_fingerprint)throw new CloudError(409,'idempotency_reconciliation_required');
  if(prior.mcp_tool!==action||prior.request_fingerprint!==fingerprint||!prior.mcp_response)
    throw new CloudError(409,'idempotency_conflict');
  return prior.mcp_response;
}

// Both command families use this original snapshot/checkpoint/receive transaction.
// Task-specific response and receipt contracts remain in their original branches.
async function executeCanonicalCommand(store,accountId,action,args,{execute,habit=false,validateDate}){
  const readReceipt=habit?habitReceipt:receipt;
  const requestId=args.request_id??null;
  const fingerprint=requestFingerprint(action,args);
  const {request_id,...parameters}=args;
  for(let attempt=0;attempt<3;attempt++){
    const prior=readReceipt(store,accountId,requestId,action,args.id,fingerprint);
    if(prior)return prior;
    const snapshot=store.tx(()=>{
      const account=store.get('SELECT timezone FROM accounts WHERE id=?',accountId);
      if(!account)throw new CloudError(404,'account_not_found');
      if(habit){
        if(!store.entity(accountId,'habit',args.id))throw new CloudError(404,'habit_not_found');
        // The caller supplies the existing tool date validator; no second parser.
        if(typeof validateDate!=='function')throw new CloudError(500,'habit_date_validator_required');
        validateDate(args.date);
      }else{
        if(!store.entity(accountId,'task',args.id))throw new CloudError(404,'task_not_found');
        if(args.depends_on_id&&!store.entity(accountId,'task',args.depends_on_id))throw new CloudError(404,'dependency_task_not_found');
      }
      const rows=store.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id LIMIT ?',accountId,MAX_ENTITIES+1);
      if(rows.length>MAX_ENTITIES)throw new CloudError(413,'canonical_snapshot_too_large');
      return {seq:checkpoint(store,accountId),input:{
        ...(habit?canonicalHabitSnapshot:canonicalSnapshot)(rows.map(row=>store.wire(row)),action,args.id),action,arguments:parameters,
        device_id:'lorvex-cloud-server',now:new Date(store.clock()).toISOString(),timezone:account.timezone,
        ...(habit?{command_contract:HABIT_COMMAND_CONTRACT}:{})
      }};
    });
    const result=await execute(snapshot.input);
    if(habit&&result?.command_contract!==HABIT_COMMAND_CONTRACT)
      throw new CloudError(503,'canonical_command_protocol_mismatch');
    if(habit&&(result.snapshot_scope??null)!==(snapshot.input.snapshot_scope??null))
      throw new CloudError(503,'canonical_snapshot_protocol_mismatch');
    if(snapshot.input.snapshot_scope&&result?.snapshot_scope!==snapshot.input.snapshot_scope)
      throw new CloudError(503,'canonical_snapshot_protocol_mismatch');
    if(!result||!Array.isArray(result.envelopes)||typeof result.changed!=='boolean'||
       result.envelopes.length>MAX_ENTITIES||
       (habit?result.result?.habit_id!==args.id||result.result?.date!==args.date:
         !result.result?.task||result.result.task.id!==args.id))
      throw new CloudError(502,'invalid_canonical_response');
    const seen=new Set();
    for(const envelope of result.envelopes){
      validateEnvelope(envelope);
      const key=envelope.entity_type+':'+envelope.entity_id;
      const payloadVersion=JSON.parse(envelope.payload).version;
      // Canonical tombstones retain the deleted row's snapshot version;
      // their envelope carries the newer deletion version. Upserts carry
      // the same version in both places.
      const coherentVersion=typeof payloadVersion==='string'&&/^\d{13}_\d{4}_[0-9a-f]{16}$/.test(payloadVersion)&&
        (envelope.operation==='delete'?payloadVersion<=envelope.version:payloadVersion===envelope.version);
      if(seen.has(key)||envelope.payload_schema_version>SCHEMA_VERSION||
         !coherentVersion)
        throw new CloudError(502,'invalid_canonical_envelope');
      seen.add(key);
    }
    try{
      return store.tx(()=>{
        const cached=readReceipt(store,accountId,requestId,action,args.id,fingerprint);
        if(cached)return cached;
        if(checkpoint(store,accountId)!==snapshot.seq)throw retry;
        for(const envelope of result.envelopes){
          const outcome=store.receive(accountId,envelope);
          if(outcome.status==='stale')throw new CloudError(409,'canonical_result_stale');
        }
        let entity;
        if(habit){
          if(!store.entity(accountId,'habit',args.id))throw new CloudError(502,'canonical_habit_missing');
          entity={content:[{type:'text',text:JSON.stringify({habits:store.list(accountId,'habit')})}],isError:false};
        }else{
          const task=store.entity(accountId,'task',args.id);
          if(!task)throw new CloudError(502,'canonical_task_missing');
          entity=hydrateCloudTask(store,accountId,task);
        }
        const auditId=habit?args.id+':'+args.date:args.id;
        store.run('INSERT INTO audit(account_id,action,entity_id,created) VALUES(?,?,?,?)',accountId,action,auditId,store.clock());
        if(requestId)store.run('INSERT INTO receipts(account_id,request_id,response,created) VALUES(?,?,?,?)',accountId,requestId,
          JSON.stringify(habit?{mcp_tool:action,request_fingerprint:fingerprint,mcp_response:entity,
            command_contract:HABIT_COMMAND_CONTRACT,entity_id:args.id}:
            {canonical_tool:action,entity_id:args.id,request_fingerprint:fingerprint,entity}),store.clock());
        return entity;
      });
    }catch(error){if(error!==retry)throw error;}
  }
  throw new CloudError(409,'canonical_snapshot_changed_retry');
}

export async function executeCanonicalTransition(store,accountId,action,args,{execute=runCanonicalProcess}={}){
  return executeCanonicalCommand(store,accountId,action,args,{execute});
}

export async function executeCanonicalHabitCommand(store,accountId,action,args,{execute=runCanonicalProcess,validateDate}={}){
  if(!['complete_habit','uncomplete_habit'].includes(action))throw new CloudError(422,'invalid_habit_command');
  const run=input=>{
    // Receipt replay and original target/date errors precede helper availability.
    if(execute===runCanonicalProcess&&!process.env.LORVEX_CANONICAL_CORE_EXECUTABLE)
      throw new CloudError(503,'canonical_core_required');
    return execute(input);
  };
  return executeCanonicalCommand(store,accountId,action,args,{execute:run,habit:true,validateDate});
}
