import {CloudError} from './store.mjs';
import {runCanonicalProcess} from './canonical.mjs';

const contract='calendar_timeline_read_v1';
const exactKeys=(value,keys)=>value!==null&&typeof value==='object'&&!Array.isArray(value)&&
  Object.keys(value).length===keys.length&&keys.every(key=>Object.hasOwn(value,key));
const eventKeys=['id','source_row_id','source_version','event_id','series_id',
  'recurrence_instance_date','recurrence_generation','occurrence_state',
  'title','start_date','start_time','end_date','end_time','all_day','source','location'];
const nullableText=value=>value===null||typeof value==='string';
// Validate only the original IsoDate / TimeOfDay wire primitives. Recurrence,
// timezone conversion, identity generation and ordering remain native-only.
const wireDay=value=>typeof value==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(value)&&
  !value.startsWith('0000-')&&!Number.isNaN(Date.parse(value+'T00:00:00Z'))&&
  new Date(value+'T00:00:00Z').toISOString().slice(0,10)===value;
const wireClock=value=>value===null||(typeof value==='string'&&/^([01]\d|2[0-3]):[0-5]\d$/.test(value));
const wireID=value=>typeof value==='string'&&value.length>0&&value.length<=128;

// Capture only synchronized calendar authority, never an unrelated task graph or
// a device-local provider mirror. One SQL read also captures the account fallback.
export async function readCalendarTimeline(store,accountId,from,to){
  const captured=store.all('SELECT e.*, a.timezone AS account_timezone '+
    'FROM accounts a LEFT JOIN entities e ON e.account_id=a.id AND '+
      "(e.entity_type IN ('calendar_event','calendar_series_cutover') OR "+
       "(e.entity_type='preference' AND e.entity_id='timezone')) "+
    'WHERE a.id=? ORDER BY e.entity_type,e.entity_id',accountId);
  if(!captured.length)throw new CloudError(404,'account_not_found');
  const timezone=captured[0].account_timezone;
  if(typeof timezone!=='string'||!timezone.length)
    throw new CloudError(422,'invalid_timezone_preference');
  const rows=captured.filter(row=>row.entity_type!==null);
  if(!rows.some(row=>row.entity_type==='calendar_event'&&row.operation==='upsert'))
    return {events:[],truncated:false};
  const byID=new Map(rows.filter(row=>row.entity_type==='calendar_event').map(row=>[row.entity_id,row]));
  const response=await runCanonicalProcess({action:'read_calendar_timeline',
    command_contract:contract,arguments:{id:from,date:to},device_id:'lorvex-cloud-server',
    timezone,envelopes:rows.map(row=>store.wire(row))});
  if(!exactKeys(response,['command_contract','result'])||response.command_contract!==contract||
    !exactKeys(response.result,['from','to','request_timezone','status','events','reason'])||
    response.result.from!==from||response.result.to!==to||response.result.request_timezone!==timezone)
    throw new CloudError(502,'invalid_calendar_timeline_response');
  const result=response.result;
  if(result.events===null){
    if(result.status==='deferred'&&
      ['schema_too_new','operationally_unusable_hlc','reconciliation_required'].includes(result.reason))
      throw new CloudError(409,'calendar_timeline_'+result.reason);
    if(result.status==='refused'&&['invalid_envelope','invalid_payload'].includes(result.reason))
      throw new CloudError(422,'calendar_timeline_'+result.reason);
    throw new CloudError(502,'invalid_calendar_timeline_response');
  }
  if(result.status!=='materialized'||result.reason!==null||!Array.isArray(result.events))
    throw new CloudError(502,'invalid_calendar_timeline_response');
  const ids=new Set();
  const events=result.events.map(event=>{
    const row=event&&byID.get(event.source_row_id);
    if(!exactKeys(event,eventKeys)||!row||row.operation!=='upsert'||
      event.source_version!==row.version||!wireID(event.id)||ids.has(event.id)||
      !wireID(event.event_id)||byID.get(event.event_id)?.operation!=='upsert'||
      event.source!=='canonical'||typeof event.title!=='string'||
      !wireDay(event.start_date)||typeof event.all_day!=='boolean'||
      (event.end_date!==null&&!wireDay(event.end_date))||
      !wireClock(event.start_time)||!wireClock(event.end_time)||
      (event.recurrence_instance_date!==null&&!wireDay(event.recurrence_instance_date))||
      (event.series_id!==null&&(!wireID(event.series_id)||byID.get(event.series_id)?.operation!=='upsert'))||
      (event.recurrence_generation!==null&&!wireID(event.recurrence_generation))||
      !['series_id','recurrence_instance_date','recurrence_generation','occurrence_state',
        'start_time','end_date','end_time','location'].every(key=>nullableText(event[key]))||
      ![null,'replacement'].includes(event.occurrence_state))
      throw new CloudError(502,'invalid_calendar_timeline_response');
    ids.add(event.id);
    const payload=JSON.parse(row.payload);
    if(payload===null||typeof payload!=='object'||Array.isArray(payload)||
      payload.id!==row.entity_id||payload.version!==row.version||
      (event.occurrence_state==='replacement'
        ? event.source_row_id!==event.id||event.event_id!==payload.series_id||
          event.series_id!==payload.series_id||
          event.recurrence_instance_date!==payload.recurrence_instance_date||
          event.recurrence_generation!==payload.recurrence_generation
        : event.source_row_id!==event.event_id))
      throw new CloudError(502,'invalid_calendar_timeline_response');
    // These fields come from the original native occurrence. All other captured
    // authored fields remain untouched; no raw rows are silently treated as a timeline.
    return {...payload,id:event.id,version:row.version,event_id:event.event_id,
      title:event.title,start_date:event.start_date,start_time:event.start_time,
      end_date:event.end_date,end_time:event.end_time,all_day:event.all_day,
      source:event.source,location:event.location,series_id:event.series_id,
      recurrence_instance_date:event.recurrence_instance_date,
      recurrence_generation:event.recurrence_generation,occurrence_state:event.occurrence_state};
  });
  return {events,truncated:false};
}
