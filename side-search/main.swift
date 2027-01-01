// Маленькое окно-браузер поверх остальных окон, в том числе полноэкранных.
// Запуск: SideSearch "запрос" или SideSearch https://адрес
// Сборка и установка: ./install.sh
import AppKit
import Carbon.HIToolbox
import WebKit

let channel = Notification.Name("local.side-search.open")
let query = CommandLine.arguments.dropFirst().joined(separator: " ")

// Окно одно: если программа уже запущена, передаём ей запрос и выходим.
let lock = open(NSTemporaryDirectory() + "side-search.lock", O_CREAT | O_RDWR, 0o600)
if flock(lock, LOCK_EX | LOCK_NB) != 0 {
    DistributedNotificationCenter.default().postNotificationName(
        channel, object: query, userInfo: nil, deliverImmediately: true)
    exit(0)
}

// Адрес открываем как есть, всё остальное ищем в Google.
func target(_ text: String) -> URL? {
    if text.hasPrefix("http://") || text.hasPrefix("https://") { return URL(string: text) }
    var parts = URLComponents(string: "https://www.google.com/search")!
    parts.queryItems = [URLQueryItem(name: "q", value: text)]
    // "+" в адресе означает пробел, поэтому в запросах вроде "c++" его надо закодировать
    parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return parts.url
}

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }

    // Esc, который не обработала страница, иначе закрыл бы окно вместе с программой.
    override func cancelOperation(_ sender: Any?) {}

    // Меню у программы нет, поэтому сочетания с Command разбираем сами.
    // Коды клавиш не зависят от раскладки.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let web = contentView as? WKWebView
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.numericPad)
        // Масштаб: Cmd+плюс (с Shift или без), Cmd+минус, Cmd+0 — обычный размер.
        if let web, flags == .command || flags == [.command, .shift] {
            switch event.keyCode {
            case 24, 69: setZoom(web.pageZoom * 1.1); return true   // = и плюс на цифровом блоке
            case 27, 78: setZoom(web.pageZoom / 1.1); return true   // - и минус на цифровом блоке
            case 29, 82: setZoom(1); return true                    // 0
            default: break
            }
        }
        if flags == .command {
            switch event.keyCode {
            case 8: return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)       // C
            case 9: return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)      // V
            case 7: return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)        // X
            case 0: return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)  // A
            case 13: close(); return true                                                          // W
            case 15: web?.reload(); return true                                                    // R
            case 33: web?.goBack(); return true                                                    // [
            case 30: web?.goForward(); return true                                                 // ]
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    // Масштаб запоминается и применяется при следующем запуске.
    func setZoom(_ value: CGFloat) {
        guard let web = contentView as? WKWebView else { return }
        web.pageZoom = min(max(value, 0.5), 3)
        UserDefaults.standard.set(Double(web.pageZoom), forKey: "zoom")
    }
}

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKUIDelegate {
    var panel: Panel!
    var web: WKWebView!
    var titleWatch: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ note: Notification) {
        let screen = NSScreen.main!.visibleFrame
        let size = NSSize(width: 520, height: 700)
        panel = Panel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .floating                                              // поверх обычных окон
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary] // и поверх полноэкранных
        panel.hidesOnDeactivate = false
        panel.delegate = self
        // правый верхний угол, ниже строки вкладок Терминала
        panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - panel.frame.width - 16, y: screen.maxY - 52))
        panel.setFrameAutosaveName("panel")                                  // помнить место и размер

        let config = WKWebViewConfiguration()
        config.applicationNameForUserAgent = "Version/27.0 Safari/605.1.15" // сайты видят обычный Safari
        // клавиши внутри страницы (прокрутка, ссылки по буквам) — в ../chrome-keys/keys.js
        if let file = Bundle.main.url(forResource: "keys", withExtension: "js"),
           let source = try? String(contentsOf: file, encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(
                source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true,
                in: .world(name: "side-search"))) // отдельно от скриптов самой страницы
        } else {
            NSLog("SideSearch: нет keys.js, запустите install.sh")
        }
        web = WKWebView(frame: .zero, configuration: config)
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        panel.contentView = web
        let zoom = UserDefaults.standard.double(forKey: "zoom")
        if zoom > 0 { web.pageZoom = zoom }
        titleWatch = web.observe(\.title) { [weak self] web, _ in self?.panel.title = web.title ?? "" }

        DistributedNotificationCenter.default().addObserver(
            forName: channel, object: nil, queue: .main
        ) { [weak self] note in self?.show(note.object as? String ?? "") }
        show(query)
        registerKeys()
    }

    // Клавиши работают из любой программы, пока окно запущено (в том числе спрятанное):
    //   Option+Tab — перевести клавиатуру в окно и обратно, окно остаётся на экране;
    //   Option+Esc — спрятать или показать, Cmd+Esc — закрыть.
    // Другая клавиша: поменять kVK_… и optionKey/cmdKey в списке hotKeys
    // (ещё есть controlKey, shiftKey; складываются через |).
    func registerKeys() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            DispatchQueue.main.async { (NSApp.delegate as? App)?.keyPressed(number) }
            return noErr
        }, 1, &pressed, nil, nil)
        let hotKeys: [(number: UInt32, code: Int, modifiers: Int)] = [
            (1, kVK_Escape, optionKey), (2, kVK_Escape, cmdKey), (3, kVK_Tab, optionKey),
        ]
        for (number, code, modifiers) in hotKeys {
            var key: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(code), UInt32(modifiers), EventHotKeyID(signature: 0x53534348, id: number),
                GetApplicationEventTarget(), 0, &key)
            if status != noErr { NSLog("SideSearch: клавиша %d занята другой программой (%d)", number, status) }
        }
    }

    func keyPressed(_ number: UInt32) {
        switch number {
        case 2: NSApp.terminate(nil)
        case 3: if panel.isVisible && panel.isKeyWindow { releaseFocus() } else { focusPanel() }
        default: if panel.isVisible { panel.orderOut(nil) } else { focusPanel() }
        }
    }

    // Показать окно и отдать ему клавиатуру. Терминал при этом остаётся активной программой.
    func focusPanel() {
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(web)
    }

    // Вернуть клавиатуру Терминалу, не убирая окно: спрятанное окно её отдаёт, а показ без фокуса не забирает.
    func releaseFocus() {
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    func show(_ text: String) {
        if let url = target(text) { web.load(URLRequest(url: url)) }
        focusPanel()
    }

    func windowWillClose(_ note: Notification) { NSApp.terminate(nil) }

    // Ссылки «в новом окне» открываем в этом же окне.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        webView.load(action.request)
        return nil
    }
}

let delegate = App()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
