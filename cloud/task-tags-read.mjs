import {CloudError} from './store.mjs';
import {runCanonicalProcess} from './canonical.mjs';

const contract='task_tags_read_v1';
const exactKeys=(value,keys)=>value!==null&&typeof value==='object'&&!Array.isArray(value)&&
  Object.keys(value).length===keys.length&&keys.every(key=>Object.hasOwn(value,key));

// No tag alphabet, comparator or name normalization lives here. The original
// Apply/query engine returns only tag arrays for this captured result page.
// A null return is the exact empty-relationship fast path, requiring no helper.
export function readTaskTags(store,accountId,tasks){
  if(tasks.length===0)return null;
  const ids=new Set(tasks.map(task=>task.id));
  if(ids.size!==tasks.length)throw new CloudError(502,'invalid_task_tags_snapshot');
  const placeholders=tasks.map(()=>'?').join(',');
  // One SQLite statement owns the capture. Composite edge-ID ranges keep
  // unrelated task relationships out of both the row limit and native input.
  // The full account tag catalog remains necessary for original name merging.
  const rows=store.all("WITH selected_tasks AS (SELECT * FROM entities WHERE account_id=? "+
    "AND entity_type='task' AND entity_id IN ("+placeholders+")) "+
    "SELECT * FROM selected_tasks UNION ALL "+
    "SELECT * FROM entities WHERE account_id=? AND entity_type='tag' UNION ALL "+
    "SELECT e.* FROM entities e JOIN selected_tasks t ON e.account_id=t.account_id "+
    "AND e.entity_type='task_tag' AND e.entity_id>=t.entity_id||':' AND e.entity_id<t.entity_id||';' UNION ALL "+
    "SELECT * FROM entities WHERE account_id=? AND entity_type='list' "+
    "AND entity_id IN (SELECT json_extract(payload,'$.list_id') FROM selected_tasks) "+
    "ORDER BY entity_type,entity_id LIMIT 100001",accountId,...ids,accountId,accountId);
  if(rows.length>100000)throw new CloudError(413,'canonical_snapshot_too_large');
  const edges=rows.filter(row=>row.entity_type==='task_tag'&&ids.has(row.entity_id.split(':')[0]));
  if(!edges.some(row=>row.operation==='upsert'))return null;
  const tagCounts=new Map();
  for(const row of edges)if(row.operation==='upsert'){
    const id=row.entity_id.split(':')[0];tagCounts.set(id,(tagCounts.get(id)??0)+1);
  }
  const byID=new Map(tasks.map(task=>[task.id,task]));
  const roots=rows.filter(row=>row.entity_type==='task');
  if(roots.length!==tasks.length||roots.some(row=>row.operation!=='upsert'||row.version!==byID.get(row.entity_id)?.version))
    throw new CloudError(409,'task_tags_snapshot_changed');
  const parentIDs=new Set();
  for(const row of roots){
    const payload=JSON.parse(row.payload);
    if(payload===null||typeof payload!=='object'||Array.isArray(payload)||
      payload.id!==row.entity_id||payload.version!==row.version)
      throw new CloudError(422,'task_tags_invalid_payload');
    if(typeof payload.list_id==='string')parentIDs.add(payload.list_id);
  }
  const envelopes=[...roots,...edges,...rows.filter(row=>row.entity_type==='tag'||
    (row.entity_type==='list'&&parentIDs.has(row.entity_id)))].map(row=>store.wire(row));
  const expectedVersions=new Map(roots.map(row=>[row.entity_id,row.version]));
  return runCanonicalProcess({action:'read_task_tags',command_contract:contract,
    arguments:{id:'captured_tasks'},device_id:'lorvex-cloud-server',envelopes}).then(response=>{
    if(!exactKeys(response,['command_contract','result'])||response.command_contract!==contract||
      !exactKeys(response.result,['status','tasks','reason']))
      throw new CloudError(502,'invalid_task_tags_response');
    const result=response.result;
    if(result.status==='deferred'&&result.tasks===null&&
      ['schema_too_new','operationally_unusable_hlc','reconciliation_required'].includes(result.reason))
      throw new CloudError(409,'task_tags_'+result.reason);
    if(result.status==='refused'&&result.tasks===null&&['invalid_envelope','invalid_payload'].includes(result.reason))
      throw new CloudError(422,'task_tags_'+result.reason);
    if(result.status!=='materialized'||result.reason!==null||!Array.isArray(result.tasks)||
      result.tasks.length!==tasks.length)throw new CloudError(502,'invalid_task_tags_response');
    const tags=new Map();
    for(const row of result.tasks){
      if(!exactKeys(row,['id','source_version','tags'])||!expectedVersions.has(row.id)||tags.has(row.id)||
        row.source_version!==expectedVersions.get(row.id)||!Array.isArray(row.tags)||
        row.tags.length!==(tagCounts.get(row.id)??0)||row.tags.some(tag=>typeof tag!=='string')||
        new Set(row.tags).size!==row.tags.length)
        throw new CloudError(502,'invalid_task_tags_response');
      tags.set(row.id,row.tags);
    }
    return tasks.map(task=>({...task,tags:tags.get(task.id)}));
  });
}
