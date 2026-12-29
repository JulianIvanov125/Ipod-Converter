import Foundation
#if canImport(FoundationNetworking) && !os(Windows)
import FoundationNetworking
#endif

// MARK: - Что ищем и что считаем совпадением (без сети — проверяется тестами)

/// Запрос постера: фильм (название и год) или сезон сериала. Для клипов постеров не бывает.
struct PosterQuery: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case film(year: Int?), show(season: Int) }
    var title: String
    var kind: Kind

    /// Короче — не фильм, а ролик или домашнее видео: их названия в интернет не отправляем.
    static let minFilmDuration = 40.0 * 60

    init(title: String, kind: Kind) { self.title = title; self.kind = kind }

    init?(meta: VideoMeta, duration: Double) {
        switch meta.category {
        case .musicVideo: return nil
        case .film:
            let t = meta.title.trimmingCharacters(in: .whitespaces)
            guard !PosterMatch.norm(t).isEmpty, duration >= Self.minFilmDuration else { return nil }
            self.init(title: t, kind: .film(year: Int(meta.year.prefix(4))))
        case .serial:
            // «Шоу (2018)» — год из названия мешает поиску.
            let t = meta.show.replacingOccurrences(of: #"\s*\(?(19|20)\d\d\)?\s*$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !PosterMatch.norm(t).isEmpty, t != "Unknown" else { return nil }
            self.init(title: t, kind: .show(season: meta.season))
        }
    }

    /// Имя файла в кэше: одно на фильм или сезон, чтобы серии не качали один постер по кругу.
    var cacheName: String {
        let base = PosterMatch.norm(title).replacingOccurrences(of: " ", with: "-").prefix(80)
        switch kind {
        case .film(let y): return "film-\(base)" + (y.map { "-\($0)" } ?? "")
        case .show(let s): return "show-\(base)-s\(s)"
        }
    }
}

enum PosterMatch {
    /// Для сравнения: без регистра, диакритики («Shippūden» = «Shippuden») и знаков; «&» = «and».
    static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: " and ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: #"['’ʼ`]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Одно и то же название: совпадает целиком или с опечаткой («Shippuuden»). Числа должны совпасть:
    /// «Iron Man» и «Iron Man 2» — разные фильмы, и чужой постер хуже кадра из видео.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = norm(a), y = norm(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        func numbers(_ s: String) -> [Substring] {
            s.split(separator: " ").filter { w in
                w.allSatisfy(\.isNumber) || ["ii", "iii", "iv", "vi", "vii", "viii"].contains(String(w))
            }
        }
        guard numbers(x) == numbers(y) else { return false }
        return Double(distance(Array(x), Array(y))) <= Double(max(x.count, y.count)) * 0.12
    }

    /// Название сериала: целиком или до двоеточия («Boruto» = «Boruto: Naruto Next Generations»).
    static func sameShow(_ query: String, _ name: String) -> Bool {
        if same(query, name) { return true }
        guard let c = name.firstIndex(of: ":") else { return false }
        return norm(query) == norm(String(name[..<c]))
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 0..<a.count {
            var diag = row[0]
            row[0] = i + 1
            for j in 0..<b.count {
                let next = min(row[j + 1] + 1, row[j] + 1, diag + (a[i] == b[j] ? 0 : 1))
                diag = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }

    // MARK: TVmaze

    struct Show: Decodable {
        struct Image: Decodable { var original: String? }
        var id: Int
        var name: String
        var image: Image?
    }
    struct Hit: Decodable { var show: Show }
    struct Aka: Decodable { var name: String }
    struct Season: Decodable { var number: Int?; var image: Show.Image? }

    /// Точное название важнее порядка выдачи: на «Naruto» первым может прийти и продолжение.
    static func pickShow(_ query: String, _ shows: [Show]) -> Show? {
        shows.first { norm($0.name) == norm(query) } ?? shows.first { sameShow(query, $0.name) }
    }

    static func seasonImage(_ n: Int, _ seasons: [Season]) -> String? {
        seasons.first { $0.number == n }?.image?.original
    }

    // MARK: Википедия

    struct WikiPage: Decodable {
        struct Image: Decodable { var source: String; var width: Int; var height: Int }
        var index: Int
        var title: String
        var description: String?
        var original: Image?
        var thumbnail: Image?
    }
    struct WikiAnswer: Decodable {
        struct Query: Decodable { var pages: [String: WikiPage] }
        var query: Query?
    }

    /// Язык Википедии по буквам названия и слово «фильм» на нём — для запроса.
    static func wiki(for title: String) -> (lang: String, film: String) {
        let t = title.lowercased()
        guard t.range(of: #"\p{Cyrillic}"#, options: .regularExpression) != nil else { return ("en", "film") }
        return t.contains(where: { "іїєґ".contains($0) }) ? ("uk", "фільм") : ("ru", "фильм")
    }

    /// Статья именно о фильме, с тем же названием, тем же годом (±1: премьера и прокат) и вертикальной картинкой.
    static func pickFilm(_ title: String, year: Int?, _ pages: [WikiPage]) -> String? {
        for p in pages.sorted(by: { $0.index < $1.index }) {
            let bare = p.title.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
            let note = (String(p.title.dropFirst(bare.count)) + " " + (p.description ?? "")).lowercased()
            guard same(title, bare),
                  note.range(of: #"(?<!\p{L})(films?|movie|фильм|мультфильм|фільм|мультфільм)(?!\p{L})"#, options: .regularExpression) != nil,
                  let img = p.original, img.height > img.width else { continue }
            if let year, let r = note.range(of: #"(?<!\d)(19|20)\d\d(?!\d)"#, options: .regularExpression),
               let y = Int(note[r]), abs(y - year) > 1 { continue }
            // Большой оригинал не нужен: на обложку идёт до 600 px.
            return img.width > 1200 ? (p.thumbnail?.source ?? img.source) : img.source
        }
        return nil
    }
}

/// Размер и тип JPEG по заголовку. Прошивки iPod читают только обычный (baseline) JPEG.
struct JPEGHeader: Equatable {
    var width: Int
    var height: Int
    var baseline: Bool

    init?(_ d: Data) {
        let b = [UInt8](d)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var i = 2
        while i + 9 < b.count {
            guard b[i] == 0xFF else { return nil }
            let m = b[i + 1]
            if m == 0xFF { i += 1; continue }
            // SOF0…SOF15, кроме таблиц DHT (C4), JPG (C8), DAC (CC).
            if (0xC0...0xCF).contains(m), ![0xC4, 0xC8, 0xCC].contains(m) {
                height = Int(b[i + 5]) << 8 | Int(b[i + 6])
                width = Int(b[i + 7]) << 8 | Int(b[i + 8])
                baseline = m == 0xC0
                return
            }
            i += 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
        }
        return nil
    }
}

// MARK: - Поиск и кэш

/// Официальные постеры для фильмов (Википедия) и сериалов (TVmaze). Уходит только название, у фильма ещё год.
/// Не нашлось или нет сети — nil, и обложкой остаётся кадр из видео.
actor Posters {
    static let shared = Posters()

    nonisolated static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "videoPosters") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "videoPosters") }
    }

    private let folder: URL
    private var running: [PosterQuery: Task<URL?, Never>] = [:]
    private var missed: Set<PosterQuery> = []
    private var shows: [String: PosterMatch.Show] = [:]
    private var nextRequest: [String: Date] = [:]
    private var pausedUntil: [String: Date] = [:]

    init(folder: URL? = nil) {
        self.folder = folder ?? (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory).appendingPathComponent("iPod Converter/Posters", isDirectory: true)
    }

    /// JPEG постера. Одинаковые запросы (серии одного сезона) ждут одну загрузку.
    func poster(for q: PosterQuery) async -> URL? {
        let file = folder.appendingPathComponent(q.cacheName + ".jpg")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        if missed.contains(q) { return nil }
        if let t = running[q] { return await t.value }
        let t = Task { await self.fetch(q, to: file) }
        running[q] = t
        let r = await t.value
        running[q] = nil
        return r
    }

    private enum Lookup { case found(String), nothing, failed }

    private func fetch(_ q: PosterQuery, to file: URL) async -> URL? {
        let r: Lookup
        switch q.kind {
        case .film(let year): r = await film(q.title, year: year)
        case .show(let season): r = await show(q.title, season: season)
        }
        switch r {
        case .failed: return nil                       // сеть или лимит — в другой раз попробуем снова
        case .nothing: missed.insert(q); return nil
        case .found(let link):
            guard let url = URL(string: link), url.scheme == "https", let raw = await get(url),
                  let jpeg = await FFmpeg.coverJPEG(raw) else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return (try? jpeg.write(to: file, options: .atomic)) != nil ? file : nil
        }
    }

    private func film(_ title: String, year: Int?) async -> Lookup {
        let w = PosterMatch.wiki(for: title)
        var c = URLComponents(string: "https://\(w.lang).wikipedia.org/w/api.php")!
        c.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "generator", value: "search"), URLQueryItem(name: "gsrlimit", value: "8"),
            URLQueryItem(name: "gsrsearch", value: [title, year.map(String.init), w.film].compactMap { $0 }.joined(separator: " ")),
            URLQueryItem(name: "prop", value: "pageimages|description"), URLQueryItem(name: "piprop", value: "original|thumbnail"),
            URLQueryItem(name: "pithumbsize", value: "800"), URLQueryItem(name: "pilicense", value: "any"),
        ]
        guard let a: PosterMatch.WikiAnswer = await json(c.url) else { return .failed }
        let pages = a.query.map { Array($0.pages.values) } ?? []
        return PosterMatch.pickFilm(title, year: year, pages).map { .found($0) } ?? .nothing
    }

    private func show(_ title: String, season: Int) async -> Lookup {
        let key = PosterMatch.norm(title)
        var found = shows[key]
        if found == nil {
            var c = URLComponents(string: "https://api.tvmaze.com/search/shows")!
            c.queryItems = [URLQueryItem(name: "q", value: title)]
            guard let hits: [PosterMatch.Hit] = await json(c.url) else { return .failed }
            found = PosterMatch.pickShow(title, hits.map(\.show))
            // «Наруто» находит «Naruto»: сверяем с другими названиями первого результата.
            if found == nil, let first = hits.first?.show {
                guard let akas: [PosterMatch.Aka] = await json(URL(string: "https://api.tvmaze.com/shows/\(first.id)/akas"))
                else { return .failed }
                if akas.contains(where: { PosterMatch.sameShow(title, $0.name) }) { found = first }
            }
            guard let found else { return .nothing }
            shows[key] = found
        }
        guard let found else { return .nothing }
        guard let seasons: [PosterMatch.Season] = await json(URL(string: "https://api.tvmaze.com/shows/\(found.id)/seasons"))
        else { return .failed }
        return (PosterMatch.seasonImage(season, seasons) ?? found.image?.original).map { .found($0) } ?? .nothing
    }

    // MARK: Сеть

    private func json<T: Decodable>(_ url: URL?) async -> T? {
        guard let url, let d = await get(url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    /// Не чаще двух запросов в секунду на сайт; на «слишком часто» (429) — одна пауза и повтор.
    /// Сайт недоступен — минуту его не трогаем, чтобы пачка без сети не ждала на каждом файле.
    private func get(_ url: URL) async -> Data? {
        #if os(Windows)
        return nil      // сеть на Windows — у окна, а не у движка
        #else
        let host = url.host ?? ""
        for attempt in 0..<2 {
            if let p = pausedUntil[host], p > Date() { return nil }
            let at = max(Date(), nextRequest[host] ?? .distantPast)
            nextRequest[host] = at.addingTimeInterval(0.5)
            let wait = at.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue("iPodConverter/1.0", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse else {
                pausedUntil[host] = Date().addingTimeInterval(60)
                return nil
            }
            if http.statusCode == 200 { return data.count < 30_000_000 ? data : nil }
            guard http.statusCode == 429 else { return nil }
            let retry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 5
            if attempt == 1 || retry > 10 {
                pausedUntil[host] = Date().addingTimeInterval(max(retry, 60))
                return nil
            }
            try? await Task.sleep(nanoseconds: UInt64(retry * 1e9))
        }
        return nil
        #endif
    }
}
