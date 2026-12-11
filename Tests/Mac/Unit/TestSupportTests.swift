import Foundation
import Testing

/// QA Faz 8, KDDM-S-015: doğrudan `swift test` çalıştırmaları geçici klasörde kök bırakıyordu (1 günde 5,3 GB).
@Suite("Test ortamı")
struct TestSupportTests {
    @Test func staleRootsOfFinishedRunsAreRemoved() throws {
        let parent = TestEnvironment.scratch()
        // Bitmiş bir sürecin numarası.
        let finished = Process()
        finished.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try finished.run()
        finished.waitUntilExit()
        let names = [
            TestEnvironment.rootPrefix + String(finished.processIdentifier), // silinmeli
            TestEnvironment.rootPrefix + String(getppid()),                  // süreç yaşıyor: kalmalı
            TestEnvironment.rootPrefix + "abc",                              // numara değil: kalmalı
            "BaskaBirKlasor-1",                                              // başka: kalmalı
        ]
        for name in names {
            try FileManager.default.createDirectory(at: parent.appendingPathComponent("\(name)/scratch"), withIntermediateDirectories: true)
        }
        TestEnvironment.sweepStale(in: parent)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        #expect(left == Set(names.dropFirst()))
    }
}
