// node render.js: PNG of every out/*.html into screens/
const fs = require('fs'), path = require('path'), { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch();
  fs.mkdirSync(path.join(__dirname, 'screens'), { recursive: true });
  for (const f of fs.readdirSync(path.join(__dirname, 'out')).filter(f => f.endsWith('.html') && !f.endsWith('.dc.html'))) {
    const small = f.includes('Small');
    const p = await b.newPage({ viewport: small ? { width: 760, height: 520 } : { width: 1280, height: 800 } });
    await p.goto('file://' + path.join(__dirname, 'out', f));
    await p.screenshot({ path: path.join(__dirname, 'screens', f.replace('.html', '.png')) });
    await p.close();
  }
  await b.close();
})();
