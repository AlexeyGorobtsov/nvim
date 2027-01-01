// Клавиши внутри страницы. Файл общий: расширение Chrome и окно SideSearch (side-search/).
// После правки: для окна запустить install.sh, в Chrome обновить расширение на chrome://extensions.
//   j k — прокрутка, d u — полстраницы, gg G — начало и конец, H L — назад и вперёд
//   f — буквы возле ссылок, i — в поле ввода, Esc — из поля или отмена букв
// Клавиши берутся по месту на клавиатуре (event.code), поэтому работают и в русской раскладке.
(() => {
  const STEP = 60; // пикселей на одно нажатие j / k
  const LETTERS = "FJDKSLAGHRUEIWOTYQPCMVNBZX"; // буквы для ссылок, удобные — первыми
  const CLICKABLE = [
    "a[href]", "button", "input", "textarea", "select", "summary", "[onclick]", "[contenteditable]",
    ...["button", "link", "tab", "menuitem", "checkbox", "radio", "switch", "option"].map((r) => `[role=${r}]`),
  ].join(",");
  const NOT_TEXT = ["button", "submit", "reset", "checkbox", "radio", "range", "color", "file", "image", "hidden"];

  let hints = null; // { box, items: [{ el, label, mark }], typed }
  let lastG = 0; // когда нажали первую g из gg
  let allowFocus = 0; // до какого времени странице можно поставить курсор в поле

  const isField = (el) =>
    el instanceof HTMLElement &&
    (el.isContentEditable || el.editContext || el.matches("textarea, select") || (el.matches("input") && !NOT_TEXT.includes(el.type)));

  // Видимая часть элемента на экране или null.
  function visibleRect(el) {
    for (const r of el.getClientRects()) {
      const left = Math.max(r.left, 0), top = Math.max(r.top, 0);
      const right = Math.min(r.right, innerWidth), bottom = Math.min(r.bottom, innerHeight);
      if (right - left < 4 || bottom - top < 4) continue;
      // элемент может быть закрыт другим, например шапкой страницы
      const hit = document.elementFromPoint((left + right) / 2, (top + bottom) / 2);
      if (hit && (el.contains(hit) || hit.contains(el))) return { left, top, width: right - left, height: bottom - top };
    }
    return null;
  }

  // ── прокрутка ─────────────────────────────────────────────

  // Ответ может прокручиваться внутри блока, а не вместе со страницей. Мелкие блоки (код) пропускаем.
  function scroller() {
    let el = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
    for (; el && el !== document.body && el !== document.documentElement; el = el.parentElement) {
      if (el.scrollHeight > el.clientHeight + 1 && el.clientHeight > innerHeight / 2 &&
          /auto|scroll|overlay/.test(getComputedStyle(el).overflowY)) return el;
    }
    return document.scrollingElement || document.documentElement;
  }

  const scrollBy = (top) => scroller().scrollBy({ top, behavior: "instant" });
  const scrollTo = (top) => scroller().scrollTo({ top, behavior: "instant" });

  // ── поле ввода ────────────────────────────────────────────

  function enterField(el) {
    allowFocus = Date.now() + 1000;
    el.focus();
    if (el.isContentEditable) {
      getSelection().selectAllChildren(el);
      getSelection().collapseToEnd();
    } else if (el.setSelectionRange) {
      try { el.setSelectionRange(el.value.length, el.value.length); } catch { /* у email и number курсор не ставится */ }
    }
  }

  // Самое большое видимое поле; если на экране полей нет — первое на странице.
  function findField() {
    const fields = [...document.querySelectorAll("input, textarea, [contenteditable]")]
      .filter((el) => isField(el) && !el.disabled && !el.readOnly && el.getClientRects().length);
    const area = (el) => { const r = visibleRect(el); return r ? r.width * r.height : 0; };
    return fields.map((el) => [area(el), el]).sort((a, b) => b[0] - a[0])[0]?.[1];
  }

  // ── буквы возле ссылок ────────────────────────────────────

  function showHints() {
    const found = [];
    for (const el of document.querySelectorAll(CLICKABLE)) {
      if (el.disabled || (el.hasAttribute("contenteditable") && !el.isContentEditable)) continue;
      const rect = visibleRect(el);
      // кнопка внутри ссылки на том же месте — это одна и та же цель
      const same = rect && found.some((f) => f.el.contains(el) &&
        Math.abs(f.rect.left - rect.left) < 4 && Math.abs(f.rect.top - rect.top) < 4);
      if (rect && !same) found.push({ el, rect });
    }
    if (!found.length) return;

    const long = found.length > LETTERS.length; // одной буквы на всех не хватает
    const box = document.createElement("div");
    box.style.cssText = "position:fixed;left:0;top:0;width:0;height:0;z-index:2147483647;pointer-events:none";
    const items = found.slice(0, LETTERS.length ** 2).map(({ el, rect }, i) => {
      // первая буква меняется чаще: соседние ссылки легче различить
      const label = long ? LETTERS[i % LETTERS.length] + LETTERS[Math.floor(i / LETTERS.length)] : LETTERS[i];
      const mark = document.createElement("span");
      mark.textContent = label;
      mark.style.cssText =
        `position:fixed;left:${rect.left}px;top:${rect.top}px;padding:1px 4px;border-radius:3px;` +
        "background:#ffd83d;color:#222;border:1px solid #b8960c;font:bold 12px/14px Menlo,monospace";
      box.append(mark);
      return { el, label, mark };
    });
    document.documentElement.append(box);
    hints = { box, items, typed: "" };
  }

  function hideHints() {
    hints?.box.remove();
    hints = null;
  }

  function activate(el) {
    if (isField(el)) return enterField(el);
    allowFocus = Date.now() + 1000; // кнопка может открыть поле ввода
    for (const type of ["pointerdown", "mousedown", "pointerup", "mouseup"]) {
      const Event = type.startsWith("pointer") ? PointerEvent : MouseEvent;
      el.dispatchEvent(new Event(type, { bubbles: true, cancelable: true, composed: true }));
    }
    el.click();
  }

  function typeHint(code) {
    if (code === "Escape") return hideHints();
    const letter = code.match(/^Key([A-Z])$/)?.[1];
    if (!letter) return;
    const typed = hints.typed + letter;
    const left = hints.items.filter((h) => h.label.startsWith(typed));
    if (!left.length) return hideHints();
    if (left[0].label === typed) {
      hideHints();
      return activate(left[0].el);
    }
    hints.typed = typed;
    for (const h of hints.items) h.mark.style.display = left.includes(h) ? "" : "none";
  }

  // ── разбор нажатий ────────────────────────────────────────

  // true — клавиша наша, странице её не отдаём
  function handle(event) {
    const { code, shiftKey } = event;
    if (hints) {
      if (!/^(Shift|CapsLock)/.test(code)) typeHint(code);
      return true;
    }
    const target = event.composedPath()[0];
    if (isField(target)) {
      if (code !== "Escape") return false;
      target.blur();
      return true;
    }
    if (code === "Tab") allowFocus = Date.now() + 1000;

    const secondG = code === "KeyG" && !shiftKey && Date.now() - lastG < 1000;
    lastG = 0;
    const half = innerHeight / 2;
    switch ((shiftKey ? "Shift+" : "") + code) {
      case "KeyJ": scrollBy(STEP); return true;
      case "KeyK": scrollBy(-STEP); return true;
      case "KeyD": scrollBy(half); return true;
      case "KeyU": scrollBy(-half); return true;
      case "KeyG": if (secondG) scrollTo(0); else lastG = Date.now(); return true;
      case "Shift+KeyG": scrollTo(scroller().scrollHeight); return true;
      case "Shift+KeyH": history.back(); return true;
      case "Shift+KeyL": history.forward(); return true;
      case "KeyF": showHints(); return true;
      case "KeyI": { const field = findField(); if (field) enterField(field); return true; }
    }
    return false;
  }

  addEventListener("keydown", (event) => {
    if (globalThis.keysOff) return; // сайт выключен в расширении Chrome
    const modified = event.metaKey || event.ctrlKey || event.altKey || event.isComposing;
    if (modified || !handle(event)) {
      allowFocus = Date.now() + 1000; // сочетание самого сайта, например / или Cmd+K, может открыть поиск
      return;
    }
    event.preventDefault();
    event.stopImmediatePropagation();
  }, true);

  // Страница при загрузке сама ставит курсор в поле, и j / k печатались бы в нём. Снимаем,
  // если поле выбрал не пользователь.
  addEventListener("pointerdown", () => { allowFocus = Date.now() + 1000; hideHints(); }, true);
  addEventListener("focusin", (event) => {
    if (globalThis.keysOff) return;
    const target = event.composedPath()[0];
    if (isField(target) && Date.now() > allowFocus && !isField(event.relatedTarget)) target.blur();
  }, true);

  addEventListener("scroll", hideHints, true); // буквы остались бы на старых местах
  addEventListener("resize", hideHints);
  addEventListener("pagehide", hideHints);
})();
