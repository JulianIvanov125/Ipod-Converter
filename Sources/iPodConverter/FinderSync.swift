#if os(macOS)
import AppKit
import ApplicationServices
import Foundation
import Observation

// Синхронизация iPod кнопкой «Синхронизировать» в Finder. Команды для скриптов у macOS нет, поэтому
// открываем страницу iPod в боковой панели Finder и нажимаем кнопку через «Универсальный доступ».
// Базу iPod сами не пишем и на вопросы Finder («стереть и синхронизировать?») не отвечаем.

// MARK: - Поиск элементов в окне Finder

/// Элемент окна: AXUIElement в приложении, простая структура в тестах.
protocol UINode {
    var role: String { get }
    /// Подпись кнопки или заголовок окна.
    var label: String { get }
    /// Текст надписи (AXStaticText).
    var text: String { get }
    var isEnabled: Bool { get }
    var kids: [Self] { get }
}

enum FinderPage {
    /// Строка iPod в боковой панели (ячейка, на которой работает AXOpen). Список файлов справа не трогаем:
    /// он лежит глубже, во вложенной группе.
    static func sidebarCell<N: UINode>(in window: N, named name: String) -> N? {
        for split in window.kids where split.role == "AXSplitGroup" {
            for area in split.kids where area.role == "AXScrollArea" {
                for outline in area.kids where outline.role == "AXOutline" {
                    for row in outline.kids where row.role == "AXRow" {
                        for cell in row.kids where cell.role == "AXCell" {
                            if cell.kids.contains(where: { $0.role == "AXStaticText" && same($0.text, name) }) { return cell }
                        }
                    }
                }
            }
        }
        return nil
    }

    /// Кнопка «Синхронизировать» на странице iPod. Списки альбомов (тысячи строк) и вложенные окна пропускаем.
    static func syncButton<N: UINode>(in window: N, titles: Set<String>, depth: Int = 10) -> N? {
        guard depth > 0 else { return nil }
        for k in window.kids {
            if k.role == "AXButton", titles.contains(k.label) { return k }
            if ["AXOutline", "AXTable", "AXSheet"].contains(k.role) { continue }
            if let found = syncButton(in: k, titles: titles, depth: depth - 1) { return found }
        }
        return nil
    }

    /// Вопрос или сообщение Finder поверх страницы.
    static func hasSheet<N: UINode>(_ window: N) -> Bool { window.kids.contains { $0.role == "AXSheet" } }

    /// Имена сравниваем без разницы в форме записи Unicode (é одним символом или двумя).
    static func same(_ a: String, _ b: String) -> Bool {
        a.precomposedStringWithCanonicalMapping == b.precomposedStringWithCanonicalMapping
    }

    /// Подписи кнопки берём из самой macOS — на языках системы и по-английски.
    static func syncTitles(languages: [String] = Locale.preferredLanguages, table: [String: Any]? = systemTable) -> Set<String> {
        var out: Set<String> = ["Sync"]
        let codes = languages.flatMap { l -> [String] in
            let parts = l.split(separator: "-").map(String.init)
            return [l.replacingOccurrences(of: "-", with: "_"), parts.first ?? l]
        }
        for (lang, strings) in table ?? [:] where codes.contains(lang) || (lang.count > 2 && codes.contains(String(lang.prefix(2)))) {
            if let s = (strings as? [String: Any])?["Sync"] as? String { out.insert(s) }
        }
        // Если Apple перенесёт таблицу — известные подписи.
        if table == nil { out.formUnion(["Синхронизировать", "Синхронізувати"]) }
        return out
    }

    static let systemTable: [String: Any]? = {
        let path = "/System/Library/PrivateFrameworks/AMPDevices.framework/Versions/A/XPCServices/com.apple.amp.devicesui.xpc/Contents/Resources/Localizable.loctable"
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        return try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any]
    }()
}

/// Закончилась ли синхронизация: база iPod изменилась и больше ничего не пишется.
struct SyncProgress {
    enum Verdict: Equatable { case running, finished, unconfirmed }
    /// Состояние диска iPod: дата и размер базы плюс свободное место (меняется, пока копируются файлы).
    private let initial: String
    private var last: String
    private var quietSince: Double
    private(set) var databaseChanged = false

    init(database: String, free: Int64, now: Double) {
        initial = database
        last = database + "#\(free)"
        quietSince = now
    }

    /// `buttonReady`: кнопка снова доступна; nil — страницу закрыли, судим только по диску.
    mutating func update(database: String?, free: Int64, buttonReady: Bool?, now: Double) -> Verdict {
        guard let database else { return .running }   // диск на миг пропал — ждём
        if database != initial { databaseChanged = true }
        let current = database + "#\(free)"
        if current != last { last = current; quietSince = now }
        let quiet = now - quietSince
        if databaseChanged { return quiet >= (buttonReady == true ? 10 : 60) ? .finished : .running }
        return quiet >= 180 ? .unconfirmed : .running
    }
}

// MARK: - Настоящий Finder

struct AXNode: UINode {
    let el: AXUIElement

    private func value(_ key: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(el, key as CFString, &v) == .success ? v : nil
    }
    var role: String { value("AXRole") as? String ?? "" }
    var label: String {
        if let t = value("AXTitle") as? String, !t.isEmpty { return t }
        return value("AXDescription") as? String ?? ""
    }
    var text: String { value("AXValue") as? String ?? "" }
    var isEnabled: Bool { value("AXEnabled") as? Bool ?? false }
    var kids: [AXNode] { (value("AXChildren") as? [AXUIElement] ?? []).map(AXNode.init) }
    func perform(_ action: String) -> Bool { AXUIElementPerformAction(el, action as CFString) == .success }

    /// Обычные окна Finder, переднее — первым.
    static func finderWindows() -> [AXNode] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return [] }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 5)
        return (AXNode(el: el).value("AXWindows") as? [AXUIElement] ?? []).map(AXNode.init).filter { $0.value("AXSubrole") as? String == "AXStandardWindow" }
    }
}

enum FinderSyncError: Error, Equatable {
    case noName, notInSidebar, noButton, question, notMounted
}

enum FinderSync {
    /// База iPod на диске: по ней видно, что синхронизация записала изменения.
    static func databaseSignature(_ root: String) -> String? {
        guard FileManager.default.fileExists(atPath: root + "/iPod_Control") else { return nil }
        return ["/iPod_Control/iTunes/iTunesDB", "/iPod_Control/iTunes/iTunesCDB",
                "/iPod_Control/iTunes/iTunes Library.itlp/Library.itdb"].map { f in
            let a = try? FileManager.default.attributesOfItem(atPath: root + f)
            return "\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)/\(a?[.size] as? Int ?? -1)"
        }.joined(separator: "|")
    }

    static func freeBytes(_ root: String) -> Int64 {
        ((try? FileManager.default.attributesOfFileSystem(forPath: root))?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }

    private static func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    /// Окно со страницей этого iPod: заголовок — его имя. Без этой проверки кнопку не нажимаем.
    private static func page(_ name: String) -> AXNode? {
        AXNode.finderWindows().first { FinderPage.same($0.label, name) }
    }

    /// Открывает страницу iPod в Finder.
    static func openPage(_ name: String) async throws -> AXNode {
        if let w = page(name) { return w }
        await MainActor.run { _ = NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory())) }
        for _ in 0..<10 {
            await pause(0.5)
            if let cell = AXNode.finderWindows().lazy.compactMap({ FinderPage.sidebarCell(in: $0, named: name) }).first {
                // Finder открывает страницу, но на само действие отвечает ошибкой (проверено на macOS 27.3) —
                // судим только по заголовку окна.
                _ = cell.perform("AXOpen")
                for _ in 0..<20 {
                    await pause(0.5)
                    if let w = page(name) { return w }
                }
                throw FinderSyncError.noButton
            }
        }
        throw FinderSyncError.notInSidebar
    }

    /// Нажимает «Синхронизировать» и ждёт конца. true — база iPod обновилась, false — подтвердить не удалось.
    static func run(name: String, root: String, pressed: @escaping @Sendable () async -> Void) async throws -> Bool {
        let titles = FinderPage.syncTitles()
        let window = try await openPage(name)
        var button: AXNode?
        for _ in 0..<30 {                       // страница загружается не сразу
            if FinderPage.hasSheet(window) { throw FinderSyncError.question }
            if let b = FinderPage.syncButton(in: window, titles: titles), b.isEnabled { button = b; break }
            await pause(0.5)
        }
        guard let before = databaseSignature(root) else { throw FinderSyncError.notMounted }
        // Страницу могли переключить, пока ждали кнопку.
        guard let button, page(name) != nil else { throw FinderSyncError.noButton }
        var progress = SyncProgress(database: before, free: freeBytes(root), now: ProcessInfo.processInfo.systemUptime)
        // Ответ действия не проверяем (см. openPage): не сработало — база не изменится, и мы так и скажем.
        _ = button.perform("AXPress")
        await pressed()
        var missing = 0
        while true {
            await pause(2)
            let w = page(name)
            if let w, FinderPage.hasSheet(w) { throw FinderSyncError.question }
            let sig = databaseSignature(root)
            missing = sig == nil ? missing + 1 : 0
            if missing > 15 { throw FinderSyncError.notMounted }     // iPod отключили
            let ready = w.map { FinderPage.syncButton(in: $0, titles: titles)?.isEnabled ?? false }
            switch progress.update(database: sig, free: freeBytes(root), buttonReady: ready, now: ProcessInfo.processInfo.systemUptime) {
            case .running: continue
            case .finished: return true
            case .unconfirmed: return false
            }
        }
    }
}

// MARK: - Состояние для интерфейса

@MainActor
@Observable
final class IPodSync {
    static let shared = IPodSync()

    enum State: Equatable {
        case idle
        case working(String)
        case done(String)
        /// Нужен человек: ошибка или вопрос Finder.
        case failed(String)
        case needsPermission
    }

    private(set) var state: State = .idle
    var isWorking: Bool { if case .working = state { return true }; return false }

    /// Синхронизировать самим, когда закончилась конвертация и файлы добавлены в «Музыку»/TV.
    var auto: Bool {
        didSet {
            UserDefaults.standard.set(auto, forKey: "autoSyncIPod")
            if !auto { waiting = [] } else if !AXIsProcessTrusted() { askPermission() }
        }
    }

    /// Только в окне приложения: в режиме MCP и самотестах сами Finder не трогаем.
    @ObservationIgnored private var converting: (() -> Bool)?
    @ObservationIgnored private var adding = 0
    @ObservationIgnored private var waiting: Set<IPodModel> = []
    @ObservationIgnored private var watcher: Task<Void, Never>?

    private init() { auto = UserDefaults.standard.bool(forKey: "autoSyncIPod") }

    func enable(converting: @escaping () -> Bool) { self.converting = converting }

    // MARK: После конвертации

    /// Файлы начали добавляться в медиатеку.
    func addBegan() { adding += 1 }

    /// Добавление закончилось; ok — хотя бы один файл попал в медиатеку.
    func addEnded(_ model: IPodModel, ok: Bool) {
        adding = max(0, adding - 1)
        guard ok, auto, converting != nil else { return }
        waiting.insert(model)
        guard watcher == nil else { return }
        // Один раз на всю пачку: ждём конца всех конвертаций и добавлений.
        watcher = Task {
            repeat { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            while !waiting.isEmpty && (adding > 0 || isWorking || converting?() == true)
            watcher = nil
            let models = IPodModel.allCases.filter(waiting.contains)
            waiting = []
            for m in models where IPodDetector.shared.isConnected(m) { await sync(m, auto: true) }
        }
    }

    // MARK: Синхронизация

    func syncNow(_ model: IPodModel) {
        guard !isWorking else { return }
        guard AXIsProcessTrusted() else { askPermission(); return }
        Task { await sync(model, auto: false) }
    }

    private func sync(_ model: IPodModel, auto: Bool) async {
        guard !isWorking else { return }
        guard AXIsProcessTrusted() else {
            state = .needsPermission
            Notifier.notifyText(title: L.syncIPod, body: L.syncNeedsAccess)
            return
        }
        guard let device = IPodDetector.shared.device(for: model) else { return }
        let title = device.name ?? model.title
        state = .working(L.syncOpening)
        let back = NSWorkspace.shared.frontmostApplication
        do {
            guard let name = device.name else { throw FinderSyncError.noName }
            let root = await Task.detached { () -> String? in
                // Два iPod с одним именем не различить в Finder — не рискуем.
                let same = IPodDetector.mountedIPods().filter { $0.name == name }
                return same.count == 1 ? same[0].path : nil
            }.value
            guard let root else { throw FinderSyncError.notMounted }
            AppLog.info("Finder sync: starting for \(model.rawValue)")
            let confirmed = try await Task.detached {
                try await FinderSync.run(name: name, root: root) {
                    await MainActor.run {
                        IPodSync.shared.state = .working(L.syncRunning(title))
                        // Finder больше не нужен впереди — возвращаем окно, с которым работали.
                        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" { back?.activate() }
                    }
                }
            }.value
            AppLog.info("Finder sync: \(confirmed ? "database updated" : "pressed, no database change seen")")
            Usage.synced(auto: auto, model: model, result: confirmed ? "ok" : "unconfirmed")
            state = confirmed ? .done(L.syncDone(title)) : .failed(L.syncUnconfirmed)
        } catch {
            AppLog.error("Finder sync failed: \(error)")
            Usage.synced(auto: auto, model: model, result: (error as? FinderSyncError).map { "\($0)" } ?? "other")
            state = .failed(L.syncProblem(error as? FinderSyncError ?? .noButton))
            if error as? FinderSyncError == .noName { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory())) }
        }
        switch state {
        case .done(let s), .failed(let s): Notifier.notifyText(title: L.syncIPod, body: s)
        default: break
        }
    }

    // MARK: Доступ

    /// После обновления приложения прежняя запись в «Универсальном доступе» не действует (подпись другая), хотя
    /// выглядит включённой. Убираем только свою запись и показываем системный запрос заново.
    func askPermission() {
        state = .needsPermission
        let id = Bundle.main.bundleIdentifier
        Task {
            await Task.detached {
                guard let id else { return }
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                p.arguments = ["reset", "Accessibility", id]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                try? p.run()
                // Без waitUntilExit: на фоновых потоках он иногда виснет.
                let deadline = Date().addingTimeInterval(10)
                while p.isRunning && Date() < deadline { usleep(50_000) }
            }.value
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            // Разрешили — убираем предупреждение.
            for _ in 0..<150 where state == .needsPermission {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if AXIsProcessTrusted() { state = .idle }
            }
        }
    }
}
#endif
