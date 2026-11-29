import {CloudError} from './store.mjs';
import {createRichDocument,decodeRichDocument,encodeRichDocument,reidentifyRichDocument,richDocumentCatalog as sdkCatalog} from './hanlin-sdk/rich_document.mjs';

export function richDocumentCatalog() {
  const task=['complete_task','reopen_task','start_task','pause_task','priority_high','priority_normal','priority_low'];
  return {...sdkCatalog(),hostActionIDs:{task,reminder:[...task,'reminder_later_15','cancel_reminder']},
    actionScope:'Actions apply only to the displayed task or its own reminder, after a user gesture in the original Hanlin renderer. Event parameters cannot select another task.'};
}
export function richContentPlainText(raw) {
  if (!raw) return '';
  try {
    const document=decodeRichDocument(raw);
    return document.snapshot.identity.appID==='lorvex'?document.plainText:'';
  } catch { return ''; }
}
export function richContentPatch(task, {source,plain_text,clear=false,reset_state=false}, reminder=null) {
  if (clear) {
    if (source!==undefined || plain_text!==undefined || reset_state) throw new CloudError(422,'ambiguous_rich_content');
    return {rich_content:null};
  }
  if (typeof source!=='string' || typeof plain_text!=='string') throw new CloudError(422,'rich_source_and_plain_text_required');
  const identity={appID:'lorvex',conversationID:task.id,messageID:reminder?.id??task.id};
  const raw=(reminder??task).rich_content;
  try {
    const previousDocument=raw?reidentifyRichDocument(raw,identity):null;
    return {rich_content:encodeRichDocument(createRichDocument({...identity,source,plainText:plain_text,previousDocument:reset_state?null:previousDocument}))};
  } catch(error) { throw new CloudError(422,error.code??'invalid_rich_document'); }
}

export function optionalRichContentPatch(task,args) {
  if (!('rich_source' in args) && !('rich_plain_text' in args) && args.clear_rich_content!==true && args.rich_reset_state!==true) return {};
  return richContentPatch(task,{source:args.rich_source,plain_text:args.rich_plain_text,clear:args.clear_rich_content===true,reset_state:args.rich_reset_state===true});
}

export function taskRichSummary(task) {
  const {rich_content,reminders,...summary}=task;
  return {...summary,has_rich_content:Boolean(rich_content),
    ...(reminders?{reminders:reminders.map(({rich_content,...reminder})=>({...reminder,has_rich_content:Boolean(rich_content)}))}:{})};
}
