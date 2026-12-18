Структура:

```
ux-layout-audit/
├── SKILL.md
└── scripts/
    ├── audit.mjs
    └── inpage.js
```

## SKILL.md

````markdown
---
name: ux-layout-audit
description: Аудит вёрстки в реальном браузере (Playwright). Проверяет адаптив на разных ширинах (горизонтальный скролл, вылезающие и обрезанные элементы, текст за пределами кнопок, наложения, перекрытые контролы, маленькие тап-зоны, картинки без размеров), layout shift и скачки высоты при медленной сети, прыжки элементов при клике. Используй, когда просят проверить адаптив, вёрстку, CLS, когда «прыгает», «съезжает», «вылезает», «обрезается», перед релизом UI и после правок CSS/компонентов. Triggers - responsive audit, layout shift, overflow, CLS, tap targets.
---

# ux-layout-audit

## Установка (один раз)

```bash
npm i playwright && npx playwright install chromium
```

Нужен Node 20+.

## Запуск

```bash
node scripts/audit.mjs <url> [опции]
```

Результат в `./ux-audit/`: `report.md`, `report.json`, `layout-<ширина>.png` (рамки с номерами = `#N` в отчёте).
Код выхода 1, если есть проблемы уровня `--fail-on` (по умолчанию error).

## Опции

| Опция | По умолчанию | Назначение |
|---|---|---|
| `--widths` | 320,375,414,600,768,1024,1200 | ширины для фазы адаптива |
| `--height` | 800 | высота вьюпорта |
| `--delays` | 0,1500,4000 | задержки сети, мс |
| `--delay-types` | fetch,xhr,image,font | что задерживать (resourceType Playwright) |
| `--shift-widths` | 375,1200 | ширины для фазы загрузки |
| `--click-widths` | 375,1200 | ширины для фазы кликов |
| `--click <css>` | — | кликнуть конкретный элемент (повторяемая; только CSS-селектор) |
| `--no-auto-click` | — | не искать кликабельные элементы автоматически |
| `--allow-danger` | — | разрешить автоклик по submit и «опасным» кнопкам |
| `--max-clicks` | 12 | лимит автокликов на ширину |
| `--click-delay` | 800 | задержка fetch/XHR во время кликов, мс |
| `--click-watch` | 2500 | сколько следить за элементом после клика, мс |
| `--ignore <css>` | — | исключить элементы и их потомков (повторяемая) |
| `--skip` | — | пропустить фазы: layout,load,click |
| `--wait-for <css>` | — | ждать элемент перед проверкой (SPA) |
| `--settle` | 1000 | пауза после network idle, мс |
| `--storage-state <file>` | — | авторизация (storageState Playwright) |
| `--header "Name: value"` | — | доп. HTTP-заголовок (повторяемая) |
| `--tap-min` / `--tap-good` | 24 / 44 | ошибка / предупреждение для тап-зон, px |
| `--fail-on` | error | error, warn или none |
| `--out` | ux-audit | папка отчёта |

## Порядок работы

1. Убедись, что страница доступна (dev-сервер запущен). Для локальной разработки бери localhost-URL.
2. Запусти аудит. Для страниц с формами на dev/staging добавь `--click "<селектор submit-кнопки>"`: автоклик submit не трогает. На проде `--allow-danger` не использовать.
3. Прочитай `report.md`, для 🔴 и 🟡 открой соответствующий `layout-<ширина>.png` и найди рамку по номеру.
4. Исправляй причину, а не симптом: по селектору найди компонент/стили в коде. Не глуши горизонтальный скролл через `overflow-x: hidden` на body.
5. Перезапусти с теми же параметрами. Для скорости сузь: `--widths 320,375 --skip load,click`.
6. Подтверждённые ложные срабатывания добавь в `--ignore` и сообщи пользователю, что именно исключено и почему.
7. В ответе пользователю: сколько было/стало по уровням, что исправлено, что осталось и почему.

## Уровни

- 🔴 error — ломает использование: скролл вбок, перекрытая кнопка, текст вне кнопки, наложение текста, сдвиг от 16px, скачок высоты от 40px, изменение размера кнопки при клике от 4px.
- 🟡 warn — вероятная проблема, нужна проверка глазами.
- 🔵 info — скорее намеренно (многоточие, line-clamp, сдвиг под раскрывшимся аккордеоном).

## Ограничения

- Перекрытие контролов проверяется прокруткой окна, содержимое вложенных скролл-контейнеров не проверяется.
- Тап-зона, расширенная псевдоэлементом (`::after { inset: -10px }`), будет помечена как маленькая — добавь в `--ignore`.
- Shadow DOM и iframe не анализируются.
- Layout Instability API отдаёт до 5 самых крупных сдвинутых элементов на кадр; сам вставленный элемент ищи в «скачках высоты».
- Рывок от пропадающего скроллбара в headless не измерить, вместо этого — эвристика `scroll-lock`.
````

## scripts/inpage.js

```js
(() => {
  if (window.top !== window || window.__uxa) return;

  const CTRL = 'a[href], button, input:not([type=hidden]), select, textarea, summary, [role=button], [role=link], [role=tab], [role=checkbox], [role=switch], [role=menuitem], [onclick], [tabindex]:not([tabindex="-1"])';
  const FIELD = 'input:not([type=checkbox],[type=radio],[type=range],[type=button],[type=submit],[type=reset],[type=file],[type=color],[type=image],[type=hidden]), textarea, select';
  const CLICKABLE = 'button, [role=button], [role=tab], [role=switch], summary, [aria-expanded], [aria-haspopup], input[type=button], input[type=submit], a[href^="#"], a:not([href])[onclick]';
  const SKIP = new Set(['script', 'style', 'noscript', 'template', 'br', 'wbr', 'option', 'optgroup', 'source', 'track', 'area', 'map', 'link', 'meta']);
  const VIS = { checkOpacity: true, checkVisibilityCSS: true, opacityProperty: true, visibilityProperty: true };
  const DANGER = /delete|remove|log ?out|sign ?out|pay|buy|purchase|checkout|order|send|submit|reset|clear|удал|выйти|выход|оплат|купи|заказ|отправ|очист|сброс/i;
  const COLORS = { error: '#e11d48', warn: '#f59e0b', info: '#3b82f6' };
  const shifts = [], heights = [];

  const instant = y => scrollTo({ top: y, left: 0, behavior: 'instant' });
  const sel = el => {
    const parts = [];
    for (let n = el; n && n.nodeType === 1; n = n.parentElement) {
      if (n === document.body) { parts.unshift('body'); break; }
      if (n.id && !/\d{4,}|[:.]/.test(n.id) && document.querySelectorAll('#' + CSS.escape(n.id)).length === 1) { parts.unshift('#' + CSS.escape(n.id)); break; }
      const p = n.parentElement, tag = n.localName;
      const same = p ? [...p.children].filter(c => c.localName === tag) : [];
      parts.unshift(same.length > 1 ? `${tag}:nth-of-type(${same.indexOf(n) + 1})` : tag);
    }
    return parts.join(' > ');
  };
  const label = el => {
    const cls = (el.getAttribute('class') || '').trim().split(/\s+/).filter(Boolean).slice(0, 2).map(c => '.' + c).join('');
    const txt = String(el.innerText || el.getAttribute('aria-label') || el.getAttribute('alt') || el.getAttribute('placeholder') || '').trim().replace(/\s+/g, ' ').slice(0, 40);
    return `<${el.localName}${cls}>${txt ? ` "${txt}"` : ''}`;
  };
  const ref = el => ({ selector: sel(el), label: label(el) });
  const visible = el => {
    if (!el.checkVisibility(VIS)) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  };
  const docRect = r => ({ x: Math.round(r.left + scrollX), y: Math.round(r.top + scrollY), w: Math.round(r.width), h: Math.round(r.height) });
  const rr = r => ({ x: Math.round(r.x), y: Math.round(r.y), w: Math.round(r.width), h: Math.round(r.height) });

  const audit = o => {
    instant(0);
    const styles = new Map(), rects = new Map(), pins = new Map(), issues = [];
    const cs = el => styles.get(el) || styles.set(el, getComputedStyle(el)).get(el);
    const br = el => rects.get(el) || rects.set(el, el.getBoundingClientRect()).get(el);
    const live = el => el.getBoundingClientRect();
    const add = (type, severity, el, detail, rect) => issues.push({ type, severity, ...ref(el), rect: docRect(rect || br(el)), detail });
    const pinned = el => {
      if (pins.has(el)) return pins.get(el);
      let v = null;
      for (let n = el; n && n !== document.documentElement; n = n.parentElement) if (/fixed|sticky/.test(cs(n).position)) { v = n; break; }
      pins.set(el, v);
      return v;
    };
    const clip = (el, r, get = br, self = false) => {
      let { left, top, right, bottom } = r;
      const cut = n => {
        const s = cs(n);
        if (s.overflowX === 'visible' && s.overflowY === 'visible') return;
        const p = get(n);
        if (s.overflowX !== 'visible') { left = Math.max(left, p.left); right = Math.min(right, p.right); }
        if (s.overflowY !== 'visible') { top = Math.max(top, p.top); bottom = Math.min(bottom, p.bottom); }
      };
      if (self) cut(el);
      for (let n = el; n.parentElement && n.parentElement !== document.body && n.parentElement !== document.documentElement; n = n.parentElement) {
        if (cs(n).position === 'fixed') break;
        cut(n.parentElement);
      }
      return right - left < 2 || bottom - top < 2 ? null : { left, top, right, bottom, width: right - left, height: bottom - top };
    };

    const all = [...document.body.querySelectorAll('*')].filter(el => !SKIP.has(el.localName) && !el.ownerSVGElement && !el.closest('[data-uxa]') && !(o.ignore && el.closest(o.ignore)) && visible(el));
    const vis = new Set(all);
    const vw = document.documentElement.clientWidth, vh = innerHeight, se = document.scrollingElement;
    const isCtrl = el => el.matches(CTRL);
    const controls = all.filter(el => isCtrl(el) && !el.disabled && cs(el).pointerEvents !== 'none');

    const range = document.createRange(), texts = new Map();
    for (const el of all) {
      if (el.localName === 'textarea' || el.localName === 'select') continue;
      let u = null;
      for (const n of el.childNodes) {
        if (n.nodeType !== 3 || !n.textContent.trim()) continue;
        range.selectNodeContents(n);
        for (const r of range.getClientRects()) {
          if (!r.width || !r.height) continue;
          u = u ? { left: Math.min(u.left, r.left), top: Math.min(u.top, r.top), right: Math.max(u.right, r.right), bottom: Math.max(u.bottom, r.bottom) } : { left: r.left, top: r.top, right: r.right, bottom: r.bottom };
        }
      }
      if (u) texts.set(el, u);
    }

    const mv = document.querySelector('meta[name=viewport]');
    if (!mv || !/width\s*=\s*device-width/.test(mv.content)) issues.push({ type: 'no-viewport-meta', severity: 'error', selector: 'head', label: '<meta name="viewport">', detail: mv ? `content="${mv.content}"` : 'тег отсутствует' });

    const hscroll = se.scrollWidth - vw;
    if (hscroll > 1) issues.push({ type: 'page-hscroll', severity: 'error', selector: 'html', label: '<html>', detail: `страница шире экрана на ${hscroll}px` });
    const over = r => Math.max(r.right - vw, -r.left);
    for (const el of all) {
      const r = br(el);
      if (over(r) <= 1) continue;
      if ((r.left >= vw && hscroll <= 1) || r.right <= 0) continue;
      const p = el.parentElement;
      if (p && p !== document.body && vis.has(p) && over(br(p)) > 1) continue;
      const c = clip(el, r);
      if (!c || over(c) <= 1) continue;
      let inner = el;
      for (;;) {
        const k = [...inner.children].find(k => vis.has(k) && br(k).right >= br(inner).right - 1 && br(k).right > vw + 1);
        if (!k) break;
        inner = k;
      }
      const right = r.right - vw > 1;
      add('offscreen', right && hscroll > 1 ? 'error' : 'warn', el, `вылезает на ${Math.round(over(r))}px ${right ? 'справа' : 'слева'}${inner !== el ? `; самый глубокий виновник: ${label(inner)} \`${sel(inner)}\`` : ''}`);
    }

    for (const el of all) {
      if (el.matches('input, textarea, select') || el.clientWidth <= 1 || el.clientHeight <= 1) continue;
      const s = cs(el);
      const cx = /hidden|clip/.test(s.overflowX) ? el.scrollWidth - el.clientWidth : 0;
      const cy = /hidden|clip/.test(s.overflowY) ? el.scrollHeight - el.clientHeight : 0;
      if (cx <= 2 && cy <= 3) continue;
      const soft = s.textOverflow === 'ellipsis' || (s.webkitLineClamp && s.webkitLineClamp !== 'none');
      const own = texts.has(el), r = br(el);
      const lost = own ? null : [...el.querySelectorAll('*')].find(d => vis.has(d) && (texts.has(d) || d.matches('img, video, button, input, a[href]')) && ((cx > 2 && br(d).right > r.right + 2) || (cy > 3 && br(d).bottom > r.bottom + 2)));
      if (!own && !lost) continue;
      add('clipped', soft ? 'info' : own ? 'error' : 'warn', el, `скрыто ${cx > 2 ? cx + 'px по горизонтали' : cy + 'px по вертикали'}${soft ? ' — многоточие/line-clamp, возможно намеренно' : ''}${lost ? `; не помещается ${label(lost)} (карусель/декор или потерянный контент)` : ''}`);
    }

    const boxed = el => {
      const s = cs(el);
      return isCtrl(el) || s.backgroundColor !== 'rgba(0, 0, 0, 0)' || s.backgroundImage !== 'none' || parseFloat(s.borderTopWidth) + parseFloat(s.borderRightWidth) + parseFloat(s.borderBottomWidth) + parseFloat(s.borderLeftWidth) > 0;
    };
    const spilled = new Set();
    for (const [el, t] of texts) {
      const c = clip(el, t, br, true);
      if (!c) continue;
      let b = el, d = 0;
      while (b !== document.body && d < 4 && !boxed(b)) {
        if (/absolute|fixed/.test(cs(b).position)) { b = document.body; break; }
        b = b.parentElement; d++;
      }
      if (b === document.body || !boxed(b) || spilled.has(b)) continue;
      const r = br(b);
      const dx = Math.max(c.right - r.right, r.left - c.left), dy = Math.max(c.bottom - r.bottom, r.top - c.top);
      if (dx <= 2 && dy <= 4) continue;
      spilled.add(b);
      add('text-spill', isCtrl(b) ? 'error' : 'warn', b, `текст вылезает за блок на ${Math.round(Math.max(dx, dy))}px ${dx > 2 ? 'по горизонтали' : 'по вертикали'}`);
    }

    const items = [];
    for (const [el, t] of texts) {
      if (pinned(el)) continue;
      const c = clip(el, t, br, true);
      if (c) items.push({ el, c, text: true });
    }
    for (const el of all) {
      if (!el.matches('button, a[href], [role=button]') || pinned(el) || !(el.innerText.trim() || el.querySelector('img, svg'))) continue;
      const c = clip(el, br(el));
      if (c) items.push({ el, c, text: false });
    }
    items.sort((x, y) => x.c.top - y.c.top);
    const overlapped = new Set();
    for (let i = 0; i < items.length && overlapped.size < 40; i++) for (let j = i + 1; j < items.length && items[j].c.top < items[i].c.bottom; j++) {
      const A = items[i], B = items[j];
      if ((!A.text && !B.text) || overlapped.has(A.el) || A.el.contains(B.el) || B.el.contains(A.el)) continue;
      const w = Math.min(A.c.right, B.c.right) - Math.max(A.c.left, B.c.left), h = Math.min(A.c.bottom, B.c.bottom) - Math.max(A.c.top, B.c.top);
      if (w < 4 || h < 4) continue;
      const pct = (w * h) / Math.min(A.c.width * A.c.height, B.c.width * B.c.height);
      if (pct < 0.25) continue;
      overlapped.add(A.el);
      const left = Math.min(A.c.left, B.c.left), top = Math.min(A.c.top, B.c.top);
      add('overlap', 'error', A.el, `накладывается на ${label(B.el)} \`${sel(B.el)}\` (${Math.round(pct * 100)}% площади меньшего)`, { left, top, width: Math.max(A.c.right, B.c.right) - left, height: Math.max(A.c.bottom, B.c.bottom) - top });
    }

    if (o.touch) for (const el of controls) {
      if (el.parentElement.closest(CTRL) || !clip(el, br(el))) continue;
      if (el.localName === 'a' && cs(el).display === 'inline' && [...el.parentElement.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())) continue;
      let { width: w, height: h } = br(el);
      for (const l of el.labels || []) if (vis.has(l)) { w = Math.max(w, br(l).width); h = Math.max(h, br(l).height); }
      const m = Math.min(w, h);
      if (m < o.tapGood) add('tap-small', m < o.tapMin ? 'error' : 'warn', el, `область нажатия ${Math.round(w)}×${Math.round(h)}px (минимум ${o.tapMin}, рекомендуется ${o.tapGood})`);
    }

    const imgs = all.filter(el => el.localName === 'img' && !(el.getAttribute('width') && el.getAttribute('height')) && cs(el).aspectRatio === 'auto' && !/absolute|fixed/.test(cs(el).position) && !(el.currentSrc || el.src || '').startsWith('data:') && br(el).height > 1);
    const probes = imgs.map(img => {
      const p = img.cloneNode(false);
      for (const k of ['src', 'srcset', 'sizes', 'id', 'loading']) p.removeAttribute(k);
      p.alt = ''; p.dataset.uxa = '1'; p.style.visibility = 'hidden';
      img.after(p);
      return p;
    });
    imgs.forEach((img, k) => {
      const r = br(img), p = probes[k].getBoundingClientRect();
      if (Math.abs(r.height - p.height) > 2 || Math.abs(r.width - p.width) > 2) add('img-unsized', 'warn', img, `до загрузки занимает ${Math.round(p.width)}×${Math.round(p.height)}px, после — ${Math.round(r.width)}×${Math.round(r.height)}px`);
    });
    probes.forEach(p => p.remove());

    if (o.mobile) for (const el of all) if (el.matches(FIELD) && parseFloat(cs(el).fontSize) < 16) add('input-zoom', 'warn', el, `font-size ${cs(el).fontSize} — iOS Safari зумит страницу при фокусе`);

    if (o.touch) {
      const bars = all.filter(el => cs(el).position === 'fixed' && br(el).width >= vw * 0.8 && br(el).height < vh * 0.9 && br(el).bottom > 0 && br(el).top < vh);
      const top = bars.filter(el => !bars.some(b => b !== el && b.contains(el)));
      const sum = top.reduce((s, el) => s + Math.min(br(el).bottom, vh) - Math.max(br(el).top, 0), 0);
      if (sum / vh > 0.3) add('fixed-large', 'warn', top[0], `закреплённые панели занимают ${Math.round((sum / vh) * 100)}% высоты экрана: ${top.map(label).join(', ')}`);
    }

    for (const el of controls) {
      const r0 = br(el);
      if (!clip(el, r0)) continue;
      if (!pinned(el)) instant(r0.top + r0.height / 2 - vh / 2);
      const c = clip(el, live(el), live);
      if (!c || c.bottom <= 0 || c.top >= vh || c.right <= 0 || c.left >= vw) continue;
      const ix = Math.min(4, c.width / 4), iy = Math.min(4, c.height / 4);
      const pts = [[(c.left + c.right) / 2, (c.top + c.bottom) / 2], [c.left + ix, c.top + iy], [c.right - ix, c.top + iy], [c.left + ix, c.bottom - iy], [c.right - ix, c.bottom - iy]];
      const bad = pts.map(([x, y]) => {
        if (x < 0 || x >= vw || y < 0 || y >= vh) return null;
        const h = document.elementFromPoint(x, y);
        return h && h !== el && !el.contains(h) && !h.contains(el) && !h.closest('[data-uxa]') && ![...(el.labels || [])].some(l => l.contains(h)) ? h : null;
      });
      const n = bad.filter(Boolean).length;
      if (!bad[0] && n < 3) continue;
      const by = bad[0] || bad.find(Boolean);
      add('covered', bad[0] ? 'error' : 'warn', el, `перекрыт ${label(by)} \`${sel(by)}\`${pinned(by) ? ' (закреплённый элемент)' : ''}: ${n} из 5 точек`, live(el));
    }
    instant(0);
    return issues;
  };

  const mark = list => {
    const se = document.scrollingElement, wrap = document.createElement('div');
    wrap.dataset.uxa = '1';
    wrap.style.cssText = `position:absolute;left:0;top:0;width:${se.scrollWidth}px;height:${se.scrollHeight}px;overflow:hidden;pointer-events:none;z-index:2147483647`;
    for (const i of list) {
      const c = COLORS[i.severity], b = document.createElement('div');
      b.style.cssText = `position:absolute;left:${i.rect.x}px;top:${i.rect.y}px;width:${i.rect.w}px;height:${i.rect.h}px;outline:2px solid ${c};outline-offset:-1px;background:${c}22`;
      b.innerHTML = `<span style="position:absolute;left:0;top:0;background:${c};color:#fff;font:bold 10px/14px monospace;padding:0 3px">${i.n}</span>`;
      wrap.append(b);
    }
    document.body.append(wrap);
  };

  try {
    new PerformanceObserver(list => {
      for (const e of list.getEntries()) {
        const sources = [];
        for (const s of e.sources || []) {
          const n = s.node && (s.node.nodeType === 1 ? s.node : s.node.parentElement);
          if (!n || n.closest('[data-uxa]')) continue;
          sources.push({ ...ref(n), from: rr(s.previousRect), to: rr(s.currentRect) });
        }
        shifts.push({ t: Math.round(e.startTime), value: e.value, input: e.hadRecentInput, sources });
      }
    }).observe({ type: 'layout-shift', buffered: true });
  } catch {}

  let lastH = 0, snap = new Map();
  setInterval(() => {
    const se = document.scrollingElement;
    if (!se || !document.body) return;
    const cur = new Map(), q = [[document.body, 0]];
    for (let i = 0; i < q.length && i < 1500; i++) {
      const [el, d] = q[i];
      cur.set(el, { h: el.offsetHeight || 0, d });
      if (d < 8) for (const c of el.children) q.push([c, d + 1]);
    }
    const h = se.scrollHeight;
    if (lastH && h !== lastH) {
      const delta = h - lastH;
      let best = null;
      const consider = (el, dh, d, kind) => { if (Math.sign(dh) === Math.sign(delta) && Math.abs(dh) >= Math.abs(delta) * 0.5 && (!best || d > best.d)) best = { el, d, kind }; };
      for (const [el, v] of cur) { const p = snap.get(el); consider(el, v.h - (p ? p.h : 0), v.d, p ? 'изменил высоту' : 'вставлен'); }
      if (delta < 0) for (const [el, v] of snap) if (!cur.has(el)) consider(el, -v.h, v.d, 'удалён');
      const top = best && best.el.isConnected ? best.el.getBoundingClientRect().top : null;
      heights.push({ t: Math.round(performance.now()), from: lastH, to: h, cause: best ? { ...ref(best.el), kind: best.kind } : null, below: top !== null && top >= innerHeight });
    }
    lastH = h; snap = cur;
  }, 100);

  const clickables = o => {
    const out = [], seen = new Set();
    for (const el of document.querySelectorAll(CLICKABLE)) {
      if (out.length >= o.max) break;
      if (el.disabled || el.getAttribute('aria-disabled') === 'true' || !visible(el) || (o.ignore && el.closest(o.ignore))) continue;
      const lb = label(el), text = `${lb} ${el.getAttribute('aria-label') || ''} ${el.id} ${el.getAttribute('name') || ''}`;
      if (o.safe && ((el.form && el.type === 'submit') || DANGER.test(text))) continue;
      if (seen.has(lb)) continue;
      seen.add(lb);
      out.push({ selector: sel(el), label: lb, expander: el.matches('summary, [aria-expanded], [aria-haspopup], [role=tab]') });
    }
    return out;
  };

  let tr = null;
  const snapEl = el => {
    const r = el.getBoundingClientRect();
    return { x: Math.round(r.left + scrollX), y: Math.round(r.top + scrollY), w: el.offsetWidth ?? Math.round(r.width), h: el.offsetHeight ?? Math.round(r.height), tf: getComputedStyle(el).transform !== 'none', hidden: !r.width && !r.height };
  };
  const locked = () => [document.documentElement, document.body].some(e => /hidden|clip/.test(getComputedStyle(e).overflowY));
  const track = (selector, ms) => {
    let el = document.querySelector(selector);
    if (!el) return 0;
    const t0 = performance.now();
    tr = { base: snapEl(el), samples: [], remount: null, docH0: document.scrollingElement.scrollHeight, lock0: locked(), sy: scrollY };
    const id = setInterval(() => {
      const t = Math.round(performance.now() - t0);
      if (t > ms) return clearInterval(id);
      if (!el || !el.isConnected) {
        el = document.querySelector(selector);
        tr.remount ??= { t, kind: 'removed' };
        if (el) tr.remount.kind = 'replaced';
        if (!el) return;
      }
      tr.samples.push({ t, ...snapEl(el) });
    }, 50);
    return t0;
  };
  const tracked = since => tr && { ...tr, since, docH1: document.scrollingElement.scrollHeight, lock1: locked(), gutter: getComputedStyle(document.documentElement).scrollbarGutter, shifts: shifts.filter(s => s.t >= since) };
  const collect = () => ({ fcp: performance.getEntriesByName('first-contentful-paint')[0]?.startTime || 0, shifts, heights });

  window.__uxa = { audit, mark, clickables, track, tracked, collect };
})();
```

## scripts/audit.mjs

```js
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
```

## Пример запуска

```bash
node scripts/audit.mjs http://localhost:3000/checkout \
  --click "form button[type=submit]" \
  --ignore ".cookie-banner" --ignore "[data-carousel]"
```

