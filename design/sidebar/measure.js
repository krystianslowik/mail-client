// node measure.js: checks the B+C grid on the rendered boards. Exits 1 on any value outside the spec.
// `node measure.js redline <out.png>` also draws the axes over the reference board.
const path = require('path'), fs = require('fs'), { chromium } = require('playwright');
const names = fs.readdirSync(path.join(__dirname, 'out')).filter(f => /^SBC.*(?<!\.dc)\.html$/.test(f)).sort();
(async () => {
  const b = await chromium.launch();
  let failures = 0;
  const fail = (f, m) => { failures++; console.log('FAIL', f, m); };
  for (const f of names) {
    const p = await b.newPage({ viewport: { width: 1600, height: 800 } });
    await p.goto('file://' + path.join(__dirname, 'out', f));
    const m = await p.evaluate(() => {
      const box = e => { const r = e.getBoundingClientRect(); return { l: Math.round(r.left), r: Math.round(r.right), t: Math.round(r.top), b: Math.round(r.bottom), w: Math.round(r.width), h: Math.round(r.height), radius: parseFloat(getComputedStyle(e).borderTopLeftRadius) }; };
      const all = s => [...document.querySelectorAll(s)].map(box);
      const scroll = document.querySelector('[data-m=scroll]');
      return {
        aside: all('[data-m=aside]')[0], panel: all('[data-m=panel]')[0], card: all('[data-m=card]')[0], list: all('[data-m=list]')[0],
        head: all('[data-m=head]')[0], lights: all('[data-m=lights]')[0], title: all('[data-m=title]')[0], gear: all('[data-m=gear]')[0],
        rows: all('[data-m=row]'), tiles: all('[data-m=tile]'), slots: all('[data-m=slot]'),
        L: all('[data-ax=L]'), R: all('[data-ax=R]'), T: all('[data-ax=T]'),
        cut: [...document.querySelectorAll('[data-m=aside] [data-text]')].filter(e => e.scrollWidth > e.clientWidth).map(e => e.textContent),
        overflow: scroll ? scroll.scrollHeight > scroll.clientHeight + 1 : false, fade: scroll ? scroll.dataset.fade === '1' : false,
      };
    });
    const set = a => [...new Set(a)].sort((x, y) => x - y);
    if (m.aside) {
      const axis = (label, values, want) => { if (values.length && !(set(values).length === 1 && Math.abs(values[0] - want) <= 1)) fail(f, `${label}: ${set(values)} (want ${want})`); };
      const pl = m.panel.l;
      axis('left edge', m.L.map(x => x.l), pl + 16);
      axis('nested mark', m.T.map(x => x.l), pl + 40);
      axis('right edge', m.R.map(x => x.r), m.panel.r - 16);
      axis('row height', m.rows.map(x => x.h), 28);
      axis('row corner', m.rows.map(x => x.radius), 8);
      axis('tile height', m.tiles.map(x => x.h), 56);
      axis('tile corner', m.tiles.map(x => x.radius), m.panel.radius - 8);
      axis('head centre', [(m.head.t + m.head.b) / 2], m.card.t + 28);
      axis('lights centre', [(m.lights.t + m.lights.b) / 2], m.card.t + 28);
      axis('panel top on header line', [m.panel.t], m.card.t + 56);
      axis('panel bottom on card bottom', [m.panel.b], m.card.b);
      axis('gap panel to card', [m.card.l - m.panel.r].filter(() => m.card.l >= m.panel.r), 8);
      axis('first account centre on title centre', [(m.slots[0].t + m.slots[0].b) / 2], (m.title.t + m.title.b) / 2);
      const footer = m.rows[m.rows.length - 1];
      if (m.gear) axis('gear centre on last row', [(m.gear.t + m.gear.b) / 2], (footer.t + footer.b) / 2);
      if (m.overflow !== m.fade && !f.includes('Small')) fail(f, `overflow ${m.overflow} but fade ${m.fade}`);
    }
    console.log(f.padEnd(20), m.aside ? `panel ${m.panel.w}` : 'no sidebar', `list ${m.list.w}`, `thread ${m.card.w - m.list.w}`,
      `ratio ${m.aside && f === 'SBC.html' ? (m.list.w / m.panel.w).toFixed(3) + ' / ' + ((m.card.w - m.list.w) / m.list.w).toFixed(3) : '-'}`,
      m.cut.length ? 'ellipsis: ' + m.cut.join(' | ') : '');
    await p.close();
  }
  if (process.argv[2] === 'redline') {
    const p = await b.newPage({ viewport: { width: 1280, height: 800 }, deviceScaleFactor: 2 });
    await p.goto('file://' + path.join(__dirname, 'out', 'SBC.html'));
    await p.evaluate(() => {
      const q = s => document.querySelector(s).getBoundingClientRect();
      const panel = q('[data-m=panel]'), list = q('[data-m=list]'), card = q('[data-m=card]');
      const add = (css, text = '') => { const d = document.createElement('div'); d.style.cssText = 'position:fixed;z-index:9;pointer-events:none;font:600 11px monospace;color:#c4006a;' + css; d.textContent = text; document.body.append(d); };
      for (const x of [panel.left + 16, panel.left + 40, panel.right - 16]) add(`left:${x}px;top:${panel.top}px;height:${panel.height}px;width:1px;background:#c4006a`);
      for (const y of [card.top + 28, card.top + 56]) add(`left:0;top:${y}px;width:${list.right}px;height:1px;background:#c4006a`);
      const span = (a, b, label) => add(`left:${a}px;top:${card.top + 655}px;width:${b - a}px;height:18px;border:solid #c4006a;border-width:0 1px 1px;text-align:center;background:rgba(255,255,255,.85)`, label);
      span(panel.left, panel.right, `${Math.round(panel.width)} = 1`);
      span(list.left, list.right, `${Math.round(list.width)} = 1.618`);
      span(list.right, card.right, `${Math.round(card.right - list.right)} = 2.618`);
      add(`left:${panel.left + 44}px;top:${card.top + 58}px`, '16 | 40');
      add(`left:${list.left + 100}px;top:${card.top + 31}px`, 'y=38 środek nagłówka');
    });
    await p.screenshot({ path: process.argv[3] });
  }
  await b.close();
  console.log(failures ? `${failures} failures` : 'grid ok');
  process.exit(failures ? 1 : 0);
})();
