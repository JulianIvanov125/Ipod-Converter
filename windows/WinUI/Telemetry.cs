using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json.Nodes;

namespace IPodConverter;

/// <summary>
/// Анонимная статистика через Aptabase (aptabase.com) — только с согласия, о котором спрашиваем при первом запуске.
/// Раз в день уходит одно событие «app_started»: версия программы, версия Windows, тип процессора, язык.
/// С отдельного согласия (спрашиваем с 1.8) — ещё события движка из Usage.swift: что конвертируют и что ломается.
/// Ни файлов, ни путей, ни имён, ни постоянного ID устройства; IP Aptabase не хранит.
/// То же, что Sources/iPodConverter/Telemetry.swift на Mac и Linux (в статическом движке Windows нет сети, поэтому шлёт окно).
/// </summary>
public static class Telemetry
{
    /// <summary>Публичный ключ приложения в Aptabase (A-EU-… / A-US-…). Пустой — статистика выключена и не спрашиваем.
    /// Пока настоящего ключа нет, его можно задать переменной IPODCONVERTER_TELEMETRY_KEY (для проверки).</summary>
    private const string BuiltInKey = "A-US-1348338284";
    public static string AppKey =>
        Environment.GetEnvironmentVariable("IPODCONVERTER_TELEMETRY_KEY") is { Length: > 0 } k ? k : BuiltInKey;

    public static bool Configured => Host != null;

    /// <summary>Показать вопрос: ключ есть, а ответа ещё нет — или «да» было дано на старый, меньший набор данных.</summary>
    public static bool NeedsAsk => Configured && (Consent == null || (Consent == true && Read("usage") == null));

    public static string AskMessage => Consent == true ? Strings.TelAskAgain + "\n\n" + Strings.TelAskMessage : Strings.TelAskMessage;

    /// <summary>Ответ на вопрос (он перечисляет и события движка).</summary>
    public static void Answer(bool allow)
    {
        if (allow) Write("usage", "yes");
        Consent = allow;
    }

    /// <summary>Событие движка — только с новым согласием.</summary>
    public static void Track(string eventName, JsonObject? props)
    {
        if (!Configured || Consent != true || Read("usage") != "yes") return;
        var copy = new JsonObject();
        foreach (var (key, value) in props ?? new JsonObject())
            if (value is JsonValue v && v.TryGetValue<string>(out var text)) copy[key] = text;
        _ = Task.Run(async () =>
        {
            var error = await SendAsync(eventName, copy);
            if (error != null) Log($"telemetry: {eventName} not sent: {error}");
        });
    }

    /// <summary>Случайный номер запуска: связывает события одного запуска, между запусками не сохраняется.</summary>
    private static readonly string SessionId =
        ((long)(DateTime.UtcNow - DateTime.UnixEpoch).TotalSeconds * 100_000_000L + Random.Shared.NextInt64(0, 100_000_000)).ToString();

    private static string StateFile => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "iPod Converter", "telemetry.json");

    /// <summary>null — ещё не спрашивали; true/false — ответ пользователя (меняется галочкой в меню).</summary>
    public static bool? Consent
    {
        get => Read("consent") switch { "yes" => true, "no" => false, _ => null };
        set
        {
            Write("consent", value switch { true => "yes", false => "no", null => null });
            if (value == true) AppStarted();
        }
    }

    /// <summary>При запуске окна (и сразу после согласия): событие не чаще раза в день.
    /// День запоминаем только после успешной отправки.</summary>
    public static void AppStarted()
    {
        if (!Configured || Consent != true) return;
        var today = DateTime.Now.ToString("yyyy-MM-dd");
        if (Read("lastSentDay") == today) return;
        _ = Task.Run(async () =>
        {
            var error = await SendAsync("app_started");
            Log(error == null ? "telemetry: app_started sent" : $"telemetry: app_started not sent: {error}");
            if (error == null) Write("lastSentDay", today);
        });
    }

    /// <summary>Отправить событие; null — принято, иначе текст ошибки. Aptabase на неверный ключ отвечает 200
    /// с полем "error" в JSON — поэтому смотрим и на код, и на ответ.
    /// IPODCONVERTER_TELEMETRY_DEBUG=1 помечает событие как отладочное.</summary>
    public static async Task<string?> SendAsync(string eventName, JsonObject? props = null)
    {
        if (Host is not { } host) return "no app key";
        var now = DateTime.UtcNow;
        var osVersion = $"{Environment.OSVersion.Version.Major}.{Environment.OSVersion.Version.Minor}.{Environment.OSVersion.Version.Build}";
        // new JsonArray(JsonNode) — без рефлексии: окно собирается с обрезкой .NET.
        var body = new JsonArray(
            new JsonObject
            {
                ["timestamp"] = now.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"),
                ["sessionId"] = SessionId,
                ["eventName"] = eventName,
                ["systemProps"] = new JsonObject
                {
                    ["isDebug"] = Environment.GetEnvironmentVariable("IPODCONVERTER_TELEMETRY_DEBUG") == "1",
                    ["locale"] = Strings.LanguageCode,
                    ["osName"] = "Windows",
                    ["osVersion"] = osVersion,
                    ["appVersion"] = Updater.CurrentText,
                    ["appBuildNumber"] = Updater.CurrentText,
                    ["sdkVersion"] = "ipodconverter-winui@1",
                    ["deviceModel"] = RuntimeInformation.OSArchitecture == Architecture.Arm64 ? "arm64" : "x64",
                },
                ["props"] = props ?? new JsonObject(),
            });
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            using var req = new HttpRequestMessage(HttpMethod.Post, host + "/api/v0/events")
            {
                Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"),
            };
            req.Headers.TryAddWithoutValidation("App-Key", AppKey);
            req.Headers.TryAddWithoutValidation("User-Agent", $"Windows/{osVersion}");
            using var resp = await http.SendAsync(req);
            var text = await resp.Content.ReadAsStringAsync();
            string? error = null;
            try { error = (JsonNode.Parse(text) as JsonObject)?["error"]?.GetValue<string>(); } catch { }
            if (error != null) return error;
            return resp.IsSuccessStatusCode ? null : $"HTTP {(int)resp.StatusCode}";
        }
        catch (Exception ex) { return ex.Message; }
    }

    private static string? Host
    {
        get
        {
            var parts = AppKey.Split('-');
            if (parts.Length != 3) return null;
            return parts[1] switch
            {
                "EU" => "https://eu.aptabase.com",
                "US" => "https://us.aptabase.com",
                _ => null,
            };
        }
    }

    private static void Log(string text)
    {
        try
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "iPod Converter", "Logs");
            Directory.CreateDirectory(dir);
            File.AppendAllText(Path.Combine(dir, "window.log"), $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} [INFO] {text}\n");
        }
        catch { }
    }

    private static readonly object Gate = new();

    private static string? Read(string key)
    {
        lock (Gate)
        {
            try { return (JsonNode.Parse(File.ReadAllText(StateFile)) as JsonObject)?[key]?.GetValue<string>(); }
            catch { return null; }
        }
    }

    private static void Write(string key, string? value)
    {
        lock (Gate)
        {
            try
            {
                JsonObject o;
                try { o = JsonNode.Parse(File.ReadAllText(StateFile)) as JsonObject ?? new JsonObject(); }
                catch { o = new JsonObject(); }
                if (value == null) o.Remove(key); else o[key] = value;
                Directory.CreateDirectory(Path.GetDirectoryName(StateFile)!);
                File.WriteAllText(StateFile, o.ToJsonString());
            }
            catch { }
        }
    }
}
