#if os(macOS)
import UniformTypeIdentifiers
import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class VideoItem: Identifiable {
    enum State: Equatable {
        case loading
        case ready
        case queued
        case converting(Double)
        case done(URL)
        case failed(String)
    }

    let id = UUID()
    let url: URL
    /// Вызывается, когда конвертация закончилась (готово, ошибка или отмена) — очередь берёт следующее.
    @ObservationIgnored var onFinish: (() -> Void)?
    /// В пачке из нескольких видео — без уведомления на каждый файл (будет одно общее).
    @ObservationIgnored var quiet = false
    var info: MediaInfo?
    var thumbnail: NSImage?
    /// Отмечено галочкой (режим «Выбранные»).
    var isChecked = false
    /// Свои настройки выхода для этого видео (nil — общие).
    var outputOverride: VideoOverride?
    /// Категория и теги (определяются автоматически, пользователь может поправить).
    var meta: VideoMeta? {
        didSet { if posterShownInCard, oldValue != meta { showPoster(afterEdit: true) } }
    }
    /// JPEG-превью во временной папке — вшивается в готовый файл как обложка.
    @ObservationIgnored private var coverFile: URL?
    @ObservationIgnored private var frame: NSImage?
    /// В исходнике уже есть вертикальная обложка — это постер, другой не ищем.
    @ObservationIgnored private var hasOwnPoster = false
    @ObservationIgnored private var posterShownInCard = false
    @ObservationIgnored private var posterTask: Task<Void, Never>?
    /// Для каких iPod конвертация ждёт постер (ffmpeg ещё не запущен).
    @ObservationIgnored private var waitingPoster: Set<IPodModel> = []

    /// Какой постер искать для этого видео; nil — оставляем обложку ролика или кадр.
    private var posterQuery: PosterQuery? {
        guard Posters.enabled, online == nil, !hasOwnPoster, let meta, let info else { return nil }
        return PosterQuery(meta: meta, duration: info.duration)
    }

    /// Показать на карточке постер, который попадёт в файл. Название поправили — ищем заново, когда допечатают.
    func showPoster(afterEdit: Bool = false) {
        posterShownInCard = true
        posterTask?.cancel()
        posterTask = Task {
            if afterEdit { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            guard !Task.isCancelled, info != nil else { return }
            let q = posterQuery
            var file: URL?
            if let q { file = await Posters.shared.poster(for: q) }
            guard !Task.isCancelled, q == posterQuery else { return }
            thumbnail = file.flatMap { NSImage(contentsOf: $0) } ?? frame
        }
    }
    /// Скачано по ссылке: метаданные и обложка с сайта (теги и обложка берутся отсюда, а не из имени файла).
    @ObservationIgnored var online: OnlineVideo?
    /// iPod открытой вкладки — для него показываем состояние карточки.
    var viewModel: IPodModel?
    /// Анализ файла — общий для всех iPod: загрузка / готово / не читается.
    private var base: State = .loading
    /// Своё состояние для каждого iPod: в очереди / идёт / готово / ошибка.
    private var perModel: [IPodModel: State] = [:]
    private var settingsBy: [IPodModel: EncodeSettings] = [:]
    private var bytesBy: [IPodModel: Int64] = [:]
    /// Готовый файл перечитанный (разрешение, кодек, битрейт, звук) — колонка «После» показывает факт, а не план.
    private var outInfoBy: [IPodModel: MediaInfo] = [:]
    var outputInfo: MediaInfo? { viewModel.flatMap { outInfoBy[$0] } }
    private var musicBy: [IPodModel: (text: String, ok: Bool)] = [:]

    /// Состояние для открытой вкладки (если для этого iPod ничего не делали — общее «готово»).
    var state: State { viewModel.flatMap { perModel[$0] } ?? base }
    func state(for m: IPodModel) -> State? { perModel[m] }
    func setState(_ s: State?, for m: IPodModel) { perModel[m] = s }
    /// Для какого iPod результат на открытой вкладке (nil — для него ещё не конвертировали).
    var usedModel: IPodModel? { viewModel.flatMap { perModel[$0] != nil ? $0 : nil } }
    var usedSettings: EncodeSettings? { viewModel.flatMap { settingsBy[$0] } }
    var outputBytes: Int64? { viewModel.flatMap { bytesBy[$0] } }
    /// Статус добавления в Music.app (nil — не добавляли).
    var musicStatus: (text: String, ok: Bool)? { viewModel.flatMap { musicBy[$0] } }
    /// Идёт или ждёт конвертация для этого iPod.
    func isActive(for m: IPodModel) -> Bool {
        switch perModel[m] {
        case .converting?, .queued?: return true
        default: return false
        }
    }
    @ObservationIgnored private var addToMusic = false
    @ObservationIgnored private var usedMeta: VideoMeta?

    /// Папка и имя файла по категории:
    /// Music Videos/«Артист - Песня», Films/«Название (Год)», Serials/Шоу/Season N/«Шоу S01E03 Название».
    static func destination(for m: VideoMeta, videoRoot: URL, fallback: URL) -> (URL, String) {
        OutputNaming.destination(for: m, videoRoot: videoRoot, fallback: fallback)
    }
    @ObservationIgnored private var job: ConversionJob?

    init(url: URL) { self.url = url }

    var displayTitle: String {
        if let m = meta {
            switch m.category {
            case .serial: return m.show + String(format: " · S%02dE%02d", m.season, m.episode) + (m.title.isEmpty ? "" : " · \(m.title)")
            case .musicVideo: return m.artist.isEmpty ? m.title : "\(m.artist) — \(m.title)"
            case .film: return m.year.isEmpty ? m.title : "\(m.title) (\(m.year))"
            }
        }
        return info?.title ?? url.deletingPathExtension().lastPathComponent
    }

    /// Идёт или ждёт в очереди — карточку в это время не редактируем.
    var isConverting: Bool { perModel.keys.contains { isActive(for: $0) } }

    private func ended() {
        let f = onFinish
        onFinish = nil
        f?()
    }

    private func notify(title: String, body: String, fileURL: URL) {
        if !quiet { Notifier.notify(title: title, body: body, fileURL: fileURL) }
    }

    func load() async {
        do {
            let info = try await FFmpeg.probe(url)
            // Разбор имени (регулярки) и запись превью на диск — не на главном потоке:
            // на тысячах видео это заметно подвешивало окно.
            let u = url
            let guess = await Task.detached(priority: .utility) { VideoClassifier.guess(url: u, info: info) }.value
            self.info = info
            meta = online.map { OnlineMeta.meta($0.info) } ?? guess
            base = .ready
            // Обложка с сайта (превью ролика) — вместо кадра из видео.
            if let cover = online?.cover, let img = NSImage(contentsOf: cover) {
                thumbnail = img
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("iPodConverter", isDirectory: true)
                    .appendingPathComponent("\(id.uuidString).jpg")
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let raw = try? Data(contentsOf: cover), let jpeg = await FFmpeg.coverJPEG(raw),
                   (try? jpeg.write(to: file)) != nil { coverFile = file } else { coverFile = cover }
            } else if let jpeg = await FFmpeg.preview(url, info: info) {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("iPodConverter", isDirectory: true)
                    .appendingPathComponent("\(id.uuidString).jpg")
                let (image, saved) = await Task.detached(priority: .utility) { () -> (NSImage?, Bool) in
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let img = NSImage(data: jpeg)
                    return (img, (try? jpeg.write(to: file)) != nil)
                }.value
                thumbnail = image
                if saved { coverFile = file }
                if info.coverStreamIndex != nil, let h = JPEGHeader(jpeg) { hasOwnPoster = h.height > h.width }
            }
            frame = thumbnail
        } catch {
            base = .failed(error.localizedDescription)
            AppLog.error("Video not readable: \(url.path) — \(error.localizedDescription)")
        }
    }

    /// videoRoot — папка «iPod Converter Video».
    func convert(model: IPodModel, settings: EncodeSettings, videoRoot: URL, addToMusic: Bool) {
        if case .converting? = perModel[model] { return }
        if viewModel == nil { viewModel = model }
        guard let info else { perModel[model] = nil; ended(); return }
        guard let ffmpeg = FFmpeg.tool("ffmpeg") else {
            perModel[model] = .failed(FFmpegError.notFound("ffmpeg").localizedDescription)
            ended()
            return
        }
        let meta = self.meta ?? VideoMeta(category: .film, title: url.deletingPathExtension().lastPathComponent)
        let frame = coverFile.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        usedMeta = meta
        settingsBy[model] = settings
        bytesBy[model] = nil
        outInfoBy[model] = nil
        musicBy[model] = nil
        self.addToMusic = addToMusic
        perModel[model] = .converting(0)
        let start = { [self] (cover: URL?) in
            let (folder, base) = Self.destination(for: meta, videoRoot: videoRoot, fallback: url)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let output = Self.uniqueURL(in: folder, base: "\(base) [\(model.fileSuffix)]", ext: settings.container.rawValue)
            encode(pass: 1, settings: settings, ffmpeg: ffmpeg, info: info, output: output, cover: cover, meta: meta, model: model)
        }
        guard let q = posterQuery else { return start(frame) }
        waitingPoster.insert(model)
        Task {
            let poster = await Posters.shared.poster(for: q)
            guard waitingPoster.remove(model) != nil else { return }      // отменили, пока искали
            start(poster ?? frame)
        }
    }

    /// Один проход кодирования. Клип для 5G/5.5G с тяжёлыми секундами кодируется ещё раз, пока пики не уйдут.
    private func encode(pass: Int, settings: EncodeSettings, ffmpeg: String, info: MediaInfo, output: URL,
                        cover: URL?, meta: VideoMeta, model: IPodModel) {
        let args = FFmpeg.arguments(input: url, output: output, info: info, settings: settings, cover: cover, meta: meta,
                                   ipod: model.playlistName)
        let job = ConversionJob()
        self.job = job
        // Сколько проходов понадобится, заранее не известно: каждый занимает половину оставшейся полосы.
        let from = settings.fillScreen ? 1 - pow(0.5, Double(pass - 1)) : 0
        let share = settings.fillScreen ? (1 - from) / 2 : 1
        do {
            try job.start(
                ffmpeg: ffmpeg, args: args, duration: info.duration,
                progress: { [weak self] p in
                    Task { @MainActor [weak self] in
                        guard let self, case .converting? = self.perModel[model] else { return }
                        self.perModel[model] = .converting(from + share * p)
                    }
                },
                completion: { [weak self] status, stderr in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if status == 0, !job.cancelled,
                           let next = await FFmpeg.nextPeakPass(settings, output: output, pass: pass), !job.cancelled {
                            self.encode(pass: pass + 1, settings: next, ffmpeg: ffmpeg, info: info, output: output,
                                        cover: cover, meta: meta, model: model)
                            return
                        }
                        self.finish(status: status, stderr: stderr, output: output, job: job, model: model)
                    }
                }
            )
        } catch {
            perModel[model] = .failed(error.localizedDescription)
            ended()
        }
    }

    private func finish(status: Int32, stderr: String, output: URL, job: ConversionJob, model: IPodModel) {
        self.job = nil
        defer { ended() }
        if job.cancelled {
            try? FileManager.default.removeItem(at: output)
            perModel[model] = nil          // отмена — как будто для этого iPod не запускали
            return
        }
        if status == 0 {
            bytesBy[model] = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) }
            Task { if let i = try? await FFmpeg.probe(output) { self.outInfoBy[model] = i } }
            perModel[model] = .done(output)
            guard addToMusic else {
                self.notify(
                    title: L.videoReady(model.title),
                    body: L.convertedBody(displayTitle, folder: output.deletingLastPathComponent().lastPathComponent),
                    fileURL: output
                )
                return
            }
            let meta = usedMeta
            let inTV = meta.map { $0.category != .musicVideo } ?? false
            musicBy[model] = (inTV ? L.addingToTV : L.addingToMusic, true)
            IPodSync.shared.addBegan()
            Task {
                var added = false
                defer { IPodSync.shared.addEnded(model, ok: added) }
                do {
                    if let meta, inTV {
                        try await MusicLibrary.addToTV(output, playlist: model.playlistName, meta: meta)
                    } else {
                        // Скачанным по ссылке ставим обложку и в самой «Музыке» — она видна сразу, не только в файле.
                        try await MusicLibrary.add(output, playlist: model.playlistName, name: meta?.title ?? "", artist: meta?.artist ?? "",
                                                   cover: online?.cover)
                    }
                    added = true
                    musicBy[model] = (inTV ? L.inTV(model.playlistName) : L.inMusic(model.playlistName), true)
                    self.notify(
                        title: L.videoReady(model.title),
                        body: L.addedBody(displayTitle, model.playlistName),
                        fileURL: output
                    )
                } catch {
                    musicBy[model] = (error.localizedDescription, false)
                    self.notify(
                        title: L.videoReady(model.title),
                        body: L.notAddedBody(error.localizedDescription),
                        fileURL: output
                    )
                }
            }
        } else {
            try? FileManager.default.removeItem(at: output)
            perModel[model] = .failed(FFmpeg.ffmpegOutputLine(stderr))
            AppLog.error("Video convert failed: \(url.path) [\(model.rawValue)] — \(AppLog.ffmpegTail(stderr))")
        }
    }

    func cancel() {
        // Ждущие в очереди — снимаем; идущую — останавливаем (её итог запишет finish).
        let queued = perModel.filter { $0.value == .queued }.map(\.key)
        for m in queued { perModel[m] = nil }
        let waiting = waitingPoster
        waitingPoster = []
        for m in waiting { perModel[m] = nil }
        if !queued.isEmpty || !waiting.isEmpty { ended() }
        job?.cancel()
    }

    /// До конвертации — где лежит оригинал, после — готовый файл.
    func revealInFinder() {
        if case .done(let out) = state, FileManager.default.fileExists(atPath: out.path) {
            NSWorkspace.shared.activateFileViewerSelecting([out])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private static func uniqueURL(in folder: URL, base: String, ext: String = "m4v") -> URL {
        OutputNaming.uniqueURL(in: folder, base: base, ext: ext)
    }
}

@MainActor
@Observable
final class Store {
    enum Section: String { case music, videos }
    enum MusicScope: String { case all, selected, duplicates }

    var items: [VideoItem] = []
    /// Загрузки по ссылкам (yt-dlp). downloadTick меняется на каждое событие — окно перерисовывается.
    @ObservationIgnored let downloads = OnlineDownloads()
    private(set) var downloadTick = 0
    var tracks: [TrackItem] = []
    var section: Section
    var musicScope: MusicScope = .all
    /// Дубликаты: какой файл оставить в группе (выбран вручную) и какие лишние копии отмечены.
    var dupKeep: [String: UUID] = [:]
    var dupSelection: Set<UUID> = []
    @ObservationIgnored var dupCache: (sig: Int, groups: [DuplicateGroup])?
    /// «Обложки → «Музыка»»: сколько из скольких (nil — не идёт).
    var coverRepairProgress: (done: Int, total: Int)?

    /// Поставить в «Музыке» заново обложки отмеченных треков (или всех в списке).
    func repairCovers() {
        let list = tracksInScope.filter { $0.info != nil }
        guard !list.isEmpty, coverRepairProgress == nil else { return }
        coverRepairProgress = (0, list.count)
        Task {
            let r = await CoverRepair.run(list) { done, total in self.coverRepairProgress = (done, total) }
            coverRepairProgress = nil
            musicBatchStatus = (L.coverRepairDone(r.done, r.notInLibrary, r.noCover, r.failed.count), r.failed.isEmpty)
        }
    }

    /// Треки в окне правки тегов (пусто — окно закрыто).
    var tagEditTracks: [TrackItem] = []

    /// Правка тегов: если трек отмечен вместе с другими — все отмеченные, иначе только он.
    func editTags(_ t: TrackItem) {
        let checked = tracks.filter { $0.isChecked && $0.info != nil }
        tagEditTracks = t.isChecked && checked.count > 1 ? checked : [t]
    }
    /// Поиск по трекам (латиница = кириллица, неверная раскладка).
    var trackSearch = ""
    /// Сортировка списка треков; nil — в порядке добавления.
    var trackSort: TrackSortKey?
    var sortAscending = true

    /// Клик по заголовку: ↑ → ↓ → исходный порядок.
    func toggleSort(_ key: TrackSortKey) {
        if trackSort != key { trackSort = key; sortAscending = true }
        else if sortAscending { sortAscending = false }
        else { trackSort = nil; sortAscending = true }
    }

    /// То, что видно в списке: после поиска и сортировки. По нему же идут «следующий/предыдущий» в плеере.
    /// Список читают по нескольку раз за перерисовку (счётчики, кнопки, прогноз времени), а перерисовка идёт
    /// на каждое движение прогресса — поэтому результат кэшируется, пока не изменилось то, от чего он зависит.
    /// Подпись читает поля треков, от которых зависит список, — так SwiftUI по-прежнему следит за ними.
    var visibleTracks: [TrackItem] {
        var h = Hasher()
        h.combine(musicScope)
        h.combine(trackSearch)
        h.combine(trackSort)
        h.combine(sortAscending)
        h.combine(model)
        for t in tracks {
            h.combine(ObjectIdentifier(t))
            h.combine(t.isChecked)
            h.combine(t.rating)
            h.combine(t.info == nil)
            // Сортировка «Цель» зависит от своего формата трека.
            if trackSort == .target { h.combine(t.formatOverride.map { "\($0)" }) }
        }
        h.combine(TrackItem.infoVersion)
        if musicScope == .duplicates {
            for (k, v) in dupKeep.sorted(by: { $0.key < $1.key }) { h.combine(k); h.combine(v) }
        }
        let sig = h.finalize()
        if let c = visibleCache, c.sig == sig { return c.list }
        let list = computeVisibleTracks()
        visibleCache = (sig, list)
        return list
    }
    @ObservationIgnored private var visibleCache: (sig: Int, list: [TrackItem])?

    private func computeVisibleTracks() -> [TrackItem] {
        // «Дубликаты» — группами: оставляемый файл, под ним лишние копии. Сортировка не применяется.
        if musicScope == .duplicates {
            let q = TrackSearch.Query(trackSearch)
            let groups = duplicateGroups
            return (q.isEmpty ? groups : groups.filter { $0.all.contains { $0.matches(q) } }).flatMap(\.all)
        }
        let q = TrackSearch.Query(trackSearch)
        var list: [TrackItem]
        switch (musicScope, q.isEmpty) {
        case (.all, true): list = tracks
        // «Выбранные» — показываем только отмеченные; «Все» — весь список (отметки остаются).
        case (_, true): list = tracks.filter(\.isChecked)
        case (.all, false): list = tracks.filter { $0.matches(q) }
        case (_, false): list = tracks.filter { $0.isChecked && $0.matches(q) }
        }
        guard let key = trackSort else { return list }
        let m = model
        func planRank(_ t: TrackItem) -> Int {
            switch t.plan(for: m) {
            case .compatible: 0
            case .alac: 1
            case .aac: 2
            case .mp3: 3
            case nil: 4
            }
        }
        list.sort { a, b in
            let less: Bool
            switch key {
            case .title: less = a.displayTitle.localizedStandardCompare(b.displayTitle) == .orderedAscending
            case .type: less = (a.info?.typeLabel ?? "", a.info?.codec ?? "") < (b.info?.typeLabel ?? "", b.info?.codec ?? "")
            case .bitrate: less = (a.info?.bitrate ?? 0) < (b.info?.bitrate ?? 0)
            case .size: less = (a.info?.fileSize ?? 0) < (b.info?.fileSize ?? 0)
            case .rating: less = a.rating < b.rating
            case .target: less = planRank(a) < planRank(b)
            }
            return sortAscending ? less : !less && !(a === b)
        }
        return list
    }
    /// Итог последней пачки треков (для строки состояния внизу).
    var musicBatchStatus: (text: String, ok: Bool)?
    /// Отчёт для поддержки по последней пачке треков (только если были ошибки).
    var musicReport: String?
    /// То же для видео.
    var videoBatchStatus: (text: String, ok: Bool)?
    var videoReport: String?
    /// Для какого iPod был итог последней пачки видео — показываем его только на этой вкладке.
    private(set) var videoStatusModel: IPodModel?
    var videoStatusForTab: (text: String, ok: Bool)? { videoStatusModel == model ? videoBatchStatus : nil }
    var videoReportForTab: String? { videoStatusModel == model ? videoReport : nil }
    var musicStatusForTab: (text: String, ok: Bool)? { batch.model == model ? musicBatchStatus : nil }
    var musicReportForTab: String? { batch.model == model ? musicReport : nil }

    // Очередь конвертации треков
    @ObservationIgnored private var musicQueue: [TrackItem] = []
    private(set) var musicRunning = 0
    @ObservationIgnored private var batch = (model: IPodModel.classic5G, outputs: [(URL, TrackItem)](), converted: 0, kept: 0, failed: 0)
    private static let maxParallelTracks = 3
    @ObservationIgnored private var musicETA = ETATracker()
    private(set) var musicBatchTotal = 0
    @ObservationIgnored private var musicBatchIDs: Set<UUID> = []
    var model: IPodModel {
        didSet {
            UserDefaults.standard.set(model.rawValue, forKey: "model")
            // Вкладка iPod — у каждого своё состояние: готово / ошибка / в очереди.
            for v in items { v.viewModel = model }
            for t in tracks { t.viewModel = model }
        }
    }
    var addToMusic: Bool {
        didSet { UserDefaults.standard.set(addToMusic, forKey: "addToMusic") }
    }
    /// Треки: по умолчанию только в медиатеку «Музыки» (плейлисты пользователь собирает сам).
    /// Режим плейлиста — сразу собрать их в плейлист с этим названием: на iPod он придёт готовым.
    var musicToPlaylist: Bool {
        didSet { UserDefaults.standard.set(musicToPlaylist, forKey: "musicToPlaylist") }
    }
    var musicPlaylist: String {
        didSet { UserDefaults.standard.set(musicPlaylist, forKey: "musicPlaylist") }
    }
    /// Плейлист для треков или "" — только медиатека.
    var trackPlaylist: String {
        let name = musicPlaylist.trimmingCharacters(in: .whitespacesAndNewlines)
        return musicToPlaylist ? name : ""
    }
    /// Режим «Максимум» (640×480, 1.5 Мбит/с) для моделей, которые его поддерживают.
    var maxQuality: Bool {
        didSet { UserDefaults.standard.set(maxQuality, forKey: "maxQuality") }
    }

    /// Параметры для выбранной вкладки.
    var currentSettings: EncodeSettings { VideoOutputSettings.shared.apply(to: model.settings(max: maxQuality)) }

    /// Настройки для конкретного видео: его собственные или общие.
    func settings(for item: VideoItem) -> EncodeSettings {
        // Свой битрейт в «Выход» (общий или у видео) перекрывает ограничение — apply ставит его поверх.
        let base = model.settings(max: maxQuality).cappedBitrate(for: item.info)
        let s = item.outputOverride?.apply(to: base) ?? VideoOutputSettings.shared.apply(to: base)
        return s.forClip(item.meta?.category)
    }
    /// iPod, отмеченные звёздочкой вручную — сохраняются между запусками.
    private(set) var favorites: Set<IPodModel> {
        didSet { UserDefaults.standard.set(favorites.map(\.rawValue), forKey: "favorites") }
    }
    /// Вкладки подключённых iPod — только на эту сессию, не сохраняются
    /// (нет доступа к iPod или он не найден — их просто нет).
    private(set) var autoTabs: Set<IPodModel> = []

    /// Вкладки: звёздочки + подключённые, в порядке каталога (по году выхода).
    var favoriteModels: [IPodModel] { IPodModel.allCases.filter { favorites.contains($0) || autoTabs.contains($0) } }

    func isFavorite(_ m: IPodModel) -> Bool { favorites.contains(m) || autoTabs.contains(m) }

    /// Идёт ли сейчас конвертация под этот iPod.
    func isConverting(for m: IPodModel) -> Bool {
        items.contains { $0.isActive(for: m) } || videoQueue.contains { $0.model == m } || (isMusicBusy && batch.model == m)
    }

    /// Убрать вкладку (снять звёздочку). Конвертации под этот iPod останавливаются.
    /// Вкладки подключённых iPod, которые пользователь закрыл (до отключения устройства).
    @ObservationIgnored private var dismissedConnected: Set<IPodModel> = []

    /// Подключили iPod: добавляем его вкладку и выбираем (если ничего не конвертируется).
    func iPodConnected(_ m: IPodModel) {
        AppLog.info("iPod connected: \(m.rawValue)")
        guard !dismissedConnected.contains(m) else { return }
        if !isFavorite(m) { autoTabs.insert(m) }
        if !isBusy || favoriteModels.count == 1 { model = m }
    }

    func iPodDisconnected(_ m: IPodModel) {
        AppLog.info("iPod disconnected: \(m.rawValue)")
        dismissedConnected.remove(m)
    }

    func removeTab(_ m: IPodModel) {
        guard isFavorite(m) else { return }   // закрыть можно и последнюю вкладку
        // Закрыли вкладку подключённого iPod — не навязываем её снова, пока его не переподключат.
        if IPodDetector.shared.isConnected(m) { dismissedConnected.insert(m) }
        for item in items where item.isActive(for: m) { item.cancel() }
        if isMusicBusy && batch.model == m { cancelMusic() }
        toggleFavorite(m)
    }

    /// Хотя бы одна вкладка iPod выбрана. Без неё файлы не добавляются (экран «Выберите iPod»).
    var hasIPod: Bool { !favoriteModels.isEmpty }

    func toggleFavorite(_ m: IPodModel) {
        if isFavorite(m) {
            favorites.remove(m)
            autoTabs.remove(m)
            if model == m, let first = favoriteModels.first { model = first }
        } else {
            let wasEmpty = favoriteModels.isEmpty
            favorites.insert(m)
            if wasEmpty { model = m }   // первый выбранный iPod — сразу активный
        }
    }

    // MARK: - Папки для готовых файлов
    //
    // Пользователь выбирает корневую папку (спрашиваем при каждой конвертации),
    // внутри создаются «iPod Converter Music» и «iPod Converter Video»
    // (а в ней — «Music Videos», «Films», «Serials»).

    static let musicFolderName = "iPod Converter Music"
    static let videoFolderName = "iPod Converter Video"
    static let defaultRoot = FileManager.default.homeDirectoryForCurrentUser

    var rootFolder: URL {
        didSet { UserDefaults.standard.set(rootFolder.path, forKey: "rootFolder") }
    }

    var outputFolder: URL { rootFolder.appendingPathComponent(Self.videoFolderName, isDirectory: true) }
    var musicFolder: URL { rootFolder.appendingPathComponent(Self.musicFolderName, isDirectory: true) }
    var musicDestination: URL { musicFolder }

    /// Папка назначения для текущего раздела.
    var currentDestination: URL { section == .music ? musicFolder : outputFolder }
    var isDefaultFolder: Bool { rootFolder.standardizedFileURL == Self.defaultRoot.standardizedFileURL }

    /// Создаёт всю структуру папок в корне.
    func createFolderStructure() {
        let fm = FileManager.default
        try? fm.createDirectory(at: musicFolder, withIntermediateDirectories: true)
        for c in VideoCategory.allCases {
            try? fm.createDirectory(at: outputFolder.appendingPathComponent(c.folderName, isDirectory: true),
                                    withIntermediateDirectories: true)
        }
    }

    /// Папку уже выбирали — больше не спрашиваем (сменить можно кнопкой «Изменить…» внизу).
    private(set) var hasChosenRoot: Bool {
        didSet { UserDefaults.standard.set(hasChosenRoot, forKey: "rootChosen") }
    }

    /// Перед конвертацией: спрашиваем папку только в первый раз
    /// или если выбранная папка пропала (например, отключён внешний диск).
    func ensureDestination() -> Bool {
        if hasChosenRoot, FileManager.default.fileExists(atPath: rootFolder.path) {
            createFolderStructure()
            return true
        }
        return askDestination()
    }

    /// Спрашивает, куда сохранять. false — пользователь отменил.
    @discardableResult
    func askDestination() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L.chooseButton
        panel.message = L.chooseRootMessage
        panel.directoryURL = rootFolder
        guard panel.runModal() == .OK, var url = panel.url else { return false }
        // Выбрали саму «iPod Converter Music/Video» — корнем считаем папку выше.
        if [Self.musicFolderName, Self.videoFolderName].contains(url.lastPathComponent) {
            url = url.deletingLastPathComponent()
        }
        rootFolder = url
        hasChosenRoot = true
        createFolderStructure()
        return true
    }

    func chooseOutputFolder() { askDestination() }

    func resetOutputFolder() { rootFolder = Self.defaultRoot }

    private static func savedFolder(_ key: String, default def: URL) -> URL {
        guard let path = UserDefaults.standard.string(forKey: key), !path.isEmpty else { return def }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    init() {
        // При запуске всегда открывается «Музыка».
        section = .music
        rootFolder = Self.savedFolder("rootFolder", default: Self.defaultRoot)
        // Папку уже выбирали в прошлых версиях, если она сохранена.
        hasChosenRoot = UserDefaults.standard.bool(forKey: "rootChosen")
            || UserDefaults.standard.string(forKey: "rootFolder") != nil
        model = IPodModel(rawValue: UserDefaults.standard.string(forKey: "model") ?? "") ?? .classic5G
        addToMusic = UserDefaults.standard.object(forKey: "addToMusic") as? Bool ?? true
        musicToPlaylist = UserDefaults.standard.bool(forKey: "musicToPlaylist")
        musicPlaylist = UserDefaults.standard.string(forKey: "musicPlaylist") ?? ""
        maxQuality = UserDefaults.standard.bool(forKey: "maxQuality")
        let saved = (UserDefaults.standard.stringArray(forKey: "favorites") ?? []).compactMap(IPodModel.init(rawValue:))
        // Первый запуск — вкладки по умолчанию; если пользователь закрыл все — оставляем пусто.
        let firstLaunch = UserDefaults.standard.object(forKey: "favorites") == nil
        // Первый запуск — без вкладок: «Выберите iPod» (подключённый iPod добавится сам, если доступ разрешён).
        var initial = Set(firstLaunch ? [] : saved)
        // Раньше по умолчанию ставились 5G + nano 7 и туда же сохранялись вкладки подключённых iPod.
        // Если сохранён ровно этот старый набор — это не выбор пользователя: сбрасываем один раз.
        // (didSet в init не срабатывает — поэтому записываем в настройки явно.)
        if !UserDefaults.standard.bool(forKey: "favoritesV3") {
            if initial == Set(IPodModel.defaultFavorites) {
                initial = []
                UserDefaults.standard.set([String](), forKey: "favorites")
            }
            UserDefaults.standard.set(true, forKey: "favoritesV3")
        }
        favorites = initial
        downloads.onChange = { [weak self] in self?.downloadTick &+= 1 }
        downloads.onVideo = { [weak self] v in self?.addDownloaded(v) }
        let detector = IPodDetector.shared
        detector.onConnect = { [weak self] m in self?.iPodConnected(m) }
        detector.preferEnhanced5G = { [weak self] in
            guard let self else { return false }
            return self.isFavorite(.classic55G) && !self.isFavorite(.classic5G)
        }
        detector.onDisconnect = { [weak self] m in self?.iPodDisconnected(m) }
        MusicRefresher.shared.onMoved = { [weak self] old, new in self?.trackMoved(from: old, to: new) }
        // Не в самотестах — им опрос USB ни к чему.
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) {
            DispatchQueue.main.async { detector.start() }
        }
    }

    var isBusy: Bool { isVideoBusy || isMusicBusy }
    var isMusicBusy: Bool { musicRunning > 0 || !musicQueue.isEmpty || musicPreparing }
    /// Перед пачкой спрашиваем у «Музыки» список её файлов (идёт ~1 с).
    private(set) var musicPreparing = false
    /// Файлы медиатеки «Музыки» (путь → persistent ID) на момент запуска пачки.
    @ObservationIgnored private var libraryIndex: [String: String] = [:]
    /// Треки пачки, которые уже лежат в медиатеке и подходят iPod: не копируем и не добавляем заново.
    @ObservationIgnored private var batchInLibrary: [String] = []

    /// Принимает файлы и папки: аудио уходит в «Музыку», остальное — в «Видео».
    /// Папки обходятся в фоне (тысячи файлов не подвешивают окно); отдельные файлы добавляются сразу.
    /// Возвращает задачу — её можно дождаться, когда всё уже в списке.
    @discardableResult
    func add(_ urls: [URL]) -> Task<Void, Never> {
        guard hasIPod else { return Task {} }   // сначала выбрать iPod
        let hasFolder = urls.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        guard hasFolder else { addFiles(Self.expand(urls)); return Task {} }
        return Task {
            let files = await Task.detached(priority: .userInitiated) { Self.expand(urls) }.value
            addFiles(files)
        }
    }

    private func addFiles(_ files: [URL]) {
        var addedAudio = 0, addedVideo = 0
        // Множества путей: проверка «уже в списке» не перебирает весь список для каждого файла.
        // Сравниваем настоящие пути: тот же файл через ссылку или псевдоним на папку (/var ⇄ /private/var)
        // не должен попасть в список второй раз.
        var knownTracks = Set(tracks.map { Self.realPath($0.url) })
        var knownItems = Set(items.map { Self.realPath($0.url) })
        for file in files {
            if AudioRules.audioExtensions.contains(file.pathExtension.lowercased()) {
                guard knownTracks.insert(Self.realPath(file)).inserted else { continue }
                let t = TrackItem(url: file)
                t.viewModel = model
                tracks.append(t)
                addedAudio += 1
                Task {
                    // Анализ файлов — не больше 4 одновременно: папка на тысячу файлов не запускает тысячу ffprobe.
                    await TaskLimiter.probes.acquire()
                    await t.load()
                    await TaskLimiter.probes.release()
                    MetadataFetcher.shared.enqueue(t)   // пустые теги/обложку — из интернета
                }
            } else {
                guard knownItems.insert(Self.realPath(file)).inserted else { continue }
                let item = VideoItem(url: file)
                item.viewModel = model
                items.append(item)
                addedVideo += 1
                Task {
                    await TaskLimiter.probes.acquire()
                    await item.load()
                    await TaskLimiter.probes.release()
                    item.showPoster()
                }
            }
        }
        if addedAudio > 0 && addedVideo == 0 { section = .music }
        if addedVideo > 0 && addedAudio == 0 { section = .videos }
    }

    // MARK: - Загрузка по ссылке

    /// Скачанные оригиналы остаются для просмотра на компьютере: «Фильмы/YouTube Downloads».
    var downloadsFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("YouTube Downloads", isDirectory: true)
    }

    /// Что скачано: список с поиском, из него же — к файлу в Finder.
    @ObservationIgnored private(set) lazy var downloadHistory = DownloadHistory(store: DownloadHistory.defaultStore, folder: downloadsFolder)

    func openDownloads() {
        try? FileManager.default.createDirectory(at: downloadsFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(downloadsFolder)
    }

    /// Скачать по ссылкам (видео или плейлисты) и сразу конвертировать под открытый iPod.
    @discardableResult
    func download(_ text: String) -> Int {
        guard hasIPod, ensureDestination() else { return 0 }
        return downloads.enqueue(text, folder: downloadsFolder, upTo4K: UserDefaults.standard.bool(forKey: "download4K"))
    }

    /// Ролик скачан: в список видео с тегами и обложкой с сайта, затем в очередь конвертации.
    func addDownloaded(_ v: OnlineVideo) {
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) { downloadHistory.add(v) }
        let path = Self.realPath(v.file)
        if let old = items.first(where: { Self.realPath($0.url) == path }) {
            if !old.isConverting, old.usedModel != model { convert(old) }
            return
        }
        let item = VideoItem(url: v.file)
        item.online = v
        item.viewModel = model
        items.append(item)
        section = .videos
        Task {
            await TaskLimiter.probes.acquire()
            await item.load()
            await TaskLimiter.probes.release()
            if case .failed = item.state { return }
            convert(item)
        }
    }

    /// Путь без символических ссылок (realpath). resolvingSymlinksInPath не годится: он срезает /private.
    nonisolated static func realPath(_ url: URL) -> String {
        guard let p = realpath(url.path, nil) else { return url.standardizedFileURL.path }
        defer { free(p) }
        return String(cString: p)
    }

    /// Видео, которые принимаем (ffmpeg читает почти всё; список — для фильтра папок и окна выбора).
    nonisolated static var videoExtensions: Set<String> { MediaKinds.videoExtensions }

    /// Раскрывает папки (рекурсивно) в список файлов; из папок берём только аудио и видео.
    nonisolated static func expand(_ urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue { out.append(url); continue }
            let files = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                      options: [.skipsHiddenFiles, .skipsPackageDescendants])?
                .compactMap { $0 as? URL } ?? []
            out += files
                .filter {
                    let e = $0.pathExtension.lowercased()
                    return AudioRules.audioExtensions.contains(e) || Self.videoExtensions.contains(e)
                }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return out
    }

    // MARK: - Просмотр

    /// Видео: оригиналы или готовые файлы; «следующее/предыдущее» идёт по этому же списку.
    func playVideo(_ item: VideoItem, converted: Bool) {
        let list: [(VideoItem, URL)] = items.compactMap { v in
            if converted { if case .done(let out) = v.state { return (v, out) } else { return nil } }
            return v.info != nil ? (v, v.url) : nil
        }
        let entries = list.map { v, url in
            PlayEntry(id: "\(converted ? "c" : "o")-\(v.id)", url: url, title: v.displayTitle,
                      subtitle: converted ? L.convertedFor(v.usedModel?.title ?? model.title) : L.original,
                      artwork: v.thumbnail, isVideo: true)
        }
        if let i = list.firstIndex(where: { $0.0.id == item.id }) { PlayerController.shared.play(entries, startAt: i) }
    }

    func playTrack(_ track: TrackItem, converted: Bool) {
        let list: [(TrackItem, URL)] = visibleTracks.compactMap { t in
            if converted {
                switch t.state {
                case .done(let out): return (t, out)
                case .kept: return (t, t.url)
                default: return nil
                }
            }
            return t.info != nil ? (t, t.url) : nil
        }
        let entries = list.map { t, url in
            PlayEntry(id: "\(converted ? "c" : "o")-\(t.id)", url: url, title: t.displayTitle,
                      subtitle: (t.info?.artist ?? L.unknownArtist) + " · " + (converted ? L.convertedShort : L.original),
                      artwork: t.artwork, isVideo: false,
                      // Обложку в полном качестве берём из оригинала: в готовом файле она ужата до 600 px.
                      coverSource: t.info?.coverStreamIndex.map { (t.url, $0) },
                      lyrics: t.info.map {
                          LyricsQuery(file: t.url, title: $0.title ?? t.url.deletingPathExtension().lastPathComponent,
                                      artist: $0.artist, album: $0.album, duration: $0.duration)
                      })
        }
        if let i = list.firstIndex(where: { $0.0.id == track.id }) { PlayerController.shared.play(entries, startAt: i) }
    }

    // MARK: - Музыка

    /// Треки, которые пойдут в работу: все или только отмеченные.
    /// Что пойдёт в конвертацию: отмеченные (если есть), иначе всё, что видно в списке.
    var tracksInScope: [TrackItem] {
        let visible = visibleTracks
        let checked = visible.filter(\.isChecked)
        return checked.isEmpty ? visible : checked
    }

    var hasCheckedTracks: Bool { visibleTracks.contains(where: \.isChecked) }

    var convertibleTracks: [TrackItem] {
        tracksInScope.filter { t in
            switch t.state {
            case .ready, .done, .kept, .failed: t.info != nil
            default: false
            }
        }
    }

    func convertTracks() {
        let list = convertibleTracks
        guard !list.isEmpty, !isMusicBusy, ensureDestination() else { return }
        batch = (model, [], 0, 0, 0)
        musicBatchStatus = nil
        let folder = musicDestination
        musicBatchIDs = []
        musicETA = ETATracker()
        for t in list {
            guard let plan = t.plan(for: model) else { continue }
            t.setState(.queued, for: model)
            musicQueue.append(t)
            musicBatchIDs.insert(t.id)
            musicETA.add(t.id, expected: Self.musicExpected(t, plan: plan), kind: .music)
        }
        musicBatchTotal = musicBatchIDs.count
        batchInLibrary = []
        libraryIndex = [:]
        guard addToMusic else { pumpMusic(folder: folder); return }
        // Треки из медиатеки «Музыки» не должны попадать туда второй раз — узнаём, какие файлы уже там.
        musicPreparing = true
        Task {
            do { libraryIndex = try await MusicLibrary.libraryIndex() }
            catch { AppLog.error("Music library index failed: \(error.localizedDescription)") }
            musicPreparing = false
            pumpMusic(folder: folder)
        }
    }

    private func pumpMusic(folder: URL) {
        while musicRunning < Self.maxParallelTracks, !musicQueue.isEmpty {
            let t = musicQueue.removeFirst()
            guard t.state(for: batch.model) == .queued, let plan = t.plan(for: batch.model) else {
                musicBatchTotal -= 1
                musicETA.drop(t.id)
                continue
            }
            musicRunning += 1
            let done: @MainActor (URL?) -> Void = { [weak self] output in
                guard let self else { return }
                self.musicRunning -= 1
                self.musicETA.finish(t.id)
                if let output {
                    self.batch.outputs.append((output, t))
                    if plan == .compatible { self.batch.kept += 1 } else { self.batch.converted += 1 }
                } else if case .failed? = t.state(for: self.batch.model) {
                    self.batch.failed += 1
                }
                self.pumpMusic(folder: folder)
            }
            if plan == .compatible && !t.needsRetag, let pid = libraryIndex[MusicLibrary.normPath(t.url.path)] {
                // Уже в «Музыке» и подходит iPod: ничего не копируем, запись в медиатеке не трогаем.
                musicRunning -= 1
                t.musicPersistentID = pid
                t.setMusicError(nil, for: batch.model)
                t.setState(.kept, for: batch.model)
                batch.kept += 1
                batchInLibrary.append(pid)
                musicETA.finish(t.id)
                continue
            } else if plan == .compatible && !t.needsRetag {
                t.copyAsIs(model: batch.model, into: folder, completion: done)
            } else {
                t.convert(plan: plan, model: batch.model, into: folder, completion: done)
            }
        }
        if musicRunning == 0 && musicQueue.isEmpty { finishMusicBatch() }
    }

    private static func musicExpected(_ t: TrackItem, plan: AudioPlan) -> Double {
        plan == .compatible && !t.needsRetag
            ? ConversionETA.copySeconds
            : ConversionETA.expected(media: t.info?.duration ?? 0, kind: .music)
    }

    /// Сколько примерно осталось до конца пачки треков.
    var musicRemaining: Double? {
        guard isMusicBusy else { return nil }
        let running = tracks.reduce(0.0) { sum, t in
            guard musicBatchIDs.contains(t.id), case .converting(let p) = t.state else { return sum }
            return sum + musicETA.expected(t.id) * p
        }
        return musicETA.remaining(running: running)
    }

    /// Сколько примерно займёт конвертация треков по кнопке внизу (до старта).
    var musicEstimate: Double? {
        guard !isMusicBusy else { return nil }
        let t = convertibleTracks.reduce(0.0) { sum, tr in
            guard let plan = tr.plan(for: model) else { return sum }
            return sum + Self.musicExpected(tr, plan: plan)
        }
        return t > 0 ? t : nil
    }

    /// Общий прогресс пачки треков: готовые + доли идущих.
    var musicBatchProgress: (done: Int, total: Int, fraction: Double)? {
        guard isMusicBusy, musicBatchTotal > 1 else { return nil }
        let done = batch.converted + batch.kept + batch.failed
        let running = tracks.reduce(0.0) { sum, t in
            guard musicBatchIDs.contains(t.id), case .converting(let p) = t.state else { return sum }
            return sum + p
        }
        return (done, musicBatchTotal, min(1, (Double(done) + running) / Double(musicBatchTotal)))
    }

    /// Партия для «Музыки»: по 50 треков за один вызов — длинный список не упирается в лимиты osascript,
    /// а ошибка в одной партии не теряет остальные. Пользователю лимит не виден.
    private static let musicChunk = 50

    private func finishMusicBatch() {
        let b = batch
        guard b.converted + b.kept + b.failed > 0 else { return }
        let summary = L.musicSummary(converted: b.converted, kept: b.kept - batchInLibrary.count, failed: b.failed)
        let notifyFile = b.outputs.first?.0 ?? musicFolder
        let batchTracks = tracks.filter { musicBatchIDs.contains($0.id) }
        // Ошибки конвертации: файл и текст ffmpeg.
        var failures: [SupportReport.Failure] = batchTracks.compactMap { t in
            if case .failed(let msg)? = t.state(for: b.model) { return .init(file: t.url.lastPathComponent, stage: "convert", error: msg) }
            return nil
        }
        func report(_ ok: [String]) -> String? {
            failures.isEmpty ? nil : SupportReport.text(model: b.model, kind: "music", succeeded: ok, total: musicBatchTotal, failures: failures)
        }
        AppLog.info("Music batch for \(b.model.rawValue): \(summary)")
        Usage.converted(.music, model: b.model, done: b.converted + b.kept, errors: failures.map(\.error))
        for f in failures { AppLog.error("Track failed: \(f.file) — \(f.stage): \(f.error)") }
        if failures.isEmpty { musicETA.learn() }
        musicETA = ETATracker()
        let inLibrary = batchInLibrary
        let summaryFull = inLibrary.isEmpty ? summary : summary + " · " + L.alreadyInMusic(inLibrary.count)
        if !inLibrary.isEmpty { AppLog.info("Already in Music, not re-added: \(inLibrary.count)") }
        if addToMusic, b.outputs.isEmpty, !inLibrary.isEmpty {
            // Всё уже было в медиатеке — только плейлист, если он включён.
            let playlist = trackPlaylist
            musicBatchStatus = (summaryFull, b.failed == 0)
            musicReport = report([])
            IPodSync.shared.addBegan()
            Task {
                defer { IPodSync.shared.addEnded(b.model, ok: true) }
                do { try await MusicLibrary.addToPlaylist(inLibrary, playlist: playlist) }
                catch { musicBatchStatus = (summaryFull + " · " + error.localizedDescription, false) }
            }
            Notifier.notify(title: L.musicReady(b.model.title), body: summaryFull, fileURL: notifyFile)
            return
        }
        guard addToMusic, !b.outputs.isEmpty else {
            musicBatchStatus = (summary, b.failed == 0)
            musicReport = report(b.outputs.map { $0.1.url.lastPathComponent })
            Notifier.notify(title: L.musicReady(b.model.title), body: summary, fileURL: notifyFile)
            return
        }
        musicBatchStatus = (L.addingToMusic, true)
        musicReport = nil
        let playlist = trackPlaylist
        IPodSync.shared.addBegan()
        Task {
            var added: [String] = []
            defer { IPodSync.shared.addEnded(b.model, ok: !added.isEmpty || !inLibrary.isEmpty) }
            for start in stride(from: 0, to: b.outputs.count, by: Self.musicChunk) {
                let part = Array(b.outputs[start..<min(start + Self.musicChunk, b.outputs.count)])
                let items = part.map { out, t -> MusicLibrary.Item in
                    // WAV/AIFF не хранят обложку внутри — ставим её треку в медиатеке.
                    let noEmbeddedArt = ["wav", "aif", "aiff", "aifc"].contains(out.pathExtension.lowercased())
                    return MusicLibrary.Item(file: out, rating: t.rating > 0 ? t.rating : nil,
                                             name: t.info?.title ?? "", artist: t.info?.artist ?? "", album: t.info?.album ?? "",
                                             cover: noEmbeddedArt ? t.fetched?.coverFile : nil)
                }
                musicBatchStatus = (L.addingToMusicN(start, b.outputs.count), true)
                do {
                    let answers = try await MusicLibrary.add(items, playlist: playlist, asMusicVideo: false)
                    for (k, entry) in part.enumerated() {
                        let t = entry.1
                        let answer = k < answers.count ? answers[k] : ""
                        if answer.hasPrefix("ERR:") {
                            let msg = String(answer.dropFirst(4))
                            t.setMusicError(msg, for: b.model)
                            failures.append(.init(file: t.url.lastPathComponent, stage: "add to Music", error: msg))
                        } else {
                            t.setMusicError(nil, for: b.model)
                            if !answer.isEmpty { t.musicPersistentID = answer }
                            added.append(t.url.lastPathComponent)
                        }
                    }
                } catch {
                    // Вся партия не прошла (например, нет доступа к «Музыке») — дальше не идём.
                    let rest = b.outputs[start...]
                    for (_, t) in rest {
                        t.setMusicError(error.localizedDescription, for: b.model)
                        failures.append(.init(file: t.url.lastPathComponent, stage: "add to Music", error: error.localizedDescription))
                    }
                    break
                }
            }
            if !inLibrary.isEmpty, !playlist.isEmpty {
                do { try await MusicLibrary.addToPlaylist(inLibrary, playlist: playlist) }
                catch { failures.append(.init(file: "\(inLibrary.count) tracks", stage: "add to playlist", error: error.localizedDescription)) }
            }
            let allOK = failures.isEmpty
            let summary = summaryFull
            let text = allOK ? summary + " · " + (playlist.isEmpty ? L.inLibrary : L.inMusic(playlist))
                             : summary + " · " + L.addedToMusicPartial(added.count, b.outputs.count)
            musicBatchStatus = (text, allOK)
            musicReport = report(added)
            AppLog.info("Added to Music: \(added.count) of \(b.outputs.count)" + (playlist.isEmpty ? "" : " (playlist)"))
            for f in failures where f.stage != "convert" { AppLog.error("Not added to Music: \(f.file) — \(f.error)") }
            Notifier.notify(title: L.musicReady(b.model.title), body: text + ".", fileURL: notifyFile)
        }
    }

    /// Остановить всю пачку треков.
    func cancelMusic() {
        let queued = musicQueue
        musicQueue.removeAll()
        for t in queued { t.cancel() }
        for t in tracks where t.isConverting { t.cancel() }
    }

    /// Файл трека переименовали («Музыка» упорядочила медиатеку) — подменяем трек в списке на новый путь.
    func trackMoved(from old: URL, to new: URL) {
        guard let i = tracks.firstIndex(where: { $0.url.standardizedFileURL == old.standardizedFileURL }),
              !tracks.contains(where: { $0.url.standardizedFileURL == new.standardizedFileURL }) else { return }
        let was = tracks[i]
        guard !was.isActive else { return }
        let t = TrackItem(url: new)
        t.viewModel = was.viewModel
        t.isChecked = was.isChecked
        t.musicPersistentID = was.musicPersistentID
        t.artwork = was.artwork
        tracks[i] = t
        Task {
            await t.load()
            if was.rating != (t.info?.rating ?? 0) { t.rating = was.rating }
        }
    }

    func removeTrack(_ t: TrackItem) {
        musicQueue.removeAll { $0.id == t.id }
        t.cancel()
        tracks.removeAll { $0.id == t.id }
    }

    func clearTracks() {
        cancelMusic()
        if let cur = PlayerController.shared.current, !cur.isVideo { PlayerController.shared.close() }
        tracks.removeAll()
        musicScope = .all
        dupKeep = [:]
        dupSelection = []
        dupCache = nil   // иначе кэш держит все треки с обложками в памяти
        musicBatchStatus = nil
    }

    /// Звёзды 0–5. Если трек уже в «Музыке» — меняем и там (а оттуда при синхронизации — на iPod).
    func setRating(_ t: TrackItem, stars: Int) {
        let new = t.rating == stars * 20 ? 0 : stars * 20   // повторный клик по той же звезде — снять оценку
        t.rating = new
        guard let pid = t.musicPersistentID else { return }
        Task {
            do { try await MusicLibrary.setRating(persistentID: pid, rating: new) }
            catch { musicBatchStatus = (error.localizedDescription, false) }
        }
    }

    /// Отметка не переключает вид: «Выбранные» — отдельный фильтр списка.
    func setChecked(_ t: TrackItem, _ value: Bool) {
        t.isChecked = value
    }

    /// Отметить/снять видимые треки (с учётом поиска).
    func setAllChecked(_ value: Bool) {
        for t in visibleTracks { t.isChecked = value }
    }

    func openMusicFolder() {
        try? FileManager.default.createDirectory(at: musicDestination, withIntermediateDirectories: true)
        NSWorkspace.shared.open(musicDestination)
    }

    func convert(_ item: VideoItem) {
        guard ensureDestination() else { return }
        enqueueVideos([item])
    }

    // MARK: - Очередь видео

    /// Одновременно кодируем 2 видео: больше не ускоряет (процессор и аппаратный кодер заняты), а Mac тормозит.
    private static let maxParallelVideos = 2
    private struct VideoJob {
        let item: VideoItem
        let model: IPodModel
        let settings: EncodeSettings
        let root: URL
        let addToMusic: Bool
    }
    @ObservationIgnored private var videoQueue: [VideoJob] = []
    private var videoRunning = 0
    /// Текущая пачка: сколько всего, сколько закончилось, сколько с ошибкой.
    private(set) var videoBatch = (total: 0, finished: 0, failed: 0)
    @ObservationIgnored private var videoBatchIDs: Set<UUID> = []
    @ObservationIgnored private var videoBatchModels: Set<IPodModel> = []
    @ObservationIgnored private var videoETA = ETATracker()
    /// Итоги пачки по модели и качеству — для анонимной статистики.
    private struct UsageKey: Hashable { let model: IPodModel; let max: Bool }
    @ObservationIgnored private var videoUsage: [UsageKey: (done: Int, errors: [String])] = [:]

    var isVideoBusy: Bool { videoRunning > 0 || videoBatch.total > videoBatch.finished }

    /// Модель и настройки фиксируются сразу — можно переключить вкладку iPod и запускать другое.
    func enqueueVideos(_ list: [VideoItem]) {
        if !isVideoBusy {
            videoBatch = (0, 0, 0); videoBatchIDs = []; videoBatchModels = []
            videoBatchStatus = nil; videoReport = nil
            videoETA = ETATracker()
        }
        for item in list where !item.isConverting {
            item.setState(.queued, for: model)
            let s = settings(for: item)
            let kind: ConversionETA.Kind = s.isMax ? .videoMax : .video
            videoETA.add(item.id, expected: ConversionETA.expected(media: item.info?.duration ?? 0, kind: kind), kind: kind)
            videoQueue.append(VideoJob(item: item, model: model, settings: s, root: outputFolder, addToMusic: addToMusic))
            videoBatchIDs.insert(item.id)
            videoBatchModels.insert(model)
            videoBatch.total += 1
        }
        pumpVideos()
    }

    private func pumpVideos() {
        while videoRunning < Self.maxParallelVideos, !videoQueue.isEmpty {
            let job = videoQueue.removeFirst()
            // Убрали из списка или отменили, пока ждало, — не считаем.
            guard job.item.state(for: job.model) == .queued, items.contains(where: { $0.id == job.item.id }) else {
                videoBatch.total -= 1
                videoBatchIDs.remove(job.item.id)
                videoETA.drop(job.item.id)
                continue
            }
            videoRunning += 1
            job.item.quiet = videoBatch.total > 1
            job.item.onFinish = { [weak self, weak item = job.item] in
                guard let self else { return }
                self.videoRunning -= 1
                let st = item?.state(for: job.model)
                if case .failed? = st { self.videoBatch.failed += 1 }
                if st == nil {                          // отменили во время конвертации
                    self.videoBatch.total -= 1
                    self.videoETA.drop(job.item.id)
                } else {
                    self.videoBatch.finished += 1
                    let key = UsageKey(model: job.model, max: job.settings.isMax)
                    if case .failed(let msg)? = st { self.videoUsage[key, default: (0, [])].errors.append(msg) }
                    else { self.videoUsage[key, default: (0, [])].done += 1 }
                    self.videoETA.finish(job.item.id)
                }
                self.pumpVideos()
            }
            job.item.convert(model: job.model, settings: job.settings, videoRoot: job.root, addToMusic: job.addToMusic)
        }
        if videoRunning == 0 && videoQueue.isEmpty && videoBatch.total + videoBatch.finished > 0 { finishVideoBatch() }
    }

    private func finishVideoBatch() {
        let b = videoBatch
        let batchItems = items.filter { videoBatchIDs.contains($0.id) }
        videoStatusModel = videoBatchModels.count == 1 ? videoBatchModels.first : nil
        let failures: [SupportReport.Failure] = batchItems.compactMap { v in
            if case .failed(let msg) = v.state { return .init(file: v.url.lastPathComponent, stage: "convert", error: msg) }
            return nil
        }
        let ok = batchItems.compactMap { v -> String? in if case .done = v.state { return v.url.lastPathComponent }; return nil }
        AppLog.info("Video batch: \(ok.count) done, \(failures.count) failed of \(b.total)")
        videoReport = failures.isEmpty ? nil
            : SupportReport.text(model: videoBatchModels.first ?? model, kind: "video", succeeded: ok, total: b.total, failures: failures)
        if b.total > 1 {
            let body = L.videosSummary(done: b.finished - b.failed, failed: b.failed)
            videoBatchStatus = (body, failures.isEmpty)
            let title = videoBatchModels.count == 1 ? L.videoReady(videoBatchModels.first!.title) : L.videosReadyTitle
            Notifier.notify(title: title, body: body, fileURL: outputFolder)
        }
        for (k, u) in videoUsage { Usage.converted(.video, model: k.model, max: k.max, done: u.done, errors: u.errors) }
        videoUsage = [:]
        if failures.isEmpty { videoETA.learn() }
        videoETA = ETATracker()
        videoBatch = (0, 0, 0)
        videoBatchIDs = []
        videoBatchModels = []
    }

    /// Сколько примерно осталось до конца пачки видео.
    var videoRemaining: Double? {
        guard isVideoBusy else { return nil }
        let running = items.reduce(0.0) { sum, v in
            guard videoBatchIDs.contains(v.id), case .converting(let p) = v.state else { return sum }
            return sum + videoETA.expected(v.id) * p
        }
        return videoETA.remaining(running: running)
    }

    /// Сколько примерно займёт конвертация по кнопке внизу (до старта).
    var videoEstimate: Double? {
        guard !isVideoBusy else { return nil }
        let t = videosToConvert.reduce(0.0) { sum, v in
            sum + ConversionETA.expected(media: v.info?.duration ?? 0, kind: settings(for: v).isMax ? .videoMax : .video)
        }
        return t > 0 ? t : nil
    }

    /// Общий прогресс пачки видео: готовые + доли идущих.
    var videoBatchProgress: (done: Int, total: Int, fraction: Double)? {
        guard isVideoBusy, videoBatch.total > 1 else { return nil }
        let running = items.reduce(0.0) { sum, v in
            guard videoBatchIDs.contains(v.id), case .converting(let p) = v.state else { return sum }
            return sum + p
        }
        return (videoBatch.finished, videoBatch.total, min(1, (Double(videoBatch.finished) + running) / Double(videoBatch.total)))
    }

    // MARK: - Место на iPod

    /// Сколько примерно займёт на iPod то, что уйдёт в конвертацию по кнопке внизу (для текущего раздела).
    var pendingBytes: Int64 {
        switch section {
        case .music:
            return convertibleTracks.reduce(0) { sum, t in
                guard let info = t.info, let plan = t.plan(for: model) else { return sum }
                return sum + AudioRules.estimatedBytes(plan, info: info)
            }
        case .videos:
            return videosToConvert.reduce(0) { sum, v in
                guard let info = v.info else { return sum }
                return sum + settings(for: v).estimatedBytes(for: info)
            }
        }
    }

    /// Остановить все видео: и ждущие в очереди, и идущие.
    func cancelVideos() {
        let queued = videoQueue
        videoQueue.removeAll()
        videoBatch.total -= queued.count
        for j in queued { j.item.setState(nil, for: j.model); j.item.onFinish = nil }
        for v in items where v.isConverting { v.cancel() }
        if videoRunning == 0 { finishVideoBatch() }
    }

    // MARK: - Выбор и фильтр видео

    /// Все или только отмеченные.
    var videoScope: MusicScope = .all
    /// Фильтр по типу: nil — все, иначе только клипы / фильмы / сериалы.
    var videoFilter: VideoCategory?
    /// «Дубликаты» видео: какую копию группы оставить (вместо лучшей) и какие лишние выбраны.
    var videoDupKeep: [String: UUID] = [:]
    var videoDupSelection: Set<UUID> = []

    /// Что видно в списке (с учётом фильтра по типу).
    var visibleVideos: [VideoItem] {
        if videoScope == .duplicates { return videoDuplicateGroups.flatMap(\.all) }
        return items.filter { v in
            (videoScope == .all || v.isChecked) && (videoFilter == nil || v.meta?.category == videoFilter)
        }
    }

    var hasCheckedVideos: Bool { visibleVideos.contains(where: \.isChecked) }

    func videoCount(_ c: VideoCategory?) -> Int {
        c.map { cat in items.filter { $0.meta?.category == cat }.count } ?? items.count
    }

    var checkedVideos: [VideoItem] { items.filter(\.isChecked) }

    /// Что пойдёт в конвертацию по кнопке внизу: видимые (фильтр) — все или только отмеченные.
    var videosToConvert: [VideoItem] {
        let visible = visibleVideos
        let checked = visible.filter(\.isChecked)
        return (checked.isEmpty ? visible : checked).filter { v in
            switch v.state {
            case .ready, .failed, .done: v.info != nil
            default: false
            }
        }
    }

    func setVideoChecked(_ v: VideoItem, _ value: Bool) {
        v.isChecked = value
    }

    func setAllVideosChecked(_ value: Bool) {
        for v in visibleVideos { v.isChecked = value }
    }

    /// Поменять тип всем отмеченным: Клип / Фильм / Сериал.
    func applyCategory(_ c: VideoCategory) {
        for v in checkedVideos where !v.isConverting {
            guard var m = v.meta else { continue }
            if m.category == c { continue }
            m.category = c
            // Для сериала без названия шоу берём название файла/фильма.
            if c == .serial && m.show.isEmpty { m.show = m.title.isEmpty ? v.url.deletingPathExtension().lastPathComponent : m.title }
            v.meta = m
        }
    }

    func convertAll() {
        let list = videosToConvert
        guard !list.isEmpty, ensureDestination() else { return }
        enqueueVideos(list)
    }

    /// Очистить список видео (идущие конвертации останавливаются).
    func clearVideos() {
        cancelVideos()
        if let cur = PlayerController.shared.current, cur.isVideo { PlayerController.shared.close() }
        items.removeAll()
        videoScope = .all
        videoFilter = nil
        videoDupKeep = [:]
        videoDupSelection = []
    }

    func remove(_ item: VideoItem) {
        item.cancel()
        items.removeAll { $0.id == item.id }
        videoDupSelection.remove(item.id)
    }

    func openOutputFolder() {
        try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(outputFolder)
    }

    func openPanel() {
        guard hasIPod else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        if section == .music {
            panel.canChooseDirectories = true
            panel.allowedContentTypes = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .folder]
                + AudioRules.audioExtensions.compactMap { UTType(filenameExtension: $0) }
            panel.message = L.chooseTracks
        } else {
            panel.canChooseDirectories = false
            panel.canChooseDirectories = true
            panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .avi, .folder]
                + Self.videoExtensions.compactMap { UTType(filenameExtension: $0) }
            panel.message = L.chooseVideos
        }
        if panel.runModal() == .OK { add(panel.urls) }
    }
}

/// Ограничитель одновременных задач (анализ файлов: ffprobe + превью).
actor TaskLimiter {
    /// Разбор файлов (ffprobe + обложка): половина ядер, от 4 до 8.
    static let probes = TaskLimiter(min(8, max(4, ProcessInfo.processInfo.activeProcessorCount / 2)))
    private var free: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ n: Int) { free = n }

    func acquire() async {
        if free > 0 { free -= 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { free += 1 } else { waiters.removeFirst().resume() }
    }
}
#endif
