// Only synthetic aggregate rows. No browser, service, account or task records.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const web = path.join(__dirname, '..', 'web');
const html = fs.readFileSync(path.join(web, 'dashboard.html'), 'utf8');
const script = fs.readFileSync(path.join(web, 'dashboard.js'), 'utf8').replace(/initialize\(\);\s*$/, '');
const tags = new Map([...html.matchAll(/\bid="([^"]+)"/g)].map(m => ['#' + m[1], {
  value: '', textContent: '', innerHTML: '',
  classList: { toggle(k, v) { this[k] = !!v; }, add(k) { this[k] = true; }, remove(k) { this[k] = false; } }
}]));
const q = key => {
  if (key === '.tab[aria-selected=true]') return { dataset: { page: 'mechanism' } };
  assert.ok(tags.has(key), key);
  return tags.get(key);
};
let saved = '';
const ctx = vm.createContext({
  document: { querySelector: q, querySelectorAll: keys => keys.split(',').map(q) },
  window: { sessionStorage: { setItem(key, value) { saved = value; }, getItem() { return saved; } } }
});
const run = code => vm.runInContext(code, ctx);
run(script);
const row = (values = {}) => ({
  date: '2026-12-26', origin: 'prospective', eligible: 0, first: 0, known: 0, usable: 0, rework: 0,
  feedbackKnown: 0, corrected: 0, corrections: 0, proactive: 0, recurrenceChecks: 0, recurrences: 0,
  incomparable: 0, diagnosticChecks: 0, diagnosticReturns: 0, firstTimeN: 0, firstTimeMs: 0, timeN: 0, timeMs: 0, tokenN: 0, tokens: 0,
  issues: 0, ...values
});
const summary = (rows, status = 'ok') => ({ schema: 1, status, asOf: '2026-12-26T18:30:00.123456+08:00', rows });
const snapshot = (delivery, date = '2026-12-26') => ({
  generated: date + ' 20:00', usage: [], tasks: [], compactions: [],
  mechanisms: { schema: 1, metric: 'mechanism_observed_actions', timeZone: 'Asia/Shanghai', asOf: date,
    scope: 'main_sessions', coverage: 'available_source_logs_only',
    activity: [{ date: '2026-12-24', mechanism: 'event_read', task: 1, turn: 2 }] },
  ...(delivery === undefined ? {} : { delivery })
});
const load = (data, view = {}) => {
  ctx.data = data; ctx.view = view;
  run('D = validateData(data); restoreMechanismView(view); renderMechanisms()');
};
const change = (field, value) => {
  q('#mechanism' + field).value = value;
  run('changeMechanismFilters(' + (field !== 'Preset') + ')');
};
const groups = () => q('#deliveryGroups').innerHTML;
const days = () => q('#deliveryRows').innerHTML;
const note = () => q('#deliveryNotice').textContent;
const report = () => JSON.parse(run('JSON.stringify(buildDeliveryReport(D.delivery, mechanismView))'));
const noResults = () => {
  assert.equal(groups(), ''); assert.equal(days(), '');
  assert.equal(q('#deliveryDetails').classList.hidden, true);
};
const first = row({ date: '2026-11-27', eligible: 3, first: 2, known: 1, usable: 1,
  feedbackKnown: 2, corrected: 1, corrections: 3, proactive: 1,
  firstTimeN: 2, firstTimeMs: 120000, timeN: 1, timeMs: 60000, tokenN: 1, tokens: 3000, diagnosticChecks: 2, diagnosticReturns: 1 });
const last = row({ eligible: 4, first: 3, known: 2, usable: 1, rework: 1, feedbackKnown: 1,
  recurrenceChecks: 3, recurrences: 1, incomparable: 2, timeN: 2, timeMs: 480000,
  firstTimeN: 3, firstTimeMs: 300000, tokenN: 2, tokens: 9000, issues: 2 });
const back = row({ origin: 'retrospective', eligible: 8, first: 8, known: 8, usable: 8, feedbackKnown: 8 });
const early = row({ ...back, date: '2026-11-21' });
const data = snapshot(summary([last, early, back, first]));
load(data);
assert.equal(q('#mechanismStart').value, first.date);
assert.equal(q('#mechanismEnd').value, last.date);
const [p, r] = report().groups;
assert.deepEqual(p, {
  origin: 'prospective', eligible: 7, first: 5, known: 3, usable: 2, rework: 1, feedbackKnown: 3,
  corrected: 1, corrections: 3, proactive: 1, recurrenceChecks: 3, recurrences: 1, incomparable: 2,
  diagnosticChecks: 2, diagnosticReturns: 1, firstTimeN: 5, firstTimeMs: 420000, timeN: 3, timeMs: 540000, tokenN: 3, tokens: 12000, issues: 2
});
assert.equal(r.eligible, 8);
assert.equal((days().match(/<tr>/g) || []).length, 3);
assert.ok(groups().indexOf('前瞻跟踪') < groups().indexOf('历史回看'));
for (const s of ['直接可用 <b>2', '需返工 <b>1', '结果未知 <b>2', '尚未首交 <b>2',
  '1 个目标，共 3 次', '已核 3 个，未知 4 个', '交付前主动修正', '3 次可比复查，复发 1 次',
  '2 次不可比', '原问题复验 2 次，再现 1 次', '证据缺 2 项', '到首交 1.4 分钟（5 个目标）', '到首次可用 3 分钟（3 个目标）', '平均 4,000']) assert.ok(groups().includes(s), s);
assert.doesNotMatch(groups(), /%|成功率|有效率|节省|undefined|NaN/);
assert.match(note(), /历史回看/);
assert.match(q('#deliveryAsOf').textContent, /2026-12-26 18:30/);

// The original independent date controls drive both groups, drilldown and the six action rows.
change('Preset', 'all');
assert.equal(q('#mechanismStart').value, early.date);
assert.equal(report().groups[1].eligible, 16);
assert.equal((q('#mechanismRows').innerHTML.match(/<tr /g) || []).length, 6);
change('Start', early.date); change('End', early.date);
assert.equal(q('#mechanismPreset').value, 'custom');
assert.deepEqual(report().rows, [early]); assert.doesNotMatch(groups(), /前瞻跟踪/);
assert.match(note(), /没有前瞻记录/); assert.match(groups(), /历史回看/);
assert.doesNotMatch(days(), /2026-12-26/);
load(snapshot(data.delivery, '2026-12-27'), JSON.parse(saved).mechanisms);
assert.deepEqual(report().rows, [early]);
run('resetMechanismFilters()');
assert.equal(q('#mechanismStart').value, '2026-11-28');
assert.equal(report().groups[0].eligible, 4); assert.match(note(), /更新日之后/);
change('Start', '2026-12-28'); noResults(); assert.match(note(), /日期范围无效/);
change('Start', '2026-12-01'); change('End', '2026-12-03'); noResults(); assert.match(note(), /所选日期/);

// Distinguish missing sources, old snapshots, partial coverage, diagnostics only and confirmed zeros.
load(snapshot()); noResults(); assert.match(note(), /未接入/);
load(snapshot({ schema: 1, status: 'missing', rows: [], asOf: null })); noResults(); assert.match(note(), /缺少本地/);
load(snapshot(summary([]))); noResults(); assert.match(note(), /尚无/);
load(snapshot(summary([row()]))); noResults(); assert.doesNotMatch(note(), /0 项/);
load(snapshot(summary([row({ eligible: 2, first: 1, firstTimeN: 1, firstTimeMs: 90000 })], 'partial')));
assert.match(note(), /汇总不完整/); assert.match(groups(), /结果未知 <b>1/);
assert.match(groups(), /直接可用 <b>未知/); assert.match(groups(), /用户纠正<\/dt><dd><b>未知/);
assert.match(groups(), /到首交 1.5 分钟（1 个目标）/); assert.match(groups(), /到首次可用 未知/);
assert.doesNotMatch(groups(), /共 0 次|平均 0|证据缺 |复发 0 次/);
load(snapshot(summary([row({ eligible: 1, first: 1, known: 1, rework: 1, feedbackKnown: 1, recurrenceChecks: 1,
  timeN: 1, tokenN: 1 })])));
for (const s of ['直接可用 <b>0', '0 个目标，共 0 次', '复发 0 次', '到首次可用 0 秒', '共 0 Token']) assert.ok(groups().includes(s), s);
load(snapshot(summary([row({ diagnosticChecks: 4, diagnosticReturns: 2 })])));
assert.match(groups(), /原问题复验 4 次，再现 2 次/); assert.doesNotMatch(groups(), /用户纠正|直接可用|复发 2 次|平均/);
load(snapshot(summary([row({ incomparable: 2, issues: 1 })])));
assert.match(groups(), /2 次不可比/); assert.match(groups(), /证据缺 1 项/);
const alone = snapshot(summary([last])); delete alone.mechanisms; load(alone);
assert.match(groups(), /交付|目标/); assert.equal(q('#mechanismPreset').disabled, false);
assert.match(q('#mechanismEmpty').textContent, /当前快照未提供/);

// Malformed optional data is isolated; unrelated action observations can still refresh.
const rejected = [
  null, { schema: 1, status: 'invalid', rows: [], asOf: null }, { ...summary([]), schema: 2 },
  { ...summary([last]), hidden: 'SYNTHETIC_TEXT' }, { ...summary([]), status: 'unknown' },
  summary([last, last]), summary([last], 'missing'),
  { ...summary([last]), asOf: '2026-12-27T00:00:00+08:00' },
  { ...summary([last]), asOf: '2026-12-26T01:01:01Z' },
  { ...summary([last]), asOf: '2026-12-25T01:01:01+08:00' },
  { ...summary([last]), asOf: '2026-12-26T25:01:01+08:00' },
  summary([row({ eligible: Number.MAX_SAFE_INTEGER }), first]),
  ...[{ date: '2026-11-31' }, { origin: 'SYNTHETIC_TEXT' }, { known: '2' }, { known: 5 },
    { first: 5 }, { eligible: -1 }, { rework: 1.2 }, { usable: 0 }, { feedbackKnown: 5 },
    { corrected: 1 }, { proactive: 5 }, { recurrences: 4 }, { diagnosticReturns: 1 },
    { firstTimeN: 4 }, { firstTimeN: 0 }, { firstTimeMs: undefined }, { timeN: 3 }, { tokenN: 3 },
    { tokenN: 0 }, { timeN: 0 }, { evidence: 'SYNTHETIC_TEXT' }].map(overrides => summary([{ ...last, ...overrides }]))
];
for (const invalid of rejected) {
  load(snapshot(invalid)); noResults(); assert.match(note(), /汇总不可用/);
  assert.doesNotMatch(JSON.stringify(run('D.delivery')), /SYNTHETIC_TEXT/);
  assert.equal((q('#mechanismRows').innerHTML.match(/<tr /g) || []).length, 6);
}
console.log('PASS delivery coverage, cohort isolation, weighted means, date filters, refresh, unknowns, true zeros, diagnostics and ' + rejected.length + ' unavailable/invalid cases');
