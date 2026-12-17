import AppKit
import Network

private let offlineSignature = "offline"

@MainActor
final class BridgeMonitor {
    enum Status {
        case unreachable
        case ready(Catalog)
        case failed(String)
    }

    var onChange: () -> Void = {}
    private(set) var statuses: [String: Status] = [:]
    private var bridges: [BridgeConfig] = []
    private var clients: [String: HueBridge] = [:]
    private var checks: [String: Task<Void, Never>] = [:]
    private var checkedAt: [String: ContinuousClock.Instant] = [:]
    private var scheduledCheck: Task<Void, Never>?
    private let pathMonitor = NWPathMonitor()
    private var pathSignature: String?

    var isChecking: Bool {
        !checks.isEmpty
    }

    func start() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let signature = BridgeMonitor.signature(of: path)
            MainActor.assumeIsolated { self?.pathChanged(to: signature) }
        }
        pathMonitor.start(queue: .main)
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleCheck() }
        }
    }

    func update(_ newBridges: [BridgeConfig]) {
        let previous = Dictionary(bridges.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        bridges = newBridges
        let ids = Set(newBridges.map(\.id))
        for id in previous.keys where !ids.contains(id) {
            forget(id)
        }
        for bridge in newBridges where previous[bridge.id]?.connects(like: bridge) != true {
            forget(bridge.id)
        }
        checkIfNeeded()
    }

    func client(forBridgeID id: String) -> HueBridge? {
        bridges.first { $0.id == id }.map { client(for: $0) }
    }

    func recheck(_ id: String) {
        guard let bridge = bridges.first(where: { $0.id == id }) else {
            return
        }
        checks.removeValue(forKey: id)?.cancel()
        check(bridge)
    }

    private func checkIfNeeded() {
        for bridge in bridges {
            if case .ready = statuses[bridge.id], let last = checkedAt[bridge.id], .now - last < .seconds(30) {
                continue
            }
            check(bridge)
        }
    }

    private func check(_ bridge: BridgeConfig) {
        let id = bridge.id
        guard checks[id] == nil else {
            return
        }
        let client = client(for: bridge)
        checks[id] = Task {
            let status = await BridgeMonitor.status(of: client)
            guard !Task.isCancelled else {
                return
            }
            checks[id] = nil
            statuses[id] = status
            checkedAt[id] = .now
            onChange()
        }
        onChange()
    }

    private func client(for bridge: BridgeConfig) -> HueBridge {
        if let client = clients[bridge.id] {
            return client
        }
        let client = HueBridge(host: bridge.host, appKey: bridge.appKey, certSHA256: bridge.certSHA256)
        clients[bridge.id] = client
        return client
    }

    private func forget(_ id: String) {
        checks.removeValue(forKey: id)?.cancel()
        clients.removeValue(forKey: id)?.invalidate()
        statuses[id] = nil
        checkedAt[id] = nil
    }

    private func cancelChecks() {
        for check in checks.values {
            check.cancel()
        }
        checks = [:]
    }

    private func pathChanged(to signature: String) {
        defer { pathSignature = signature }
        guard let previous = pathSignature, previous != signature else {
            return
        }
        guard signature == offlineSignature else {
            scheduleCheck()
            return
        }
        scheduledCheck?.cancel()
        cancelChecks()
        for bridge in bridges {
            statuses[bridge.id] = .unreachable
            checkedAt[bridge.id] = nil
        }
        onChange()
    }

    private func scheduleCheck() {
        scheduledCheck?.cancel()
        scheduledCheck = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else {
                return
            }
            cancelChecks()
            for bridge in bridges {
                check(bridge)
            }
        }
    }

    private nonisolated static func status(of client: HueBridge) async -> Status {
        do {
            return .ready(try await client.fetchCatalog())
        } catch BridgeError.unreachable {
            return .unreachable
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private nonisolated static func signature(of path: NWPath) -> String {
        guard path.status == .satisfied else {
            return offlineSignature
        }
        let interfaces = path.availableInterfaces.map(\.name).joined(separator: ",")
        let gateways = path.gateways.map { "\($0)" }.joined(separator: ",")
        return "\(interfaces)|\(gateways)"
    }
}
