import CoreServices
import CryptoKit
import Foundation
import Testing
@testable import KDDownloadManager

/// QA Faz 3: ortak test sunucusu (Tests/Server/kdtest_server.py) senaryoları, gerçek aria2 ile.
/// Windows'taki SharedServerTests.cs aynı listeyi (Tests/Server/scenarios.json) çalıştırır.
/// Sunucu ayrıca başlatılır; `KD_TEST_SERVER=http://127.0.0.1:47700` yoksa atlanır.
/// `KD_TEST_RESULTS` bir dosya yoluysa her senaryonun sonucu oraya JSON satırı olarak eklenir (rapor için).
enum SharedServer {
    static let base = ProcessInfo.processInfo.environment["KD_TEST_SERVER"].flatMap(URL.init(string:))

    struct Scenario: Decodable, CustomTestStringConvertible, Sendable {
        let id: String
        let url: String
        let expect: String
        let name: String
        var size: Int?
        var seed: String?
        var message: String?
        var maxSeconds: Int?
        var testDescription: String { id }
    }

    static let scenarios: [Scenario] = {
        struct List: Decodable { let scenarios: [Scenario] }
        let file = TestEnvironment.repository.appendingPathComponent("Tests/Server/scenarios.json")
        guard let data = try? Data(contentsOf: file) else { return [] }
        let all = (try? JSONDecoder().decode(List.self, from: data).scenarios) ?? []
        // KD_SCENARIO="drop-always,cd-utf8": yalnızca bunlar (bir senaryoyu tekrarlamak için).
        let only = Set((ProcessInfo.processInfo.environment["KD_SCENARIO"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        return only.isEmpty ? all : all.filter { only.contains($0.id) }
    }()

    static func resolve(_ template: String) -> String {
        guard let base, let host = base.host, let port = base.port else { return template }
        return template
            .replacingOccurrences(of: "{http}", with: "http://\(host):\(port)")
            .replacingOccurrences(of: "{https}", with: "https://\(host):\(port + 1)")
            .replacingOccurrences(of: "{expired}", with: "https://\(host):\(port + 2)")
    }

    static func json(_ path: String) async throws -> [String: Any] {
        let url = URL(string: resolve("{http}" + path))!
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    static func expectedHash(size: Int, seed: String) async throws -> String {
        try await json("/_sha?size=\(size)&seed=\(seed)")["sha256"] as? String ?? ""
    }

    static func hash(of file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }

    static func record(_ fields: [String: Any]) {
        guard let path = ProcessInfo.processInfo.environment["KD_TEST_RESULTS"],
              var line = try? JSONSerialization.data(withJSONObject: fields.merging(["platform": "mac"]) { a, _ in a },
                                                     options: [.sortedKeys]) else { return }
        line.append(0x0A)
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: line)
        }
    }
}

@Suite("Ortak test sunucusu (QA Faz 3)",
       .enabled(if: SharedServer.base != nil, "KD_TEST_SERVER yok"),
       .enabled(if: Executables.find("aria2c") != nil, "aria2c bulunamadı"),
       .timeLimit(.minutes(6)))
@MainActor
struct SharedServerTests {
    let store: DownloadStore
    let folder: URL

    init() {
        TestEnvironment.prepare()
        store = DownloadStore(engine: Aria2Engine())
        folder = SettingsKey.downloadFolderURL
    }

    @Test("Senaryo", arguments: SharedServer.scenarios)
    func scenario(_ scenario: SharedServer.Scenario) async throws {
        let started = Date()
        store.add(links: SharedServer.resolve(scenario.url))
        let item = try #require(store.items.first)
        let limit: Double = scenario.expect == "complete" ? 60 : 300
        let ended = await TestEnvironment.wait(timeout: limit, poll: 0.25) { item.status == .completed || item.isFailed }

        let file = folder.appendingPathComponent(scenario.name)
        var hashMatches: Bool?
        if item.status == .completed, let size = scenario.size {
            let expected = try await SharedServer.expectedHash(size: size, seed: scenario.seed ?? "1")
            hashMatches = (try? SharedServer.hash(of: file)) == expected
        }
        var fields: [String: Any] = [
            "id": scenario.id, "expect": scenario.expect, "ended": ended,
            "status": item.status == .completed ? "completed" : item.isFailed ? "failed" : "\(item.status)",
            "seconds": Int(Date().timeIntervalSince(started)),
            "file": item.destination?.lastPathComponent ?? item.fileName,
        ]
        if case .failed(let message) = item.status { fields["message"] = message }
        if let hashMatches { fields["hashMatches"] = hashMatches }
        SharedServer.record(fields)
        store.cancel(item)

        switch scenario.expect {
        case "complete":
            #expect(item.status == .completed, "\(fields)")
            #expect(item.destination?.lastPathComponent == scenario.name, "\(fields)")
            #expect(hashMatches == true, "\(fields)")
            // QA Faz 3: tarayıcılar gibi "internetten indirildi" işareti (Gatekeeper denetlesin).
            let quarantine = try? item.destination?.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
            #expect(quarantine?[kLSQuarantineAgentNameKey as String] as? String == Quarantine.agentName, "\(fields)")
        default:
            #expect(item.isFailed, "\(fields)")
            if let words = scenario.message, case .failed(let message) = item.status {
                #expect(message.localizedCaseInsensitiveContains(words), "\(fields)")
            }
            if let max = scenario.maxSeconds {
                #expect(fields["seconds"] as? Int ?? .max <= max, "\(fields)")
            }
        }
    }
}
