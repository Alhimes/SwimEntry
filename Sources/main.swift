import AppKit
import WebKit
import PDFKit

struct Workspace: Codable {
    let source: Data
    let filename: String
    let meet: Int
    let club: Int
}

final class SwimEntryApp: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private var window: NSWindow!
    private var web: WKWebView!
    private var loaded = false
    private var document: LenexDocument?
    private var filename = ""
    private var pendingOpen: URL?
    private var busy = false
    private var startupMessage = ""
    private var hasChanges = false
    private var preview: URL { Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")! }

    #if UI_TESTING
    private var testMode: Bool { testURL != nil }
    private var testURL: URL? {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--ui-test"), arguments.count > index + 1 {
            return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        }
        guard let config = Bundle.main.url(forResource: "TestWorkspace", withExtension: "path"),
              let path = try? String(contentsOf: config, encoding: .utf8), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        restore()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "swimEntry")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 730),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "SwimEntry"
        window.appearance = NSAppearance(named: .aqua)
        window.contentMinSize = NSSize(width: 520, height: 390)
        window.contentView = web
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        web.loadFileURL(preview, allowingReadAccessTo: preview.deletingLastPathComponent())
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard hasChanges else { return .terminateNow }
        return confirmLostChanges() ? .terminateNow : .terminateCancel
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !hasChanges || confirmLostChanges()
    }

    func application(_ sender: NSApplication, openFile path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard loaded else { pendingOpen = url; return true }
        return importFile(url)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url == preview ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        if let source = pendingOpen {
            pendingOpen = nil
            _ = importFile(source)
        } else {
            publish(message: startupMessage, error: !startupMessage.isEmpty)
        }
        #if UI_TESTING
        if testMode, let dir = testURL {
            do {
                let script = try String(contentsOf: dir.appendingPathComponent("ui-test.js"), encoding: .utf8)
                web.evaluateJavaScript("void " + script) { _, error in
                    if let error = error { self.finishTest(error.localizedDescription) }
                }
            } catch {
                finishTest(error.localizedDescription)
            }
        }
        #endif
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.loadFileURL(preview, allowingReadAccessTo: preview.deletingLastPathComponent())
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any], let action = body["action"] as? String,
              let id = body["id"] as? Int else { return }
        let fields = body["fields"] as? Fields ?? [:]
        do {
            switch action {
            case "open":
                openFile()
                respond(id)
            case "demo":
                openDemo()
                respond(id)
            case "export":
                export(body["format"] as? String ?? "")
                respond(id)
            case "about":
                showAbout()
                respond(id)
            #if UI_TESTING
            case "testResize" where testMode:
                let width = body["width"] as? CGFloat ?? 800
                let height = body["height"] as? CGFloat ?? 600
                window.setContentSize(NSSize(width: width, height: height))
                respond(id)
            case "testFinish" where testMode:
                finishTest(body["message"] as? String ?? "Нет результата UI-теста.")
            #endif
            default:
                guard let document = document else { throw EntryError("Сначала откройте приглашение.") }
                switch action {
                case "selectMeet":
                    try document.select(meet: body["index"] as? Int ?? -1)
                case "selectClub":
                    try document.select(club: body["index"] as? Int ?? -1)
                case "saveClub":
                    try document.saveClub(fields, contact: body["contact"] as? Fields ?? [:], isNew: body["isNew"] as? Bool ?? false)
                case "saveAthlete":
                    try document.saveAthlete(fields)
                case "removeAthlete":
                    try document.removeAthlete(fields["id", default: ""])
                case "saveEntry":
                    try document.setEntry(athlete: fields["athlete", default: ""], event: fields["event", default: ""],
                                          time: fields["time", default: ""], course: fields["course", default: ""],
                                          group: fields["group", default: ""])
                case "removeEntry":
                    try document.removeEntry(athlete: fields["athlete", default: ""], event: fields["event", default: ""])
                case "saveRelay":
                    try document.saveRelay(RelayRequest(id: fields["id", default: ""], event: fields["event", default: ""],
                        name: fields["name", default: ""], number: fields["number", default: ""],
                        time: fields["time", default: ""], course: fields["course", default: ""],
                        group: fields["group", default: ""], swimmers: body["swimmers"] as? [String] ?? []))
                case "removeRelay":
                    try document.removeRelay(fields["id", default: ""])
                default:
                    throw EntryError("Команда не поддерживается.")
                }
                hasChanges = true
                let status = persist()
                respond(id, with: ["snapshot": document.snapshot(filename: filename), "message": status, "warning": hasChanges])
            }
        } catch {
            respond(id, with: ["error": error.localizedDescription])
        }
    }

    private func evaluate(_ method: String, _ result: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: result),
              let source = String(data: json, encoding: .utf8) else { return }
        let safeSource = source.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                               .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        web.evaluateJavaScript("window.SwimEntry.\(method)(\(safeSource));", completionHandler: nil)
    }

    private func respond(_ id: Int, with body: [String: Any] = [:]) {
        var result = body
        result["id"] = id
        evaluate("receive", result)
    }

    private func publish(message: String = "", error: Bool = false) {
        let state: Any = document.map { $0.snapshot(filename: filename) as Any } ?? NSNull()
        evaluate("update", ["snapshot": state, "message": message, "error": error])
    }

    private func notice(_ message: String, error: Bool = false) {
        evaluate("notice", ["message": message, "error": error])
    }

    private func workspaceURL() throws -> URL {
        #if UI_TESTING
        if let dir = testURL { return dir.appendingPathComponent("workspace.plist") }
        #endif
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return base.appendingPathComponent("SwimEntry", isDirectory: true).appendingPathComponent("workspace.plist")
    }

    private func persist() -> String {
        guard let document = document else { return "" }
        do {
            let file = try workspaceURL()
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            let state = Workspace(source: document.draft(), filename: filename, meet: document.meetIndex, club: document.clubIndex)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(state).write(to: file, options: .atomic)
            hasChanges = false
            return "Черновик сохранён на Mac"
        } catch {
            return "Не удалось записать черновик. Сохраните заявку в файл перед закрытием."
        }
    }

    private func restore() {
        do {
            let url = try workspaceURL()
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let workspace = try PropertyListDecoder().decode(Workspace.self, from: Data(contentsOf: url))
            let restored = try LenexDocument(file: workspace.source)
            try restored.select(meet: workspace.meet)
            try? restored.select(club: workspace.club)
            document = restored
            filename = workspace.filename
        } catch {
            startupMessage = "Не удалось восстановить черновик. Откройте сохранённую заявку или приглашение."
        }
    }

    @objc private func openFile() {
        guard !busy else { return }
        #if UI_TESTING
        if let dir = testURL {
            _ = importFile(dir.appendingPathComponent("invitation.alias.lxf"))
            return
        }
        #endif
        let panel = NSOpenPanel()
        panel.title = "Открыть приглашение или заявку LENEX"
        panel.allowedFileTypes = ["lxf", "lef", "xml", "zip"]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        busy = true
        panel.beginSheetModal(for: window) { response in
            self.busy = false
            if response == .OK, let url = panel.url { _ = self.importFile(url) }
        }
    }

    @objc private func openDemo() {
        guard !busy, let source = Bundle.main.url(forResource: "Demo", withExtension: "lef") else { return }
        _ = importFile(source, label: "Учебное приглашение.lef")
    }

    @discardableResult
    private func importFile(_ url: URL, label: String? = nil) -> Bool {
        do {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, let size = info.fileSize, size <= LenexArchive.maxFile else {
                throw EntryError("Выберите обычный файл LENEX объёмом до 32 МБ.")
            }
            let next = try LenexDocument(file: Data(contentsOf: url))
            if document != nil && !confirmReplace() { return false }
            document = next
            filename = label ?? url.lastPathComponent
            hasChanges = true
            let status = persist()
            publish(message: hasChanges ? status : "Файл открыт · " + filename, error: hasChanges)
            return true
        } catch {
            notice(error.localizedDescription, error: true)
            return false
        }
    }

    private func confirmReplace() -> Bool {
        #if UI_TESTING
        if testMode { return true }
        #endif
        let alert = NSAlert()
        alert.messageText = "Открыть другой файл?"
        alert.informativeText = "Он заменит текущий черновик. Если нужно продолжить работу с текущей заявкой позже, сначала сохраните её в LXF или LEF."
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Открыть файл")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func confirmLostChanges() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Закрыть без сохранения черновика?"
        alert.informativeText = "Последние изменения не удалось записать на диск."
        alert.addButton(withTitle: "Продолжить работу")
        alert.addButton(withTitle: "Закрыть")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc private func exportLXF() { export("lxf") }
    @objc private func exportLEF() { export("lef") }
    @objc private func exportPDF() { export("pdf") }
    @objc private func printProtocol() { export("print") }

    private func export(_ format: String) {
        guard !busy else { return }
        guard let document = document else { notice("Сначала откройте приглашение.", error: true); return }
        do {
            let data: Data
            switch format {
            case "lxf": data = try LenexArchive.lxf(document.exportXML())
            case "lef": data = try document.exportXML()
            case "csv": data = try document.csv()
            case "pdf", "print":
                _ = try document.exportXML()
                data = try EntryReport.pdf(document.snapshot(filename: filename))
            default: throw EntryError("Формат экспорта не поддерживается.")
            }
            #if UI_TESTING
            if let dir = testURL {
                let url = dir.appendingPathComponent("reply." + (format == "print" ? "print.pdf" : format))
                try data.write(to: url, options: .atomic)
                notice("Файл сохранён · " + url.lastPathComponent)
                return
            }
            #endif
            if format == "print" {
                let info = NSPrintInfo.shared.copy() as! NSPrintInfo
                guard let pdf = PDFDocument(data: data),
                      let operation = pdf.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: false)
                else { throw EntryError("Не удалось открыть окно печати.") }
                operation.showsPrintPanel = true
                operation.run()
                return
            }

            let panel = NSSavePanel()
            let snapshot = document.snapshot(filename: filename)
            let club = snapshot["club"] as? [String: Any]
            let name = ((club?["name"] as? String) ?? "Заявка")
                .components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
            panel.allowedFileTypes = [format]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = String(name.prefix(85)) + " — заявка." + format
            panel.title = "Сохранить " + format.uppercased()
            busy = true
            panel.beginSheetModal(for: window) { response in
                self.busy = false
                guard response == .OK, let url = panel.url else { return }
                do {
                    try data.write(to: url, options: .atomic)
                    self.notice("Файл сохранён · " + url.lastPathComponent)
                } catch {
                    self.notice("Не удалось сохранить файл. Выберите другую папку.", error: true)
                }
            }
        } catch {
            notice(error.localizedDescription, error: true)
        }
    }

    @objc private func showAbout() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1"
        let title = "SwimEntry \(version)"
        #if UI_TESTING
        if testMode { notice(title); return }
        #endif
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Редактор заявок по плаванию для Mac. Открывает LENEX 2.0 и 3.0. Файлы обрабатываются на этом компьютере."
        alert.addButton(withTitle: "Готово")
        alert.beginSheetModal(for: window, completionHandler: nil)
    }

    private func buildMenu() {
        let main = NSMenu()
        NSApp.mainMenu = main
        func addMenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            main.addItem(item)
            main.setSubmenu(menu, for: item)
            return menu
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", shift: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            if shift { item.keyEquivalentModifierMask = [.command, .shift] }
            item.target = self
            menu.addItem(item)
        }

        let app = addMenu("SwimEntry")
        add(app, "О SwimEntry", #selector(showAbout))
        app.addItem(.separator())
        app.addItem(withTitle: "Завершить SwimEntry", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = addMenu("Файл")
        add(file, "Открыть…", #selector(openFile), "o")
        add(file, "Открыть учебный пример", #selector(openDemo))
        file.addItem(.separator())
        add(file, "Сохранить заявку LXF…", #selector(exportLXF), "s")
        add(file, "Сохранить заявку LEF…", #selector(exportLEF), "s", shift: true)
        add(file, "Сохранить протокол PDF…", #selector(exportPDF))
        add(file, "Печать протокола…", #selector(printProtocol), "p")
        file.addItem(.separator())
        file.addItem(withTitle: "Закрыть", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = addMenu("Правка")
        edit.addItem(withTitle: "Отменить ввод", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Повторить ввод", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        for (title, selector, key) in [
            ("Вырезать", "cut:", "x"), ("Скопировать", "copy:", "c"),
            ("Вставить", "paste:", "v"), ("Выбрать всё", "selectAll:", "a")
        ] { edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key) }

        let window = addMenu("Окно")
        NSApp.windowsMenu = window
        window.addItem(withTitle: "Свернуть", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    }

    #if UI_TESTING
    private func finishTest(_ result: String) {
        if let dir = testURL { try? result.write(to: dir.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8) }
        exit(result.hasPrefix("PASS") ? 0 : 1)
    }
    #endif
}

let app = NSApplication.shared
let delegate = SwimEntryApp()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
