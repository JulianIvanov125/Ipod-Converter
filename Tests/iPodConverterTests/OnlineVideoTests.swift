import Foundation
import Testing
@testable import iPodConverter

// Загрузка по ссылке (yt-dlp): теги из метаданных, разбор вывода, аргументы, контрольные суммы.

@Suite struct OnlineMetaTests {
    @Test func youTubeMusicMetadataWins() {
        let i = OnlineVideoInfo(id: "x", title: "Whatever (Official Video)", track: "Song", artist: "Band, Other",
                                artists: ["Band", "Other"], channel: "BandVEVO", duration: 200, uploadDate: "20190102", releaseYear: 2018)
        #expect(OnlineMeta.meta(i) == VideoMeta(category: .musicVideo, title: "Song", artist: "Band", year: "2018"))
    }

    @Test func artistDashSongFromTitle() {
        let i = OnlineVideoInfo(id: "x", title: "Daft Punk - Around the World (Official Music Video)", channel: "Daft Punk",
                                duration: 240, uploadDate: "20090101")
        #expect(OnlineMeta.meta(i) == VideoMeta(category: .musicVideo, title: "Around the World", artist: "Daft Punk", year: "2009"))
    }

    @Test func realOfficialVideoWithoutTrackFields() {
        // Так YouTube отдаёт официальный клип (проверено yt-dlp -J 2026-12-21): track/artist пустые, категория Music.
        let i = OnlineVideoInfo(id: "dQw4w9WgXcQ", title: "Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)",
                                channel: "Rick Astley", duration: 213, uploadDate: "20091025", categories: ["Music"])
        #expect(OnlineMeta.meta(i) == VideoMeta(category: .musicVideo, title: "Never Gonna Give You Up", artist: "Rick Astley", year: "2009"))
    }

    @Test func shortVideoIsClipByChannel() {
        let i = OnlineVideoInfo(id: "jNQXAC9IVRw", title: "Me at the zoo", channel: "jawed", duration: 19,
                                uploadDate: "20050424", categories: ["Film & Animation"])
        #expect(OnlineMeta.meta(i) == VideoMeta(category: .musicVideo, title: "Me at the zoo", artist: "jawed", year: "2005"))
    }

    @Test func topicChannelAndVevoAreCleaned() {
        #expect(OnlineMeta.cleanChannel("Adele - Topic") == "Adele")
        #expect(OnlineMeta.cleanChannel("TaylorSwiftVEVO") == "TaylorSwift")
        #expect(OnlineMeta.cleanChannel("VEVO") == "VEVO")
        let i = OnlineVideoInfo(id: "x", title: "Hello", channel: "Adele - Topic", duration: 300, categories: ["Music"])
        #expect(OnlineMeta.meta(i).artist == "Adele")
    }

    @Test func titleMarkersRemoved() {
        #expect(OnlineMeta.cleanTitle("Song [Official Video]") == "Song")
        #expect(OnlineMeta.cleanTitle("Song (Lyric Video) (HD)") == "Song")
        #expect(OnlineMeta.cleanTitle("Song | Official Music Video") == "Song")
        #expect(OnlineMeta.cleanTitle("Song (feat. Someone)") == "Song (feat. Someone)")
        #expect(OnlineMeta.cleanTitle("Song (Live at Wembley)") == "Song (Live at Wembley)")
    }

    @Test func longVideoIsFilmUnlessMusic() {
        let film = OnlineVideoInfo(id: "x", title: "Big Buck Bunny", channel: "Blender", duration: 3600, uploadDate: "20140110")
        #expect(OnlineMeta.meta(film) == VideoMeta(category: .film, title: "Big Buck Bunny", year: "2014"))
        let concert = OnlineVideoInfo(id: "x", title: "Full concert", channel: "Band", duration: 3600, categories: ["Music"])
        #expect(OnlineMeta.meta(concert).category == .musicVideo)
        // Длинный «Артист - Название» без категории Music — не клип.
        let talk = OnlineVideoInfo(id: "x", title: "Lex - Interview", channel: "Lex", duration: 7200)
        #expect(OnlineMeta.meta(talk).category == .film)
    }

    @Test func episodeTitleIsSeries() {
        let i = OnlineVideoInfo(id: "x", title: "My Show S02E05 The Return", channel: "Ch", duration: 1500)
        let m = OnlineMeta.meta(i)
        #expect(m.category == .serial)
        #expect(m.season == 2 && m.episode == 5)
    }

    @Test func decodesInfoJSON() throws {
        let json = #"{"id":"abc","title":"T","channel":"C","duration":19,"upload_date":"20050424","categories":["Music"],"release_year":null,"webpage_url":"https://www.youtube.com/watch?v=abc","formats":[]}"#
        let i = try JSONDecoder().decode(OnlineVideoInfo.self, from: Data(json.utf8))
        #expect(i.id == "abc" && i.duration == 19 && i.uploadDate == "20050424" && i.categories == ["Music"])
    }

    @Test func yearTagForClip() {
        let args = FFmpeg.metadataArguments(VideoMeta(category: .musicVideo, title: "S", artist: "A", year: "2009"))
        #expect(args.contains("date=2009"))
        #expect(!FFmpeg.metadataArguments(VideoMeta(category: .musicVideo, title: "S", artist: "A")).contains { $0.hasPrefix("date=") })
    }
}

@Suite struct YTDLPTests {
    @Test func parsesProgress() {
        #expect(YTDLP.parse("[dl] 512 1024 NA") == .progress(0.5))
        #expect(YTDLP.parse("[dl] 300 NA 1200.5") == .progress(300 / 1200.5))
        #expect(YTDLP.parse("[dl] 300 NA NA") == nil)
        #expect(YTDLP.parse("[dl] 2048 1024 NA") == .progress(1))
    }

    @Test func parsesItemFileAndError() {
        #expect(YTDLP.parse("[item] 2 10 Song - with spaces") == .item(index: 2, count: 10, title: "Song - with spaces"))
        #expect(YTDLP.parse("[item] NA NA Title") == .item(index: 0, count: 0, title: "Title"))
        #expect(YTDLP.parse("[file] jNQXAC9IVRw /tmp/a b/Me at the zoo [jNQXAC9IVRw].mp4")
                == .file(id: "jNQXAC9IVRw", path: "/tmp/a b/Me at the zoo [jNQXAC9IVRw].mp4"))
        #expect(YTDLP.parse("ERROR: [youtube] BaW_jenozKc: This video is unavailable") == .error("This video is unavailable"))
        #expect(YTDLP.parse("WARNING: something") == nil)
    }

    @Test func playlistOrSingleVideo() {
        #expect(YTDLP.isPlaylistOnly("https://www.youtube.com/playlist?list=PL123"))
        #expect(!YTDLP.isPlaylistOnly("https://www.youtube.com/watch?v=abc&list=PL123"))
        #expect(!YTDLP.isPlaylistOnly("https://youtu.be/abc?list=PL123"))
        #expect(!YTDLP.isPlaylistOnly("https://www.youtube.com/watch?v=abc"))
        let a = YTDLP.arguments(link: "https://www.youtube.com/watch?v=abc&list=PL1", folder: URL(fileURLWithPath: "/tmp/d"), ffmpegDir: "/x", js: nil)
        #expect(a.contains("--no-playlist") && !a.contains("--yes-playlist"))
        #expect(a.suffix(2) == ["--", "https://www.youtube.com/watch?v=abc&list=PL1"])
        #expect(a.contains("--ffmpeg-location") && !a.contains("--js-runtimes"))
        #expect(a.contains("/tmp/d") && a.contains("temp:.meta/tmp"), "unfinished parts stay out of the visible folder")
        let p = YTDLP.arguments(link: "https://www.youtube.com/playlist?list=PL1", folder: URL(fileURLWithPath: "/tmp/d"), ffmpegDir: nil, js: ("node", "/usr/bin/node"))
        let k = YTDLP.arguments(link: "https://youtu.be/abc", folder: URL(fileURLWithPath: "/tmp/d"), ffmpegDir: nil, js: nil, upTo4K: true, av1: true)
        #expect(k[k.firstIndex(of: "-f")! + 1].hasPrefix("bv*[height>1440][height<=2160][dynamic_range=?SDR][vcodec^=av01]") && k.contains("--force-overwrites"))
        #expect(!a.contains("--force-overwrites"))
        #expect(p.contains("--yes-playlist") && p.contains("node:/usr/bin/node") && !p.contains("--ffmpeg-location"))
    }

    @Test func picksResolutionFirstThenAV1() {
        let f = YTDLP.formats(upTo4K: false, av1: true).components(separatedBy: "/")
        #expect(f[0].hasPrefix("bv*[height>720][height<=1080]") && f[0].contains("av01"))
        #expect(f[1].hasPrefix("bv*[height>720][height<=1080]") && f[1].contains("avc1"))   // 1080p H.264 лучше, чем 720p AV1
        #expect(f[2].hasPrefix("bv*[height>480][height<=720]") && f[2].contains("av01"))
        #expect(f.last == "b" && !f.joined().contains("2160"))
        // Mac без декодера AV1 (M1, M2): только H.264, как раньше.
        let old = YTDLP.formats(upTo4K: false, av1: false)
        #expect(old.hasPrefix("bv*[height<=1080][vcodec^=avc1]") && !old.contains("av01"))
        #expect(!YTDLP.formats(upTo4K: true, av1: false).contains("av01"))
    }

    @Test func linksAreRecognised() {
        #expect(YTDLP.isLink("https://www.youtube.com/watch?v=abc"))
        #expect(YTDLP.isLink("  http://youtu.be/abc \n"))
        #expect(!YTDLP.isLink("youtube.com/watch?v=abc"))
        #expect(!YTDLP.isLink("file:///etc/passwd"))
        #expect(!YTDLP.isLink("hello"))
    }

    @Test func checksumLookup() {
        let sums = """
        4ecf269cf8d492df9a1e5c8b52658a2b531bb18cb7739045229707fa3d8c76b6  yt-dlp.exe
        57fb976d662123be366065e364f0f4a8924007c2988c7b1ca3b309201333cc7a  yt-dlp_linux
        1f5896e8d8f6a29c97ce1b9831923284cbe852d086a52b9d7286065e5bbed619  yt-dlp_macos
        aaaa  yt-dlp_macos.zip
        """
        #expect(YTDLP.checksum(in: sums, for: "yt-dlp_macos") == "1f5896e8d8f6a29c97ce1b9831923284cbe852d086a52b9d7286065e5bbed619")
        #expect(YTDLP.checksum(in: sums, for: "yt-dlp_linux")?.hasPrefix("57fb") == true)
        #expect(YTDLP.checksum(in: sums, for: "yt-dlp_macos.zip") == nil)   // не 64 знака
        #expect(YTDLP.checksum(in: sums, for: "yt-dlp_linux_aarch64") == nil)
    }

    @Test func retryOnlyOnForbiddenBeforeAnyFile() {
        let e403 = "unable to download video data: HTTP Error 403: Forbidden"
        #expect(YTDLP.shouldRetry(error: e403, filesDone: 0, attempt: 0))
        #expect(YTDLP.shouldRetry(error: e403, filesDone: 0, attempt: 1))
        #expect(!YTDLP.shouldRetry(error: e403, filesDone: 0, attempt: YTDLP.retryDelays.count))   // попытки кончились
        #expect(!YTDLP.shouldRetry(error: e403, filesDone: 1, attempt: 0))   // часть плейлиста уже скачана
        #expect(!YTDLP.shouldRetry(error: "This video is unavailable", filesDone: 0, attempt: 0))
        #expect(!YTDLP.shouldRetry(error: nil, filesDone: 0, attempt: 0))
    }
}
