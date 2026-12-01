// Mac и Linux. На Windows статистику шлёт окно WinUI (C#): в статическом движке нет FoundationNetworking.
#if os(macOS) || os(Linux)
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Анонимная статистика через Aptabase (aptabase.com) — только с согласия, о котором спрашиваем при первом запуске.
/// Раз в день уходит одно событие «app_started»: версия программы, ОС и её версия, модель Mac или дистрибутив
/// Linux, язык. Ни файлов, ни путей, ни имён, ни постоянного ID устройства. IP Aptabase не хранит.
/// Так видно, сколько человек пользуется программой и на каких версиях.
enum Telemetry {
    /// Публичный ключ приложения в Aptabase (A-EU-… / A-US-…). Пустой — статистика выключена и не спрашиваем.
    static let appKey = ProcessInfo.processInfo.environment["IPODCONVERTER_TELEMETRY_KEY"] ?? "A-US-1348338284"

    static let consentKey = "telemetry.consent"
    private static let lastSentKey = "telemetry.lastSentDay"

    static var configured: Bool { host != nil }

    /// nil — ещё не спрашивали; true/false — ответ пользователя (меняется в настройках).
    static var consent: Bool? {
        get {
            switch UserDefaults.standard.string(forKey: consentKey) {
            case "yes": true
            case "no": false
            default: nil
            }
        }
        set {
            if let newValue { UserDefaults.standard.set(newValue ? "yes" : "no", forKey: consentKey) }
            else { UserDefaults.standard.removeObject(forKey: consentKey) }
            if newValue == true { appStarted() }
        }
    }

    /// Показать вопрос: ключ есть, а ответа ещё нет.
    static var needsAsk: Bool { configured && consent == nil }

    /// При запуске (и сразу после согласия): событие не чаще раза в день.
    static func appStarted() {
        guard configured, consent == true else { return }
        let today = dayString(Date())
        guard UserDefaults.standard.string(forKey: lastSentKey) != today else { return }
        Task {
            if await send("app_started") == nil {
                UserDefaults.standard.set(today, forKey: lastSentKey)
            }
        }
    }

    /// Отправить событие; nil — принято, иначе текст ошибки. Aptabase на неверный ключ отвечает 200
    /// с полем "error" в JSON — поэтому смотрим и на код, и на ответ.
    /// IPODCONVERTER_TELEMETRY_DEBUG=1 помечает событие как отладочное — в Aptabase оно не смешивается с настоящими.
    static func send(_ event: String) async -> String? {
        guard let host, let url = URL(string: host + "/api/v0/events") else { return "no app key" }
        let debug = ProcessInfo.processInfo.environment["IPODCONVERTER_TELEMETRY_DEBUG"] == "1"
        let os = osInfo()
        let body: [[String: Any]] = [[
            "timestamp": timestamp(Date()),
            "sessionId": String(Int(Date().timeIntervalSince1970) * 100_000_000 + Int.random(in: 0...99_999_999)),
            "eventName": event,
            "systemProps": [
                "isDebug": debug,
                "locale": LanguageSettings.shared.current.rawValue,
                "osName": os.name,
                "osVersion": os.version,
                "appVersion": AppVersion.current,
                "appBuildNumber": AppVersion.current,
                "sdkVersion": "ipodconverter-swift@1",
                "deviceModel": os.device,
            ],
            "props": [String: Any](),
        ]]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return "bad body" }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(appKey, forHTTPHeaderField: "App-Key")
        req.setValue("\(os.name)/\(os.version)", forHTTPHeaderField: "User-Agent")
        return await withCheckedContinuation { cont in
            URLSession.shared.dataTask(with: req) { data, resp, err in
                if let err { cont.resume(returning: err.localizedDescription); return }
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let answer = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["error"] as? String
                if let answer { cont.resume(returning: answer) }
                else { cont.resume(returning: (200..<300).contains(code) ? nil : "HTTP \(code)") }
            }.resume()
        }
    }

    // MARK: -

    private static var host: String? {
        let parts = appKey.split(separator: "-")
        guard parts.count == 3 else { return nil }
        switch parts[1] {
        case "EU": return "https://eu.aptabase.com"
        case "US": return "https://us.aptabase.com"
        default: return nil
        }
    }

    private static func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    private static func timestamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f.string(from: d)
    }

    private static func osInfo() -> (name: String, version: String, device: String) {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        return ("macOS", "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", SupportReport.machine())
        #else
        // Дистрибутив из /etc/os-release: «Ubuntu» и «24.04».
        var fields: [String: String] = [:]
        if let text = try? String(contentsOfFile: "/etc/os-release", encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { fields[kv[0]] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
        }
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let distro = fields["NAME"] ?? "Linux"
        return ("Linux", fields["VERSION_ID"] ?? "\(v.majorVersion).\(v.minorVersion)", "\(distro) \(arch)")
        #endif
    }
}
#endif
