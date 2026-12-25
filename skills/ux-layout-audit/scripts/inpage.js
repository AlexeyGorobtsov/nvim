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
