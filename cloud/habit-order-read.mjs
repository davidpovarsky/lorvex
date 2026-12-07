import {CloudError} from './store.mjs';
import {runCanonicalProcess} from './canonical.mjs';

const contract='habit_order_read_v1';
const exactKeys=(value,keys)=>value!==null&&typeof value==='object'&&!Array.isArray(value)&&
  Object.keys(value).length===keys.length&&keys.every(key=>Object.hasOwn(value,key));

// Order a captured catalog only. Original native Apply owns names and collisions;
// this adapter never normalizes, merges, rewrites or persists a habit.
export async function readHabitOrder(date,catalog,metadata){
  const envelopes=[];
  for(const habit of catalog){
    const row=metadata.get('habit:'+habit.id);
    // list() adds id/version to raw JSON. Require the represented payload itself
    // to agree, not just a possibly reused HLC from an intervening write.
    if(!row||row.version!==habit.version||row.payload!==JSON.stringify(habit))
      return {catalog,status:'captured',reason:'snapshot_changed'};
    envelopes.push({entity_type:'habit',entity_id:row.entity_id,operation:'upsert',
      version:row.version,payload_schema_version:row.payload_schema_version,
      payload:row.payload,device_id:row.device_id});
  }
  const response=await runCanonicalProcess({action:'read_habit_order',
    command_contract:contract,arguments:{id:date},device_id:'lorvex-cloud-server',envelopes});
  if(!exactKeys(response,['command_contract','result'])||response.command_contract!==contract||
      !exactKeys(response.result,['date','status','ordered_ids','reason'])||response.result.date!==date)
    throw new CloudError(502,'invalid_habit_order_response');
  const result=response.result,byID=new Map(catalog.map(habit=>[habit.id,habit]));
  if(result.status==='materialized'&&result.reason===null&&Array.isArray(result.ordered_ids)&&
      result.ordered_ids.length===catalog.length&&new Set(result.ordered_ids).size===catalog.length&&
      result.ordered_ids.every(id=>typeof id==='string'&&byID.has(id))){
    return {catalog:result.ordered_ids.map(id=>byID.get(id)),status:result.status,reason:null};
  }
  if(result.ordered_ids===null&&(
      (result.status==='deferred'&&['schema_too_new','operationally_unusable_hlc','reconciliation_required'].includes(result.reason))||
      (result.status==='refused'&&['invalid_envelope','invalid_payload'].includes(result.reason)))){
    // Typed compatibility evidence is returned to the caller of this adapter.
    // The public tool keeps its existing raw-catalog response shape.
    return {catalog,status:result.status,reason:result.reason};
  }
  throw new CloudError(502,'invalid_habit_order_response');
}
