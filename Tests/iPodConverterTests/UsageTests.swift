import Foundation
import Testing
@testable import iPodConverter

// Анонимная статистика: что уходит и когда спрашиваем согласие. Сеть не трогаем.

@Suite(.serialized) @MainActor struct UsageTests {
    private func capture(_ body: () -> Void) -> [(String, [String: String])] {
        var got: [(String, [String: String])] = []
        Usage.sink = { got.append(($0, $1)) }
        defer { Usage.sink = nil }
        body()
        return got
    }

    @Test func fileNamesNeverLeave() {
        let secret = "/Users/anna/Movies/Secret Artist - Song.mkv"
        let got = capture {
            Usage.converted(.video, model: .nano7, max: true, done: 3,
                            errors: ["\(secret): No space left on device", "\(secret): something odd", "\(secret): something odd"])
            Usage.downloaded(error: "[youtube] \(secret): Video unavailable")
        }
        #expect(got.map(\.0) == ["convert_finished", "convert_error", "convert_error", "download_finished"])
        #expect(got[0].1 == ["ipod": "nano7", "kind": "video", "quality": "max", "files": "2-10", "failed": "2-10"])
        #expect(got[1].1["type"] == "disk_full" && got[2].1["type"] == "other")
        #expect(got[3].1 == ["result": "unavailable"])
        for v in got.flatMap({ $0.1.values }) { #expect(!v.contains("anna") && !v.contains("Secret") && !v.contains("/")) }
    }

    @Test func nothingForEmptyBatches() {
        let got = capture {
            Usage.converted(.music, model: .nano7, done: 0, errors: [])
            Usage.duplicatesRemoved(.video, count: 0)
        }
        #expect(got.isEmpty)
    }

    @Test func buckets() {
        #expect([0, 1, 2, 10, 11, 50, 51, 900].map(Usage.bucket) == ["0", "1", "2-10", "2-10", "11-50", "11-50", "51+", "51+"])
    }

    #if !os(Windows)
    @Test func oldConsentIsAskedAgainAndRefusalIsNot() {
        #expect(Telemetry.needsAsk(consent: nil, usage: nil))
        #expect(Telemetry.needsAsk(consent: true, usage: nil))      // «да» на прежний, меньший набор
        #expect(!Telemetry.needsAsk(consent: true, usage: "yes"))
        #expect(!Telemetry.needsAsk(consent: false, usage: nil))
    }
    #endif
}
