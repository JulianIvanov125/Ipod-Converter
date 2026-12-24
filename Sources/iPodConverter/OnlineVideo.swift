import Foundation
// На Windows не подключаем: FoundationNetworking тянет curl.lib, которого нет в статическом SDK Swift,
// а сеть (install/fetch) здесь только для Mac и Linux.
#if canImport(FoundationNetworking) && !os(Windows)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif
#if os(macOS)
import VideoToolbox
#endif

// Загрузка видео по ссылке (YouTube и другие сайты) через yt-dlp — как youtube-dl: видео берётся так же,
// как его получает браузер, без обхода DRM. yt-dlp (Unlicense) не лежит ни в репозитории, ни в DMG:
// при первом использовании скачиваем официальный бинарник из релизов yt-dlp на GitHub и сверяем SHA-256.

/// Нужные поля из .info.json, который пишет yt-dlp.
struct OnlineVideoInfo: Decodable, Equatable {
    var id: String
    var title: String
    var track: String?
    var artist: String?
    var artists: [String]?
    var creator: String?
    var channel: String?
    var uploader: String?
    var duration: Double?
    var uploadDate: String?
    var releaseYear: Int?
    var categories: [String]?
    var webpageURL: String?
    var width: Int?
    var height: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, track, artist, artists, creator, channel, uploader, duration, categories, width, height
        case uploadDate = "upload_date", releaseYear = "release_year", webpageURL = "webpage_url"
    }

    init(id: String, title: String, track: String? = nil, artist: String? = nil, artists: [String]? = nil,
         creator: String? = nil, channel: String? = nil, uploader: String? = nil, duration: Double? = nil,
         uploadDate: String? = nil, releaseYear: Int? = nil, categories: [String]? = nil, webpageURL: String? = nil) {
        self.id = id; self.title = title; self.track = track; self.artist = artist; self.artists = artists
        self.creator = creator; self.channel = channel; self.uploader = uploader; self.duration = duration
        self.uploadDate = uploadDate; self.releaseYear = releaseYear; self.categories = categories; self.webpageURL = webpageURL
    }

    static func load(_ file: URL) -> OnlineVideoInfo? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(OnlineVideoInfo.self, from: d)
    }
}

/// Скачанное видео: файл, его метаданные и обложка (превью ролика).
struct OnlineVideo {
    var file: URL
    var info: OnlineVideoInfo
    var cover: URL?
}

// MARK: - Теги из метаданных

enum OnlineMeta {
    /// «(Official Music Video)», «[Official Video]», «(Lyric Video)», «| Official Audio», «(HD)», «(4K Remaster)» — не часть названия.
    static func cleanTitle(_ s: String) -> String {
        let marker = #"(official|music|lyrics?|audio|video|visuali[sz]er|hd|hq|4k|remaster(ed)?|clip|клип|премьера|premiere|mv|m/v)"#
        var t = s
        // В скобках — если внутри есть хотя бы одно служебное слово.
        let bracket = #"\s*[\(\[【][^\)\]】]*\b"# + marker + #"\b[^\)\]】]*[\)\]】]"#
        t = t.replacingOccurrences(of: bracket, with: "", options: [.regularExpression, .caseInsensitive])
        // Хвост после «|»: «Song | Official Video».
        t = t.replacingOccurrences(of: #"\s*\|\s*[^|]*\b"# + marker + #"\b[^|]*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " -–—|"))
    }

    /// «Artist - Topic» (автоканалы YouTube Music) и «ArtistVEVO» → «Artist».
    static func cleanChannel(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        t = t.replacingOccurrences(of: #"\s+-\s+Topic$"#, with: "", options: [.regularExpression, .caseInsensitive])
        if t.count > 4, t.hasSuffix("VEVO") { t = String(t.dropLast(4)) }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Год: из даты релиза, иначе из даты загрузки (YYYYMMDD).
    static func year(_ i: OnlineVideoInfo) -> String {
        if let y = i.releaseYear, y > 1900 { return String(y) }
        if let d = i.uploadDate, d.count >= 4, Int(d.prefix(4)) != nil { return String(d.prefix(4)) }
        return ""
    }

    /// Категория и теги для скачанного ролика.
    /// 1. YouTube знает исполнителя и трек (музыка с Content ID) — клип с ними.
    /// 2. Серия по названию («Show S01E02») — сериал.
    /// 3. «Артист - Песня» в названии, короче 15 минут — клип.
    /// 4. Короче 15 минут или категория «Music» — клип, исполнитель = канал.
    /// 5. Длинное видео — фильм с годом загрузки.
    static func meta(_ i: OnlineVideoInfo) -> VideoMeta {
        let year = year(i)
        let duration = i.duration ?? 0
        let channel = cleanChannel(i.channel ?? i.uploader ?? "")
        let title = cleanTitle(i.title)
        let artist = (i.artists?.first ?? i.artist ?? i.creator).map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if let track = i.track?.trimmingCharacters(in: .whitespaces), !track.isEmpty, !artist.isEmpty {
            return VideoMeta(category: .musicVideo, title: track, artist: artist, year: year)
        }
        if let g = SeriesParser.parse(fileName: i.title, parentFolder: nil, grandparentFolder: nil, looseNumbers: false) {
            return VideoMeta(category: .serial, title: g.title ?? "", show: g.show, season: g.season, episode: g.episode)
        }
        let short = duration > 0 && duration < 15 * 60
        if short || duration == 0, let dash = title.range(of: #"\s[\-–—]\s"#, options: .regularExpression) {
            let a = String(title[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
            let s = String(title[dash.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !a.isEmpty, !s.isEmpty { return VideoMeta(category: .musicVideo, title: s, artist: a, year: year) }
        }
        let isMusic = i.categories?.contains { $0.lowercased() == "music" } == true
        if short || isMusic || duration == 0 {
            return VideoMeta(category: .musicVideo, title: title.isEmpty ? i.title : title, artist: channel, year: year)
        }
        return VideoMeta(category: .film, title: title.isEmpty ? i.title : title, year: year)
    }
}

// MARK: - yt-dlp: где взять и как запустить

enum YTDLP {
    enum Failure: LocalizedError {
        case unsupportedPlatform, checksum, http(Int), notFound
        var errorDescription: String? {
            switch self {
            case .unsupportedPlatform: return L.dlUnsupported
            case .checksum: return L.dlChecksum
            case .http(let c): return L.dlInstallFailed("HTTP \(c)")
            case .notFound: return L.dlInstallFailed("yt-dlp")
            }
        }
    }

    static let releaseBase = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/"

    /// Имя файла в релизе yt-dlp для этой системы.
    static var assetName: String? {
        #if os(macOS)
        return "yt-dlp_macos"                 // универсальный (arm64 + x86_64)
        #elseif os(Linux)
        #if arch(arm64)
        return "yt-dlp_linux_aarch64"
        #else
        return "yt-dlp_linux"
        #endif
        #elseif os(Windows)
        return "yt-dlp.exe"
        #else
        return nil
        #endif
    }

    /// Своя копия yt-dlp: ~/Library/Application Support/iPod Converter/bin (Mac), ~/.local/share/ipod-converter/bin (Linux).
    static var managedURL: URL {
        let fm = FileManager.default
        #if os(macOS)
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("iPod Converter", isDirectory: true)
        #elseif os(Windows)
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("iPod Converter", isDirectory: true)
        #else
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/share", isDirectory: true)
        let base = data.appendingPathComponent("ipod-converter", isDirectory: true)
        #endif
        #if os(Windows)
        return base.appendingPathComponent("bin/yt-dlp.exe")
        #else
        return base.appendingPathComponent("bin/yt-dlp")
        #endif
    }

    /// Готовый yt-dlp: своя копия, иначе установленный в системе (brew, apt, pipx).
    static func locate() -> String? {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: managedURL.path) { return managedURL.path }
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp", "/usr/bin/yt-dlp", home + "/.local/bin/yt-dlp"]
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    /// JavaScript-движок для YouTube (deno или node), если он есть: без него yt-dlp видит не все форматы.
    static func jsRuntime() -> (name: String, path: String)? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", home + "/.deno/bin"]
        for name in ["deno", "node"] {
            if let d = dirs.first(where: { fm.isExecutableFile(atPath: "\($0)/\(name)") }) { return (name, "\(d)/\(name)") }
        }
        return nil
    }

    /// Нужно ли поставить свежую копию: своей нет или ей больше недели (YouTube часто ломает старые версии).
    static func managedIsStale(now: Date = Date()) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: managedURL.path),
              let date = attrs[.modificationDate] as? Date else { return true }
        return now.timeIntervalSince(date) > 7 * 24 * 3600
    }

    /// Строка «хеш  имя» из SHA2-256SUMS → хеш для нужного файла.
    static func checksum(in sums: String, for asset: String) -> String? {
        for line in sums.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let name = parts[1].hasPrefix("*") ? parts[1].dropFirst() : parts[1]
            if name == asset, parts[0].count == 64 { return parts[0].lowercased() }
        }
        return nil
    }

    #if !os(Windows)
    /// Скачать официальный бинарник, сверить SHA-256 и положить на место своей копии.
    static func install() async throws -> String {
        guard let asset = assetName, let bin = URL(string: releaseBase + asset),
              let sumsURL = URL(string: releaseBase + "SHA2-256SUMS") else { throw Failure.unsupportedPlatform }
        let sums = String(decoding: try await fetch(sumsURL), as: UTF8.self)
        guard let expected = checksum(in: sums, for: asset) else { throw Failure.checksum }
        let data = try await fetch(bin)
        guard try await sha256(data) == expected else { throw Failure.checksum }
        let fm = FileManager.default
        let dest = managedURL
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(".yt-dlp-\(UUID().uuidString.prefix(8))")
        try data.write(to: tmp)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: dest) }
        AppLog.info("yt-dlp installed: \(asset), sha256 \(expected.prefix(12))…")
        return dest.path
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 300)
        req.setValue("iPodConverter", forHTTPHeaderField: "User-Agent")
        return try await withCheckedThrowingContinuation { cont in
            URLSession.shared.dataTask(with: req) { data, resp, err in
                if let err { cont.resume(throwing: err); return }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard let data, (200..<300).contains(code) else { cont.resume(throwing: Failure.http(code)); return }
                cont.resume(returning: data)
            }.resume()
        }
    }

    private static func sha256(_ data: Data) async throws -> String {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ytdlp-\(UUID().uuidString)")
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let r = try await ProcessRunner.run("/usr/bin/sha256sum", [tmp.path], timeout: 120)
        return String(decoding: r.out, as: UTF8.self).split(separator: " ").first.map { String($0).lowercased() } ?? ""
        #endif
    }
    #endif

    /// Ссылка на ролик внутри плейлиста («watch?v=…&list=…») — качаем только ролик;
    /// ссылка на сам плейлист («playlist?list=…») — весь плейлист.
    static func isPlaylistOnly(_ link: String) -> Bool {
        guard let c = URLComponents(string: link) else { return false }
        let items = c.queryItems ?? []
        let hasList = items.contains { $0.name == "list" }
        let hasVideo = items.contains { $0.name == "v" } || (c.host?.contains("youtu.be") ?? false)
        return hasList && !hasVideo
    }

    /// Похоже на ссылку http(s).
    /// Паузы перед повторами (секунды). YouTube временами отвечает 403 на ссылки, выданные для скачивания;
    /// новый запуск yt-dlp получает свежие ссылки и обычно проходит.
    static let retryDelays: [UInt64] = [5, 15]

    /// Повторить ли скачивание после ошибки: только при 403, только если ничего ещё не скачано
    /// (иначе плейлист пошёл бы заново) и пока не исчерпаны попытки.
    static func shouldRetry(error: String?, filesDone: Int, attempt: Int) -> Bool {
        guard filesDone == 0, attempt < retryDelays.count, let error else { return false }
        return error.contains("HTTP Error 403")
    }

    static func isLink(_ s: String) -> Bool {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host?.isEmpty == false else { return false }
        return true
    }

    /// Откроет ли AV1 сам компьютер. На Mac QuickTime показывает его только с аппаратным декодером (M3 и новее);
    /// на Linux плееры и ffmpeg декодируют программно. Конвертируем AV1 мы в любом случае.
    static let playsAV1: Bool = {
        #if os(macOS)
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        #elseif os(Linux)
        true
        #else
        false
        #endif
    }()

    /// Какой вариант брать (-f). Сначала разрешение, при равном — AV1: на YouTube H.264 сжат куда хуже,
    /// особенно до 720p (VMAF против 4K-оригинала: 720p — 87 у AV1 и 65 у H.264; 1080p — 92 и 89).
    /// VP9 до 1080p не берём, пока есть другое: QuickTime его не открывает. HDR не берём: цвета на iPod были бы блёклыми.
    static func formats(upTo4K: Bool, av1: Bool) -> String {
        let audio = "+ba[ext=m4a]"
        var f: [String] = []
        for (above, to) in upTo4K ? [(1440, 2160), (1080, 1440)] : [] {
            // Выше 1080p H.264 на YouTube не бывает.
            let v = "bv*[height>\(above)][height<=\(to)][dynamic_range=?SDR]"
            f += (av1 ? [v + "[vcodec^=av01]" + audio] : []) + [v + audio]
        }
        if av1 {
            for (above, to) in [(720, 1080), (480, 720), (0, 480)] {
                let v = "bv*[height>\(above)][height<=\(to)]"
                f += [v + "[dynamic_range=?SDR][vcodec^=av01]" + audio, v + "[vcodec^=avc1]" + audio]
            }
        }
        f += ["bv*[height<=1080][vcodec^=avc1]" + audio, "bv*[height<=1080]+ba", "b[height<=1080]", "bv*+ba", "b"]
        return f.joined(separator: "/")
    }

    /// Аргументы yt-dlp. Видео — до 1080p (из 1080p сжатие под iPod чище, чем из 720p) или, по желанию, до 4K,
    /// звук m4a. Метаданные и превью — в скрытую папку .meta рядом.
    static func arguments(link: String, folder: URL, ffmpegDir: String?, js: (name: String, path: String)?,
                          upTo4K: Bool = false, av1: Bool = playsAV1) -> [String] {
        var a = [
            "--ignore-config", "--no-mtime", "--newline", "--progress", "--no-colors",
            "-f", formats(upTo4K: upTo4K, av1: av1),
            "--merge-output-format", "mp4",
            "--write-info-json", "--write-thumbnail", "--convert-thumbnails", "jpg",
            // Недокачанные части и превью — тоже в .meta: в самой папке только готовые видео.
            "-P", folder.path, "-P", "temp:.meta/tmp",
            "-o", "%(title).150B [%(id)s].%(ext)s",
            "-o", "infojson:.meta/%(id)s",
            "-o", "thumbnail:.meta/%(id)s",
            "--progress-template", "download:[dl] %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
            "--print", "before_dl:[item] %(playlist_index|0)s %(n_entries|0)s %(title)s",
            "--print", "after_move:[file] %(id)s %(filepath)s",
        ]
        a.append(isPlaylistOnly(link) ? "--yes-playlist" : "--no-playlist")
        // Имя файла то же, что у 1080p: без этого yt-dlp оставил бы уже скачанную версию похуже.
        if upTo4K { a.append("--force-overwrites") }
        if let ffmpegDir { a += ["--ffmpeg-location", ffmpegDir] }
        if let js { a += ["--js-runtimes", "\(js.name):\(js.path)"] }
        a += ["--", link]
        return a
    }

    /// Что сообщил yt-dlp в одной строке вывода.
    enum Event: Equatable {
        case item(index: Int, count: Int, title: String)
        case progress(Double)
        case file(id: String, path: String)
        case error(String)
    }

    static func parse(_ line: String) -> Event? {
        let l = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if l.hasPrefix("[dl] ") {
            let p = l.dropFirst(5).split(separator: " ").map { Double($0) }
            guard p.count == 3, let done = p[0] else { return nil }
            guard let total = p[1] ?? p[2], total > 0 else { return nil }
            return .progress(min(max(done / total, 0), 1))
        }
        if l.hasPrefix("[item] ") {
            let parts = l.dropFirst(7).split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            return .item(index: Int(parts[0]) ?? 0, count: Int(parts[1]) ?? 0, title: String(parts[2]))
        }
        if l.hasPrefix("[file] ") {
            let parts = l.dropFirst(7).split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return .file(id: String(parts[0]), path: String(parts[1]))
        }
        if l.hasPrefix("ERROR: ") {
            var msg = String(l.dropFirst(7))
            // «[youtube] abc123: Video unavailable» → «Video unavailable»
            if let r = msg.range(of: #"^\[[^\]]+\]\s*[^:\s]+:\s*"#, options: .regularExpression) { msg.removeSubrange(r) }
            return .error(msg)
        }
        return nil
    }

    /// Файлы рядом со скачанным видео: метаданные и обложка.
    static func sidecars(id: String, folder: URL) -> (info: URL, cover: URL?) {
        let meta = folder.appendingPathComponent(".meta", isDirectory: true)
        let cover = meta.appendingPathComponent("\(id).jpg")
        return (meta.appendingPathComponent("\(id).info.json"),
                FileManager.default.fileExists(atPath: cover.path) ? cover : nil)
    }
}

// MARK: - Процесс загрузки

/// Один запуск yt-dlp (ссылка на ролик или плейлист). События приходят с фонового потока.
final class OnlineDownloadJob: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var outBuffer = ""
    private var errBuffer = ""
    private(set) var lastError: String?
    private(set) var cancelled = false

    func start(ytdlp: String, args: [String], onEvent: @escaping @Sendable (YTDLP.Event) -> Void,
               completion: @escaping @Sendable (Int32) -> Void) throws {
        process.executableURL = URL(fileURLWithPath: ytdlp)
        process.arguments = args
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        let handle: @Sendable (Data, Bool) -> Void = { [weak self] d, isErr in
            guard let self else { return }
            self.lock.lock()
            var buf = (isErr ? self.errBuffer : self.outBuffer) + String(decoding: d, as: UTF8.self)
            var lines = buf.components(separatedBy: "\n")
            buf = lines.removeLast()
            if isErr { self.errBuffer = buf } else { self.outBuffer = buf }
            self.lock.unlock()
            for line in lines {
                guard let e = YTDLP.parse(line) else { continue }
                if case .error(let m) = e { self.lock.lock(); self.lastError = m; self.lock.unlock() }
                onEvent(e)
            }
        }
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { handle(d, false) }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { handle(d, true) }
        }
        process.terminationHandler = { p in
            // Дочитать остаток вывода, затем сообщить о конце.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                for (d, isErr) in [(out.fileHandleForReading.readDataToEndOfFile(), false),
                                   (err.fileHandleForReading.readDataToEndOfFile(), true)] where !d.isEmpty {
                    handle(d + Data("\n".utf8), isErr)
                }
                completion(p.terminationStatus)
            }
        }
        try process.run()
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        if process.isRunning { process.terminate() }
    }
}

/// Загрузки по ссылкам — общая часть для Mac и Linux: очередь по одной ссылке, прогресс, готовые файлы.
@MainActor
final class OnlineDownloads {
    enum Phase: Equatable {
        case waiting
        case installing                     // ставим yt-dlp
        case downloading(Double)
        case done(Int)                      // сколько роликов скачано
        case failed(String)
        case cancelled
    }

    final class Item: Identifiable {
        let id = UUID()
        let link: String
        var title: String
        var index = 0, count = 0
        var phase: Phase = .waiting
        var files = 0
        fileprivate var job: OnlineDownloadJob?
        let upTo4K: Bool
        init(link: String, upTo4K: Bool) { self.link = link; self.title = link; self.upTo4K = upTo4K }

        var isActive: Bool {
            switch phase {
            case .waiting, .installing, .downloading: return true
            default: return false
            }
        }
    }

    private(set) var items: [Item] = []
    /// Что-то поменялось (прогресс, новый ролик) — обновить окно.
    var onChange: (() -> Void)?
    /// Ролик скачан — добавить в список видео и конвертировать.
    var onVideo: ((OnlineVideo) -> Void)?
    private var running = false

    var isBusy: Bool { items.contains { $0.isActive } }

    /// Поставить ссылки в очередь (по строке на ссылку). Возвращает, сколько принято.
    @discardableResult
    func enqueue(_ text: String, folder: URL, upTo4K: Bool = false) -> Int {
        let links = text.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter(YTDLP.isLink)
        for l in links { items.append(Item(link: l, upTo4K: upTo4K)) }
        self.folder = folder
        onChange?()
        pump()
        return links.count
    }
    private var folder: URL?

    func cancel(_ t: Item) {
        if t.phase == .waiting { t.phase = .cancelled; onChange?(); return }
        t.job?.cancel()
    }

    /// Запустить снова упавшую или отменённую загрузку — встаёт в конец очереди.
    func retry(_ t: Item) {
        guard !t.isActive, folder != nil else { return }
        if case .done = t.phase { return }
        t.phase = .waiting; t.files = 0; t.index = 0; t.count = 0
        items.removeAll { $0 === t }
        items.append(t)
        onChange?()
        pump()
    }

    /// Убрать строку из списка (только завершённую: идущую сначала отменяют).
    func remove(_ t: Item) {
        guard !t.isActive else { return }
        items.removeAll { $0 === t }
        onChange?()
    }

    func clearFinished() {
        items.removeAll { !$0.isActive }
        onChange?()
    }

    private func pump() {
        guard !running, let t = items.first(where: { $0.phase == .waiting }), let folder else { return }
        running = true
        Task {
            await self.run(t, folder: folder)
            switch t.phase {
            case .done: Usage.downloaded(error: nil)
            case .failed(let msg): Usage.downloaded(error: msg)
            default: break                      // отменили
            }
            self.running = false
            self.pump()
        }
    }

    private func run(_ t: Item, folder: URL) async {
        #if os(Windows)
        guard let bin = YTDLP.locate() else { t.phase = .failed(L.dlUnsupported); onChange?(); return }
        #else
        var bin = YTDLP.locate()
        // Своя копия устарела (или её нет и системной тоже нет) — ставим свежую.
        if bin == nil || (bin == YTDLP.managedURL.path && YTDLP.managedIsStale()) {
            t.phase = .installing; onChange?()
            do { bin = try await YTDLP.install() } catch {
                AppLog.error("yt-dlp install failed: \(error.localizedDescription)")
                if bin == nil { t.phase = .failed(error.localizedDescription); onChange?(); return }
            }
        }
        guard let bin else { t.phase = .failed(YTDLP.Failure.notFound.localizedDescription); onChange?(); return }
        #endif
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ffmpegDir = FFmpeg.tool("ffmpeg").map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
        let js = YTDLP.jsRuntime()
        AppLog.info("Download: \(t.link)")
        var attempt = 0
        var job = OnlineDownloadJob()
        var status: Int32 = -1
        while true {
            // На последней попытке — H.264: если YouTube упорно не отдаёт AV1, другой файл обычно проходит.
            let args = YTDLP.arguments(link: t.link, folder: folder, ffmpegDir: ffmpegDir, js: js, upTo4K: t.upTo4K,
                                       av1: YTDLP.playsAV1 && attempt < YTDLP.retryDelays.count)
            job = OnlineDownloadJob()
            t.job = job
            t.phase = .downloading(0); onChange?()
            status = await withCheckedContinuation { cont in
                do {
                    try job.start(ytdlp: bin, args: args, onEvent: { e in
                        Task { @MainActor in self.handle(e, task: t, folder: folder) }
                    }, completion: { st in
                        Task { @MainActor in cont.resume(returning: st) }
                    })
                } catch {
                    cont.resume(returning: -1)
                }
            }
            guard !job.cancelled, status != 0,
                  YTDLP.shouldRetry(error: job.lastError, filesDone: t.files, attempt: attempt) else { break }
            // Пока ждём, t.job — прошлая задача: «Отмена» пометит её, и повтора не будет.
            let delay = YTDLP.retryDelays[attempt]
            attempt += 1
            AppLog.info("Download retry \(attempt) in \(delay) s: \(t.link) — \(job.lastError ?? "")")
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            if job.cancelled { break }
        }
        t.job = nil
        if job.cancelled {
            t.phase = .cancelled
        } else if status == 0 || t.files > 0 {
            t.phase = .done(t.files)
        } else {
            let msg = job.lastError ?? L.dlFailed
            t.phase = .failed(msg)
            AppLog.error("Download failed: \(t.link) — \(msg)")
        }
        onChange?()
    }

    private func handle(_ e: YTDLP.Event, task t: Item, folder: URL) {
        switch e {
        case .item(let i, let n, let title):
            t.index = i; t.count = n; t.title = title
            t.phase = .downloading(0)
        case .progress(let p):
            if case .downloading = t.phase { t.phase = .downloading(p) }
        case .file(let id, let path):
            let file = URL(fileURLWithPath: path)
            let side = YTDLP.sidecars(id: id, folder: folder)
            let info = OnlineVideoInfo.load(side.info)
                ?? OnlineVideoInfo(id: id, title: file.deletingPathExtension().lastPathComponent)
            t.files += 1
            onVideo?(OnlineVideo(file: file, info: info, cover: side.cover))
        case .error:
            break
        }
        onChange?()
    }
}
