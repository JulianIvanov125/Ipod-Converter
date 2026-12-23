#if os(macOS)
import AppKit
import SwiftUI

// MARK: - История скачиваний

/// Один скачанный ролик: что это, откуда и где лежит оригинал.
struct DownloadRecord: Codable, Identifiable, Equatable {
    var id: String              // ID ролика на сайте
    var title: String
    var channel: String
    var link: String
    var path: String
    var date: Date
    var width: Int?
    var height: Int?
    /// Закладка на файл: находит его, даже если его переименовали или перенесли в Finder.
    var bookmark: Data?

    init(video v: OnlineVideo, date: Date = Date()) {
        id = v.info.id
        title = v.info.title
        channel = OnlineMeta.cleanChannel(v.info.channel ?? v.info.uploader ?? "")
        link = v.info.webpageURL ?? ""
        path = v.file.path
        self.date = date
        width = v.info.width
        height = v.info.height
        bookmark = try? v.file.bookmarkData()
    }

    /// Где файл сейчас; nil — удалён или в Корзине.
    var file: URL? {
        let u = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) { return u }
        var stale = false
        guard let bookmark, let moved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                                 bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: moved.path),
              !moved.pathComponents.contains(".Trash"), !moved.pathComponents.contains(".Trashes") else { return nil }
        return moved
    }

    /// Превью ролика лежит в скрытой папке рядом с тем местом, куда он скачан.
    var cover: URL? {
        YTDLP.sidecars(id: id, folder: URL(fileURLWithPath: path).deletingLastPathComponent()).cover
    }

    var quality: String {
        guard let w = width, let h = height else { return "" }
        // Широкие клипы ниже 16:9 по высоте — судим и по ширине.
        if w >= 3840 || h >= 2160 { return "4K" }
        return "\(max(h, w * 9 / 16))p"
    }

    /// Все слова запроса есть в названии или канале, без учёта регистра и диакритики.
    func matches(_ query: String) -> Bool {
        let text = "\(title) \(channel)"
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

@MainActor @Observable
final class DownloadHistory {
    private(set) var records: [DownloadRecord] = []
    @ObservationIgnored private let store: URL

    static var defaultStore: URL {
        YTDLP.managedURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("downloads.json")
    }

    /// Истории ещё нет — собираем её из уже скачанного в папке.
    init(store: URL, folder: URL) {
        self.store = store
        if let d = try? Data(contentsOf: store) {
            if let r = try? JSONDecoder().decode([DownloadRecord].self, from: d) { records = r; return }
            // Файл испорчен: откладываем, а не затираем.
            try? FileManager.default.moveItem(at: store, to: store.appendingPathExtension("bad"))
        }
        records = Self.scan(folder)
        if !records.isEmpty { save() }
    }

    static func scan(_ folder: URL) -> [DownloadRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        return files.compactMap { f -> DownloadRecord? in
            // «Название [id].mp4»
            let name = f.deletingPathExtension().lastPathComponent
            guard name.hasSuffix("]"), let open = name.range(of: "[", options: .backwards) else { return nil }
            let id = String(name[open.upperBound...].dropLast())
            let side = YTDLP.sidecars(id: id, folder: folder)
            guard let info = OnlineVideoInfo.load(side.info) else { return nil }
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            return DownloadRecord(video: OnlineVideo(file: f, info: info, cover: side.cover), date: date)
        }
        .sorted { $0.date > $1.date }
    }

    /// Повторная загрузка того же ролика обновляет запись и поднимает её наверх.
    func add(_ v: OnlineVideo) {
        let r = DownloadRecord(video: v)
        records.removeAll { $0.id == r.id }
        records.insert(r, at: 0)
        save()
    }

    /// Убирает только запись, сам файл не трогает.
    func remove(_ r: DownloadRecord) {
        records.removeAll { $0.id == r.id }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: store, options: .atomic)
        } catch {
            AppLog.error("Download history not saved: \(error.localizedDescription)")
        }
    }
}

// MARK: - Окно истории

struct DownloadHistoryView: View {
    @Bindable var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let all = store.downloadHistory.records
        let found = all.filter { $0.matches(query) }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L.dhTitle).font(.headline)
                TextField(L.dhSearch, text: $query).textFieldStyle(.roundedBorder)
                Button(L.dhDone) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            if found.isEmpty {
                Text(all.isEmpty ? L.dhEmpty : L.dhNothing)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { r in
                            DownloadHistoryRow(record: r, onRemove: { store.downloadHistory.remove(r) },
                                               onAgain: { if store.download(r.link) > 0 { dismiss() } })
                            Divider().padding(.leading, 14)
                        }
                    }
                }
            }
        }
        .frame(width: 620, height: 460)
    }
}

private struct DownloadHistoryRow: View {
    let record: DownloadRecord
    let onRemove: () -> Void
    let onAgain: () -> Void

    var body: some View {
        let file = record.file
        HStack(spacing: 12) {
            Group {
                if let c = record.cover, let img = NSImage(contentsOf: c) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "film").foregroundStyle(.secondary)
                }
            }
            .frame(width: 80, height: 45)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.system(size: 12, weight: .medium)).lineLimit(2).help(record.title)
                Text([record.channel, record.quality, record.date.formatted(date: .abbreviated, time: .omitted)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                if file == nil {
                    Text(L.dhMissing).font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            if let file {
                Button { NSWorkspace.shared.open(file) } label: { Image(systemName: "play.fill") }
                    .help(L.dhPlay).accessibilityLabel(L.dhPlay)
                Button(L.dhShow) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            } else if YTDLP.isLink(record.link) {
                Button(L.dhAgain, action: onAgain)
            }
            if YTDLP.isLink(record.link), let u = URL(string: record.link) {
                Button { NSWorkspace.shared.open(u) } label: { Image(systemName: "link") }
                    .help(L.dhPage).accessibilityLabel(L.dhPage)
            }
            Button(action: onRemove) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(L.dhForget).accessibilityLabel(L.dhForget)
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

extension L {
    static var dhTitle: String { t("Download history", "История скачиваний", "Історія завантажень", "Гісторыя спамповак") }
    static var dhSearch: String { t("Search by title or channel", "Поиск по названию или каналу", "Пошук за назвою або каналом", "Пошук па назве або канале") }
    static var dhDone: String { t("Done", "Готово", "Готово", "Гатова") }
    static var dhEmpty: String { t("Nothing downloaded yet", "Пока ничего не скачано", "Поки нічого не завантажено", "Пакуль нічога не спампавана") }
    static var dhNothing: String { t("Nothing found", "Ничего не найдено", "Нічого не знайдено", "Нічога не знойдзена") }
    static var dhMissing: String { t("The file was deleted", "Файл удалён", "Файл видалено", "Файл выдалены") }
    static var dhPlay: String { t("Play", "Смотреть", "Дивитися", "Глядзець") }
    static var dhShow: String { t("Show in Finder", "Показать в Finder", "Показати у Finder", "Паказаць у Finder") }
    static var dhAgain: String { t("Download again", "Скачать снова", "Завантажити знову", "Спампаваць зноў") }
    static var dhPage: String { t("Open the video page", "Открыть страницу ролика", "Відкрити сторінку ролика", "Адкрыць старонку роліка") }
    static var dhForget: String { t("Remove from history (the file stays)", "Убрать из истории (файл останется)", "Прибрати з історії (файл залишиться)", "Прыбраць з гісторыі (файл застанецца)") }
}
#endif
