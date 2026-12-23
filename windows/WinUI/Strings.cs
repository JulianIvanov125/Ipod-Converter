using System.Globalization;

namespace IPodConverter;

/// <summary>Строки окна на языке системы: английский, русский, украинский, белорусский (как в Mac-версии).</summary>
public static class Strings
{
    private static readonly int Lang = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName switch
    {
        "ru" => 1, "uk" => 2, "be" => 3, _ => 0,
    };

    /// <summary>Язык интерфейса для статистики: en, ru, uk или be.</summary>
    public static string LanguageCode => Lang switch { 1 => "ru", 2 => "uk", 3 => "be", _ => "en" };

    private static string T(string en, string ru, string uk, string be) => Lang switch { 1 => ru, 2 => uk, 3 => be, _ => en };

    public static string AddFiles => T("Add Files", "Добавить файлы", "Додати файли", "Дадаць файлы");
    public static string AddFolder => T("Add Folder", "Добавить папку", "Додати теку", "Дадаць тэчку");
    public static string Convert => T("Convert", "Конвертировать", "Конвертувати", "Канвертаваць");
    public static string Cancel => T("Stop", "Остановить", "Зупинити", "Спыніць");
    public static string Clear => T("Clear List", "Очистить список", "Очистити список", "Ачысціць спіс");
    public static string Standard => T("Standard", "Стандарт", "Стандарт", "Стандарт");
    public static string Maximum => T("Maximum", "Максимум", "Максимум", "Максімум");
    public static string Output => T("Output", "Выход", "Вихід", "Выхад");
    public static string ChangeOutput => T("Choose Output Folder…", "Выбрать папку вывода…", "Вибрати теку виводу…", "Выбраць тэчку вываду…");
    public static string OpenOutput => T("Open Output Folder", "Открыть папку вывода", "Відкрити теку виводу", "Адкрыць тэчку вываду");
    public static string All => T("All", "Все", "Усі", "Усе");
    public static string Music => T("Music", "Музыка", "Музика", "Музыка");
    public static string Videos => T("Videos", "Видео", "Відео", "Відэа");
    public static string Duplicates => T("Duplicates", "Дубликаты", "Дублікати", "Дублікаты");
    public static string DropHere => T("Drop music and videos here", "Перетащите сюда музыку и видео", "Перетягніть сюди музику та відео", "Перацягніце сюды музыку і відэа");
    public static string DropHint => T("FLAC, MP3, WAV, Opus, MKV, MP4, AVI, WebM… — or use Add Files", "FLAC, MP3, WAV, Opus, MKV, MP4, AVI, WebM… — или кнопка «Добавить файлы»",
        "FLAC, MP3, WAV, Opus, MKV, MP4, AVI, WebM… — або кнопка «Додати файли»", "FLAC, MP3, WAV, Opus, MKV, MP4, AVI, WebM… — або кнопка «Дадаць файлы»");
    public static string NoDuplicates => T("No duplicate videos", "Дубликатов видео нет", "Дублікатів відео немає", "Дублікатаў відэа няма");
    public static string Reading => T("Reading…", "Читаю…", "Читаю…", "Чытаю…");
    public static string Queued => T("Waiting", "В очереди", "У черзі", "У чарзе");
    public static string Done => T("Done", "Готово", "Готово", "Гатова");
    public static string KeptAsIs => T("Copied as is — iPod plays it", "Скопирован как есть — iPod его играет", "Скопійовано як є — iPod його грає", "Скапіяваны як ёсць — iPod яго грае");
    public static string Remove => T("Remove from List", "Убрать из списка", "Прибрати зі списку", "Прыбраць са спісу");
    public static string ShowInFolder => T("Show in Folder", "Показать в папке", "Показати в теці", "Паказаць у тэчцы");
    public static string KeepThis => T("Keep this one instead", "Оставить эту", "Залишити цю", "Пакінуць гэту");
    public static string Keeper => T("Stays", "Остаётся", "Залишається", "Застаецца");
    public static string TrashExtras(int n) => T($"Move {n} to Recycle Bin", $"В Корзину ({n})", $"У Кошик ({n})", $"У Сметніцу ({n})");
    public static string TrashConfirmTitle => T("Move extra copies to the Recycle Bin?", "Убрать лишние копии в Корзину?", "Прибрати зайві копії в Кошик?", "Прыбраць лішнія копіі ў Сметніцу?");
    public static string TrashConfirmText => T("The copy marked “Stays” is not touched. You can restore files from the Recycle Bin.",
        "Копия с пометкой «Остаётся» не трогается. Файлы можно вернуть из Корзины.",
        "Копія з позначкою «Залишається» не змінюється. Файли можна повернути з Кошика.",
        "Копія з пазнакай «Застаецца» не крануецца. Файлы можна вярнуць са Сметніцы.");
    public static string Ok => T("Move to Recycle Bin", "В Корзину", "У Кошик", "У Сметніцу");
    public static string CancelButton => T("Cancel", "Отмена", "Скасувати", "Скасаваць");
    public static string EngineMissing => T("Conversion engine (iPodConverter.exe) not found next to the app. Reinstall iPod Converter.",
        "Не найден движок конвертации (iPodConverter.exe) рядом с программой. Переустановите iPod Converter.",
        "Не знайдено рушій конвертації (iPodConverter.exe) поруч з програмою. Перевстановіть iPod Converter.",
        "Не знойдзены рухавік канвертацыі (iPodConverter.exe) побач з праграмай. Пераўсталюйце iPod Converter.");
    public static string EngineStopped => T("The conversion engine stopped", "Движок конвертации остановился", "Рушій конвертації зупинився", "Рухавік канвертацыі спыніўся");
    public static string FfmpegMissing => T("ffmpeg.exe not found: put it in the “engine” folder next to the app or add it to PATH",
        "Не найден ffmpeg.exe: положите его в папку «engine» рядом с программой или добавьте в PATH",
        "Не знайдено ffmpeg.exe: покладіть його в теку «engine» поруч з програмою або додайте в PATH",
        "Не знойдзены ffmpeg.exe: пакладзіце яго ў тэчку «engine» побач з праграмай або дадайце ў PATH");
    public static string ITunesHint => T("Ready files are in the output folder — add them to iTunes and sync your iPod.",
        "Готовые файлы — в папке вывода: добавьте их в iTunes и синхронизируйте iPod.",
        "Готові файли — у теці виводу: додайте їх в iTunes і синхронізуйте iPod.",
        "Гатовыя файлы — у тэчцы вываду: дадайце іх у iTunes і сінхранізуйце iPod.");
    public static string Summary(int music, int videos) => T($"{music} tracks · {videos} videos", $"Треков: {music} · видео: {videos}",
        $"Треків: {music} · відео: {videos}", $"Трэкаў: {music} · відэа: {videos}");
    public static string CheckUpdates => T("Check for Updates…", "Проверить обновления…", "Перевірити оновлення…", "Праверыць абнаўленні…");
    public static string AboutVersion(string v) => T($"iPod Converter {v}", $"iPod Converter {v}", $"iPod Converter {v}", $"iPod Converter {v}");
    public static string UpdateAvailable(string v) => T($"iPod Converter {v} is available", $"Доступна версия {v}", $"Доступна версія {v}", $"Даступная версія {v}");
    public static string YouHave(string v) => T($"You have {v}.", $"У вас {v}.", $"У вас {v}.", $"У вас {v}.");
    public static string UpdateRestart => T("Update and Restart", "Обновить и перезапустить", "Оновити й перезапустити", "Абнавіць і перазапусціць");
    public static string Download => T("Download", "Скачать", "Завантажити", "Спампаваць");
    public static string WhatsNew => T("What's new", "Что нового", "Що нового", "Што новага");
    public static string SkipVersion => T("Skip this version", "Пропустить эту версию", "Пропустити цю версію", "Прапусціць гэту версію");
    public static string ZipUpdateHint => T("This copy runs from a zip: download the new version from the release page (or use the Setup to get updates in one click).",
        "Эта копия запущена из zip: скачайте новую версию со страницы релиза (или поставьте через Setup — тогда обновление в один клик).",
        "Ця копія запущена із zip: завантажте нову версію зі сторінки релізу (або встановіть через Setup — тоді оновлення в один клік).",
        "Гэтая копія запушчана з zip: спампуйце новую версію са старонкі рэлізу (або ўсталюйце праз Setup — тады абнаўленне ў адзін клік).");
    public static string UpToDate(string v) => T($"You have the latest version ({v})", $"У вас последняя версия ({v})", $"У вас остання версія ({v})", $"У вас апошняя версія ({v})");
    public static string UpdateCheckFailed => T("Couldn't check for updates", "Не удалось проверить обновления", "Не вдалося перевірити оновлення", "Не ўдалося праверыць абнаўленні");
    public static string Downloading => T("Downloading the update…", "Скачиваю обновление…", "Завантажую оновлення…", "Спампоўваю абнаўленне…");
    public static string UpdateFailed => T("Update failed", "Не удалось обновить", "Не вдалося оновити", "Не ўдалося абнавіць");
    public static string StopFirst => T("Stop the conversion first", "Сначала остановите конвертацию", "Спочатку зупиніть конвертацію", "Спачатку спыніце канвертацыю");
    public static string UacDeclined => T("The update needs permission to install. Try again and click Yes.",
        "Для установки нужно разрешение Windows. Попробуйте ещё раз и нажмите «Да».",
        "Для встановлення потрібен дозвіл Windows. Спробуйте ще раз і натисніть «Так».",
        "Для ўсталёўкі патрэбны дазвол Windows. Паспрабуйце яшчэ раз і націсніце «Так».");
    public static string PlayOriginal => T("Play original", "Воспроизвести оригинал", "Відтворити оригінал", "Прайграць арыгінал");
    public static string PlayConverted => T("Play converted file", "Воспроизвести готовый файл", "Відтворити готовий файл", "Прайграць гатовы файл");
    public static string Converted => T("Converted", "Готовый", "Готовий", "Гатовы");
    public static string Original => T("original", "оригинал", "оригінал", "арыгінал");
    public static string ConvertedLower => T("converted", "готовый", "готовий", "гатовы");
    public static string FullScreen => T("Full screen", "Во весь экран", "На весь екран", "На ўвесь экран");
    public static string ClosePlayer => T("Close player", "Закрыть плеер", "Закрити плеєр", "Закрыць плэер");
    public static string OpenInSystemPlayer => T("Open in system player", "Открыть системным плеером", "Відкрити системним плеєром", "Адкрыць сістэмным плэерам");
    public static string CantPlay(string name) => T($"Windows can't play {name} here", $"Windows не может воспроизвести {name} здесь", $"Windows не може відтворити {name} тут", $"Windows не можа прайграць {name} тут");
    public static string CantPlayHint => T("The format may need a codec from the Microsoft Store (HEVC, AV1…). Try the system player.",
        "Для этого формата может понадобиться кодек из Microsoft Store (HEVC, AV1…). Попробуйте системный плеер.",
        "Для цього формату може знадобитися кодек з Microsoft Store (HEVC, AV1…). Спробуйте системний плеєр.",
        "Для гэтага фармату можа спатрэбіцца кодэк з Microsoft Store (HEVC, AV1…). Паспрабуйце сістэмны плэер.");
    // Анонимная статистика (Telemetry.cs) — тексты как в Localization.swift, переключатель — в меню «Выход».
    public static string TelMenu => T("Send Anonymous Usage Statistics", "Отправлять анонимную статистику",
        "Надсилати анонімну статистику", "Адпраўляць ананімную статыстыку");
    public static string TelAskTitle => T("Help improve iPod Converter?", "Помочь улучшить iPod Converter?",
        "Допомогти покращити iPod Converter?", "Дапамагчы палепшыць iPod Converter?");
    public static string TelAskMessage => T(
        "The app can send anonymous statistics:\n\n• once a day: app version, system version, computer model and language;\n• after converting: iPod model, video or music, quality, rough number of files and errors;\n• duplicates: whether it was used, whether it worked and the type of error.\n\nIt never sends file names, artists, links, folders, error texts or a device ID. This shows what people use and what to fix first. You can turn it off any time in the Output menu.",
        "Программа может отправлять анонимную статистику:\n\n• раз в день: версию программы, версию системы, модель компьютера и язык;\n• после конвертации: модель iPod, видео или музыка, качество, примерное число файлов и ошибок;\n• дубликаты: пользовались ли, получилось ли и тип ошибки.\n\nНикогда не отправляются названия файлов, исполнители, ссылки, папки, тексты ошибок и ID устройства. Так видно, чем люди пользуются и что чинить первым. Выключить можно в любой момент в меню «Выход».",
        "Програма може надсилати анонімну статистику:\n\n• раз на день: версію програми, версію системи, модель комп’ютера й мову;\n• після конвертації: модель iPod, відео чи музика, якість, приблизну кількість файлів і помилок;\n• дублікати: чи користувалися, чи вийшло та тип помилки.\n\nНіколи не надсилаються назви файлів, виконавці, посилання, папки, тексти помилок та ID пристрою. Так видно, чим люди користуються і що лагодити першим. Вимкнути можна будь-коли у меню «Вихід».",
        "Праграма можа адпраўляць ананімную статыстыку:\n\n• раз на дзень: версію праграмы, версію сістэмы, мадэль камп’ютара і мову;\n• пасля канвертацыі: мадэль iPod, відэа ці музыка, якасць, прыкладную колькасць файлаў і памылак;\n• дублікаты: ці карысталіся, ці атрымалася і тып памылкі.\n\nНіколі не адпраўляюцца назвы файлаў, выканаўцы, спасылкі, папкі, тэксты памылак і ID прылады. Так відаць, чым людзі карыстаюцца і што выпраўляць першым. Выключыць можна ў любы момант у меню «Выхад».");
    public static string TelAskAgain => T("The statistics now include more than before, so we are asking again.",
        "Теперь статистика включает больше данных, чем раньше, поэтому спрашиваем снова.",
        "Тепер статистика містить більше даних, ніж раніше, тому запитуємо знову.",
        "Цяпер статыстыка ўключае больш даных, чым раней, таму пытаемся зноў.");
    public static string TelAllow => T("Allow", "Разрешить", "Дозволити", "Дазволіць");
    public static string TelDeny => T("Don’t Send", "Не отправлять", "Не надсилати", "Не адпраўляць");
    public static string ChooseFiles => T("Choose music and videos", "Выберите музыку и видео", "Виберіть музику та відео", "Выберыце музыку і відэа");
}
