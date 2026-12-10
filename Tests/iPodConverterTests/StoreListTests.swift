import Foundation
import Testing
@testable import iPodConverter

// Тесты списка музыки (кэш visibleTracks) и добавления файлов/папок (Store.add, Store.expand).
// Файлы — пустые, во временной папке: анализ ffprobe на них сразу не проходит, поэтому теги из интернета не ищутся
// и в настоящую «Музыку» ничего не попадает. Настройки Store пишутся в домен тестового процесса, не приложения.

/// Временная папка с пустыми файлами; удаляется в конце теста.
private struct Fixture {
    let root: URL

    init(_ files: [String]) throws {
        // Настоящий путь: временная папка macOS — /var/… → /private/var/…, а обход папки отдаёт уже настоящий.
        // (resolvingSymlinksInPath тут не годится: он нарочно убирает «/private».)
        let tmp = FileManager.default.temporaryDirectory.path
        let real = realpath(tmp, nil).map { p in defer { free(p) }; return String(cString: p) } ?? tmp
        root = URL(fileURLWithPath: real, isDirectory: true).appendingPathComponent("ipc-store-\(UUID().uuidString)", isDirectory: true)
        for f in files {
            let url = root.appendingPathComponent(f)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
    }

    func url(_ name: String) -> URL { root.appendingPathComponent(name) }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@MainActor
private func makeStore() -> Store {
    let s = Store()
    // Без выбранного iPod add() ничего не принимает («сначала выберите iPod»).
    if !s.hasIPod { s.toggleFavorite(.classic55G) }
    return s
}

@MainActor
private func names(_ list: [TrackItem]) -> [String] { list.map { $0.url.lastPathComponent } }

// MARK: - Обход папок

@Suite struct ExpandTests {
    @Test func takesOnlyMediaRecursivelyInNaturalOrder() throws {
        let fx = try Fixture(["10 b.mp3", "2 a.flac", "sub/x.mp4", "notes.txt", "cover.jpg", ".hidden.mp3", "sub/deep/y.m4a"])
        defer { fx.remove() }
        let out = Store.expand([fx.root]).map { $0.path.replacingOccurrences(of: fx.root.path + "/", with: "") }
        // «2» раньше «10» (естественный порядок), подпапки обходятся, не-медиа и скрытые файлы пропускаются.
        #expect(out == ["2 a.flac", "10 b.mp3", "sub/deep/y.m4a", "sub/x.mp4"], "got \(out)")
    }

    @Test func singleFilesPassAndMissingPathsAreSkipped() throws {
        let fx = try Fixture(["one.mp3"])
        defer { fx.remove() }
        let out = Store.expand([fx.url("one.mp3"), fx.url("missing.mp3")])
        #expect(out.map(\.lastPathComponent) == ["one.mp3"])
    }

    @Test func emptyFolderGivesNothing() throws {
        let fx = try Fixture([])
        defer { fx.remove() }
        try FileManager.default.createDirectory(at: fx.root, withIntermediateDirectories: true)
        #expect(Store.expand([fx.root]).isEmpty)
    }
}

// MARK: - Добавление

@Suite(.serialized) @MainActor struct AddTests {
    @Test func folderIsAddedInBackgroundAndSorted() async throws {
        let fx = try Fixture(["b.flac", "a.mp3", "clip.mkv", "readme.txt"])
        defer { fx.remove() }
        let s = makeStore()
        let task = s.add([fx.root])
        await task.value
        #expect(names(s.tracks) == ["a.mp3", "b.flac"], "audio goes to Music, folder order")
        #expect(s.items.map { $0.url.lastPathComponent } == ["clip.mkv"], "video goes to Videos")
    }

    @Test func duplicatesAreSkipped() async throws {
        let fx = try Fixture(["a.mp3", "b.mp3", "c.mkv"])
        defer { fx.remove() }
        let s = makeStore()
        await s.add([fx.root]).value
        #expect(s.tracks.count == 2 && s.items.count == 1, "tracks \(names(s.tracks)), items \(s.items.map { $0.url.lastPathComponent }), hasIPod \(s.hasIPod)")
        // Та же папка ещё раз, отдельный файл из неё и один файл дважды в одном вызове — ничего нового.
        await s.add([fx.root]).value
        await s.add([fx.url("a.mp3")]).value
        await s.add([fx.url("c.mkv"), fx.url("c.mkv")]).value
        #expect(s.tracks.count == 2, "tracks: \(names(s.tracks))")
        #expect(s.items.count == 1)
    }

    @Test func sameFileThroughSymlinkedPathIsOneTrack() async throws {
        let fx = try Fixture(["a.mp3"])
        defer { fx.remove() }
        // Тот же файл по пути через символическую ссылку: /private/var/… ⇄ /var/… (у пользователя — ссылка или
        // псевдоним на папку). Ошибка: повторы сравниваются по пути буквально, без resolvingSymlinksInPath —
        // файл попадает в список дважды. Снять withKnownIssue, когда Store.addFiles станет сравнивать настоящие пути.
        let viaLink = URL(fileURLWithPath: fx.root.path.replacingOccurrences(of: "/private/var/", with: "/var/"))
            .appendingPathComponent("a.mp3")
        try #require(viaLink.path != fx.url("a.mp3").path && FileManager.default.fileExists(atPath: viaLink.path))
        let s = makeStore()
        await s.add([fx.url("a.mp3")]).value
        await s.add([viaLink]).value
        withKnownIssue("duplicate check compares paths literally, not resolved") {
            #expect(s.tracks.count == 1, "tracks: \(s.tracks.map(\.url.path))")
        }
    }

    @Test func sectionFollowsWhatWasAdded() async throws {
        let fx = try Fixture(["only.mkv", "song.mp3"])
        defer { fx.remove() }
        let s = makeStore()
        await s.add([fx.url("only.mkv")]).value
        #expect(s.section == .videos)
        await s.add([fx.url("song.mp3")]).value
        #expect(s.section == .music)
    }

    @Test func bigFolderIsAddedQuickly() async throws {
        // 3000 файлов: проверка повторов по множеству путей, а не перебором списка для каждого файла.
        let files = (0..<3000).map { String(format: "disc/%04d track.mp3", $0) }
        let fx = try Fixture(files)
        defer { fx.remove() }
        let s = makeStore()
        let start = Date()
        await s.add([fx.root]).value
        let first = Date().timeIntervalSince(start)
        #expect(s.tracks.count == 3000)
        let again = Date()
        await s.add([fx.root]).value
        #expect(s.tracks.count == 3000)
        // С квадратичной проверкой повтор на 3000 треков занимал бы секунды; запас большой, чтобы не мигало.
        #expect(Date().timeIntervalSince(again) < 2, "re-adding 3000 known files took \(Date().timeIntervalSince(again)) s")
        #expect(first < 10, "adding 3000 files took \(first) s")
    }
}

// MARK: - Кэш списка

@Suite(.serialized) @MainActor struct VisibleTracksCacheTests {
    private func storeWith(_ fx: Fixture) async -> Store {
        let s = makeStore()
        await s.add([fx.root]).value
        return s
    }

    @Test func stableWithoutChanges() async throws {
        let fx = try Fixture(["a.mp3", "b.mp3", "c.mp3"])
        defer { fx.remove() }
        let s = await storeWith(fx)
        let first = s.visibleTracks.map(ObjectIdentifier.init)
        for _ in 0..<50 { #expect(s.visibleTracks.map(ObjectIdentifier.init) == first) }
    }

    @Test func searchFiltersAndClears() async throws {
        let fx = try Fixture(["Alpha.mp3", "Beta.mp3", "Gamma.mp3"])
        defer { fx.remove() }
        let s = await storeWith(fx)
        #expect(s.visibleTracks.count == 3)
        s.trackSearch = "beta"
        #expect(names(s.visibleTracks) == ["Beta.mp3"], "search must not return a stale cached list")
        s.trackSearch = ""
        #expect(s.visibleTracks.count == 3)
    }

    @Test func selectedScopeFollowsCheckmarks() async throws {
        let fx = try Fixture(["a.mp3", "b.mp3", "c.mp3"])
        defer { fx.remove() }
        let s = await storeWith(fx)
        for t in s.tracks { t.isChecked = false }
        s.musicScope = .selected
        #expect(s.visibleTracks.isEmpty)
        s.tracks[1].isChecked = true
        #expect(names(s.visibleTracks) == ["b.mp3"], "checking a track must refresh the cached list")
        s.tracks[1].isChecked = false
        #expect(s.visibleTracks.isEmpty)
        s.musicScope = .all
        #expect(s.visibleTracks.count == 3)
    }

    @Test func sortingAscendingDescendingAndBack() async throws {
        let fx = try Fixture(["b.mp3", "c.mp3", "a.mp3"])
        defer { fx.remove() }
        let s = await storeWith(fx)
        let original = names(s.visibleTracks)
        s.toggleSort(.title)
        #expect(names(s.visibleTracks) == ["a.mp3", "b.mp3", "c.mp3"])
        s.toggleSort(.title)
        #expect(names(s.visibleTracks) == ["c.mp3", "b.mp3", "a.mp3"])
        s.toggleSort(.title)
        #expect(s.trackSort == nil)
        #expect(names(s.visibleTracks) == original, "third click restores the order of adding")
    }

    @Test func addingAndRemovingTracksRefreshesList() async throws {
        let fx = try Fixture(["a.mp3", "b.mp3", "later/c.mp3"])
        defer { fx.remove() }
        let s = makeStore()
        await s.add([fx.url("a.mp3"), fx.url("b.mp3")]).value
        #expect(s.visibleTracks.count == 2)
        await s.add([fx.url("later/c.mp3")]).value
        #expect(names(s.visibleTracks) == ["a.mp3", "b.mp3", "c.mp3"])
        s.removeTrack(s.tracks[0])
        #expect(names(s.visibleTracks) == ["b.mp3", "c.mp3"])
        s.clearTracks()
        #expect(s.visibleTracks.isEmpty)
    }

    @Test func ratingChangeResortsByRating() async throws {
        let fx = try Fixture(["a.mp3", "b.mp3"])
        defer { fx.remove() }
        let s = await storeWith(fx)
        s.tracks[0].rating = 20
        s.tracks[1].rating = 100
        s.toggleSort(.rating)
        let before = names(s.visibleTracks)
        s.tracks[0].rating = 100
        s.tracks[1].rating = 20
        let after = names(s.visibleTracks)
        #expect(before != after, "changing a rating must re-sort the cached list (before \(before), after \(after))")
    }
}
