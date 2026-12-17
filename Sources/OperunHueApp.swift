import AppKit
import ServiceManagement

@main
enum OperunHueApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

private struct MenuAction {
    let bridgeID: String
    let title: String
    let action: SceneAction
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let icon = NSImage(systemSymbolName: "lightbulb", accessibilityDescription: "operun Hue")
    private static let errorIcon = NSImage(systemSymbolName: "lightbulb.slash", accessibilityDescription: "operun Hue")

    private lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let contentEnd = NSMenuItem.separator()
    private let loginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")
    private let monitor = BridgeMonitor()
    private var config = Config()
    private var configError: String?
    private var actionError: String?
    private var isPairing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.autosaveName = "OperunHue"
        statusItem.button?.toolTip = "operun Hue"
        buildMenu()
        statusItem.menu = menu
        monitor.onChange = { [weak self] in
            self?.render()
        }
        monitor.start()
        reloadConfig()
        render()
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        reloadConfig()
        render()
    }

    func menuDidClose(_ menu: NSMenu) {
        actionError = nil
        statusItem.button?.image = Self.icon
    }

    private func buildMenu() {
        menu.delegate = self
        menu.addItem(contentEnd)
        menu.addItem(actionItem("Show Config File", #selector(showConfigFile)))
        menu.addItem(actionItem("Pair Bridge…", #selector(pairBridge)))
        loginItem.action = #selector(toggleLoginItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.target = NSApp
        menu.addItem(quitItem)
    }

    private func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func note(_ text: String) -> NSMenuItem {
        NSMenuItem(title: text, action: nil, keyEquivalent: "")
    }

    private func reloadConfig() {
        do {
            config = try Config.load()
            configError = nil
        } catch {
            configError = Config.describe(error)
        }
        monitor.update(config.bridges)
    }

    private func render() {
        statusItem.button?.image = actionError == nil ? Self.icon : Self.errorIcon
        let items = contentItems()
        let shown = menu.items.prefix { $0 !== contentEnd }
        if shown.count == items.count, zip(shown, items).allSatisfy({ Self.looksAlike($0, $1) }) {
            for (shownItem, item) in zip(shown, items) {
                shownItem.representedObject = item.representedObject
            }
            return
        }
        for item in shown {
            menu.removeItem(item)
        }
        for (index, item) in items.enumerated() {
            menu.insertItem(item, at: index)
        }
    }

    private static func looksAlike(_ item: NSMenuItem, _ other: NSMenuItem) -> Bool {
        item.title == other.title && item.action == other.action
            && item.isSeparatorItem == other.isSeparatorItem && item.isSectionHeader == other.isSectionHeader
    }

    private func contentItems() -> [NSMenuItem] {
        var notes: [NSMenuItem] = []
        if let actionError {
            notes.append(note(actionError))
        }
        if let configError {
            notes.append(note(configError))
        }

        var ready: [(bridge: BridgeConfig, catalog: Catalog)] = []
        var failed = false
        for bridge in config.bridges {
            switch monitor.statuses[bridge.id] {
            case .ready(let catalog):
                ready.append((bridge, catalog))
            case .failed(let reason):
                notes.append(note("\(bridge.name): \(reason)"))
                failed = true
            case .unreachable, nil:
                break
            }
        }
        if ready.isEmpty && !failed {
            if config.bridges.isEmpty {
                notes.append(note("No bridge paired yet"))
            } else if monitor.isChecking {
                notes.append(note("Looking for bridges…"))
            } else {
                notes.append(note("No Hue bridge reachable"))
            }
        }

        var scenes: [NSMenuItem] = []
        for (bridge, catalog) in ready {
            if bridge.items.isEmpty {
                notes.append(note("\(bridge.name): no items in the config file"))
            }
            for (room, items) in sections(of: bridge.items) {
                scenes.append(.sectionHeader(title: ready.count > 1 ? "\(bridge.name) – \(room)" : room))
                for item in items {
                    scenes.append(menuItem(for: item, bridgeID: bridge.id, catalog: catalog))
                }
            }
        }
        if !notes.isEmpty && !scenes.isEmpty {
            notes.append(.separator())
        }
        return notes + scenes
    }

    private func sections(of items: [ItemConfig]) -> [(room: String, items: [ItemConfig])] {
        var sections: [(room: String, items: [ItemConfig])] = []
        for item in items {
            if let index = sections.firstIndex(where: { Catalog.matches($0.room, item.room) }) {
                sections[index].items.append(item)
            } else {
                sections.append((item.room, [item]))
            }
        }
        return sections
    }

    private func menuItem(for item: ItemConfig, bridgeID: String, catalog: Catalog) -> NSMenuItem {
        guard let action = catalog.action(for: item) else {
            return note("\(item.title) (not found)")
        }
        let menuItem = actionItem(item.title, #selector(performItem(_:)))
        menuItem.representedObject = MenuAction(bridgeID: bridgeID, title: item.title, action: action)
        return menuItem
    }

    @objc private func performItem(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? MenuAction,
              let client = monitor.client(forBridgeID: entry.bridgeID)
        else {
            return
        }
        Task {
            do {
                try await client.perform(entry.action)
            } catch is CancellationError {
            } catch {
                actionError = "\(entry.title): \(error.localizedDescription)"
                render()
                monitor.recheck(entry.bridgeID)
            }
        }
    }

    @objc private func showConfigFile() {
        let url = Config.url
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }

    @objc private func pairBridge() {
        guard !isPairing else {
            return
        }
        isPairing = true
        defer { isPairing = false }
        guard let host = PairingDialog.chooseHost() else {
            return
        }
        do {
            guard let result = try PairingDialog.waitForLinkButton(host: host) else {
                return
            }
            let outcome = try Config.store(result)
            reloadConfig()
            if PairingDialog.confirm(result, outcome: outcome) {
                showConfigFile()
            }
        } catch is CancellationError {
        } catch {
            PairingDialog.showFailure(error)
        }
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
