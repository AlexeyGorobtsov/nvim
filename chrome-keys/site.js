// Выключатель для отдельных сайтов. keys.js ничего не делает, пока keysOff = true.
// Список выключенных сайтов хранится в самом расширении: { off: ["www.youtube.com", …] }
globalThis.keysOff = true; // пока список не прочитан

(() => {
  const host = location.hostname;
  const read = async () => (await chrome.storage.local.get({ off: [] })).off;

  async function refresh() {
    globalThis.keysOff = (await read()).includes(host);
    chrome.runtime.sendMessage({ off: globalThis.keysOff }); // значок расширения
  }

  // кнопка расширения или Option+Shift+K
  chrome.runtime.onMessage.addListener(async (message) => {
    if (message !== "toggle") return;
    const off = await read();
    chrome.storage.local.set({ off: off.includes(host) ? off.filter((h) => h !== host) : [...off, host] });
  });

  chrome.storage.onChanged.addListener(refresh); // и в остальных вкладках этого сайта
  refresh();
})();
