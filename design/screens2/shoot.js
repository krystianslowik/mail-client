// node shoot.js: PNG of every board into screens/, and checks of what a picture can hide.
const fs = require('fs'), path = require('path'), { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch();
  fs.mkdirSync(path.join(__dirname, 'screens'), { recursive: true });
  let failures = 0;
  for (const f of fs.readdirSync(path.join(__dirname, 'out')).filter(f => f.endsWith('.html') && !f.endsWith('.dc.html'))) {
    const p = await b.newPage({ viewport: /^M/.test(f) ? { width: 760, height: 520 } : { width: 1280, height: 800 } });
    await p.goto('file://' + path.join(__dirname, 'out', f));
    const problems = await p.evaluate(() => {
      const out = [];
      const card = document.querySelector('[data-card]').getBoundingClientRect();
      // Anything cut off by the bottom or right edge of the card.
      for (const e of document.querySelectorAll('[data-card] section, [data-card] [data-btn], [data-card] [data-rule], [role=dialog]')) {
        const r = e.getBoundingClientRect();
        if (e.closest('[data-scroll]') && r.right <= card.right + 1) continue;  // below the fold, reached by scrolling
        if (r.bottom > card.bottom + 1 || r.right > card.right + 1) out.push('outside card: ' + e.textContent.slice(0, 40));
      }
      for (const e of document.querySelectorAll('[data-hdr]')) if (Math.round(e.getBoundingClientRect().height) !== 56) out.push('header height');
      // Buttons squeezed or wrapped.
      for (const e of document.querySelectorAll('[data-btn]')) if (e.scrollWidth > e.clientWidth + 1) out.push('button clipped: ' + e.textContent);
      // A narrow window keeps its buttons and the sidebar toggle in the card header.
      if (innerWidth < 1029 && !document.querySelector('[data-card] [data-lead]')) out.push('no room for window buttons');
      const main = document.querySelectorAll('[data-btn=main]').length;
      if (main > 1) out.push(main + ' main buttons');
      return out;
    });
    for (const m of problems) { failures++; console.log('FAIL', f, m); }
    await p.screenshot({ path: path.join(__dirname, 'screens', f.replace('.html', '.png')) });
    await p.close();
  }
  await b.close();
  console.log(failures ? failures + ' failures' : 'ok');
})();
