import AppKit

enum Alert: String, Decodable {
    case none = "N", yellow = "Y", partial = "P", red = "R"

    var display: (String, NSColor) {
        switch self {
        case .none: ("Тривог не зафіксовано", .systemGreen)
        case .yellow: ("Попередня загроза", .systemYellow)
        case .partial: ("Часткова повітряна тривога", .systemYellow)
        case .red: ("Повітряна тривога", .systemRed)
        }
    }
}

@MainActor
final class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let status = NSMenuItem()
    let region = NSMenuItem()
    var selected: NSMenuItem!
    var polling: Task<Void, Never>?
    var expiry: Task<Void, Never>?
    var last: (alert: Alert, time: ContinuousClock.Instant)?
    var failure: String?
    var retryAfter: ContinuousClock.Instant?
    var lastRequest: ContinuousClock.Instant?
    var rate = UserDefaults.standard.integer(forKey: "rate")

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A menu bar app has no standard Edit menu to handle Command-V.
        let edit = NSMenu(title: "Редагування")
        edit.addItem(withTitle: "Вставити", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Вибрати все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(NSMenuItem())
        main.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
        let menu = NSMenu()
        menu.addItem(status)
        menu.addItem(region)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Вибрати регіон", action: nil, keyEquivalent: "").submenu = regions()
        if !(1...4).contains(rate) { rate = 2 }
        let rates = NSMenu()
        for n in 1...4 {
            let choice = rates.addItem(withTitle: "\(n)", action: #selector(changeRate), keyEquivalent: "")
            choice.target = self
            choice.tag = n
            choice.state = n == rate ? .on : .off
        }
        menu.addItem(withTitle: "Перевірок за хвилину", action: nil, keyEquivalent: "").submenu = rates
        menu.addItem(withTitle: "Токен API…", action: #selector(editToken), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Вийти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        start()
        if token == nil { editToken() }
    }

    var fileToken: String? {
        let file = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".env")
        guard let env = try? String(contentsOf: file, encoding: .utf8),
              let line = env.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("ALERTS_TOKEN=") })
        else { return nil }
        let value = line.dropFirst("ALERTS_TOKEN=".count).trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
        return value.isEmpty ? nil : value
    }

    var token: String? {
        fileToken ?? UserDefaults.standard.string(forKey: "apiToken")
    }

    @objc func editToken() {
        let alert = NSAlert()
        alert.messageText = "Токен API alerts.in.ua"
        alert.informativeText = fileToken == nil
            ? "Вставте особистий токен. Він збережеться в налаштуваннях macOS без шифрування."
            : "Зараз використовується токен із .env. Збережений тут токен діятиме лише за відсутності токена в .env."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 32, width: 300, height: 24))
        field.placeholderString = "Токен API"
        field.stringValue = UserDefaults.standard.string(forKey: "apiToken") ?? ""
        let link = NSButton(title: "Отримати токен на alerts.in.ua ↗", target: self, action: #selector(requestToken))
        link.isBordered = false
        link.contentTintColor = .linkColor
        link.sizeToFit()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
        view.addSubview(field)
        view.addSubview(link)
        alert.accessoryView = view
        alert.addButton(withTitle: "Зберегти")
        alert.addButton(withTitle: "Скасувати").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.contains(where: \.isWhitespace) else {
                alert.informativeText = "Введіть токен без пробілів."
                continue
            }
            UserDefaults.standard.set(value, forKey: "apiToken")
            start()
            return
        }
    }

    @objc func requestToken() {
        NSWorkspace.shared.open(URL(string: "https://alerts.in.ua/api-request")!)
    }

    func regions() -> NSMenu {
        let url = Bundle.main.url(forResource: "Regions", withExtension: "tsv")!
        let rows = try! String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        let saved = UserDefaults.standard.integer(forKey: "region")
        let root = NSMenu()
        var stack = [root]
        for row in rows {
            let fields = row.split(separator: "\t")
            let id = Int(fields[0])!
            let depth = Int(fields[1])!
            if depth == stack.count {
                // A region with children is also selectable as a whole.
                let parent = stack.last!.items.last!
                let children = NSMenu()
                parent.submenu = children
                let whole = children.addItem(withTitle: parent.title, action: #selector(choose), keyEquivalent: "")
                whole.tag = parent.tag
                whole.target = self
                if selected === parent { selected = whole }
                children.addItem(.separator())
                stack.append(children)
            }
            stack.removeLast(stack.count - depth - 1)
            let entry = stack[depth].addItem(withTitle: String(fields[2]), action: #selector(choose), keyEquivalent: "")
            entry.target = self
            entry.tag = id
            if id == saved || (selected == nil && id == 37) { selected = entry }
        }
        return root
    }

    @objc func choose(_ sender: NSMenuItem) {
        guard sender !== selected else { return }
        expiry?.cancel()
        last = nil
        failure = nil
        selected.state = .off
        selected = sender
        UserDefaults.standard.set(sender.tag, forKey: "region")
        start()
    }

    @objc func changeRate(_ sender: NSMenuItem) {
        guard sender.tag != rate else { return }
        sender.menu?.item(withTag: rate)?.state = .off
        sender.state = .on
        rate = sender.tag
        UserDefaults.standard.set(rate, forKey: "rate")
        // Let an in-flight request finish so we don't discard a 429 response.
        if lastRequest != nil { start(reschedule: true) }
    }

    @objc func wake() {
        if let last, last.time.duration(to: .now) >= .seconds(60) {
            self.last = nil
        }
        start()
    }

    func start(reschedule: Bool = false) {
        polling?.cancel()
        selected.state = .on
        region.title = selected.title
        if last == nil { show("Перевірка…") }
        guard let token else {
            failed("Введіть токен API")
            return
        }
        let url = URL(string: "https://api.alerts.in.ua/v2/iot/active_air_raid_alerts/\(selected.tag).json")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        polling = Task {
            if !reschedule { lastRequest = nil }
            while !Task.isCancelled {
                var next = lastRequest?.advanced(by: .seconds(60 / rate)) ?? .now
                if let retryAfter, retryAfter > .now {
                    failed("HTTP 429 — забагато запитів")
                    next = max(next, retryAfter)
                }
                do {
                    try await Task.sleep(until: next, clock: .continuous)
                    try Task.checkCancellation()
                    let started = ContinuousClock.now
                    lastRequest = nil
                    defer { if !Task.isCancelled { lastRequest = started } }
                    let (data, response) = try await URLSession.shared.data(for: request)
                    try Task.checkCancellation()
                    guard let http = response as? HTTPURLResponse else {
                        throw URLError(.badServerResponse)
                    }
                    if http.statusCode == 429 {
                        let delay = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
                        retryAfter = .now.advanced(by: .seconds(max(60, delay)))
                    } else if http.statusCode != 200 {
                        failed(http.statusCode == 401 ? "HTTP 401 — перевірте токен" : "HTTP \(http.statusCode)")
                    } else {
                        received(try JSONDecoder().decode(Alert.self, from: data))
                    }
                } catch {
                    if Task.isCancelled { return }
                    switch error {
                    case URLError.notConnectedToInternet: failed("Немає інтернету")
                    case URLError.timedOut: failed("Час очікування вичерпано")
                    case is DecodingError: failed("Невідома відповідь сервера")
                    default: failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    func received(_ alert: Alert) {
        expiry?.cancel()
        failure = nil
        last = (alert, .now)
        show(alert.display.0, alert.display.1)
    }

    func failed(_ reason: String) {
        guard let last else { return show(reason) }
        let (title, color) = last.alert.display
        show("\(title) — дані застарілі · \(reason)", color)
        defer { failure = reason }
        guard failure == nil else { return }
        expiry = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, let failure else { return }
            self.last = nil
            show(failure)
        }
    }

    func show(_ title: String, _ color: NSColor? = nil) {
        status.title = title
        let label = "\(region.title) — \(title)"
        item.button?.toolTip = label
        item.button?.setAccessibilityLabel(label)
        item.button?.image = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { _ in
            NSColor(white: 0.97, alpha: 1).set()
            let rocket = NSBezierPath()
            rocket.move(to: NSPoint(x: 16, y: 17.5))
            rocket.curve(to: NSPoint(x: 5, y: 11.5), controlPoint1: NSPoint(x: 11, y: 17.5),
                         controlPoint2: NSPoint(x: 8, y: 15.5))
            rocket.line(to: NSPoint(x: 2.5, y: 11))
            rocket.line(to: NSPoint(x: 0, y: 8))
            rocket.line(to: NSPoint(x: 4, y: 8))
            rocket.line(to: NSPoint(x: 7, y: 5))
            rocket.line(to: NSPoint(x: 7, y: 0.5))
            rocket.line(to: NSPoint(x: 10, y: 3.5))
            rocket.line(to: NSPoint(x: 10.5, y: 7))
            rocket.curve(to: NSPoint(x: 16, y: 17.5), controlPoint1: NSPoint(x: 15, y: 10),
                         controlPoint2: NSPoint(x: 16, y: 13))
            rocket.close()
            rocket.appendOval(in: NSRect(x: 9, y: 10.5, width: 3.5, height: 3.5))
            rocket.windingRule = .evenOdd
            rocket.fill()

            let flame = NSBezierPath()
            flame.move(to: NSPoint(x: 0.5, y: 1))
            flame.curve(to: NSPoint(x: 4.5, y: 5.5), controlPoint1: NSPoint(x: 1, y: 5),
                        controlPoint2: NSPoint(x: 3, y: 7))
            flame.curve(to: NSPoint(x: 0.5, y: 1), controlPoint1: NSPoint(x: 6, y: 4),
                        controlPoint2: NSPoint(x: 4, y: 2))
            flame.fill()
            if let color {
                let dot = NSRect(x: 11, y: 0, width: 8, height: 8)
                NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
                NSBezierPath(ovalIn: dot.insetBy(dx: -1, dy: -1)).fill()
                NSGraphicsContext.current?.cgContext.setBlendMode(.normal)
                color.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.run()
