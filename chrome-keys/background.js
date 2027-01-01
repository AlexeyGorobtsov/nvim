// Кнопка расширения: переключает клавиши на текущем сайте (сам переключатель — в site.js).
chrome.action.onClicked.addListener((tab) => {
  // на страницах chrome:// и во вкладках, открытых до установки, отвечать некому
  chrome.tabs.sendMessage(tab.id, "toggle").catch(() => {});
});

chrome.runtime.onMessage.addListener((message, sender) => {
  // вкладку могли уже закрыть
  chrome.action.setBadgeText({ tabId: sender.tab.id, text: message.off ? "off" : "" }).catch(() => {});
});
