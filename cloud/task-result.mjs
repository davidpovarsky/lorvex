export function hydrateCloudTask(store,accountId,task) {
  const links=store.list(accountId,'task_tag').filter(link=>link.task_id===task.id);
  const tagIds=new Set(links.map(link=>link.tag_id));
  const tags=store.list(accountId,'tag').filter(tag=>tagIds.has(tag.id)).map(tag=>tag.display_name);
  const depends_on=store.list(accountId,'task_dependency')
    .filter(edge=>edge.task_id===task.id).map(edge=>edge.depends_on_task_id);
  const reminders=store.list(accountId,'task_reminder').filter(reminder=>reminder.task_id===task.id);
  return {...task,tags,depends_on,reminders};
}


// Build one account-scoped relationship view for this invocation. Keep the
// original single-task path unchanged for writes/canonical results. Iterating
// each durable collection in its existing order preserves the public arrays.
export function hydrateCloudTasks(store,accountId,tasks) {
  if(tasks.length===0)return [];
  const taskIds=new Set(tasks.map(task=>task.id));
  const ownersByTag=new Map(),tagsByTask=new Map(),dependenciesByTask=new Map(),remindersByTask=new Map();
  const append=(map,id,value)=>{
    let values=map.get(id);
    if(!values){values=[];map.set(id,values);}
    values.push(value);
  };
  for(const link of store.list(accountId,'task_tag')){
    if(!taskIds.has(link.task_id))continue;
    let owners=ownersByTag.get(link.tag_id);
    if(!owners){owners=new Set();ownersByTag.set(link.tag_id,owners);}
    owners.add(link.task_id);
  }
  // Tag order comes from the tag collection, not from task-tag edge order.
  for(const tag of store.list(accountId,'tag'))
    for(const id of ownersByTag.get(tag.id)??[])append(tagsByTask,id,tag.display_name);
  for(const edge of store.list(accountId,'task_dependency'))
    if(taskIds.has(edge.task_id))append(dependenciesByTask,edge.task_id,edge.depends_on_task_id);
  for(const reminder of store.list(accountId,'task_reminder'))
    if(taskIds.has(reminder.task_id))append(remindersByTask,reminder.task_id,reminder);
  return tasks.map(task=>({...task,
    tags:[...(tagsByTask.get(task.id)??[])],
    depends_on:[...(dependenciesByTask.get(task.id)??[])],
    reminders:[...(remindersByTask.get(task.id)??[])]
  }));
}
