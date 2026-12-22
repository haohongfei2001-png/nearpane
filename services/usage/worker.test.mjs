import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {randomUUID} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import worker, {today} from './collector.mjs';

const sql = name => readFileSync(new URL(name+'.sql',import.meta.url),'utf8');
function fake() {
  const db = new DatabaseSync(':memory:');
  db.exec(sql('schema'));
  const D1 = {
    prepare: s => ({bind: (...args) => ({run:()=>db.prepare(s).run(...args)})}),
    batch: statements => {
      db.exec('BEGIN');
      try {statements.forEach(s=>s.run()); db.exec('COMMIT')}
      catch(e) {db.exec('ROLLBACK');throw e}
    }
  };
  const env={DB:D1,RELEASES:"140,141",LIMIT:{limit:async()=>({success:true})}};
  return {db,env,summary:()=>db.prepare(sql('summary')).all()};
}
const t=today();
const row = (day=t,flags=0,build=140) => ({day,build,flags});
const payload = (days=[row()])=>({id:randomUUID(),v:1,channel:"stable",first:days[0].day,days});
async function post(env,p,path='/v1/daily') {
 const json=JSON.stringify(p);
 return (await worker.fetch(new Request("https://local.invalid"+path,{method:"POST",body:json,
   headers:{"Content-Type":"application/json","Content-Length":String(Buffer.byteLength(json))}}),env)).status;
}
test('no read route, no extra fields, no test or malformed reports',async()=>{
 const {db,env}=fake(), p=payload();
 for (const path of ['/','/summary','/admin','/v1/daily','/metrics']) {
   const reply=await worker.fetch(new Request('https://local.invalid'+path),env);
   assert.equal(reply.status,404); assert.equal(await reply.text(),'');
 }
 for(const bad of [{extra:"never store"},{channel:'debug'},{channel:'test'},{channel:'beta'},
    {id:'person'}, {days:[row(t+1)]},{days:[row(t,-1)]},{days:[row(t,32)]},
    {days:[row(t,0,999)]},{days:[row(),row()]},{days:[{...row(),notes:'not allowed'}]},
    {days:[]},{first:t+1}]) assert.equal(await post(env,{...p,...bad}),400);
 assert.equal(await post(env,p,'/v1/daily?email=x'),404);
 assert.equal(await post(env,{...p,x:'a'.repeat(2000)}),413);
 assert.equal(await post({...env,RELEASES:''},p),503);
 assert.equal(await post({...env,LIMIT:{limit:async()=>({success:false})}},p),429);
 assert.equal(db.prepare('SELECT count(*) AS n FROM usage_days').get().n,0);
});
test('idempotence, background, distinct active days, feature unions and last build',async()=>{
 const {db,env,summary}=fake();
 const p=payload([row(t-5,1),row(t-2,2),row(t,4)]);
 for(const body of [p,p,{...p,days:[row(t,8,141)]},payload(),payload([row(t,16)])])
   assert.equal(await post(env,body),204);
 const stats=summary(), get=(k,l)=>stats.find(x=>x.kind===k&&x.label===l);
 assert.equal(get('day',t).a,3); assert.equal(get('day',t).b,2); assert.equal(get('day',t).c,2);
 assert.equal(get('total',0).a,3); assert.equal(get('active',t).c,1);
 assert.equal(get('features',2).a,1); assert.equal(get('features',2).b,1);
 assert.equal(get('build',141).a,1);
 assert.ok(!JSON.stringify(db.prepare("SELECT * FROM usage_days").all()).includes(p.id));
 assert.ok(!JSON.stringify(stats).includes("installation"));
});
test('mature cohorts, inactive returns, rolling limits and 90-day expiry',async()=>{
 const {db,summary,env}=fake();
 const add=db.prepare('INSERT INTO usage_days VALUES(?,?,?,?,?)');
 for (const id of ['a','b']) for (const d of [0,1,7,30]) add.run(id.repeat(64),t-31+d,t-31,140,id==='a'?2:0);
 add.run('c'.repeat(64),t-90,t-90,140,8);
 await post(env,payload());
 const stats=summary();
 for (const r of stats.filter(x=>x.kind==='retention')) {assert.equal(r.a,2);assert.equal(r.b,1)}
 await worker.scheduled({},env);
 assert.equal(db.prepare('SELECT min(day) AS d FROM usage_days').get().d,t-31);
 assert.equal(stats.find(r=>r.kind==='active').b,1);
 assert.equal(stats.find(r=>r.kind==='total').a,4);
});
