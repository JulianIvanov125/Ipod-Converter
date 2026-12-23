import Foundation

/// Анонимные события о работе программы: конвертация, скачивание, синхронизация, дубли.
/// Значения — только из закрытых списков ниже (модель iPod, вид, размер пачки, тип ошибки): имя файла, путь,
/// ссылка или текст ошибки сюда попасть не могут. Отправляет окно и только с согласия (Telemetry.track):
/// без `sink` — в консольном режиме, MCP и тестах — ничего не происходит.
@MainActor
enum Usage {
    /// Куда отдавать события. Mac и Linux — Telemetry; на Windows движок передаёт их окну WinUI.
    static var sink: ((String, [String: String]) -> Void)?

    enum Kind: String { case video, music }

    /// Пачка закончилась: одно событие с итогом и по одному на каждый встретившийся тип ошибки.
    static func converted(_ kind: Kind, model: IPodModel, max: Bool = false, done: Int, errors: [String]) {
        guard let sink, done + errors.count > 0 else { return }
        var props = ["ipod": model.rawValue, "kind": kind.rawValue,
                     "files": bucket(done + errors.count), "failed": bucket(errors.count)]
        if kind == .video { props["quality"] = max ? "max" : "standard" }
        sink("convert_finished", props)
        for type in Set(errors.map(convertError)).sorted() {
            sink("convert_error", ["ipod": model.rawValue, "kind": kind.rawValue, "type": type])
        }
    }

    /// error — nil, если скачалось.
    static func downloaded(error: String?) {
        sink?("download_finished", ["result": error.map(downloadError) ?? "ok"])
    }

    /// result — «ok», «unconfirmed» или имя случая FinderSyncError.
    static func synced(auto: Bool, model: IPodModel, result: String) {
        sink?("sync_finished", ["mode": auto ? "auto" : "manual", "ipod": model.rawValue, "result": result])
    }

    static func duplicatesRemoved(_ kind: Kind, count: Int) {
        guard count > 0 else { return }
        sink?("duplicates_removed", ["kind": kind.rawValue, "files": bucket(count)])
    }

    // MARK: - Обезличивание

    /// Число файлов — грубо, а не точно.
    nonisolated static func bucket(_ n: Int) -> String {
        switch n {
        case ...0: "0"
        case 1: "1"
        case 2...10: "2-10"
        case 11...50: "11-50"
        default: "51+"
        }
    }

    nonisolated static func convertError(_ text: String) -> String {
        classify(text, [
            ("disk_full", ["no space left", "disk full"]),
            ("no_access", ["permission denied", "operation not permitted", "read-only file system"]),
            ("missing_file", ["no such file"]),
            ("bad_file", ["invalid data found", "moov atom not found", "could not find codec parameters", "end of file"]),
            ("encoder", ["unknown encoder", "opening encoder", "opening output", "videotoolbox"]),
            ("decoder", ["decoder", "decoding"]),
        ])
    }

    nonisolated static func downloadError(_ text: String) -> String {
        classify(text, [
            ("http_403", ["http error 403"]),
            ("too_many_requests", ["http error 429"]),
            ("bot_check", ["not a bot"]),
            ("age_limit", ["confirm your age", "age-restricted"]),
            ("unavailable", ["unavailable", "private video", "has been removed", "not available"]),
            ("unsupported_link", ["unsupported url"]),
            ("disk_full", ["no space left"]),
            ("network", ["timed out", "failed to resolve", "connection", "offline", "network"]),
        ])
    }

    private nonisolated static func classify(_ text: String, _ rules: [(String, [String])]) -> String {
        let t = text.lowercased()
        return rules.first { $0.1.contains { t.contains($0) } }?.0 ?? "other"
    }
}
