import {projectServerPayload} from './payload.mjs';
import {richContentPatch} from './rich-content.mjs';

export const readNow='2026-12-04T06:00:00.000Z';
export const readVersion='1796364000000_0001_fffffffffffffffe';
export const readID=(group,n)=>String(group).padStart(8,'0')+'-0000-4000-8000-'+n.toString(16).padStart(12,'0');
export function seedReadAccount(store,accountId,count,{diverse=false,label='Owner'}={}){
  const listId=readID(2,1),otherListId=readID(2,2);
  const seed=(kind,id,fields)=>{
    const payload=projectServerPayload(kind,{created_at:readNow,...fields},id,readVersion);
    if('updated_at' in payload)payload.updated_at=readNow;
    store.receive(accountId,{entity_type:kind,entity_id:id,operation:'upsert',version:readVersion,
      payload_schema_version:5,payload:JSON.stringify(payload),device_id:'synthetic-read-fixture'});
    return payload;
  };
  store.tx(()=>{
    seed('list',listId,{name:label+' list',position:0});
    seed('list',otherListId,{name:label+' other list',position:1});
    // Deliberately insert tags in an order different from their durable IDs.
    for(const n of [30,10,20])seed('tag',readID(3,n),{display_name:label+' tag '+n,color:null});
    for(let i=0;i<count;i++){
      const id=readID(1,i),status=diverse?['open','in_progress','completed','cancelled','someday'][i%5]:'open';
      let task={id,title:label+' משימה '+i,body:label+' notes '+i,status,defer_count:0,
        list_id:diverse&&i%2?otherListId:listId,priority:i%3+1,
        due_date:i%2?'2026-12-05':'2026-12-04',planned_date:i%3?'2026-12-04':null,
        completed_at:status==='completed'?readNow:null,
        archived_at:diverse&&i%11===0?readNow:null};
      if(diverse&&i%4===0){
        Object.assign(task,richContentPatch(task,{source:'Document '+i,plain_text:'task-needle '+i}));
        const doc=JSON.parse(task.rich_content);
        doc.snapshot.values={name:'דוד العربية 👩‍💻',done:true,count:i};
        task.rich_content=JSON.stringify(doc);
      }
      seed('task',id,task);
      const tagNumbers=diverse&&i%2===0?[30,10]:[20];
      for(const n of tagNumbers){
        const tag=readID(3,n);
        seed('task_tag',id+':'+tag,{task_id:id,tag_id:tag});
      }
      if(i>0)seed('task_dependency',id+':'+readID(1,i-1),{task_id:id,depends_on_task_id:readID(1,i-1)});
      const reminderId=readID(4,i);
      let reminder={id:reminderId,task_id:id,reminder_at:'2026-12-05T06:00:00.000Z'};
      if(diverse&&i%3===0){
        Object.assign(reminder,richContentPatch(task,{source:'Reminder document '+i,plain_text:'reminder-needle '+i},reminder));
        const doc=JSON.parse(reminder.rich_content);
        doc.snapshot.values={answer:'תשובה '+i,toggled:false};
        reminder.rich_content=JSON.stringify(doc);
      }
      seed('task_reminder',reminderId,reminder);
    }
  });
  return {listId,otherListId};
}
