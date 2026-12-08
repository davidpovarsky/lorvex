import {CloudError} from './store.mjs';
import {runCanonicalProcess} from './canonical.mjs';

const contract='calendar_event_read_v1';
const exactKeys=(value,keys)=>value!==null&&typeof value==='object'&&!Array.isArray(value)&&
  Object.keys(value).length===keys.length&&keys.every(key=>Object.hasOwn(value,key));
const eventKeys=['id','title','start_date','start_time','end_date','end_time','all_day','source','location'];
const wireDay=value=>typeof value==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(value)&&
  !value.startsWith('0000-')&&!Number.isNaN(Date.parse(value+'T00:00:00Z'))&&
  new Date(value+'T00:00:00Z').toISOString().slice(0,10)===value;
const wireClock=value=>value===null||(typeof value==='string'&&/^([01]\d|2[0-3]):[0-5]\d$/.test(value));

// A single captured account snapshot contains canonical calendar authority only.
// The original stored-event query has no provider-mirror or timezone-frame input.
export async function readCalendarEvent(store,accountId,id){
  const rows=store.all("SELECT * FROM entities WHERE account_id=? AND "+
    "entity_type IN ('calendar_event','calendar_series_cutover') ORDER BY entity_type,entity_id",accountId);
  const target=rows.find(row=>row.entity_type==='calendar_event'&&row.entity_id===id);
  if(!target||target.operation!=='upsert')throw new CloudError(404,'event_not_found');
  const response=await runCanonicalProcess({action:'read_calendar_event',
    command_contract:contract,arguments:{id},device_id:'lorvex-cloud-server',
    envelopes:rows.map(row=>store.wire(row))});
  if(!exactKeys(response,['command_contract','result'])||response.command_contract!==contract||
    !exactKeys(response.result,['id','source_version','status','event','reason'])||
    response.result.id!==id||response.result.source_version!==target.version)
    throw new CloudError(502,'invalid_calendar_event_response');
  const result=response.result;
  if(result.status==='deferred'&&result.event===null&&
    ['schema_too_new','operationally_unusable_hlc','reconciliation_required'].includes(result.reason))
    throw new CloudError(409,'calendar_event_'+result.reason);
  if(result.status==='refused'&&result.event===null&&
    ['invalid_envelope','invalid_payload'].includes(result.reason))
    throw new CloudError(422,'calendar_event_'+result.reason);
  if(result.status!=='materialized'||result.reason!==null)
    throw new CloudError(502,'invalid_calendar_event_response');
  if(result.event===null)throw new CloudError(404,'event_not_found');
  const event=result.event;
  if(!exactKeys(event,eventKeys)||event.id!==id||typeof event.title!=='string'||
    !wireDay(event.start_date)||(event.end_date!==null&&!wireDay(event.end_date))||
    !wireClock(event.start_time)||!wireClock(event.end_time)||typeof event.all_day!=='boolean'||
    event.source!=='canonical'||!(event.location===null||typeof event.location==='string'))
    throw new CloudError(502,'invalid_calendar_event_response');
  const payload=JSON.parse(target.payload);
  if(payload===null||typeof payload!=='object'||Array.isArray(payload)||
    payload.id!==target.entity_id||payload.version!==target.version)
    throw new CloudError(502,'invalid_calendar_event_response');
  // Keep authored metadata verbatim; replace only the original public query's
  // fields. Original Apply owns normalization; no JS recurrence/visibility rules.
  return {event:{...payload,...event,version:target.version}};
}
