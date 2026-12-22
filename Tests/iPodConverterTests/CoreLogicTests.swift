import Foundation
import Testing
@testable import iPodConverter

// Юнит-тесты общей логики (Mac, Linux, Windows-движок): без ffmpeg, интерфейса и файлов на диске.
// Запуск на Mac без Xcode: ./run_tests.sh (Swift Testing; XCTest в Command Line Tools не собирается).

// MARK: - Помощники

private func media(w: Int = 1920, h: Int = 1080, kbps: Int? = 5000, duration: Double = 60, audio: Bool = true) -> MediaInfo {
    MediaInfo(duration: duration, width: w, height: h, displayWidth: w, displayHeight: h, videoCodec: "h264",
              fps: 30, videoBitrate: kbps.map { $0 * 1000 }, hasAudio: audio, audioCodec: audio ? "aac" : nil,
              fileSize: 1, title: nil, artist: nil, coverStreamIndex: nil)
}

// MARK: - Пресеты iPod

@Suite struct PresetTests {
    @Test func standardSizesFitEachModel() {
        let expected: [IPodModel: (Int, Int)] = [
            .classic5G: (320, 240), .classic55G: (320, 240), .classic6G: (320, 240), .nano3: (320, 240),
            .nano5: (376, 240), .nano7: (432, 240), .touch1: (480, 320), .touch4: (960, 640), .touch5: (1136, 640),
        ]
        for (m, size) in expected {
            let s = m.settings(max: false)
            #expect((s.w, s.h) == size, "\(m)")
            #expect(!s.isMax, "\(m)")
        }
    }

    @Test func maximumOnlyWhereSupported() {
        for m in IPodModel.allCases {
            let s = m.settings(max: true)
            #expect(s.isMax == m.supportsMax, "\(m)")
            if !m.supportsMax { #expect(s == m.settings(max: false), "\(m): Maximum must fall back to Standard") }
        }
        #expect(IPodModel.nano7.settings(max: true).w == 720)
        #expect(IPodModel.nano7.settings(max: true).profile == "main")
        #expect(IPodModel.nano5.settings(max: true).profile == "baseline")
        #expect(IPodModel.classic5G.supportsMax == false)
        #expect(IPodModel.classic55G.supportsMax == false, "640 artefacts on a real 5.5G")
    }

    @Test func bitrateLimitsAreConsistent() {
        for m in IPodModel.allCases {
            for max in [false, true] {
                let s = m.settings(max: max)
                #expect(s.videoKbps <= s.maxrateKbps, "\(m) max=\(max)")
                #expect(s.maxrateKbps <= s.bufsizeKbps, "\(m) max=\(max)")
                #expect(s.w % 2 == 0 && s.h % 2 == 0, "H.264 needs even sizes: \(m)")
            }
        }
        // 5G/5.5G: Baseline Level 1.3, не выше 768 кбит/с (спецификация Apple)
        let s5 = IPodModel.classic5G.settings(max: false)
        #expect(s5.level == "1.3" && s5.maxrateKbps <= 768)
        // Буфер не больше потолка: иначе на склейках за секунду уходит до 2× потолка — декодер 5.5G сбоит.
        #expect(s5.bufsizeKbps <= s5.maxrateKbps && s5.safeDecoder)
        #expect(IPodModel.classic55G.settings(max: false) == s5)
        #expect(!IPodModel.nano7.settings(max: false).safeDecoder)
    }

    @Test func safeDecoderSizesAreMultiplesOf16() {
        let s = IPodModel.classic55G.settings(max: false)
        for (w, h) in [(1920, 1080), (1280, 720), (640, 480), (1080, 1920), (720, 576), (333, 211)] {
            let o = s.outputSize(for: media(w: w, h: h))
            #expect(o.w % 16 == 0 && o.h % 16 == 0, "\(w)×\(h) → \(o.w)×\(o.h)")
            #expect(o.w <= 320 && o.h <= 240)
        }
        #expect(s.outputSize(for: media(w: 1920, h: 1080)) == (320, 176))
        #expect(s.outputSize(for: media(w: 640, h: 480)) == (320, 240))
        #expect(s.outputSize(for: media(w: 638, h: 360)) == (320, 176), "319.99 px must not round down to 304")
        // Свой размер в «Выходе» — обычный режим
        var o = VideoOverride(); o.resolution = .hd720
        #expect(!o.apply(to: s).safeDecoder)
    }

    @Test func cappedBitrateFollowsSource() {
        let s = IPodModel.nano7.settings(max: true)   // 2000 / 2500 / 5000
        // Тихий источник 800 кбит/с → 1040 (×1.3), пропорционально maxrate/bufsize
        let low = s.cappedBitrate(for: media(kbps: 800))
        #expect(low.videoKbps == 1040)
        #expect(low.maxrateKbps >= low.videoKbps && low.bufsizeKbps >= low.maxrateKbps)
        // Совсем низкий — не ниже 500
        #expect(s.cappedBitrate(for: media(kbps: 100)).videoKbps == 500)
        // Высокий источник и неизвестный битрейт — пресет без изменений
        #expect(s.cappedBitrate(for: media(kbps: 20000)) == s)
        #expect(s.cappedBitrate(for: media(kbps: nil)) == s)
        #expect(s.cappedBitrate(for: nil) == s)
    }

    @Test func outputSizeKeepsAspectAndEvenNumbers() {
        let s = IPodModel.nano7.settings(max: true)   // 720×480
        let wide = s.outputSize(for: media(w: 1920, h: 1080))
        #expect(wide.w == 720 && wide.h == 404)
        let tall = s.outputSize(for: media(w: 1080, h: 1920))
        #expect(tall.h == 480 && tall.w == 270)
        // Не увеличивает маленькое видео
        let small = s.outputSize(for: media(w: 320, h: 240))
        #expect(small.w == 320 && small.h == 240)
        let odd = s.outputSize(for: media(w: 333, h: 211))
        #expect(odd.w % 2 == 0 && odd.h % 2 == 0)
    }

    @Test func sizeEstimateGrowsWithDuration() {
        let s = IPodModel.classic55G.settings(max: false)
        let one = s.estimatedBytes(for: media(duration: 60))
        let two = s.estimatedBytes(for: media(duration: 120))
        #expect(one > 0 && two > one)
        #expect(s.estimatedBytes(for: media(duration: 60, audio: false)) < one)
    }
}

// MARK: - Сериалы

@Suite struct SeriesParserTests {
    private func parse(_ name: String, parent: String? = nil, grand: String? = nil) -> EpisodeGuess? {
        SeriesParser.parse(fileName: name, parentFolder: parent, grandparentFolder: grand)
    }

    @Test(arguments: [
        ("Lost.S01E02.720p.mkv", "Lost", 1, 2),
        ("Lost - 1x02 - Pilot.avi", "Lost", 1, 2),
        ("The Office S03E14.mp4", "The Office", 3, 14),
    ])
    func standardPatterns(_ file: String, _ show: String, _ season: Int, _ episode: Int) {
        let g = parse(file)
        #expect(g?.season == season, "\(file)")
        #expect(g?.episode == episode, "\(file)")
        #expect(g?.show.localizedCaseInsensitiveContains(show) == true, "\(file): \(g?.show ?? "nil")")
    }

    @Test func russianAndUkrainianWords() {
        let ru = parse("Сезон 1 Серия 2.mkv", parent: "Друзья")
        #expect(ru?.season == 1 && ru?.episode == 2)
        let uk = parse("1 сезон 2 серія.mkv", parent: "Друзі")
        #expect(uk?.season == 1 && uk?.episode == 2)
    }

    @Test func doubleEpisodeUsesFirstNumber() {
        let g = parse("Show - 101-102 [720p].mkv")
        #expect(g != nil)
        #expect(g?.episode == 101 || (g?.season == 1 && g?.episode == 1), "got \(String(describing: g))")
    }

    @Test func filmIsNotAnEpisode() {
        #expect(parse("Old Movie (1999).avi") == nil)
        #expect(parse("Vertical Video.mp4") == nil)
    }
}

// MARK: - Дубли

@Suite struct DuplicateKeyTests {
    @Test func cleanTitleDropsDownloadTails() {
        let f = { (s: String) in DuplicateFinder.norm(DuplicateFinder.cleanVideoTitle(s)) }
        let base = f("Genie in a Bottle")
        #expect(f("Genie in a Bottle (Official Video)") == base)
        #expect(f("Genie in a Bottle (Official Music Video)") == base)
        #expect(f("Genie in a Bottle_ipod5g_480") == base)
        #expect(f("Genie in a Bottle [iPod nano 7]") == base)
        #expect(f("Genie in a Bottle [HD]") == base)
        #expect(f("Genie in a Bottle (Remix)") != base, "a remix is a different video")
    }

    @Test func videoKeysByCategory() {
        let mv = VideoMeta(category: .musicVideo, title: "Clip (Official Video)", artist: "Band")
        let mv2 = VideoMeta(category: .musicVideo, title: "Clip", artist: "band")
        #expect(DuplicateFinder.baseVideoKey(mv) == DuplicateFinder.baseVideoKey(mv2))
        let other = VideoMeta(category: .musicVideo, title: "Clip", artist: "Other Band")
        #expect(DuplicateFinder.baseVideoKey(mv) != DuplicateFinder.baseVideoKey(other))

        let film1999 = VideoMeta(category: .film, title: "Movie", year: "1999")
        let film2005 = VideoMeta(category: .film, title: "Movie", year: "2005")
        #expect(DuplicateFinder.baseVideoKey(film1999) != DuplicateFinder.baseVideoKey(film2005), "remakes differ by year")

        let ep = VideoMeta(category: .serial, title: "x", show: "Lost", season: 1, episode: 2)
        let ep2 = VideoMeta(category: .serial, title: "y", show: "lost", season: 1, episode: 2)
        let ep3 = VideoMeta(category: .serial, title: "x", show: "Lost", season: 1, episode: 3)
        #expect(DuplicateFinder.baseVideoKey(ep) == DuplicateFinder.baseVideoKey(ep2))
        #expect(DuplicateFinder.baseVideoKey(ep) != DuplicateFinder.baseVideoKey(ep3))

        #expect(DuplicateFinder.baseVideoKey(VideoMeta(category: .musicVideo, title: "")) == nil)
        #expect(DuplicateFinder.baseVideoKey(VideoMeta(category: .serial, title: "x", show: "")) == nil)
    }
}

// MARK: - Имена файлов

@Suite struct OutputNamingTests {
    let root = URL(fileURLWithPath: "/tmp/iPod Converter Video", isDirectory: true)

    @Test func foldersAndNamesPerCategory() {
        let fb = URL(fileURLWithPath: "/x/source.mkv")
        let (mvDir, mvName) = OutputNaming.destination(for: VideoMeta(category: .musicVideo, title: "Clip", artist: "Band"),
                                                       videoRoot: root, fallback: fb)
        #expect(mvDir.lastPathComponent == VideoCategory.musicVideo.folderName)
        #expect(mvName == "Band - Clip")

        let (_, filmName) = OutputNaming.destination(for: VideoMeta(category: .film, title: "Movie", year: "1999"),
                                                     videoRoot: root, fallback: fb)
        #expect(filmName == "Movie (1999)")

        let (epDir, epName) = OutputNaming.destination(
            for: VideoMeta(category: .serial, title: "Pilot", show: "Lost", season: 1, episode: 2), videoRoot: root, fallback: fb)
        #expect(epName.contains("S01E02"))
        #expect(epDir.path.contains("Lost"))
    }

    @Test func unsafeCharactersAreReplaced() {
        let s = OutputNaming.safe(#"AC/DC: Back? *In* "Black" <live>|"#)
        for c in #"/:\?%*|"<>"# { #expect(!s.contains(c), "still has \(c)") }
        #expect(s.contains("AC") && s.contains("DC"))
    }

    @Test func uniqueURLAddsNumber() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ipc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = OutputNaming.uniqueURL(in: dir, base: "Clip [iPod nano 7]", ext: "m4v")
        #expect(first.lastPathComponent == "Clip [iPod nano 7].m4v")
        try Data().write(to: first)
        let second = OutputNaming.uniqueURL(in: dir, base: "Clip [iPod nano 7]", ext: "m4v")
        #expect(second != first)
        #expect(second.lastPathComponent.hasPrefix("Clip [iPod nano 7]"))
    }

    @Test func durationFormat() {
        #expect(Fmt.duration(0) == "0:00")
        #expect(Fmt.duration(59.6) == "1:00")
        #expect(Fmt.duration(3600 + 62) == "1:01:02")
    }
}

// MARK: - Поиск

@Suite struct TrackSearchTests {
    @Test func latinFindsCyrillic() {
        #expect(TrackSearch.matches("kino", in: ["Кино"]))
        #expect(TrackSearch.matches("tsoy", in: ["Виктор Цой"]))
        #expect(TrackSearch.matches("Кино", in: ["Kino"]))
    }

    @Test func wrongKeyboardLayout() {
        #expect(TrackSearch.swapLayout("rbyj") == "кино")
        #expect(TrackSearch.swapLayout("кино") == "rbyj")
        #expect(TrackSearch.matches("rbyj", in: ["Кино"]))
    }

    @Test func allWordsMustMatch() {
        #expect(TrackSearch.matches("kino gruppa", in: ["Кино", "Группа крови"]))
        #expect(!TrackSearch.matches("kino zemfira", in: ["Кино", "Группа крови"]))
        #expect(TrackSearch.matches("", in: ["Кино"]))
    }

    @Test func foldIgnoresCaseAndDiacritics() {
        #expect(TrackSearch.fold("Mötley Crüe") == TrackSearch.fold("motley crue"))
        #expect(TrackSearch.fold("  ") == "")
    }
}

// MARK: - Оценки и версии

@Suite struct RatingAndVersionTests {
    @Test func ratingScales() {
        #expect(RatingReader.fromTags(["rating": "5"]) == 100)
        #expect(RatingReader.fromTags(["rating": "3"]) == 60)
        #expect(RatingReader.fromTags(["rating": "80"]) == 80)
        #expect(RatingReader.fromTags(["fmps_rating": "0.6"]) == 60)
        #expect(RatingReader.fromTags(["rating": "0.4"]) == 40)
        // Десятичная запятая (так пишут теги в локалях с запятой) — та же шкала 0–1.
        #expect(RatingReader.fromTags(["rating": "0,4"]) == 40)
        #expect(RatingReader.fromTags(["rating": "0"]) == nil)
        #expect(RatingReader.fromTags(["title": "x"]) == nil)
    }

    @Test func popmThresholds() {
        #expect(RatingReader.fromPOPM(0) == nil)
        #expect(RatingReader.fromPOPM(1) == 20)
        #expect(RatingReader.fromPOPM(64) == 40)
        #expect(RatingReader.fromPOPM(128) == 60)
        #expect(RatingReader.fromPOPM(196) == 80)
        #expect(RatingReader.fromPOPM(255) == 100)
    }

    @Test func versionComparison() {
        #expect(AppVersion.isNewer("1.5.10", than: "1.5.9"))
        #expect(AppVersion.isNewer("1.6", than: "1.5.9"))
        #expect(!AppVersion.isNewer("1.5", than: "1.5.0"))
        #expect(!AppVersion.isNewer("1.5.3", than: "1.5.4"))
        #expect(!AppVersion.isNewer("1.5.4", than: "1.5.4"))
    }
}

// MARK: - Аргументы ffmpeg

@Suite struct FFmpegArgumentsTests {
    private func args(_ m: IPodModel, max: Bool = false, info: MediaInfo = media(), cover: Bool = false,
                      meta: VideoMeta? = nil, ipod: String? = nil, prepared: Bool = false) -> [String] {
        FFmpeg.arguments(input: URL(fileURLWithPath: "/in/clip.mkv"), output: URL(fileURLWithPath: "/out/clip.m4v"),
                         info: info, settings: m.settings(max: max),
                         cover: cover ? URL(fileURLWithPath: "/tmp/cover.jpg") : nil, meta: meta, ipod: ipod,
                         preparedAudio: prepared ? URL(fileURLWithPath: "/tmp/audio.m4a") : nil)
    }

    private func value(_ a: [String], after flag: String) -> String? {
        a.firstIndex(of: flag).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }

    @Test func h264ProfileLevelAndRateLimits() {
        let a = args(.nano5)
        #expect(value(a, after: "-c:v:0") == "libx264")
        #expect(value(a, after: "-profile:v:0") == "baseline")
        #expect(value(a, after: "-level:v:0") == "3.0")
        #expect(value(a, after: "-refs:v:0") == "1", "Baseline: single reference frame for old iPods")
        #expect(!a.contains("-x264-params:v:0"))
        #expect(a.last == "/out/clip.m4v")
        #expect(value(a, after: "-f") == "ipod")
    }

    @Test func classic5GUsesSafeDecoderPath() {
        let a = args(.classic55G)
        #expect(value(a, after: "-profile:v:0") == "baseline")
        #expect(value(a, after: "-level:v:0") == "1.3")
        #expect(value(a, after: "-g:v:0") == "48")
        #expect(value(a, after: "-filter:v:0")?.contains("scale=320:176") == true)
        #expect(value(a, after: "-filter:v:0")?.contains("unsharp=") == true)
        if FFmpeg.hasVideoToolboxH264 {
            #expect(value(a, after: "-c:v:0") == "h264_videotoolbox")
            #expect(value(a, after: "-b:v:0") == "640k")
            #expect(!a.contains("-constant_bit_rate:v:0"))   // CBR давал всплески до 1,5 Мбит/с — 5.5G подвисал
        }
        #expect(value(a, after: "-maxrate:v:0") == "768k")
        #expect(value(a, after: "-bufsize:v:0") == "768k")
        if !FFmpeg.hasVideoToolboxH264 {
            #expect(value(a, after: "-c:v:0") == "libx264")
            #expect(value(a, after: "-x264-params:v:0")?.contains("p8x8") == true)
        }
        #expect(value(a, after: "-ar") == "44100")
        #expect(value(a, after: "-filter:a:0")?.contains("limit=0.708") == true)
    }

    @Test func clipsFill5GScreen() {
        let s = IPodModel.classic55G.settings(max: false)
        #expect(!s.forClip(.film).fillScreen && !s.forClip(nil).fillScreen, "films keep their full width")
        #expect(!IPodModel.nano7.settings(max: false).forClip(.musicVideo).fillScreen)
        guard FFmpeg.hasVideoToolboxH264 else { return }
        var c = s.forClip(.musicVideo)
        #expect(c.fillScreen && c.maxrateKbps == 850 && c.bufsizeKbps == 850)
        #expect(c.outputSize(for: media(w: 1920, h: 1080)) == (320, 240))
        #expect(c.outputSize(for: media(w: 640, h: 480)) == (320, 240))
        #expect(!c.cropsSides(of: media(w: 640, h: 480)))
        #expect(c.outputSize(for: media(w: 1080, h: 1920)) == s.outputSize(for: media(w: 1080, h: 1920)))
        c.soften = [3: 1, 4: 6]
        let a = FFmpeg.arguments(input: URL(fileURLWithPath: "/in/a.mp4"), output: URL(fileURLWithPath: "/out/a.m4v"),
                                 info: media(), settings: c, cover: nil)
        let f = value(a, after: "-filter:v:0") ?? ""
        #expect(f.hasPrefix("crop=iw*0.75000:ih,scale=320:240"))
        #expect(f.contains("gblur=sigma=0.5:enable='between(t,1.5,1.999)'") && f.contains("gblur=sigma=2.0:enable='between(t,2.0,2.499)'"))
    }

    @Test func hotSpansFindHeavySeconds() {
        // 25 кадр/с по 4000 байт = 800 кбит/с; с 4-й секунды — 5000 байт = 1000 кбит/с
        let p = (0..<200).map { (t: Double($0) / 25, bytes: $0 >= 100 && $0 < 125 ? 5000 : 4000) }
        #expect(FFmpeg.hotSpans(p.filter { $0.t < 4 }).isEmpty)
        let hot = FFmpeg.hotSpans(p)
        #expect(hot.contains(9) && !hot.contains(3) && !hot.contains(14))
    }

    @Test func nano7MaximumIsMainWithoutRefsLimit() {
        let a = args(.nano7, max: true)
        #expect(value(a, after: "-profile:v:0") == "main")
        #expect(value(a, after: "-level:v:0") == "3.0")
        #expect(!a.contains("-refs:v:0"))
        #expect(value(a, after: "-filter:v:0")?.contains("scale=720:404") == true)
    }

    @Test func audioGetsLimiterAndStereo() {
        let a = args(.classic55G)
        #expect(value(a, after: "-filter:a:0")?.contains("alimiter") == true)
        #expect(value(a, after: "-ac") == "2")
        let silent = args(.classic55G, info: media(audio: false))
        #expect(!silent.contains("-c:a"), "no audio stream → no audio encoder")
        let prepared = args(.classic55G, prepared: true)
        #expect(value(prepared, after: "-c:a") == "copy", "pre-encoded peak-safe audio is copied")
    }

    @Test func coverIsAttachedPicture() {
        let a = args(.nano7, cover: true)
        #expect(value(a, after: "-disposition:v:1") == "attached_pic")
        #expect(a.filter { $0 == "-i" }.count == 2)
    }

    @Test func interlacedSourceIsDeinterlaced() {
        var info = media()
        info.interlaced = true
        #expect(value(args(.classic55G, info: info), after: "-filter:v:0")?.hasPrefix("yadif,") == true)
        #expect(value(args(.classic55G), after: "-filter:v:0")?.hasPrefix("yadif") == false)
    }

    @Test func musicVideoMetadataCarriesIPodAlbum() {
        let meta = VideoMeta(category: .musicVideo, title: "Clip", artist: "Band")
        let a = args(.nano7, meta: meta, ipod: "iPod nano 7")
        #expect(a.contains("media_type=6"))
        #expect(a.contains("album=iPod nano 7"), "per-iPod album keeps separate copies in Music")
        let ep = FFmpeg.metadataArguments(VideoMeta(category: .serial, title: "", show: "Lost", season: 2, episode: 5))
        #expect(ep.contains("media_type=10"))
        #expect(ep.contains("episode_id=S02E05"))
        #expect(ep.contains("title=Lost S02E05"))
    }
}

// MARK: - Клип или сериал

@Suite struct ClipVersusSeriesTests {
    /// Папка с пустыми файлами: классификатору нужны только имена соседей.
    private func folder(_ names: [String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in names { FileManager.default.createFile(atPath: dir.appendingPathComponent(n).path, contents: Data()) }
        return dir
    }

    @Test func downloadCounterIsNotAnEpisode() throws {
        // 4K Video Downloader: повторная загрузка получает « - 01», « - 02».
        let dir = try folder(["Lana Del Rey - 'Serial Killer' Front Row.mp4",
                              "Lana Del Rey - 'Serial Killer' Front Row - 01.mp4",
                              "Lana Del Rey - 'Serial Killer' Front Row - 02.mp4",
                              "BLACKPINK - ‘Pretty Savage’ 1011 SBS Inkigayo.mp4",
                              "BLACKPINK - ‘Pretty Savage’ 1011 SBS Inkigayo - 01.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["Lana Del Rey - 'Serial Killer' Front Row - 02.mp4", "BLACKPINK - ‘Pretty Savage’ 1011 SBS Inkigayo - 01.mp4"] {
            let m = VideoClassifier.guess(url: dir.appendingPathComponent(n), info: media(duration: 200))
            #expect(m.category == .musicVideo, "\(n): \(m)")
        }
        let lana = VideoClassifier.guess(url: dir.appendingPathComponent("Lana Del Rey - 'Serial Killer' Front Row - 01.mp4"),
                                         info: media(duration: 200))
        #expect(lana.artist == "Lana Del Rey")
        #expect(lana.title == "'Serial Killer' Front Row")
    }

    @Test func clipMarkerBeatsBareNumber() throws {
        // Оригинала рядом нет, но по имени видно, что это клип.
        let dir = try folder(["Sabrina Carpenter - Espresso (Official Video) - 01.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = VideoClassifier.guess(url: dir.appendingPathComponent("Sabrina Carpenter - Espresso (Official Video) - 01.mp4"),
                                      info: media(duration: 180))
        #expect(m.category == .musicVideo)
        #expect(m.artist == "Sabrina Carpenter")
    }

    @Test func markedClipWithoutArtistIsNotAFilm() throws {
        let dir = try folder(["7 rings (Official Video).mp4", "Inception 2010 1080p.mkv"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let clip = VideoClassifier.guess(url: dir.appendingPathComponent("7 rings (Official Video).mp4"), info: media(duration: 185))
        #expect(clip.category == .musicVideo && clip.title == "7 rings")
        let film = VideoClassifier.guess(url: dir.appendingPathComponent("Inception 2010 1080p.mkv"), info: media(duration: 8880))
        #expect(film.category == .film && film.year == "2010")
    }

    @Test func animeEpisodesStaySeries() throws {
        let dir = try folder(["Naruto - 05 [1080p].mkv", "Boruto - 01.mkv", "Boruto - 02.mkv"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = VideoClassifier.guess(url: dir.appendingPathComponent("Naruto - 05 [1080p].mkv"), info: media(duration: 1400))
        #expect(a.category == .serial && a.episode == 5)
        let b = VideoClassifier.guess(url: dir.appendingPathComponent("Boruto - 02.mkv"), info: media(duration: 1400))
        #expect(b.category == .serial && b.show == "Boruto" && b.episode == 2)
        // Явная серия в имени клипом не становится, даже с «feat.».
        let c = VideoClassifier.guess(url: dir.appendingPathComponent("Show feat. Guest S01E03.mkv"), info: media(duration: 600))
        #expect(c.category == .serial && c.episode == 3)
    }
}
