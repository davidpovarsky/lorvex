import {CloudError} from './store.mjs';
import {runCanonicalProcess} from './canonical.mjs';

const contract='daily_briefing_read_v1';
const exactKeys=(value,keys)=>value!==null&&typeof value==='object'&&!Array.isArray(value)&&
  Object.keys(value).length===keys.length&&keys.every(key=>Object.hasOwn(value,key));

// This is a bounded read adapter, not a writer or a text-normalization engine.
export async function readDailyBriefing(store,accountId,date){
  if(process.env.LORVEX_DAILY_BRIEFING_READ_CONTRACT!==contract)
    throw new CloudError(503,'daily_briefing_contract_unavailable');
  const executable=process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
  if(!executable)throw new CloudError(503,'daily_briefing_core_required');
  const row=store.get('SELECT * FROM entities WHERE account_id=? AND entity_type=? AND entity_id=?',
    accountId,'daily_briefing',date);
  if(!row)return null;
  // Capture exactly one original wire record before awaiting the subprocess.
  // A tombstone is included; the original native Apply boundary validates it.
  const response=await runCanonicalProcess({
    action:'read_daily_briefing',command_contract:contract,
    arguments:{id:date},device_id:'lorvex-cloud-server',envelopes:[store.wire(row)],
  },{executable});
  if(!exactKeys(response,['command_contract','result'])||response.command_contract!==contract||
      !exactKeys(response.result,['date','status','briefing','reason'])||response.result.date!==date)
    throw new CloudError(502,'invalid_daily_briefing_response');
  const result=response.result;
  if(result.status==='materialized'&&typeof result.briefing==='string'&&
      result.briefing.length>0&&result.reason===null)return result.briefing;
  if(result.briefing===null){
    if(result.status==='absent'&&result.reason===null)return null;
    if(result.status==='deferred'&&['schema_too_new','operationally_unusable_hlc'].includes(result.reason))return null;
    if(result.status==='refused'&&['invalid_envelope','invalid_payload'].includes(result.reason))return null;
  }
  throw new CloudError(502,'invalid_daily_briefing_response');
}
