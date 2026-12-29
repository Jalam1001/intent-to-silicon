// render_site.mjs - open the website in Chromium at Android phone, tablet and desktop
// sizes (emulated viewports, not real devices) and check how the front page renders.
//
//   node scripts/render_site.mjs URL OUT_DIR
//
// Needs the playwright package and its Chromium (npx playwright install chromium).
// For each viewport: no sideways scrolling, the poster loaded at full resolution and
// fits the screen, the four workflow stages open and close when tapped, every page of
// the site renders; a screenshot of the first screen and of the whole page goes to
// OUT_DIR. Exit status 1 if any check fails.
import { chromium, devices } from 'playwright';
import fs from 'node:fs';

const url = (process.argv[2] || 'https://jalam1001.github.io/intent-to-silicon/').replace(/\/?$/, '/');
const out = process.argv[3] || 'render';
fs.mkdirSync(out, { recursive: true });
const views = [
  ['phone-360', { viewport: { width: 360, height: 800 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true, userAgent: devices['Pixel 7'].userAgent }],
  ['phone-pixel7', devices['Pixel 7']],
  ['phone-pixel7-dark', { ...devices['Pixel 7'], colorScheme: 'dark' }],
  ['tablet-galaxy-tab-s4', devices['Galaxy Tab S4']],
  ['tablet-landscape-1280', { viewport: { width: 1280, height: 800 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, userAgent: devices['Galaxy Tab S4'].userAgent }],
  ['desktop-1366', { viewport: { width: 1366, height: 768 } }],
  ['desktop-1920', { viewport: { width: 1920, height: 1080 } }],
];
let fail = 0;
const ok = (c, m) => { console.log((c ? 'PASS ' : 'FAIL ') + m); if (!c) fail = 1; };
const browser = await chromium.launch();
for (const [name, opts] of views) {
  const ctx = await browser.newContext(opts);
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(String(e)));
  const res = await page.goto(url, { waitUntil: 'load' });
  ok(res && res.status() === 200, `${name}: front page HTTP ${res && res.status()}`);
  const m = await page.evaluate(() => {
    const img = document.querySelector('#poster img');
    const r = img ? img.getBoundingClientRect() : null;
    return {
      sw: document.documentElement.scrollWidth, iw: window.innerWidth,
      img: img ? { complete: img.complete, nw: img.naturalWidth, nh: img.naturalHeight, w: r.width, left: r.left, right: r.right } : null,
      h1: parseFloat(getComputedStyle(document.querySelector('h1')).fontSize),
      body: parseFloat(getComputedStyle(document.body).fontSize),
    };
  });
  ok(m.sw <= m.iw, `${name}: no sideways scrolling (page ${m.sw} px, screen ${m.iw} px)`);
  ok(m.img && m.img.complete && m.img.nw === 1536 && m.img.nh === 1024, `${name}: poster loaded at 1536 x 1024`);
  ok(m.img && m.img.left >= 0 && m.img.right <= m.iw + 0.5, `${name}: poster fits the screen (shown ${m.img && Math.round(m.img.w)} px wide)`);
  console.log(`INFO ${name}: body text ${m.body} px, title ${m.h1} px`);
  await page.screenshot({ path: `${out}/${name}-first-screen.png` });
  await page.screenshot({ path: `${out}/${name}-full.png`, fullPage: true });
  const n = await page.locator('details summary').count();
  let toggled = 0;
  for (let i = 0; i < n; i++) {
    const s = page.locator('details summary').nth(i);
    await s.scrollIntoViewIfNeeded();
    if (opts.hasTouch) await s.tap(); else await s.click();
    const open = await s.evaluate(e => e.parentElement.open);
    if (opts.hasTouch) await s.tap(); else await s.click();
    const closed = await s.evaluate(e => !e.parentElement.open);
    if (open && closed) toggled++;
  }
  ok(n === 4 && toggled === 4, `${name}: ${toggled} of ${n} workflow stages open and close`);
  for (const p of ['research.html', 'intent-to-silicon.html']) {
    const r2 = await page.goto(url + p, { waitUntil: 'load' });
    const sw = await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
    ok(r2 && r2.status() === 200 && sw, `${name}: ${p} loads without sideways scrolling`);
  }
  ok(errors.length === 0, `${name}: no script errors${errors.length ? ': ' + errors.join('; ') : ''}`);
  await ctx.close();
}
await browser.close();
process.exit(fail);
