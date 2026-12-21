import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {createHash} from 'node:crypto';
import {CloudStore,SCHEMA_VERSION} from './store.mjs';
import {projectServerPayload} from './payload.mjs';

const lookup='SELECT version FROM entities WHERE account_id=? ORDER BY version DESC LIMIT 1';
const digest=store=>{
 const tables=store.all("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name").map(row=>row.name);
 return createHash('sha256').update(JSON.stringify(tables.map(table=>[table,store.all('SELECT * FROM '+table+' ORDER BY rowid')]))).digest('hex');
};
function seed(store,account,id,version,operation='upsert'){
 const payload=projectServerPayload('task',{title:'Synthetic legacy row',status:'open',list_id:'inbox',
  defer_count:0,created_at:'2026-12-04T06:00:00.000Z'},id,version,null,operation);
 store.receive(account,{entity_type:'task',entity_id:id,operation,version,payload_schema_version:SCHEMA_VERSION,
  payload:JSON.stringify(payload),device_id:'index-fixture'});
}

test('existing populated databases gain one covering HLC index without changing logical data',()=>{
 const directory=mkdtempSync(join(tmpdir(),'lorvex-hlc-index-'));
 const file=join(directory,'legacy.sqlite');
 let store=new CloudStore(file);
 try{
  const a=store.createAccount('first-index@quality-lab.invalid','Synthetic index fixture password');
  const b=store.createAccount('second-index@quality-lab.invalid','Synthetic index fixture password');
  store.tx(()=>{
   for(let i=0;i<512;i++){
    const id='019ad4b2-0000-7000-8000-'+String(i).padStart(12,'0');
    seed(store,i%2?a.id:b.id,id,'1796363000000_'+String(i).padStart(4,'0')+'_fffffffffffffffe');
   }
  });
  store.db.exec('DROP INDEX idx_cloud_entities_hlc');
  assert.ok(store.all('EXPLAIN QUERY PLAN '+lookup,a.id).some(row=>row.detail.includes('USE TEMP B-TREE')));
  const before=digest(store);
  const maxima=[a,b].map(account=>store.get(lookup,account.id).version);
  store.close();store=null;
  for(let attempt=0;attempt<2;attempt++){
   store=new CloudStore(file);
   assert.equal(digest(store),before);
   assert.deepEqual([a,b].map(account=>store.get(lookup,account.id).version),maxima);
   assert.equal(store.get("SELECT count(*) AS n FROM sqlite_master WHERE type='index' AND name='idx_cloud_entities_hlc'").n,1);
   for(const account of [a,b]){
    const plan=store.all('EXPLAIN QUERY PLAN '+lookup,account.id).map(row=>row.detail);
    assert.ok(plan.some(detail=>detail.includes('COVERING INDEX idx_cloud_entities_hlc')));
    assert.ok(!plan.some(detail=>detail.includes('TEMP B-TREE')));
   }
   assert.deepEqual(store.all('PRAGMA integrity_check').map(row=>row.integrity_check),['ok']);
   store.close();store=null;
  }
 }finally{store?.close();rmSync(directory,{recursive:true,force:true});}
});

test('indexed HLC floor includes tombstones, preserves counter carry and isolates accounts',()=>{
 const store=new CloudStore(':memory:',{clock:()=>1796904000000});
 try{
  const a=store.createAccount('carry-index@quality-lab.invalid','Synthetic index fixture password');
  const b=store.createAccount('isolated-index@quality-lab.invalid','Synthetic index fixture password');
  seed(store,a.id,'019ad4b2-0000-7000-8000-000000000001','1999999999000_9999_aaaaaaaaaaaaaaaa','delete');
  seed(store,b.id,'019ad4b2-0000-7000-8000-000000000002','1800000000000_0001_aaaaaaaaaaaaaaaa');
  for(const account of [a,b]){
   const indexed=store.get(lookup,account.id).version;
   const scanned=store.get('SELECT version FROM entities NOT INDEXED WHERE account_id=? ORDER BY version DESC LIMIT 1',account.id).version;
   assert.equal(indexed,scanned);
  }
  assert.equal(store.nextHlc(a.id),'1999999999001_0000_fffffffffffffffe');
  assert.equal(store.nextHlc(b.id),'1800000000000_0002_fffffffffffffffe');
 }finally{store.close();}
});
