#if os(macOS)
import Foundation
import Testing
@testable import iPodConverter

@MainActor @Suite struct DownloadHistoryTests {
    private func folder() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("dh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent(".meta"), withIntermediateDirectories: true)
        return d
    }

    private func video(_ id: String, _ title: String, in d: URL) throws -> OnlineVideo {
        let f = d.appendingPathComponent("\(title) [\(id)].mp4")
        try Data([1]).write(to: f)
        return OnlineVideo(file: f, info: OnlineVideoInfo(id: id, title: title, channel: "BeyonceVEVO", webpageURL: "https://youtu.be/\(id)"))
    }

    @Test func savedAcrossLaunchesNewestFirstWithoutRepeats() throws {
        let d = try folder(); defer { try? FileManager.default.removeItem(at: d) }
        let json = d.appendingPathComponent("h.json")
        let h = DownloadHistory(store: json, folder: d)
        #expect(h.records.isEmpty)
        let a = try video("a", "Halo", in: d)
        h.add(a); h.add(try video("b", "Déjà Vu", in: d)); h.add(a)
        #expect(h.records.map(\.id) == ["a", "b"])
        let again = DownloadHistory(store: json, folder: d)
        #expect(again.records == h.records)
        again.remove(again.records[0])
        #expect(DownloadHistory(store: json, folder: d).records.map(\.id) == ["b"])
        #expect(FileManager.default.fileExists(atPath: a.file.path), "removing an entry keeps the file")
    }

    @Test func searchIgnoresCaseAndAccents() throws {
        let d = try folder(); defer { try? FileManager.default.removeItem(at: d) }
        let r = DownloadRecord(video: try video("b", "Déjà Vu", in: d))
        #expect(r.matches("") && r.matches("deja") && r.matches("VU beyonce") && !r.matches("halo"))
    }

    @Test func findsRenamedFileAndNoticesDeleted() throws {
        let d = try folder(); defer { try? FileManager.default.removeItem(at: d) }
        let v = try video("a", "Halo", in: d)
        let r = DownloadRecord(video: v)
        let moved = d.appendingPathComponent("renamed.mp4")
        try FileManager.default.moveItem(at: v.file, to: moved)
        #expect(r.file?.lastPathComponent == "renamed.mp4")
        try FileManager.default.removeItem(at: moved)
        #expect(r.file == nil)
    }

    @Test func firstLaunchPicksUpExistingFiles() throws {
        let d = try folder(); defer { try? FileManager.default.removeItem(at: d) }
        _ = try video("x-1", "Clip [Official]", in: d)
        try Data([1]).write(to: d.appendingPathComponent("My own video.mp4"))
        try Data(#"{"id":"x-1","title":"Clip","width":3840,"height":1600}"#.utf8).write(to: d.appendingPathComponent(".meta/x-1.info.json"))
        let r = DownloadHistory(store: d.appendingPathComponent("h.json"), folder: d).records
        #expect(r.map(\.id) == ["x-1"] && r.first?.quality == "4K")
    }
}
#endif
