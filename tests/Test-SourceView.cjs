// Synthetic in-memory snapshots. No server, session logs or external dependencies.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const web = path.resolve(__dirname, '../web');
const markup = fs.readFileSync(path.join(web,'dashboard.html'), 'utf8');
const script = fs.readFileSync(path.join(web,'dashboard.js'), 'utf8').replace(/initialize\(\);\s*$/, '');
const tags = new Map([...markup.matchAll(/\bid="([^"]+)"/g)].map(m => ['#' + m[1], {
  classList: { toggle(key, flag) { this[key] = Boolean(flag); } }, value: '', innerHTML: '', textContent: ''
}]));
const tabs = [...markup.matchAll(/class="tab" data-page="([^"]+)"/g)].map(m => ({
  dataset: {page: m[1]}, setAttribute(_, flag) { this.selected = flag; }
}));
assert.deepEqual(tabs.map(t => t.dataset.page), ['token','eff','skill','mechanism','source']);
const q = key => {
  if (key === '.tab[aria-selected=true]') return tabs.find(t => t.selected);
  assert.ok(tags.has(key), key); return tags.get(key);
};
let saved = '';
const context = vm.createContext({
  document: { querySelector: q, querySelectorAll: key => key === '.tab' ? tabs : [] },
  window: { sessionStorage: { setItem(k,v) { saved = v; }, getItem() { return saved; } } }
});
const run = code => vm.runInContext(code, context);
run(script);
const row = (date, scope) => ({date, session:1, model:'m', effort:'high', scope,
  total:110, input:100, cached:70, fresh:30, output:10, reasoning:2});
const snapshot = { generated:'2026-10-07 12:00', usageScopeSchema:1, tasks:[], compactions:[],
  usage:[row('2026-10-01','task'), row('2026-10-02','auto_review'), row('2026-10-03','task')],
  dsh:{schema:1, status:'ok', files:1, skipped:0, rows:[
    {date:'2026-09-28',session:1, requests:1, input:1,cached:0,output:2,total:3},
    {date:'2026-10-03',session:1, requests:2, input:10,cached:4,output:2,total:12},
    {date:'2026-10-04',session:1, requests:1, input:0,cached:0,output:0,total:0}
  ]} };
const load = data => {context.next = data;run('D=validateData(next); U=D.usage; restoreSourceView(); selectPage("source")');};
const change = (key,v,date=false) => {q('#source'+key).value=v;run('sourceChange('+date+')');};
const report = () => JSON.parse(run('JSON.stringify(buildSourceReport(D,sourceView))'));
load(snapshot);
assert.deepEqual(report().sum,{total:232,input:210,cached:144,output:22});
assert.equal(report().overlap,1);
assert.equal(report().parts[1].requests,3);
assert.equal(report().parts[1].sessions,1);
assert.match(q('#sourceDetails').innerHTML,/占总量 5\.2%/);
assert.match(q('#sourceDetails').innerHTML,/1 个会话 · 3 条用量记录/);
assert.equal(q('#sourceScale').innerHTML.match(/<span>/g).length,5);
assert.equal(q('#usageFilters').classList.hidden,true);
assert.match(q('#sourceTrend').innerHTML,/2026-10-02 · Codex — · DSH —/);
assert.match(q('#sourceTrend').innerHTML,/2026-10-04 · Codex — · DSH 0/);
assert.match(q('#sourceTrend').innerHTML,/2026-10-03 · Codex 110 · DSH 12 · 已观测合计 122/);
change('Preset','all');
assert.equal(q('#sourceStart').value,'2026-09-28');
change('Mode','codex');
assert.equal(report().sum.total,220);
assert.equal(q('#sourceStart').value,'2026-10-01');
change('Mode','dsh');
assert.equal(q('#sourceStart').value,'2026-09-28');
change('Metric','cached');
change('Start','2026-10-03',true);
change('End','2026-10-04',true);
assert.equal(report().sum.total,12);
assert.equal(report().parts[0].peak,12);
assert.equal(report().parts[0].peakDate,'2026-10-03');
assert.match(q('#sourceDetails').innerHTML,/有记录日均<\/dt><dd>6</);
assert.match(q('#sourceDetails').innerHTML,/缓存读取占输入<\/dt><dd>40\.0%/);
assert.match(q('#sourceTrend').innerHTML,/2026-10-03 · DSH 4/);
assert.doesNotMatch(q('#sourceTrend').innerHTML,/Codex/);
const state=JSON.parse(saved);
assert.equal(state.page,'source');
run('selectPage("token");selectPage("source");D={...D,generated:"2026-10-08"};restoreSourceView(viewMemory.source);renderSources()');
assert.deepEqual(JSON.parse(run('JSON.stringify(sourceView)')),state.source);
assert.equal(q('#sourceEnd').value,'2026-10-04');
change('End','2026-10-02',true);
assert.equal(q('#sourceReport').classList.hidden,true);
assert.match(q('#sourceNote').textContent,/晚于/);
const old = {...snapshot};delete old.usageScopeSchema;delete old.dsh;
load(old);assert.equal(report().sum,null);
assert.match(q('#sourceNote').textContent,/未区分/);
assert.match(q('#sourceNote').textContent,/未提供/);
for(const status of ['empty','unavailable','partial']){
  load({...snapshot,dsh:{schema:1,status,files:0,skipped:status==='partial'?1:0,rows:[]}});
  assert.equal(report().sum.total,220);assert.ok(report().parts[1].note);
  change('Mode','dsh');assert.equal(report().sum,null);
  assert.doesNotMatch(q('#sourceCards').innerHTML,/>0 Token</);
}
load({...snapshot,dsh:{...snapshot.dsh,status:'partial',skipped:1}});
assert.match(q('#sourceNote').textContent,/跳过 1 项/);
assert.doesNotMatch(q('#sourceDetails').innerHTML,/占总量/);
assert.equal(report().sum.total,232);
for (const changeBad of [
  x=>x.rows.push(x.rows[0]), x=>x.rows[0].input=null, x=>x.rows[0].cached=3,
  x=>x.rows[0].date='2026-02-30', x=>x.rows[0].date='2027-01-01', x=>x.rows[0].requests=0,
  x=>x.rows[0].total=4, x=>x.rows[0].session='1', x=>x.rows[0].output=-1,
  x=>x.status='unknown',x=>x.schema=0,x=>x.status='unavailable'
]){
  const dsh=JSON.parse(JSON.stringify(snapshot.dsh));changeBad(dsh);
  assert.throws(()=>load({...snapshot,dsh}),/DSH/);
  assert.equal(report().sum.total,232);
}
console.log('PASS cross-tool totals, date gaps, legacy and partial snapshots, scope isolation, view persistence and rejected refreshes');
