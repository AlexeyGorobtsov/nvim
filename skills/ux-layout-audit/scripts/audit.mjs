#!/usr/bin/env node
import { chromium } from 'playwright';
import { parseArgs } from 'node:util';
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const { values: a, positionals: [url] } = parseArgs({
  allowPositionals: true,
  options: {
    widths: { type: 'string', default: '320,375,414,600,768,1024,1200' },
    height: { type: 'string', default: '800' },
    delays: { type: 'string', default: '0,1500,4000' },
    'delay-types': { type: 'string', default: 'fetch,xhr,image,font' },
    'shift-widths': { type: 'string', default: '375,1200' },
    'click-widths': { type: 'string', default: '375,1200' },
    click: { type: 'string', multiple: true, default: [] },
    'no-auto-click': { type: 'boolean', default: false },
    'allow-danger': { type: 'boolean', default: false },
    'max-clicks': { type: 'string', default: '12' },
    'click-delay': { type: 'string', default: '800' },
    'click-watch': { type: 'string', default: '2500' },
    ignore: { type: 'string', multiple: true, default: [] },
    skip: { type: 'string', default: '' },
    'wait-for': { type: 'string' },
    settle: { type: 'string', default: '1000' },
    'storage-state': { type: 'string' },
    header: { type: 'string', multiple: true, default: [] },
    'tap-min': { type: 'string', default: '24' },
    'tap-good': { type: 'string', default: '44' },
    'fail-on': { type: 'string', default: 'error' },
    out: { type: 'string', default: 'ux-audit' },
    headed: { type: 'boolean', default: false },
  },
});
if (!url) { console.error('usage: audit.mjs <url> [options]'); process.exit(2); }

const INPAGE = fileURLToPath(new URL('./inpage.js', import.meta.url));
const SEV = ['error', 'warn', 'info'];
const ICON = { error: '🔴', warn: '🟡', info: '🔵' };
const PHASE = { layout: 'Адаптив', load: 'Прыжки при загрузке', click: 'Прыжки при клике' };
const TITLE = {
  'no-viewport-meta': 'Нет корректного meta viewport',
  'page-hscroll': 'Горизонтальный скролл страницы',
  offscreen: 'Элемент вылезает за край экрана',
  clipped: 'Контент обрезан',
  'text-spill': 'Текст вылезает из блока',
  overlap: 'Наложение элементов',
  covered: 'Контрол перекрыт другим элементом',
  'tap-small': 'Маленькая область нажатия',
  'img-unsized': 'Картинка без зарезервированного размера',
  'input-zoom': 'Поле ввода вызовет зум на iOS',
  'fixed-large': 'Закреплённые панели съедают экран',
  'load-shift': 'Сдвиг элемента при загрузке',
  'height-jump': 'Скачок высоты страницы',
  'click-resize': 'Элемент меняет размер после клика',
  'click-move': 'Элемент смещается после клика',
  'click-remount': 'Элемент пересоздаётся после клика',
  'click-shift': 'Клик сдвигает соседний контент',
  'click-height': 'Клик меняет высоту страницы',
  'scroll-lock': 'Блокировка скролла дёрнет страницу',
};
const FIX = {
  'no-viewport-meta': '<meta name="viewport" content="width=device-width, initial-scale=1">',
  'page-hscroll': 'исправить элементы из пунктов «вылезает за край»; не маскировать через overflow-x:hidden на body',
  offscreen: 'max-width:100%; min-width:0 у flex/grid-детей; flex-wrap; убрать фиксированную ширину и 100vw',
  clipped: 'height → min-height, разрешить перенос; если обрезка намеренная — text-overflow:ellipsis/line-clamp + title',
  'text-spill': 'height → min-height, white-space:normal, overflow-wrap:anywhere, размеры через padding',
  overlap: 'убрать absolute/отрицательные margin в пользу flex/grid + gap; проверить line-height и фиксированные высоты',
  covered: 'отступ под закреплённую панель (padding-bottom, scroll-padding), поправить z-index, pointer-events:none декоративному слою',
  'tap-small': 'min-width/min-height 44px, увеличить padding или расширить зону псевдоэлементом',
  'img-unsized': 'атрибуты width и height либо CSS aspect-ratio',
  'input-zoom': 'font-size:16px и больше для полей на мобильных',
  'fixed-large': 'уменьшить/скрывать панели на мобильных, не показывать несколько одновременно',
  'load-shift': 'зарезервировать место (min-height, aspect-ratio, скелетон того же размера); font-display:optional или size-adjust для шрифтов',
  'height-jump': 'скелетон/min-height под асинхронный контент; не вставлять блоки выше уже показанного контента',
  'click-resize': 'зафиксировать ширину (min-width) или накладывать спиннер поверх текста (текст visibility:hidden, спиннер absolute)',
  'click-move': 'зарезервировать место под появляющийся контент; сообщения выводить ниже или оверлеем',
  'click-remount': 'стабильный key; менять содержимое/атрибуты внутри одного узла вместо условного рендера разных',
  'click-shift': 'место под сообщения/ошибки заранее; раскрывать контент вниз; анимировать через transform',
  'click-height': 'убедиться, что изменение ожидаемо и не двигает контент над местом клика',
  'scroll-lock': 'html { scrollbar-gutter: stable } или компенсировать padding-right на ширину скроллбара',
};

const sleep = ms => new Promise(r => setTimeout(r, ms));
const list = s => s.split(',').map(x => x.trim()).filter(Boolean);
const sg = n => (n > 0 ? '+' : '') + n;
const widths = list(a.widths).map(Number), delays = list(a.delays).map(Number), types = list(a['delay-types']);
const skip = new Set(list(a.skip)), height = +a.height, watch = +a['click-watch'];
const ignore = a.ignore.join(', ');
const headers = Object.fromEntries(a.header.map(h => [h.slice(0, h.indexOf(':')).trim(), h.slice(h.indexOf(':') + 1).trim()]));
const out = path.resolve(a.out);
const issues = [], runs = [], skipped = [];

const cls = es => {
  let max = 0, cur = 0, start = 0, last = -1e9;
  for (const e of es) {
    if (e.t - last > 1000 || e.t - start > 5000) { cur = 0; start = e.t; }
    cur += e.value; last = e.t; max = Math.max(max, cur);
  }
  return max;
};
const moves = shifts => {
  const m = new Map();
  for (const s of shifts) for (const src of s.sources) {
    const { from: f, to: t } = src;
    if (!(f.w || f.h) || !(t.w || t.h)) continue;
    const d = { dx: t.x - f.x, dy: t.y - f.y, dw: t.w - f.w, dh: t.h - f.h };
    const mag = Math.max(...Object.values(d).map(Math.abs));
    if (mag < 2) continue;
    const e = m.get(src.selector) || { selector: src.selector, label: src.label, n: 0, mag: 0 };
    e.n++;
    if (mag > e.mag) Object.assign(e, d, { mag, t: s.t, input: s.input, from: f });
    m.set(src.selector, e);
  }
  return [...m.values()].sort((x, y) => y.mag - x.mag);
};
const fmtMove = e => [e.dx && `x ${sg(e.dx)}px`, e.dy && `y ${sg(e.dy)}px`, e.dw && `ширина ${sg(e.dw)}px`, e.dh && `высота ${sg(e.dh)}px`].filter(Boolean).join(', ');

const analyzeClick = (t, r, where, desktop) => {
  const push = (type, severity, detail, el = t) => issues.push({ phase: 'click', type, severity, selector: el.selector, label: el.label, key: t.selector, detail: `клик по ${t.label}: ${detail}`, where });
  const html = { selector: 'html', label: '<html>' };
  const b = r.base, S = r.samples.filter(s => !s.hidden), last = S.at(-1) || b;
  const peak = (arr, k) => arr.reduce((m, s) => (Math.abs(s[k] - b[k]) > Math.abs(m[k] - b[k]) ? s : m), b);
  const soft = t.expander ? 'info' : null;
  const pw = peak(S, 'w'), ph = peak(S, 'h'), ds = Math.max(Math.abs(pw.w - b.w), Math.abs(ph.h - b.h));
  if (ds >= 2) {
    const p = Math.abs(pw.w - b.w) >= Math.abs(ph.h - b.h) ? pw : ph;
    push('click-resize', ds >= 4 ? 'error' : 'warn', `размер ${b.w}×${b.h} → ${p.w}×${p.h}px через ${p.t}мс, ${last.w === b.w && last.h === b.h ? 'потом вернулся (временное состояние: спиннер/другой текст)' : 'остался изменённым'}`);
  }
  const F = S.filter(s => !s.tf), px = peak(F, 'x'), py = peak(F, 'y'), dp = Math.max(Math.abs(px.x - b.x), Math.abs(py.y - b.y));
  if (dp >= 2) push('click-move', soft || (dp >= 8 ? 'error' : 'warn'), `сместился на x ${sg(px.x - b.x)}px, y ${sg(py.y - b.y)}px`);
  if (r.remount) push('click-remount', r.remount.kind === 'replaced' ? 'warn' : 'info', r.remount.kind === 'replaced' ? `DOM-узел пересоздан через ${r.remount.t}мс (слетают фокус, hover и анимации)` : `элемент удалён из DOM через ${r.remount.t}мс`);
  for (const e of moves(r.shifts).filter(e => e.selector !== t.selector).slice(0, 5)) {
    const above = e.from.y + r.sy + e.from.h <= b.y;
    push('click-shift', soft && !above ? 'info' : e.mag >= 16 ? 'error' : 'warn', `${fmtMove(e)} через ${Math.round(e.t - r.since)}мс${above ? ', элемент выше кликнутого' : ''}${e.input ? ' (официальный CLS этот сдвиг скрывает)' : ''}`, e);
  }
  const dH = r.docH1 - r.docH0;
  if (Math.abs(dH) >= 8) push('click-height', soft || 'warn', `высота страницы ${r.docH0}→${r.docH1}px (${sg(dH)})`, html);
  if (desktop && !r.lock0 && r.lock1 && !/stable/.test(r.gutter)) push('scroll-lock', 'info', 'скролл блокируется без scrollbar-gutter: stable — при обычном скроллбаре контент сдвинется на его ширину', html);
};

await mkdir(out, { recursive: true });
const browser = await chromium.launch({ headless: !a.headed });

const open = async (width, delay = 0, delayed = []) => {
  const mobile = width <= 768;
  const context = await browser.newContext({ viewport: { width, height }, isMobile: mobile, hasTouch: mobile, storageState: a['storage-state'], extraHTTPHeaders: headers });
  await context.addInitScript({ path: INPAGE });
  if (delay) await context.route('**/*', async route => {
    if (delayed.includes(route.request().resourceType())) await sleep(delay);
    await route.continue().catch(() => {});
  });
  const page = await context.newPage();
  page.on('dialog', d => d.dismiss().catch(() => {}));
  context.on('page', p => p.close().catch(() => {}));
  return { context, page };
};
const load = async (page, slow = 0) => {
  await page.goto(url, { waitUntil: 'load', timeout: 60000 + slow * 10 });
  if (a['wait-for']) await page.waitForSelector(a['wait-for'], { timeout: 30000 });
  await page.waitForLoadState('networkidle', { timeout: 10000 + slow * 5 }).catch(() => {});
  await page.waitForTimeout(+a.settle);
};
const step = async (name, fn) => {
  process.stderr.write(`· ${name}\n`);
  try { await fn(); } catch (e) { skipped.push(`${name}: ${e.message.split('\n')[0]}`); }
};

try {
  if (!skip.has('layout')) for (const width of widths) await step(`layout ${width}px`, async () => {
    const { context, page } = await open(width);
    try {
      await load(page);
      await page.evaluate(async () => {
        for (let y = 0; y < Math.min(document.scrollingElement.scrollHeight, 30000); y += innerHeight) {
          scrollTo({ top: y, behavior: 'instant' });
          await new Promise(r => setTimeout(r, 80));
        }
        scrollTo({ top: 0, behavior: 'instant' });
      });
      await page.waitForLoadState('networkidle', { timeout: 5000 }).catch(() => {});
      await page.waitForTimeout(300);
      const res = await page.evaluate(o => window.__uxa.audit(o), { ignore, touch: width <= 1024, mobile: width <= 430, tapMin: +a['tap-min'], tapGood: +a['tap-good'] });
      res.forEach((i, k) => { i.n = k + 1; issues.push({ phase: 'layout', ...i, where: `${width}px #${i.n}` }); });
      if (res.length) {
        await page.evaluate(l => window.__uxa.mark(l), res.filter(i => i.rect));
        await page.screenshot({ path: path.join(out, `layout-${width}.png`), fullPage: true });
      }
    } finally { await context.close(); }
  });

  if (!skip.has('load')) for (const width of list(a['shift-widths']).map(Number)) for (const delay of delays) await step(`load ${width}px / ${delay}ms`, async () => {
    const { context, page } = await open(width, delay, types);
    try {
      await load(page, delay);
      const d = await page.evaluate(() => window.__uxa.collect());
      const where = `${width}px · задержка ${delay}мс`;
      const jumps = d.heights.filter(h => h.t > d.fcp && Math.abs(h.to - h.from) >= 8);
      runs.push({ width, delay, cls: +cls(d.shifts.filter(s => !s.input)).toFixed(3), shifts: d.shifts.length, jumps: jumps.length });
      for (const e of moves(d.shifts).slice(0, 10)) issues.push({ phase: 'load', type: 'load-shift', severity: e.mag >= 16 ? 'error' : 'warn', selector: e.selector, label: e.label, detail: `${fmtMove(e)} на ${e.t}мс (сдвигов: ${e.n})`, where });
      for (const h of jumps) {
        const dH = h.to - h.from;
        issues.push({ phase: 'load', type: 'height-jump', severity: Math.abs(dH) >= 40 ? 'error' : 'warn', selector: h.cause?.selector || 'html', label: h.cause?.label || '<html>', detail: `высота страницы ${h.from}→${h.to}px (${sg(dH)}) на ${h.t}мс${h.cause ? `, элемент ${h.cause.kind}` : ''}${h.below ? '; ниже экрана — CLS этого не видит' : ''}`, where });
      }
    } finally { await context.close(); }
  });

  if (!skip.has('click')) for (const width of list(a['click-widths']).map(Number)) await step(`click ${width}px`, async () => {
    const { context, page } = await open(width, +a['click-delay'], ['fetch', 'xhr']);
    try {
      await load(page);
      const auto = a['no-auto-click'] ? [] : await page.evaluate(o => window.__uxa.clickables(o), { ignore, safe: !a['allow-danger'], max: +a['max-clicks'] });
      const targets = [...a.click.map(s => ({ selector: s, label: s })), ...auto];
      for (const [k, t] of targets.entries()) {
        const where = `${width}px`;
        if (k) await load(page);
        const loc = page.locator(t.selector).first();
        await loc.scrollIntoViewIfNeeded({ timeout: 2000 }).catch(() => {});
        await page.waitForTimeout(150);
        const since = await page.evaluate(([s, ms]) => window.__uxa.track(s, ms), [t.selector, watch]);
        if (!since) { skipped.push(`click ${where}: не найден ${t.selector}`); continue; }
        try { await loc.click({ timeout: 2000 }); } catch (e) { skipped.push(`click ${where}: не кликается ${t.label} — ${e.message.split('\n')[0]}`); continue; }
        await page.waitForTimeout(watch + 150);
        const r = await page.evaluate(s => window.__uxa.tracked(s), since).catch(() => null);
        if (!r) { skipped.push(`click ${where}: ${t.label} — переход на другую страницу`); continue; }
        analyzeClick(t, r, where, width >= 1024);
      }
    } finally { await context.close(); }
  });
} finally {
  await browser.close();
}

const map = new Map();
for (const i of issues) {
  const k = [i.phase, i.type, i.selector, i.key || ''].join('|'), m = map.get(k);
  if (!m) map.set(k, { ...i, where: [i.where] });
  else {
    m.where.push(i.where);
    if (SEV.indexOf(i.severity) < SEV.indexOf(m.severity)) Object.assign(m, { severity: i.severity, detail: i.detail });
  }
}
const merged = [...map.values()].map(({ n, rect, key, ...i }) => ({ ...i, where: [...new Set(i.where)] }));
const count = Object.fromEntries(SEV.map(s => [s, merged.filter(i => i.severity === s).length]));

let md = `# UX Layout Audit\n\n${url}\n\n${SEV.map(s => `${ICON[s]} ${count[s]}`).join('  ')}\n`;
for (const ph of Object.keys(PHASE)) {
  if (skip.has(ph)) continue;
  const items = merged.filter(i => i.phase === ph).sort((x, y) => SEV.indexOf(x.severity) - SEV.indexOf(y.severity));
  md += `\n## ${PHASE[ph]}\n\n`;
  if (ph === 'load' && runs.length) md += `| Ширина | Задержка, мс | CLS | Сдвигов | Скачков высоты |\n|---|---|---|---|---|\n${runs.map(r => `| ${r.width} | ${r.delay} | ${r.cls} | ${r.shifts} | ${r.jumps} |`).join('\n')}\n\n`;
  md += items.length ? items.map(i => `- ${ICON[i.severity]} **${TITLE[i.type]}** — ${i.label} \`${i.selector}\`\n  - ${i.detail}\n  - Где: ${i.where.join(', ')}\n  - Фикс: ${FIX[i.type]}`).join('\n') + '\n' : 'Проблем не найдено.\n';
}
if (skipped.length) md += `\n## Пропущено\n\n${skipped.map(s => `- ${s}`).join('\n')}\n`;

await writeFile(path.join(out, 'report.md'), md);
await writeFile(path.join(out, 'report.json'), JSON.stringify({ url, date: new Date().toISOString(), options: a, summary: count, runs, issues: merged, skipped }, null, 2));
console.log(`${SEV.map(s => `${s}: ${count[s]}`).join(', ')}\n${path.join(out, 'report.md')}`);

const fail = { error: ['error'], warn: ['error', 'warn'], none: [] }[a['fail-on']] || ['error'];
process.exit(merged.some(i => fail.includes(i.severity)) ? 1 : 0);
