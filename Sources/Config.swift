import Foundation

struct Config {
    enum StoreOutcome {
        case added
        case updated
    }

    static let url = URL.homeDirectory.appending(path: ".config/operun-hue/config.json")
    static let backupURL = URL.homeDirectory.appending(path: ".config/operun-hue/config.backup.json")

    var bridges: [BridgeConfig] = []

    static func load() throws -> Config {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Config()
        }
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return try decoder.decode(Config.self, from: data)
    }

    static func store(_ result: PairingResult) throws -> StoreOutcome {
        var config = try load()
        let outcome: StoreOutcome
        if let index = config.bridges.firstIndex(where: { $0.id == result.id }) {
            config.bridges[index].host = result.host
            config.bridges[index].appKey = result.appKey
            config.bridges[index].certSHA256 = result.certSHA256
            outcome = .updated
        } else {
            config.bridges.append(BridgeConfig(
                name: result.name, id: result.id, host: result.host, appKey: result.appKey,
                certSHA256: result.certSHA256, items: result.items))
            outcome = .added
        }
        try config.save()
        return outcome
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, let context):
            return "Config: \(path(context.codingPath + [key])) is missing"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            return "Config: \(path(context.codingPath)) has the wrong type"
        case DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty:
            let detail = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return "Config: invalid JSON" + (detail.map { " (\($0))" } ?? "")
        case DecodingError.dataCorrupted(let context):
            return "Config: \(path(context.codingPath)) \(context.debugDescription)"
        default:
            return "Config: \(error.localizedDescription)"
        }
    }

    private static func path(_ keys: [any CodingKey]) -> String {
        let path = keys.reduce("") { path, key in
            if let index = key.intValue {
                return path + "[\(index)]"
            }
            return path.isEmpty ? key.stringValue : path + "." + key.stringValue
        }
        return path.isEmpty ? "the file" : path
    }

    private func save() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        if fileManager.fileExists(atPath: Self.url.path(percentEncoded: false)) {
            try? fileManager.removeItem(at: Self.backupURL)
            try fileManager.copyItem(at: Self.url, to: Self.backupURL)
        }
        try Data(text().utf8).write(to: Self.url, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.url.path(percentEncoded: false))
    }

    private func text() -> String {
        var lines = ["{", "  \"bridges\": ["]
        for (index, bridge) in bridges.enumerated() {
            lines += [
                "    {",
                "      \"name\": \(jsonString(bridge.name)),",
                "      \"id\": \(jsonString(bridge.id)),",
                "      \"host\": \(jsonString(bridge.host)),",
                "      \"appKey\": \(jsonString(bridge.appKey)),",
                "      \"certSHA256\": \(jsonString(bridge.certSHA256)),",
                "      \"items\": [",
            ]
            lines += bridge.items.enumerated().map { itemIndex, item in
                "        " + item.line() + (itemIndex < bridge.items.count - 1 ? "," : "")
            }
            lines += ["      ]", index < bridges.count - 1 ? "    }," : "    }"]
        }
        lines += ["  ]", "}"]
        return lines.joined(separator: "\n") + "\n"
    }
}

extension Config: Decodable {
    private enum CodingKeys: String, CodingKey {
        case bridges
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bridges = try container.decodeIfPresent([BridgeConfig].self, forKey: .bridges) ?? []
        var ids = Set<String>()
        for bridge in bridges where !ids.insert(bridge.id).inserted {
            throw DecodingError.dataCorruptedError(
                forKey: .bridges, in: container, debugDescription: "list the bridge \(bridge.id) twice")
        }
    }
}

struct BridgeConfig: Decodable {
    var name: String
    var id: String
    var host: String
    var appKey: String
    var certSHA256: String
    var items: [ItemConfig]

    func connects(like other: BridgeConfig) -> Bool {
        host == other.host && appKey == other.appKey && certSHA256 == other.certSHA256
    }
}

struct ItemConfig: Sendable {
    var room: String
    var scene: String?
    var off = false
    var label: String?

    var title: String {
        label ?? scene ?? "Off"
    }

    fileprivate func line() -> String {
        var fields = ["\"room\": \(jsonString(room))"]
        if let scene {
            fields.append("\"scene\": \(jsonString(scene))")
        }
        if off {
            fields.append("\"off\": true")
        }
        if let label {
            fields.append("\"label\": \(jsonString(label))")
        }
        return "{ " + fields.joined(separator: ", ") + " }"
    }
}

extension ItemConfig: Decodable {
    private enum CodingKeys: String, CodingKey {
        case room, scene, off, label
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        room = try container.decode(String.self, forKey: .room)
        scene = try container.decodeIfPresent(String.self, forKey: .scene)
        off = try container.decodeIfPresent(Bool.self, forKey: .off) ?? false
        label = try container.decodeIfPresent(String.self, forKey: .label)
        guard (scene != nil) != off else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: container.codingPath, debugDescription: "needs either \"scene\" or \"off\": true"))
        }
    }
}

private func jsonString(_ value: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    guard let data = try? encoder.encode(value) else {
        return "\"\""
    }
    return String(decoding: data, as: UTF8.self)
}
