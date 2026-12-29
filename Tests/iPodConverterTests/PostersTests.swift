import Foundation
import Testing
@testable import iPodConverter

// Постеры: что ищем, что считаем совпадением, вид обложки. Без сети.

@Suite struct PostersTests {
    private func film(_ title: String, year: String = "", minutes: Double = 100) -> PosterQuery? {
        PosterQuery(meta: VideoMeta(category: .film, title: title, year: year), duration: minutes * 60)
    }

    @Test func onlyRealFilmsAndSeriesAreLookedUp() {
        #expect(film("Iron Man", year: "2008") == PosterQuery(title: "Iron Man", kind: .film(year: 2008)))
        // Домашнее видео тоже «фильм» — его название никуда не отправляем.
        #expect(film("IMG_1234", minutes: 3) == nil)
        #expect(film(" ") == nil)
        #expect(PosterQuery(meta: VideoMeta(category: .musicVideo, title: "Song", artist: "Band"), duration: 9000) == nil)
        let s = VideoMeta(category: .serial, title: "Pilot", show: "Lost (2004)", season: 2, episode: 1)
        #expect(PosterQuery(meta: s, duration: 1200) == PosterQuery(title: "Lost", kind: .show(season: 2)))
        #expect(PosterQuery(meta: VideoMeta(category: .serial, title: "", show: "Unknown"), duration: 1200) == nil)
    }

    @Test func episodesOfOneSeasonShareOnePoster() {
        func q(_ s: Int, _ e: Int) -> PosterQuery? {
            PosterQuery(meta: VideoMeta(category: .serial, title: "t\(e)", show: "Naruto", season: s, episode: e), duration: 1400)
        }
        #expect(q(1, 1) == q(1, 2))
        #expect(q(1, 1)?.cacheName != q(2, 1)?.cacheName)
        #expect(PosterQuery(title: "../a/b", kind: .film(year: nil)).cacheName == "film-a-b")
    }

    @Test func titlesMatchButSequelsDoNot() {
        #expect(PosterMatch.same("Naruto Shippuuden", "Naruto: Shippūden"))
        #expect(PosterMatch.same("Rick & Morty", "Rick and Morty"))
        #expect(!PosterMatch.same("Iron Man", "Iron Man 2"))
        #expect(!PosterMatch.same("Pirates of the Caribbean", "Pirates of the Caribbean 2"))
        #expect(!PosterMatch.same("The Lord of the Rings Part II", "The Lord of the Rings Part III"))
        #expect(!PosterMatch.same("Lost", "Last"))
        #expect(PosterMatch.sameShow("Boruto", "Boruto: Naruto Next Generations"))
        #expect(!PosterMatch.sameShow("House", "House of Cards"))
    }

    @Test func exactShowWinsOverFirstResult() throws {
        let json = #"[{"show":{"id":2,"name":"Naruto: Shippūden","image":null}},{"show":{"id":1,"name":"Naruto","image":{"original":"https://x/1.jpg"}}}]"#
        let shows = try JSONDecoder().decode([PosterMatch.Hit].self, from: Data(json.utf8)).map(\.show)
        #expect(PosterMatch.pickShow("naruto", shows)?.id == 1)
        #expect(PosterMatch.pickShow("Bleach", shows) == nil)
        let seasons = try JSONDecoder().decode([PosterMatch.Season].self, from: Data(#"[{"number":1,"image":null},{"number":2,"image":{"original":"s2"}}]"#.utf8))
        #expect(PosterMatch.seasonImage(2, seasons) == "s2")
        #expect(PosterMatch.seasonImage(1, seasons) == nil)
    }

    private func page(_ i: Int, _ title: String, _ about: String?, _ size: (Int, Int)? = (260, 384)) -> PosterMatch.WikiPage {
        PosterMatch.WikiPage(index: i, title: title, description: about,
                             original: size.map { .init(source: "p\(i)", width: $0.0, height: $0.1) }, thumbnail: nil)
    }

    @Test func filmIsNotAGameOrAnotherYear() {
        // Ответ Википедии на «Need for Speed 2014 film» (2026-12-29): статья о фильме и об игре.
        let nfs = [page(2, "Need for Speed", "Racing video game franchise"), page(1, "Need for Speed (film)", "2014 film by Scott Waugh")]
        #expect(PosterMatch.pickFilm("Need for Speed", year: 2014, nfs) == "p1")
        #expect(PosterMatch.pickFilm("Need for Speed", year: 1994, nfs) == nil)
        #expect(PosterMatch.pickFilm("Iron Man", year: nil, [page(1, "Iron Man 2", "2010 film"), page(2, "Iron Man", "Marvel Comics superhero")]) == nil)
        #expect(PosterMatch.pickFilm("Железный человек", year: 2008, [page(1, "Железный человек (фильм, 2008)", "фильм 2008 года")]) == "p1")
        // Кадр или афиша поперёк — не постер.
        #expect(PosterMatch.pickFilm("Dune", year: 2021, [page(1, "Dune (2021 film)", "film", (800, 400)), page(2, "Dune (2021 film)", "film", nil)]) == nil)
        #expect(PosterMatch.wiki(for: "Dune").lang == "en")
        #expect(PosterMatch.wiki(for: "Дюна").lang == "ru")
        #expect(PosterMatch.wiki(for: "Їжак").lang == "uk")
    }

    @Test func anyPictureBecomesBaselineJPEG() async throws {
        let ffmpeg = try #require(FFmpeg.tool("ffmpeg"))
        func picture(_ w: Int, _ h: Int) async throws -> Data {
            try await FFmpeg.capture(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "color=red:s=\(w)x\(h),format=rgba", "-frames:v", "1",
                                              "-f", "image2pipe", "-c:v", "png", "-"])
        }
        let big = try #require(await FFmpeg.coverJPEG(picture(1000, 1500)))
        #expect(Array(big.prefix(3)) == [0xFF, 0xD8, 0xFF])
        let h = try #require(JPEGHeader(big))
        #expect(h.baseline && h.width == 400 && h.height == 600)
        // Маленький постер не растягиваем.
        let small = try #require(await FFmpeg.coverJPEG(picture(260, 384)))
        #expect(JPEGHeader(small)?.width == 260 && JPEGHeader(small)?.height == 384)
        #expect(await FFmpeg.coverJPEG(Data("не картинка".utf8)) == nil)
    }

    @Test func emptyTitleFallsBackToFileName() {
        let a = FFmpeg.arguments(input: URL(fileURLWithPath: "/in/My Clip.mkv"), output: URL(fileURLWithPath: "/out/a.m4v"),
                                 info: media(), settings: IPodModel.classic55G.settings(max: false), cover: nil,
                                 meta: VideoMeta(category: .film, title: ""))
        #expect(a.contains("title=My Clip"))
    }
}
