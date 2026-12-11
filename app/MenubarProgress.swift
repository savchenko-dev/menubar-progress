import AppKit

struct Item: Decodable {
    let id: String
    var title: String?
    var group: String?
    var state: String?
    var done: Double?
    var total: Double?
    var text: String?
    var open: String?
    var updated: Double?
    var ttl: Double?

    var isFinished: Bool { state == "ok" || state == "fail" }

    var isExpired: Bool {
        guard isFinished, let ttl, let updated else { return false }
        return Date().timeIntervalSince1970 - updated > ttl
    }

    var fraction: Double? {
        guard let done, let total, total > 0 else { return nil }
        return min(max(done / total, 0), 1)
    }

    var isStale: Bool {
        guard state == "running" || state == nil, let updated else { return false }
        return Date().timeIntervalSince1970 - updated > 600
    }
}

let stateDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MBP_DIR"]
    ?? NSHomeDirectory() + "/.local/state/mbp")

func loadItems() -> [Item] {
    let files = (try? FileManager.default.contentsOfDirectory(at: stateDir, includingPropertiesForKeys: nil)) ?? []
    var items: [Item] = []
    for file in files where file.pathExtension == "json" {
        guard let item = try? JSONDecoder().decode(Item.self, from: Data(contentsOf: file)) else { continue }
        if item.isExpired {
            try? FileManager.default.removeItem(at: file)
        } else {
            items.append(item)
        }
    }
    return items.sorted {
        let first = $0.updated ?? 0
        let second = $1.updated ?? 0
        return first == second ? $0.id < $1.id : first > second
    }
}

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let statusMenu = NSMenu()
    var items: [Item] = []
    var timer: Timer?

    func start() {
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        statusItem.button?.imagePosition = .imageLeading
        statusMenu.delegate = self
        statusItem.menu = statusMenu
        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        items = loadItems()
        let failed = items.filter { $0.state == "fail" }.count
        let active = items.filter { !$0.isFinished }
        var summary: [String] = []
        if failed > 0 { summary.append("\(failed) failed") }
        if let item = active.first, active.count == 1, item.state != "wait", !item.isStale,
           let fraction = item.fraction {
            summary.append("1 active (\(Int(fraction * 100))%)")
        } else if !active.isEmpty {
            summary.append("\(active.count) active")
        }
        let title = summary.joined(separator: " · ")
        let symbol = failed > 0 ? "exclamationmark.circle" : "list.bullet"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        statusItem.button?.title = title
        statusItem.button?.setAccessibilityLabel(title.isEmpty ? "Task progress" : "Task progress, \(title)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        let files = (try? FileManager.default.contentsOfDirectory(at: stateDir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            _ = unlink(file.path)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let failures = items.filter { $0.state == "fail" }
        let active = items.filter { !$0.isFinished }
        let completed = items.filter { $0.state == "ok" }
        addSection("Failures", items: failures, to: menu)
        addSection("Active", items: active, to: menu)

        if !completed.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            let history = NSMenu()
            history.autoenablesItems = false
            for item in completed { history.addItem(taskEntry(item)) }
            let entry = NSMenuItem(title: "Completed (\(completed.count))", action: nil, keyEquivalent: "")
            entry.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
            entry.submenu = history
            menu.addItem(entry)
        }

        if items.isEmpty {
            menu.addItem(sectionHeader("No tasks"))
        }

        menu.addItem(.separator())
        if !failures.isEmpty || !completed.isEmpty {
            let clear = NSMenuItem(title: "Clear finished", action: #selector(clearFinished), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    func addSection(_ title: String, items: [Item], to menu: NSMenu) {
        guard !items.isEmpty else { return }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(sectionHeader(title))
        for item in items { menu.addItem(taskEntry(item)) }
    }

    func sectionHeader(_ title: String) -> NSMenuItem {
        if #available(macOS 14, *) {
            return .sectionHeader(title: title)
        }
        let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        header.isEnabled = false
        return header
    }

    func taskEntry(_ item: Item) -> NSMenuItem {
        let title = item.title.flatMap { $0.isEmpty ? nil : $0 } ?? item.id
        let symbol: String
        let status: String?
        switch item.state {
        case "fail":
            symbol = "exclamationmark.circle.fill"
            status = nil
        case "ok":
            symbol = "checkmark.circle"
            status = nil
        case "wait":
            symbol = "hourglass"
            status = "Waiting"
        default:
            if item.isStale {
                symbol = "pause.circle"
                status = "No recent update"
            } else {
                symbol = "play.circle"
                status = item.fraction == nil ? "Running" : nil
            }
        }

        var details = [status].compactMap { $0 }
        if !item.isFinished, let fraction = item.fraction {
            details.append("\(Int(fraction * 100))%")
        }
        if let group = item.group, !group.isEmpty, !title.hasPrefix(group + "-"), title != group {
            details.append(group)
        }
        let message = item.text?.split(whereSeparator: \.isNewline).joined(separator: " ") ?? ""
        if !message.isEmpty {
            details.append(message.count > 56 ? String(message.prefix(55)) + "…" : message)
        }

        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let label = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.labelColor
        ])
        if !details.isEmpty {
            label.append(NSAttributedString(string: "   " + details.joined(separator: " · "), attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor
            ]))
        }
        entry.attributedTitle = label
        entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: status ?? item.state ?? "Running")
        entry.toolTip = ([title, item.id, item.group, item.text].compactMap { $0 }
            .reduce(into: [String]()) { lines, line in
                if !line.isEmpty, !lines.contains(line) { lines.append(line) }
            }).joined(separator: "\n")
        if let path = item.open, !path.isEmpty {
            entry.action = #selector(openPath(_:))
            entry.target = self
            entry.representedObject = path
        } else {
            entry.isEnabled = false
        }
        return entry
    }

    @objc func openPath(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        if let url = URL(string: path), let scheme = url.scheme, ["http", "https", "file"].contains(scheme.lowercased()) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
    }

    @objc func clearFinished() {
        let files = (try? FileManager.default.contentsOfDirectory(at: stateDir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            if let item = try? JSONDecoder().decode(Item.self, from: Data(contentsOf: file)), item.isFinished {
                try? FileManager.default.removeItem(at: file)
            }
        }
        refresh()
    }
}

try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "menu bar progress refresh")
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
app.delegate = controller
controller.start()
app.run()
