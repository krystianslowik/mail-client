// node render.js: PNG of every out/*.html into screens/, at the size of the board itself
const fs = require('fs'), path = require('path'), { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch();
  fs.mkdirSync(path.join(__dirname, 'screens'), { recursive: true });
  for (const f of fs.readdirSync(path.join(__dirname, 'out')).filter(f => f.endsWith('.html') && !f.endsWith('.dc.html'))) {
    const p = await b.newPage({ viewport: { width: 1280, height: 800 } });
    await p.goto('file://' + path.join(__dirname, 'out', f));
    const size = await p.evaluate(() => { const r = document.body.firstElementChild.getBoundingClientRect(); return { width: r.width, height: r.height }; });
    await p.setViewportSize(size);
    await p.screenshot({ path: path.join(__dirname, 'screens', f.replace('.html', '.png')) });
    await p.close();
  }
  await b.close();
})();
