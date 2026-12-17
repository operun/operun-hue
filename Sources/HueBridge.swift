import CryptoKit
import Foundation
import os

enum SceneAction: Sendable {
    case scene(String)
    case smartScene(String)
    case off(groupedLight: String)
}

enum BridgeError: LocalizedError {
    case unreachable
    case certificateChanged
    case unauthorized
    case notFound
    case apiV2Unsupported
    case invalidAddress
    case http(Int)
    case linkRefused(String)
    case unexpectedResponse

    var errorDescription: String? {
        switch self {
        case .unreachable: "Not reachable"
        case .certificateChanged: "The bridge certificate changed, pair the bridge again"
        case .unauthorized: "The bridge no longer accepts the app key, pair the bridge again"
        case .notFound: "Not found on the bridge"
        case .apiV2Unsupported: "The bridge does not support the Hue API v2"
        case .invalidAddress: "Invalid bridge address"
        case .http(let status): "The bridge answered with HTTP \(status)"
        case .linkRefused(let description): "The bridge refused pairing: \(description)"
        case .unexpectedResponse: "Unexpected answer from the bridge"
        }
    }
}

struct BridgeInfo: Decodable, Sendable {
    let name: String
    let bridgeid: String
}

final class HueBridge: Sendable {
    private let host: String
    private let appKey: String
    private let trust: CertificateTrust
    private let session: URLSession

    init(host: String, appKey: String, certSHA256: String?) {
        self.host = host
        self.appKey = appKey
        let trust = CertificateTrust(pinned: certSHA256)
        self.trust = trust
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 15
        session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
    }

    var observedCertSHA256: String? {
        trust.observed
    }

    func invalidate() {
        session.finishTasksAndInvalidate()
    }

    func publicConfig() async throws -> BridgeInfo {
        let data = try await send("GET", "/api/0/config")
        return try decode(BridgeInfo.self, from: data)
    }

    func checkAPIv2() async throws {
        do {
            _ = try await send("GET", "/clip/v2/resource/scene")
        } catch BridgeError.unauthorized {
            return
        } catch BridgeError.notFound {
            throw BridgeError.apiV2Unsupported
        }
    }

    func requestAppKey() async throws -> String? {
        let request: [String: Any] = ["devicetype": "operun_hue#mac", "generateclientkey": true]
        let data = try await send("POST", "/api", body: JSONSerialization.data(withJSONObject: request))
        guard let response = try decode([LinkResponse].self, from: data).first else {
            throw BridgeError.unexpectedResponse
        }
        if let success = response.success {
            return success.username
        }
        if let error = response.error, error.type == 101 {
            return nil
        }
        throw BridgeError.linkRefused(response.error?.description ?? "no reason given")
    }

    func fetchCatalog() async throws -> Catalog {
        async let rooms: [GroupResource] = list("room")
        async let zones: [GroupResource] = list("zone")
        async let scenes: [SceneResource] = list("scene")
        async let smartScenes: [SceneResource] = list("smart_scene")
        return try await Catalog(rooms: rooms, zones: zones, scenes: scenes, smartScenes: smartScenes)
    }

    func perform(_ action: SceneAction) async throws {
        let path: String
        let body: [String: Any]
        switch action {
        case .scene(let id):
            path = "/clip/v2/resource/scene/\(id)"
            body = ["recall": ["action": "active"]]
        case .smartScene(let id):
            path = "/clip/v2/resource/smart_scene/\(id)"
            body = ["recall": ["action": "activate"]]
        case .off(let groupedLight):
            path = "/clip/v2/resource/grouped_light/\(groupedLight)"
            body = ["on": ["on": false]]
        }
        _ = try await send("PUT", path, body: JSONSerialization.data(withJSONObject: body))
    }

    private func list<Resource: Decodable>(_ type: String) async throws -> [Resource] {
        let data: Data
        do {
            data = try await send("GET", "/clip/v2/resource/\(type)", timeout: 3)
        } catch BridgeError.notFound {
            throw BridgeError.apiV2Unsupported
        }
        return try decode(ResourceList<Resource>.self, from: data).data
    }

    private func send(
        _ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 5
    ) async throws -> Data {
        guard let url = URL(string: "https://\(host)\(path)") else {
            throw BridgeError.invalidAddress
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if !appKey.isEmpty {
            request.setValue(appKey, forHTTPHeaderField: "hue-application-key")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw classify(error)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw BridgeError.unexpectedResponse
        }
        switch status {
        case 200..<300: return data
        case 401, 403: throw BridgeError.unauthorized
        case 404: throw BridgeError.notFound
        default: throw BridgeError.http(status)
        }
    }

    private func classify(_ error: URLError) -> any Error {
        switch error.code {
        case .cancelled:
            return trust.rejectedLastCertificate ? BridgeError.certificateChanged : CancellationError()
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
             .notConnectedToInternet, .timedOut:
            return BridgeError.unreachable
        default:
            return error
        }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw BridgeError.unexpectedResponse
        }
    }
}

private final class CertificateTrust: NSObject, URLSessionDelegate, Sendable {
    private let pinned: String?
    private let lastSeen = OSAllocatedUnfairLock<String?>(initialState: nil)

    init(pinned: String?) {
        self.pinned = pinned.map { $0.replacingOccurrences(of: ":", with: "").lowercased() }
    }

    var observed: String? {
        lastSeen.withLock { $0 }
    }

    var rejectedLastCertificate: Bool {
        guard let pinned, let observed else {
            return false
        }
        return observed != pinned
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust,
              let certificate = (SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate])?.first
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
            .map { String(format: "%02x", $0) }
            .joined()
        lastSeen.withLock { $0 = fingerprint }
        if let pinned, pinned != fingerprint {
            completionHandler(.cancelAuthenticationChallenge, nil)
        } else {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        }
    }
}

struct Catalog: Sendable {
    private struct Group: Sendable {
        let id: String
        let name: String
        let groupedLight: String?
    }

    private struct Scene: Sendable {
        let name: String
        let action: SceneAction
    }

    private let groups: [Group]
    private let scenes: [String: [Scene]]

    init(rooms: [GroupResource], zones: [GroupResource], scenes: [SceneResource], smartScenes: [SceneResource]) {
        groups = (rooms.sortedByName() + zones.sortedByName()).map { group in
            Group(
                id: group.id, name: group.metadata.name,
                groupedLight: group.services?.first { $0.rtype == "grouped_light" }?.rid)
        }
        var scenesByGroup: [String: [Scene]] = [:]
        for scene in scenes.sortedByName() {
            scenesByGroup[scene.group.rid, default: []].append(Scene(name: scene.metadata.name, action: .scene(scene.id)))
        }
        for scene in smartScenes.sortedByName() {
            scenesByGroup[scene.group.rid, default: []].append(
                Scene(name: scene.metadata.name, action: .smartScene(scene.id)))
        }
        self.scenes = scenesByGroup
    }

    static func matches(_ name: String, _ other: String) -> Bool {
        key(name) == key(other)
    }

    func action(for item: ItemConfig) -> SceneAction? {
        guard let group = findGroup(named: item.room) else {
            return nil
        }
        if item.off {
            return group.groupedLight.map { .off(groupedLight: $0) }
        }
        guard let scene = item.scene else {
            return nil
        }
        return scenes[group.id]?.first { Self.matches($0.name, scene) }?.action
    }

    func allItems() -> [ItemConfig] {
        var items: [ItemConfig] = []
        for group in groups where findGroup(named: group.name)?.id == group.id {
            guard let groupScenes = scenes[group.id], !groupScenes.isEmpty else {
                continue
            }
            var names = Set<String>()
            for scene in groupScenes where names.insert(Self.key(scene.name)).inserted {
                items.append(ItemConfig(room: group.name, scene: scene.name))
            }
            if group.groupedLight != nil {
                items.append(ItemConfig(room: group.name, off: true))
            }
        }
        return items
    }

    private func findGroup(named name: String) -> Group? {
        groups.first { Self.matches($0.name, name) }
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private struct ResourceList<Resource: Decodable>: Decodable {
    let data: [Resource]
}

private struct LinkResponse: Decodable {
    struct Success: Decodable {
        let username: String
    }

    struct Failure: Decodable {
        let type: Int
        let description: String
    }

    let success: Success?
    let error: Failure?
}

struct ResourceName: Decodable, Sendable {
    let name: String
}

struct ResourceLink: Decodable, Sendable {
    let rid: String
    let rtype: String
}

protocol NamedResource {
    var metadata: ResourceName { get }
}

struct GroupResource: NamedResource, Decodable, Sendable {
    let id: String
    let metadata: ResourceName
    let services: [ResourceLink]?
}

struct SceneResource: NamedResource, Decodable, Sendable {
    let id: String
    let metadata: ResourceName
    let group: ResourceLink
}

private extension Array where Element: NamedResource {
    func sortedByName() -> [Element] {
        sorted { $0.metadata.name.localizedStandardCompare($1.metadata.name) == .orderedAscending }
    }
}
