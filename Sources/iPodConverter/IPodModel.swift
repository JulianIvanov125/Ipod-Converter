import Foundation

/// Все iPod, которые умеют показывать видео (shuffle, mini, nano 1–2 и nano 6 видео не играют).
/// Параметры кодирования — по техспецификациям Apple (по памяти, не сверены с первоисточником):
/// разрешение = экран устройства, профиль/уровень H.264 — максимум, который заявлен для модели.
enum IPodModel: String, CaseIterable, Identifiable {
    // rawValue используются в настройках — не переименовывать.
    case classic5G
    case classic55G
    case classic6G
    case classic65G
    case classic7G
    case nano3
    case nano4
    case nano5
    case nano7
    case touch1
    case touch4
    case touch5

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic5G: "iPod 5G"
        case .classic55G: "iPod 5.5G"
        case .classic6G: "iPod classic 6G"
        case .classic65G: "iPod classic 6.5G"
        case .classic7G: "iPod classic 7G"
        case .nano3: "iPod nano 3"
        case .nano4: "iPod nano 4"
        case .nano5: "iPod nano 5"
        case .nano7: "iPod nano 7"
        case .touch1: "iPod touch 1–3"
        case .touch4: "iPod touch 4"
        case .touch5: "iPod touch 5–7"
        }
    }

    /// Пояснение для списка всех моделей.
    var details: String {
        switch self {
        case .classic5G: "Video · 2005"
        case .classic55G: "Enhanced · 2006"
        case .classic6G: "80/160 \(L.gb) · 2007"
        case .classic65G: "120 \(L.gb) · 2008"
        case .classic7G: "160 \(L.gb) · 2009"
        case .nano3: "\(L.chubby) · 2007"
        case .nano4: "2008"
        case .nano5: "\(L.withCamera) · 2009"
        case .nano7: "2012–2015"
        case .touch1: "2007–2009"
        case .touch4: "Retina · 2010"
        case .touch5: "2012–2019"
        }
    }

    /// Есть ли режим «Максимум» 640×480. Экран всё равно 320×240, но картинка резче
    /// (iPod сам уменьшает кадр) и годится для TV-выхода.
    /// У iPod 5G (2005) 640×480 в спецификации нет — только 320×240, Level 1.3.
    /// У 5.5G 640×480 по спецификации есть, но на живом 5.5G все варианты 640 (VBV 1500/2000, 1200/1200,
    /// 1500/1000) давали артефакты декодера — поэтому «Максимума» нет и у него.
    var supportsMax: Bool {
        switch self {
        case .classic6G, .classic65G, .classic7G, .nano3, .nano4, .nano5, .nano7: true
        default: false
        }
    }

    /// Плейлист в Music.app, который синхронизируется только с этим iPod.
    var playlistName: String { title }

    var fileSuffix: String { title }

    /// Модели в избранном по умолчанию.
    static let defaultFavorites: [IPodModel] = [.classic5G, .nano7]

    func settings(max: Bool) -> EncodeSettings {
        if max && supportsMax {
            switch self {
            case .nano7:
                // nano 7: H.264 до 720×576, Baseline/Main/High Level 3.0 (спецификация Apple, support.apple.com/112039).
                // При 30 кадр/с Level 3.0 вмещает 720×480 (40 500 макроблоков/с), поэтому рамка 720×480.
                return EncodeSettings(w: 720, h: 480, profile: "main", level: "3.0",
                                      videoKbps: 2000, maxrateKbps: 2500, bufsizeKbps: 5000, isMax: true)
            case .classic6G, .classic65G, .classic7G:
                // iPod classic: H.264 до 2.5 Мбит/с, 640×480, Baseline до Level 3.0 (спецификация Apple).
                return EncodeSettings(w: 640, h: 480, profile: "baseline", level: "3.0",
                                      videoKbps: 2300, maxrateKbps: 2500, bufsizeKbps: 3000, isMax: true)
            default:
                // nano 3–5: до 1.5 Мбит/с, 640×480, Low-Complexity Baseline
                // (как пресет HandBrake «iPod Legacy»: VBV 1500/2000).
                return EncodeSettings(w: 640, h: 480, profile: "baseline", level: "3.0",
                                      videoKbps: 1400, maxrateKbps: 1500, bufsizeKbps: 2000, isMax: true)
            }
        }
        switch self {
        case .classic5G, .classic55G:
            // 5G и 5.5G: H.264 до 768 кбит/с, 320×240, Baseline до Level 1.3.
            // Декодер у них капризный: x264 с буфером 1536 (до ~1,5 Мбит за секунду на склейках) и кадром 320×180
            // давал на 5.5G артефакты. Чисто играет кодер Apple, кадр кратен 16, буфер = потолку
            // (проверено на устройстве, см. safeDecoder). Кодер Apple с потолком 768 садится на ~520–540 кбит/с,
            // зато без всплесков: постоянный битрейт 640 давал секунды по 1,1–1,5 Мбит, и на них 5.5G подвисал
            // (вариант «N1» с теста, 2026-12-22). Лёгкая резкость возвращает часть чёткости.
            var s = EncodeSettings(w: 320, h: 240, profile: "baseline", level: "1.3",
                                   videoKbps: 640, maxrateKbps: 768, bufsizeKbps: 768, isMax: false)
            s.safeDecoder = true
            // 44,1 кГц — как у почти всех исходников (без пересчёта); пик с запасом −2,5 дБ: AAC «выстреливает»
            // поверх ограничителя на −1 дБ (было +0,2 дБ на громком клипе — iPod это обрезает, слышен треск).
            s.audioRate = 44100
            s.audioFilter = "volume=-2.5dB,alimiter=limit=0.708:level=false"
            return s
        case .classic6G, .classic65G, .classic7G, .nano3, .nano4:
            return .init(w: 320, h: 240, profile: "baseline", level: "3.0",
                         videoKbps: 740, maxrateKbps: 768, bufsizeKbps: 1536, isMax: false)
        case .nano5:
            return .init(w: 376, h: 240, profile: "baseline", level: "3.0",
                         videoKbps: 800, maxrateKbps: 1000, bufsizeKbps: 2000, isMax: false)
        case .nano7:
            return .init(w: 432, h: 240, profile: "baseline", level: "3.0",
                         videoKbps: 900, maxrateKbps: 1200, bufsizeKbps: 2400, isMax: false)
        case .touch1:
            return .init(w: 480, h: 320, profile: "baseline", level: "3.0",
                         videoKbps: 1200, maxrateKbps: 1500, bufsizeKbps: 3000, isMax: false)
        case .touch4:
            return .init(w: 960, h: 640, profile: "main", level: "3.1",
                         videoKbps: 2000, maxrateKbps: 2500, bufsizeKbps: 5000, isMax: false)
        case .touch5:
            return .init(w: 1136, h: 640, profile: "high", level: "4.1",
                         videoKbps: 2500, maxrateKbps: 3500, bufsizeKbps: 7000, isMax: false)
        }
    }
}

/// Конкретные параметры кодирования.
enum VideoCodec: String, CaseIterable, Identifiable {
    case h264, hevc
    var id: String { rawValue }
    var title: String { self == .h264 ? "H.264" : "HEVC (H.265)" }
}

enum VideoContainer: String, CaseIterable, Identifiable {
    case m4v, mp4, mov
    var id: String { rawValue }
    /// Muxer ffmpeg.
    var muxer: String { self == .m4v ? "ipod" : rawValue }
}

struct EncodeSettings: Equatable {
    var w: Int
    var h: Int
    var profile: String
    var level: String
    var videoKbps: Int
    var maxrateKbps: Int
    var bufsizeKbps: Int
    var isMax: Bool
    /// AAC-LC: максимум, заявленный для iPod, — 160 кбит/с, 48 кГц.
    var audioKbps: Int = 160
    var audioRate: Int = 48000
    var codec: VideoCodec = .h264
    var container: VideoContainer = .m4v
    /// Пользователь поменял пресет на свои настройки.
    var isCustom = false
    /// Частота кадров не выше (iPod — 30).
    var fpsMax = 30
    /// Видео для старых декодеров (iPod 5G/5.5G): кодер Apple (h264_videotoolbox), а без него — x264 без
    /// режимов, которые их декодер путает; стороны кадра кратны 16 (без обрезки кадра в потоке), ключевой
    /// кадр каждые 2 с — сбой декодера не тянется дольше.
    var safeDecoder = false
    /// Клип на весь экран 4:3 (5G/5.5G с кодером Apple): бока широкого кадра обрезаны, резкость тоньше,
    /// поток до 850 кбит/с, а самые тяжёлые секунды смягчаются (soften) — вариант «P3» с теста на 5.5G, 2026-12-22.
    var fillScreen = false
    /// Полусекунды (номер = время × 2) → степень смягчения 1…6. Заполняется по замеру готового файла.
    var soften: [Int: Int] = [:]
    /// Фильтр звука перед AAC: ограничитель пиков, чтобы iPod не обрезал перегруз (треск).
    var audioFilter = "alimiter=limit=0.891:level=false"

    var codecLabel: String { codec == .h264 ? "H.264 \(profileName)" : "HEVC" }

    var profileName: String {
        switch profile {
        case "main": "Main"
        case "high": "High"
        default: "Baseline"
        }
    }

    /// Итоговое разрешение: вписываем в w×h, не увеличиваем, чётные стороны.
    /// Не раздувать «бедные» исходники: битрейт видео — не больше исходного × 1,3 (запас на перекодирование
    /// и на менее экономный Baseline), но не ниже 500 кбит/с. Деталей больше, чем в исходнике, не появится —
    /// клип на 786 кбит/с в 2 Мбит/с просто весил бы вдвое больше. Битрейт исходника неизвестен — пресет как есть.
    func cappedBitrate(for info: MediaInfo?) -> EncodeSettings {
        guard let src = info?.videoBitrate, src > 0 else { return self }
        let cap = max(500, Int(Double(src) / 1000 * 1.3))
        guard cap < videoKbps else { return self }
        var s = self
        let ratio = Double(cap) / Double(videoKbps)
        s.videoKbps = cap
        s.maxrateKbps = max(cap, Int(Double(maxrateKbps) * ratio))
        s.bufsizeKbps = max(s.maxrateKbps, Int(Double(bufsizeKbps) * ratio))
        return s
    }

    /// Музыкальный клип для 5G/5.5G — на весь экран. Фильмы и сериалы не обрезаем: там края кадра и титры важнее.
    func forClip(_ category: VideoCategory?) -> EncodeSettings {
        guard safeDecoder, codec == .h264, category == .musicVideo, FFmpeg.hasVideoToolboxH264 else { return self }
        var s = self
        s.fillScreen = true
        s.maxrateKbps = maxrateKbps * 850 / 768
        s.bufsizeKbps = s.maxrateKbps
        return s
    }

    /// Кадр шире экрана — обрезаем бока до пропорций экрана.
    func cropsSides(of info: MediaInfo) -> Bool {
        fillScreen && info.displayWidth * h > info.displayHeight * w
    }

    func outputSize(for info: MediaInfo) -> (w: Int, h: Int) {
        let sh = max(info.displayHeight, 2)
        let sw = cropsSides(of: info) ? max(sh * w / h, 2) : max(info.displayWidth, 2)
        let scale = min(Double(w) / Double(sw), Double(h) / Double(sh), 1.0)
        let step = safeDecoder ? 16 : 2
        // Сначала до целого пикселя: 638 × (320/638) = 319,99…, без округления вышло бы 304 вместо 320.
        let ow = Int((Double(sw) * scale).rounded()) / step * step
        let oh = Int((Double(sh) * scale).rounded()) / step * step
        return (max(ow, step), max(oh, step))
    }

    /// Оценка размера: (видео + аудио битрейт) × длительность + ~2% на контейнер.
    func estimatedBytes(for info: MediaInfo) -> Int64 {
        let kbps = Double(videoKbps + (info.hasAudio ? audioKbps : 0))
        return Int64(kbps * 1000 / 8 * info.duration * 1.02)
    }
}
