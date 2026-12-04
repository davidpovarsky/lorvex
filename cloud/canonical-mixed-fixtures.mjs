import {projectServerPayload} from './payload.mjs';
import {SCHEMA_VERSION} from './store.mjs';

// Synthetic, deterministic references for the original canonical native engine.
export const mixedNow='2026-12-04T06:00:00.000Z';
export const mixedVersion='1796363000000_0001_fffffffffffffffe';
export const mixedId=n=>'019ad4b2-0000-7000-8000-'+String(n).padStart(12,'0');
export function mixedEnvelope(kind,id,fields={},rowFields={}){
 const payload=projectServerPayload(kind,{created_at:mixedNow,...fields},id,mixedVersion);
 if('updated_at' in payload)payload.updated_at=mixedNow;
 return {entity_type:kind,entity_id:id,operation:'upsert',version:mixedVersion,
  payload_schema_version:SCHEMA_VERSION,device_id:'mixed-projection-test',
  payload:JSON.stringify(payload),...rowFields};
}
export function mixedTask(id,fields={}){
 return mixedEnvelope('task',id,{title:'משימה '+id,status:'open',list_id:'inbox',defer_count:0,...fields});
}
export const replaceMixedPayload=(row,fields)=>({...row,payload:JSON.stringify({...JSON.parse(row.payload),...fields})});
export function canonicalMixedFixture(){
 const t=Array.from({length:12},(_,i)=>mixedId(i+1));
 const tag=mixedId(100),habit=mixedId(200),event=mixedId(300),customList=mixedId(600);
 const rows=t.map(id=>mixedTask(id));
 rows[2]=mixedTask(t[2],{status:'completed',completed_at:mixedNow});
 rows[6]=mixedTask(t[6],{recurrence:'{"FREQ":"DAILY","INTERVAL":1}',
  recurrence_group_id:mixedId(900),canonical_occurrence_date:'2026-12-04',
  due_date:'2026-12-04',planned_date:'2026-12-04'});
 rows[8]=mixedTask(t[8],{list_id:customList});
 rows.push(
  mixedEnvelope('list',customList,{name:'Workspace',position:0}),
  mixedEnvelope('tag',tag,{display_name:'Project'}),
  mixedEnvelope('task_tag',t[3]+':'+tag,{task_id:t[3],tag_id:tag}),
  mixedEnvelope('task_dependency',t[1]+':'+t[0],{task_id:t[1],depends_on_task_id:t[0]}),
  mixedEnvelope('task_dependency',t[0]+':'+t[2],{task_id:t[0],depends_on_task_id:t[2]}),
  mixedEnvelope('task_delegation',t[9]+':assistant',{task_id:t[9],assignee:'assistant',state:'assistant'}),
  mixedEnvelope('habit',habit,{name:'Water',frequency_type:'daily',weekdays:[],
   target_count:1,per_period_target:1,position:0,archived:false}),
  mixedEnvelope('habit_completion',habit+':2026-12-03',{habit_id:habit,completed_date:'2026-12-03',value:1}),
  mixedEnvelope('habit_skip',habit+':2026-12-02',{habit_id:habit,skipped_date:'2026-12-02'}),
  mixedEnvelope('habit_reminder_policy',mixedId(201),{habit_id:habit,enabled:true,reminder_time:'09:00'}),
  mixedEnvelope('calendar_event',event,{title:'Meeting',event_type:'event',all_day:false,
   start_date:'2026-12-10',start_time:'09:00',end_date:'2026-12-10',end_time:'10:00',timezone:'UTC'}),
  mixedEnvelope('task_calendar_event_link',t[5]+':'+event,{task_id:t[5],calendar_event_id:event}),
  mixedEnvelope('task_reminder',mixedId(400),{task_id:t[7],reminder_at:'2026-12-10T06:00:00.000Z'}),
  mixedEnvelope('task_checklist_item',mixedId(401),{task_id:t[7],text:'Check',position:0}),
  mixedEnvelope('task_reminder',mixedId(402),{task_id:t[6],reminder_at:'2026-12-04T07:00:00.000Z'}),
  mixedEnvelope('task_checklist_item',mixedId(403),{task_id:t[6],text:'Recurring check',position:0}),
  mixedEnvelope('daily_review','2026-12-03',{date:'2026-12-03',summary:'Review',
   linked_task_ids:[t[4]],linked_list_ids:[customList]}),
  mixedEnvelope('daily_briefing','2026-12-03',{date:'2026-12-03',briefing:'Brief'}),
  mixedEnvelope('memory',mixedId(500),{key:'work_context',content:'Synthetic project context'})
 );
 return {rows,t,tag,habit,event,customList};
}
