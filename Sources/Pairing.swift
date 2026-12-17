import AppKit
import Network
import os

struct PairingResult: Sendable {
    let id: String
    let name: String
    let host: String
    let appKey: String
    let certSHA256: String
    let items: [ItemConfig]
}

enum PairingError: LocalizedError {
    case unreachable(String)
    case notABridge(String)
    case linkButtonTimeout

    var errorDescription: String? {
        switch self {
        case .unreachable(let host):
            "\(host) is not reachable. Check the address and that this Mac is on the network of the bridge."
        case .notABridge(let host):
            "\(host) does not answer like a Hue bridge."
        case .linkButtonTimeout:
            "The link button was not pressed within two minutes."
        }
    }
}

enum Pairing {
    static func pair(host: String) async throws -> PairingResult {
        let probe = HueBridge(host: host, appKey: "", certSHA256: nil)
        defer { probe.invalidate() }
        let info: BridgeInfo
        do {
            info = try await probe.publicConfig()
        } catch BridgeError.unreachable {
            throw PairingError.unreachable(host)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw PairingError.notABridge(host)
        }
        guard let certSHA256 = probe.observedCertSHA256 else {
            throw PairingError.notABridge(host)
        }

        let bridge = HueBridge(host: host, appKey: "", certSHA256: certSHA256)
        defer { bridge.invalidate() }
        try await bridge.checkAPIv2()
        let deadline = ContinuousClock.now + .seconds(120)
        while true {
            if let appKey = try await bridge.requestAppKey() {
                let client = HueBridge(host: host, appKey: appKey, certSHA256: certSHA256)
                defer { client.invalidate() }
                let catalog = try await client.fetchCatalog()
                return PairingResult(
                    id: info.bridgeid.uppercased(), name: info.name, host: host, appKey: appKey,
                    certSHA256: certSHA256, items: catalog.allItems())
            }
            guard ContinuousClock.now < deadline else {
                throw PairingError.linkButtonTimeout
            }
            try await Task.sleep(for: .seconds(2))
        }
    }

    static func host(of result: NWBrowser.Result) -> String? {
        guard case .bonjour(let record) = result.metadata,
              let id = record["bridgeid"]?.lowercased(), id.count == 16
        else {
            return nil
        }
        return "\(id.prefix(6))\(id.suffix(6)).local"
    }
}

@MainActor
enum PairingDialog {
    static func chooseHost() -> String? {
        let found = OSAllocatedUnfairLock<[String]>(initialState: [])
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_hue._tcp", domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { results, _ in
            let hosts = Set(results.compactMap(Pairing.host(of:))).sorted()
            found.withLock { $0 = hosts }
        }
        browser.start(queue: DispatchQueue(label: "de.operun.hue.discovery"))
        defer { browser.cancel() }

        let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        field.placeholderString = "Bridge address, e.g. 192.168.1.20"
        let alert = NSAlert()
        alert.messageText = "Pair a Hue Bridge"
        alert.informativeText =
            "Bridges on this network appear in the list. Choose one or enter its address, then click Continue."
        alert.accessoryView = field
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field

        let response = runModal(alert) {
            let hosts = found.withLock { $0 }
            if hosts != field.objectValues as? [String] {
                field.removeAllItems()
                field.addItems(withObjectValues: hosts)
                if field.stringValue.isEmpty, let first = hosts.first {
                    field.stringValue = first
                }
            }
            return false
        }
        guard response == .alertFirstButtonReturn else {
            return nil
        }
        var host = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = host.range(of: "://") {
            host = String(host[scheme.upperBound...])
        }
        host = String(host.prefix { $0 != "/" })
        return host.isEmpty ? nil : host
    }

    static func waitForLinkButton(host: String) throws -> PairingResult? {
        let outcome = OSAllocatedUnfairLock<Result<PairingResult, any Error>?>(initialState: nil)
        let worker = Task.detached {
            let result: Result<PairingResult, any Error>
            do {
                result = .success(try await Pairing.pair(host: host))
            } catch {
                result = .failure(error)
            }
            outcome.withLock { $0 = result }
        }
        defer { worker.cancel() }

        let spinner = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        spinner.style = .spinning
        spinner.startAnimation(nil)
        let alert = NSAlert()
        alert.messageText = "Press the link button on the bridge"
        alert.informativeText =
            "operun Hue is connecting to \(host). Press the round button on top of the bridge; the app waits for it for two minutes."
        alert.accessoryView = spinner
        alert.addButton(withTitle: "Cancel")

        _ = runModal(alert) {
            outcome.withLock { $0 != nil }
        }
        return try outcome.withLock { $0 }?.get()
    }

    static func confirm(_ result: PairingResult, outcome: Config.StoreOutcome) -> Bool {
        let alert = NSAlert()
        switch outcome {
        case .added:
            alert.messageText = "Paired with \(result.name)"
            alert.informativeText =
                "The config file now lists all scenes of the bridge. Delete the lines you do not want in the menu."
        case .updated:
            alert.messageText = "Paired with \(result.name) again"
            alert.informativeText = "The config file has the new app key. The menu items are unchanged."
        }
        alert.addButton(withTitle: "Show Config File")
        alert.addButton(withTitle: "Done")
        return runModal(alert) == .alertFirstButtonReturn
    }

    static func showFailure(_ error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Pairing failed"
        alert.informativeText = error is DecodingError ? Config.describe(error) : error.localizedDescription
        _ = runModal(alert)
    }

    // Polled by a run loop timer: a modal opened inside a main queue job does not run main actor tasks.
    private static func runModal(
        _ alert: NSAlert, polling shouldClose: @escaping @MainActor () -> Bool = { false }
    ) -> NSApplication.ModalResponse {
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                if shouldClose() {
                    NSApp.abortModal()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        NSApp.activate()
        return alert.runModal()
    }
}
