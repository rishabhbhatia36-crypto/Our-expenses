// Runs the website's own code on sample data and records what it shows, so the iPhone app's figures can be compared with it.
// Usage: node ios/tools/make-fixtures.js   (needs Playwright)
const { chromium } = require('playwright'), fs = require('fs'), path = require('path');
const root = path.join(__dirname, '..', '..'), out = path.join(__dirname, '..', 'Core', 'Tests', 'ExpensesCoreTests', 'Fixtures', 'site.json');
const TODAY = '2026-12-27';
let seed = 7; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
const cats = ['Groceries', 'Eating out', 'Transport', 'Shopping', 'Health & wellbeing', 'Travel', 'Old category'];
const rows = [...Array(140).keys()].map(i => {
  const d = new Date(Date.UTC(2026, 11, 27 - Math.floor(rnd() * 420))), who = ['a', 'b', 'ab'][Math.floor(rnd() * 3)];
  return { id: 'x' + String(i).padStart(3, '0'), amt: rnd() < .5 ? Math.ceil(rnd() * 900) : Math.ceil(rnd() * 90000) / 100, cat: cats[Math.floor(rnd() * cats.length)],
    date: d.toISOString().slice(0, 10), note: ['', 'Lunch, "big" one', '=1+1', 'Café'][Math.floor(rnd() * 4)], who,
    sa: who === 'ab' ? [.5, .6, .7, .2, .3][Math.floor(rnd() * 5)] : null, by_email: 'a@example.com', at: 1790000000000 + i };
});
const settings = { currency: 'AED', cats: ['Groceries', 'Eating out', 'Transport', 'Shopping', 'Health & wellbeing', 'Travel', 'Gifts'],
  bud: { a: { Groceries: 1200, Transport: 50 }, b: { Shopping: 800, Gifts: 100 } }, allow: { a: 4000 }, income: 30000, names: { a: 'Sam', b: 'Alex' } };
const rules = [
  { id: 'q1', amt: 4500, cat: 'Other bills', note: 'Rent', who: 'ab', sa: .6, start: '2026-01-31', unit: 'month', every: 1, done: 11, next: '2026-12-31', by_email: 'a@example.com' },
  { id: 'q2', amt: 39.99, cat: 'Groceries', note: '', who: 'b', sa: null, start: '2026-02-01', unit: 'year', every: 1, done: 1, next: '2027-02-01', by_email: null },
  { id: 'q3', amt: 20, cat: 'Transport', note: '', who: 'a', sa: null, start: '2027-01-05', unit: 'week', every: 5, done: 0, next: '2027-01-05', by_email: null },
];
const starts = ['2026-12-27', '2026-12-28', '2026-12-26', '2026-11-30', '2026-08-31', '2026-10-31', '2026-01-31', '2025-12-27', '2025-12-26', '2027-01-31'];
(async () => {
  const b = await chromium.launch(), cases = [];
  for (const me of ['a', 'b']) for (const view of ['', 'a', 'b']) {
    const ctx = await b.newContext({ locale: 'en-US', timezoneId: 'Asia/Dubai' }), p = await ctx.newPage();
    p.on('pageerror', e => { console.error(e); process.exitCode = 1 });
    await p.clock.setFixedTime(new Date(TODAY + 'T12:00:00+04:00'));
    await p.route('**/*', r => {
      const f = new URL(r.request().url()).pathname.slice(1) || 'index.html';
      if (f === 'supabase.js') return r.fulfill({ contentType: 'text/javascript', body: `
        const T=${JSON.stringify({ expenses: rows, settings: [{ data: settings }], members: [{ email: 'me@example.com', person: me }], recurring: rules })};
        window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:{user:{email:'me@example.com'}}}})},
          channel(){const c={on:()=>c,subscribe:()=>c};return c},
          from:t=>{const q={select:()=>q,order:()=>q,eq:()=>q,range:async(a,b)=>({data:T[t].slice(a,b+1)}),maybeSingle:async()=>({data:T[t][0]}),then:f=>f({data:T[t]})};return q}})}` });
      const file = path.join(root, f);
      return fs.existsSync(file) ? r.fulfill({ path: file }) : r.abort();
    });
    await p.addInitScript(v => localStorage.setItem('exp-view', v), view);
    await p.goto('http://site.test/');
    await p.waitForFunction(() => !document.querySelector('#app').hidden && document.querySelector('#hSum').textContent);
    await p.waitForTimeout(100);
    const read = () => p.evaluate(() => {
      const t = s => document.querySelector(s).textContent, all = s => [...document.querySelectorAll(s)].map(x => x.textContent.replace(/\s+/g, ' ').trim());
      return { title: t('#ovTitle'), lead: t('#ovLead'), rows: all('#catRows .t'), daily: t('#gDaily .gread'), run: t('#gRun .gread'), week: t('#gWeek .gread'), cat: t('#gCat .gread'),
        dailyRows: all('#gDaily .gtab td'), runRows: all('#gRun .gtab td'), weekRows: all('#gWeek .gtab td'), catRows: all('#gCat .gtab td') };
    });
    const c = { me, view, monthTitle: await p.textContent('#mLbl'), summary: await p.textContent('#mSub'), income: await p.textContent('#incL'), months: {} };
    for (const m of ['2026-12', '2026-11', '2026-02']) { await p.evaluate(v => { const s = document.querySelector('#ovMonth'); s.value = v; s.dispatchEvent(new Event('input')) }, m); c.months[m] = await read() }
    c.history = await p.textContent('#hSum');
    await p.evaluate(() => { const s = document.querySelector('#fWho'); s.value = 'b'; s.dispatchEvent(new Event('input')); const q = document.querySelector('#q'); q.value = 'lunch'; q.dispatchEvent(new Event('input')) });
    c.search = await p.textContent('#hSum');
    c.csv = await p.evaluate(async () => { let x; Object.defineProperty(navigator, 'clipboard', { value: { writeText: async t => { x = t } } });
      for (const [s, v] of [['#q', ''], ['#fWho', '']]) { const e = document.querySelector(s); e.value = v; e.dispatchEvent(new Event('input')) }
      document.querySelector('#copyCsv').click(); await new Promise(r => setTimeout(r, 20)); return x });
    c.rules = await p.evaluate(() => [...document.querySelectorAll('#recList .item')].map(x => [x.querySelector('b').textContent, x.querySelector('small').textContent, x.querySelector('.amt').textContent]));
    if (!cases.length) c.plans = await p.evaluate(starts => {
      document.querySelector('#recAdd').click(); const d = document.querySelector('#eDate'), r = document.querySelector('#eRep'), out = [];
      for (const s of starts) for (const o of [...r.options]) { d.value = s; r.value = o.value; r.dispatchEvent(new Event('input')); out.push([s, o.value, o.textContent, document.querySelector('#eRepHint').textContent.trim()]) }
      return out }, starts);
    cases.push(c); await ctx.close();
  }
  await b.close();
  fs.writeFileSync(out, JSON.stringify({ today: TODAY, rules, rows, settings, cases }));
  console.log(cases.length, 'cases;', JSON.stringify(cases[0].months['2026-12']).slice(0, 700));
})();
