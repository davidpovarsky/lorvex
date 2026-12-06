import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createCloudServer} from './server.mjs';
import {seedReadAccount,readNow,readID} from './read-hydration-fixtures.mjs';

const count=Number(process.argv[2]);
if(!Number.isInteger(count)||count<100||count>10000)throw new Error('Synthetic count must be100..10000');
const app=createCloudServer({dbFile:':memory:',publicOrigin:'https://read-bench.example.invalid/cloud',
  clock:()=>Date.parse(readNow)});
try{
  const account=app.store.createAccount('read-bench@example.invalid','Synthetic public read benchmark password');
  const seededAt=performance.now();
  seedReadAccount(app.store,account.id,count,{label:'Benchmark'});
  const seedMs=performance.now()-seededAt;
  const token=app.store.issueToken(account.id).access_token;
  await new Promise(resolve=>app.server.listen(0,'127.0.0.1',resolve));
  const priorityRank=t=>(t.priority==null||t.priority===4)?Number.MAX_SAFE_INTEGER:t.priority;
  const canonicalTasks=app.store.list(account.id,'task').slice().sort((a,b)=>{
    const pd=priorityRank(a)-priorityRank(b); if(pd!==0)return pd;
    const ad=a.due_date??'\uffff',bd=b.due_date??'\uffff';
    if(ad!==bd)return ad<bd?-1:1;
    return a.id<b.id?-1:a.id>b.id?1:0;
  });
  const expectedSlice=canonicalTasks.slice(count-100);
  const expectedIds=expectedSlice.map(t=>t.id);
  const relationCounts=Object.fromEntries(['task','task_tag','tag','task_dependency','task_reminder']
    .map(kind=>[kind,app.store.get('SELECT COUNT(*) n FROM entities WHERE account_id=? AND entity_type=?',account.id,kind).n]));
  let parsedRows=0;const scans={},original=app.store.list.bind(app.store);
  app.store.list=(id,kind)=>{scans[kind]=(scans[kind]??0)+1;const rows=original(id,kind);parsedRows+=rows.length;return rows;};
  console.log(JSON.stringify({event:'ready',taskCount:count,relationCounts,seedMs,rssBytes:process.memoryUsage().rss,
    deadlineSeconds:15,operation:'HTTP /cloud/mcp tools/call list_tasks limit100 offsetN-100'}));
  const start=performance.now(),cpu=process.cpuUsage();
  const response=await fetch('http://127.0.0.1:'+app.server.address().port+'/cloud/mcp',{
    method:'POST',headers:{'content-type':'application/json',authorization:'Bearer '+token},
    body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/call',params:{
      name:'list_tasks',arguments:{limit:100,offset:count-100}}})
  });
  const rpc=await response.json(),elapsedMs=performance.now()-start;
  assert.equal(response.status,200);assert.equal(rpc.error,undefined);assert.equal(rpc.result.isError,false);
  const result=JSON.parse(rpc.result.content[0].text);
  assert.deepEqual(result.tasks.map(t=>t.id),expectedIds);
  assert.equal(result.tasks.length,100);assert.equal(result.totalMatching,count);
  assert.equal(result.truncated,false);assert.equal(result.nextOffset,null);
  for(let i=0;i<100;i++){
    const task=result.tasks[i],index=Number.parseInt(task.id.split('-').pop(),16);
    assert.deepEqual(task.tags,['Benchmark tag 20']);
    assert.deepEqual(task.depends_on,index?[readID(1,index-1)]:[]);
    assert.equal(task.reminders.length,1);
    assert.equal(task.reminders[0].id,readID(4,index));
    assert.equal(task.reminders[0].task_id,task.id);
  }
  console.log(JSON.stringify({event:'result',taskCount:count,elapsedMs,withinDeadline:elapsedMs<15000,
    returned:result.tasks.length,totalMatching:result.totalMatching,scans,parsedRows,
    rssBytes:process.memoryUsage().rss,maxRssKiB:process.resourceUsage().maxRSS,cpu:process.cpuUsage(cpu),
    responseSHA256:createHash('sha256').update(JSON.stringify(result)).digest('hex')}));
}finally{app.close();}
