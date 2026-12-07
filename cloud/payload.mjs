import {readFileSync,existsSync} from 'node:fs';

// The sole schema authority is Lorvex's existing versioned payload contract.
// Deployment copies this exact file beside the service, never a hand-written schema.
const candidates=[process.env.LORVEX_CLOUD_CONTRACT_PATH,
  new URL('../schema/sync_payload/006.json',import.meta.url),
  new URL('./sync-payload-006.json',import.meta.url)].filter(Boolean);
const contractPath=candidates.find(p=>existsSync(p));
if(!contractPath)throw new Error('Missing canonical Lorvex sync payload contract 006');
export const payloadContract=JSON.parse(readFileSync(contractPath,'utf8'));
if(payloadContract.payload_schema_version!==6)throw new Error('Lorvex cloud requires canonical payload contract 006');
export const SERVER_WRITE_SCHEMA_VERSION=5;
export const RECURRENCE_RELEASE_SCHEMA_VERSION=6;
export const entityKinds=new Set(Object.keys(payloadContract.entities).filter(k=>k!=='ai_changelog'));

export const taskGroups={
 content_version:['title','body','rich_content','raw_input','ai_notes','list_id','priority'],
 schedule_version:['due_date','estimated_minutes','recurrence','spawned_from','spawned_from_version','recurrence_group_id','recurrence_instance_key','canonical_occurrence_date','last_deferred_at','last_defer_reason','planned_date','planned_start_minutes','planned_end_minutes','available_from','defer_count','recurrence_exceptions'],
 lifecycle_version:['status','completed_at','recurrence_rollover_state','recurrence_successor_id'],
 archive_version:['archived_at']
};

// Transport-only preservation of the original Swift grow-only release map.
// All recurrence decisions remain in the canonical native core.
export function joinRecurrenceReleaseHistory(previous,incoming,version,previousVersion=version){
  const entries=new Map();
  const hlc=/^\d{13}_\d{4}_[0-9a-f]{16}$/;
  const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
  for(const [values,through] of [[previous,previousVersion],[incoming,version]]){
    if(values===undefined)continue;
    if(!Array.isArray(values))throw new TypeError('invalid_recurrence_release_history');
    for(const entry of values){
      if(!entry||typeof entry!=='object'||Array.isArray(entry)||Object.keys(entry).length!==2||
         typeof entry.successor_id!=='string'||!uuid.test(entry.successor_id)||
         typeof entry.authorized_through!=='string'||!hlc.test(entry.authorized_through)||
         entry.authorized_through>through)throw new TypeError('invalid_recurrence_release_history');
      const prior=entries.get(entry.successor_id);
      if(prior===undefined||entry.authorized_through>prior)entries.set(entry.successor_id,entry.authorized_through);
    }
  }
  return [...entries.entries()].sort(([a],[b])=>a<b?-1:a>b?1:0)
    .map(([successor_id,authorized_through])=>({authorized_through,successor_id}));
}

export function projectServerPayload(kind,input,id,version,previous=null,operation='upsert'){
  if(operation==='delete')return {version};
  const spec=payloadContract.entities[kind];
  if(!spec)throw new Error('Unknown canonical entity '+kind);
  const value={...input,version};
  if ((kind==='task'||kind==='task_reminder') && !('rich_content' in value) && previous && 'rich_content' in previous)
    value.rich_content=previous.rich_content;
  if(kind==='task'&&(Object.hasOwn(value,'recurrence_release_versions')||Object.hasOwn(previous??{},'recurrence_release_versions'))){
    const releases=joinRecurrenceReleaseHistory(previous?.recurrence_release_versions,
      value.recurrence_release_versions,version,previous?.version??version);
    if(releases.length)value.recurrence_release_versions=releases;
    else delete value.recurrence_release_versions;
  }
  if('id' in spec.fields)value.id=id;
  if('updated_at' in spec.fields)value.updated_at=new Date().toISOString();
  for(const key of spec.operations.upsert.required_keys){
    if(value[key]!==undefined)continue;
    const field=spec.fields[key];
    if(field.types.includes('null'))value[key]=null;
    else if(field.format==='hlc')value[key]=version;
    else if(key==='recurrence_rollover_state')value[key]='none';
  }
  if(kind==='task')for(const [clock,keys] of Object.entries(taskGroups)){
    if(!previous || !previous[clock] || keys.some(k=>JSON.stringify(previous[k]??null)!==JSON.stringify(value[k]??null)))value[clock]=version;
  }
  if(kind==='calendar_event'&&!previous){value.content_version=version;value.recurrence_topology_version=version;}
  const output=Object.fromEntries(Object.entries(value).filter(([key])=>key in spec.fields));
  for(const key of spec.operations.upsert.required_keys){
    const field=spec.fields[key],v=output[key];
    const type=v===null?'null':Array.isArray(v)?'array':Number.isInteger(v)?'integer':typeof v;
    if(v===undefined||!field.types.includes(type))throw new Error('Invalid canonical '+kind+'.'+key);
    if(v!==null&&field.enum&&!field.enum.includes(v))throw new Error('Invalid canonical enum '+kind+'.'+key);
    if(typeof v==='number'&&((field.minimum!==undefined&&v<field.minimum)||(field.maximum!==undefined&&v>field.maximum)))throw new Error('Invalid canonical range '+kind+'.'+key);
  }
  return output;
}
