#if os(macOS)
import SwiftUI

private let ink = Theme.ink
private let cardFill = Theme.card
private let hairline = Theme.hairline

struct ContentView: View {
    @Bindable var store: Store
    @State private var isTargeted = false
    @State private var showCatalog = false
    @State private var askTelemetry = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.hasIPod && store.section == .videos {
                // Ссылка — в «Видео» всегда, и на пустом экране (в «Музыке» не показываем).
                LinkDownloadBar(store: store)
            }
            if !store.hasIPod {
                // Ни одного iPod во вкладках — сначала выбрать, файлы добавлять нельзя.
                NoIPodPlaceholder { showCatalog = true }
            } else if store.section == .music {
                MusicSection(store: store, isTargeted: isTargeted)
            } else if store.items.isEmpty {
                DropPlaceholder(isTargeted: isTargeted, title: L.dropHere, subtitle: L.orClick) { store.openPanel() }
            } else {
                VideoToolbar(store: store)
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if store.visibleVideos.isEmpty {
                            Text(store.videoScope == .duplicates ? L.dupNone
                                 : store.videoScope == .selected && store.checkedVideos.isEmpty ? L.nothingChecked : L.searchNothing)
                                .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 30)
                        }
                        if store.videoScope == .duplicates {
                            // Группы: сверху файл, который останется, под ним лишние копии.
                            let groups = store.videoDuplicateGroups
                            ForEach(groups) { g in
                                ForEach(g.all) { v in
                                    let keeper = v.id == g.keeper.id
                                    VideoDuplicateRow(item: v, isKeeper: keeper,
                                                      isSelected: store.videoDupSelection.contains(v.id),
                                                      onCheck: { store.setVideoDuplicateSelected(v, $0) },
                                                      onKeep: { store.keepVideoDuplicate(v) },
                                                      onTrash: { store.trashVideoDuplicates([v]) },
                                                      onPreview: { store.playVideo(v, converted: false) })
                                        .padding(.top, keeper && g.id != groups.first?.id ? 8 : 0)
                                        // Свой id: иначе SwiftUI переиспользует карточку этого видео из обычного списка.
                                        .id("dup-\(v.id.uuidString)")
                                }
                            }
                        } else {
                        ForEach(store.visibleVideos) { item in
                            ItemCard(
                                item: item,
                                model: store.model,
                                settings: store.settings(for: item),
                                store: store,
                                onConvert: { store.convert(item) },
                                onRemove: { store.remove(item) },
                                onPreview: { store.playVideo(item, converted: $0) },
                                onCheck: { store.setVideoChecked(item, $0) }
                            )
                        }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                }
                .overlay {
                    if isTargeted {
                        RoundedRectangle(cornerRadius: 18)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                            .background(Color.accentColor.opacity(0.04))
                            .padding(12)
                            .allowsHitTesting(false)
                    }
                }
                footer
            }
            // Музыка играет — полоса плеера на всю ширину внизу окна (как в Apple Music).
            MusicPlayerBar(controller: PlayerController.shared)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: PlayerController.shared.current?.isVideo)
        .overlay(alignment: .bottomTrailing) {
            MiniPlayer(controller: PlayerController.shared)
                .padding(.trailing, 20)
                .padding(.bottom, 72)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: PlayerController.shared.current?.id)
        }
        .overlay {
            // Полный экран плеера — поверх всего окна.
            if PlayerController.shared.isFullscreen {
                FullPlayerView(controller: PlayerController.shared)
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: PlayerController.shared.isFullscreen)
        .sheet(isPresented: Binding(get: { Updater.shared.showWindow }, set: { Updater.shared.showWindow = $0 })) { UpdateView() }
        .background(WindowBackground())
        .alert(L.permTitle, isPresented: Binding(
            get: { IPodDetector.shared.askPermission },
            set: { if !$0 { IPodDetector.shared.askPermission = false } })) {
            Button(L.permAllow) { IPodDetector.shared.requestAccessAgain() }
            Button(L.permNotNow, role: .cancel) { IPodDetector.shared.askPermission = false }
        } message: {
            Text(L.permMessage)
        }
        .alert(L.telAskTitle, isPresented: $askTelemetry) {
            Button(L.telAllow) { Telemetry.answer(true) }
            Button(L.telDeny, role: .cancel) { Telemetry.answer(false) }
        } message: {
            Text(Telemetry.askMessage)
        }
        .task {
            // Вопрос про статистику — один раз, когда окно уже открылось.
            guard Telemetry.needsAsk else { return }
            try? await Task.sleep(for: .seconds(1.5))
            askTelemetry = Telemetry.needsAsk
        }
        .foregroundStyle(ink)
        .dropDestination(for: URL.self) { urls, _ in
            guard store.hasIPod else { showCatalog = true; return false }
            store.add(urls)
            return !urls.isEmpty
        } isTargeted: { isTargeted = $0 && store.hasIPod }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Picker("", selection: $store.section) {
                Label(L.sectionMusic, systemImage: "music.note").tag(Store.Section.music)
                Label(L.sectionVideos, systemImage: "film").tag(Store.Section.videos)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.bottom, 6)

            Text(L.whichIPod)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                IPodTabs(store: store)

                Button {
                    showCatalog.toggle()
                } label: {
                    Text("List iPods picks")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ink.opacity(showCatalog ? 1 : 0.75))
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Theme.tint(showCatalog ? 0.07 : 0.03))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Theme.tint(0.12))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(L.catalogHelp)
                .popover(isPresented: $showCatalog, arrowEdge: .bottom) {
                    CatalogView(store: store)
                }
                SyncNowButton(store: store)
            }

            if store.section == .videos && store.model.supportsMax {
                Picker("", selection: $store.maxQuality) {
                    Text("\(L.standard) · \(store.model.settings(max: false).w)×\(store.model.settings(max: false).h)").tag(false)
                    Text("\(L.maximum) · \(store.model.settings(max: true).w)×\(store.model.settings(max: true).h)").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                .disabled(store.isBusy)
                .help(L.maxHelp("\(store.model.settings(max: true).w)×\(store.model.settings(max: true).h)",
                                String(format: "%.1f", Double(store.model.settings(max: true).maxrateKbps) / 1000)))
            }
        }
        .padding(.top, 34)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 12) {
                AppearanceMenu()
                LanguageMenu()
            }
            .padding(.top, 10)
            .padding(.trailing, 16)
        }
    }

    /// Всё в одну строку, а в узком окне — в две: иначе сжимаются подписи и кнопка «Конвертировать».
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                fileControls
                Spacer()
                libraryControls
                actionControls
            }
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    fileControls
                    Spacer(minLength: 0)
                    actionControls
                }
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    libraryControls
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .clearGlass(in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var fileControls: some View {
        Button {
            store.openPanel()
        } label: {
            Label(L.add, systemImage: "plus")
        }
        .buttonStyle(.bordered)

        OutputFolderControl(store: store)

        OutputSettingsButton(store: store)
    }

    @ViewBuilder private var libraryControls: some View {
        IPodStorageBadge(store: store)
        SyncGuideButton(store: store)
        PosterToggle(store: store)
        Toggle(isOn: $store.addToMusic) {
            Text(L.toLibrary(store.model.playlistName))
                .font(.system(size: 12))
                .lineLimit(1)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .help(L.toLibraryHelp)
    }

    @ViewBuilder private var actionControls: some View {
        if let p = store.videoBatchProgress {
            BatchProgress(done: p.done, total: p.total, fraction: p.fraction)
        } else if let status = store.videoStatusForTab {
            Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(status.ok ? Color.green : Color.red)
                .lineLimit(1)
        }
        if let report = store.videoReportForTab, !store.isVideoBusy {
            CopyReportButton(text: report)
            ReportProblemButton(report: report)
        }
        ETALabel(seconds: store.isVideoBusy ? store.videoRemaining : store.videoEstimate, left: store.isVideoBusy)
        if store.isVideoBusy {
            Button(role: .destructive) {
                store.cancelVideos()
            } label: {
                Label(L.stop, systemImage: "stop.fill")
            }
            .buttonStyle(.bordered)
        } else {
            Button {
                store.convertAll()
            } label: {
                Label(store.hasCheckedVideos ? L.convertSelectedN(store.videosToConvert.count) : L.convertN(store.videosToConvert.count),
                      systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .disabled(store.videosToConvert.isEmpty)
        }
    }
}

// MARK: - Папка для готовых файлов

struct OutputFolderControl: View {
    @Bindable var store: Store

    /// «~/…/Папка» с обрезкой середины, чтобы кнопка «Изменить…» стояла сразу за путём.
    static func shortPath(_ url: URL, max: Int = 48) -> String {
        let p = (url.path as NSString).abbreviatingWithTildeInPath
        guard p.count > max else { return p }
        let keep = max - 1
        return String(p.prefix(keep / 2)) + "…" + String(p.suffix(keep - keep / 2))
    }

    var body: some View {
        let dest = store.currentDestination
        // Для музыки проверяем базовую папку: подпапка iPod создаётся при конвертации.
        // Подпапки создаются при первой конвертации; предупреждаем, только если пропал сам корень (например, отключён диск).
        let missing = !FileManager.default.fileExists(atPath: store.rootFolder.path)
        HStack(spacing: 8) {
            Button {
                if store.section == .music { store.openMusicFolder() } else { store.openOutputFolder() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: missing ? "folder.badge.questionmark" : "folder")
                    Text(Self.shortPath(dest))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(missing ? Color.orange : Color.secondary)
            // При нехватке места сжимается путь (с «…» в середине), а не кнопка «Изменить…».
            .layoutPriority(-1)
            .help("\(L.saveTo): \(dest.path)" + (missing ? "\n" + L.folderMissing : "") + "\n" + L.openOutputFolder)

            Button(L.changeFolder) { store.chooseOutputFolder() }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .lineLimit(1)
                .fixedSize()
                .disabled(store.isBusy)

            if !store.isDefaultFolder {
                Button {
                    store.resetOutputFolder()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(store.isBusy)
                .help(L.resetFolder)
            }
        }
    }
}

// MARK: - Вкладки iPod с крестиком

struct IPodTabs: View {
    @Bindable var store: Store
    @State private var pendingRemoval: IPodModel?

    /// Имя iPod из его базы; у 5G/5.5G (сам iPod модель не сообщает) — с моделью, под которую конвертируем,
    /// если в имени её нет или стоит другая: «Julian’s iPod 5G · iPod 5.5G». Совпадает — имя как есть.
    static func title(name: String, model m: IPodModel, ambiguous: Bool) -> String {
        guard ambiguous else { return name }
        let says55 = name.range(of: #"5[.,]5\s*G"#, options: [.regularExpression, .caseInsensitive]) != nil
        let says5 = name.range(of: #"(?<![.,\d])5\s*G"#, options: [.regularExpression, .caseInsensitive]) != nil
        let matches = m == .classic55G ? says55 : (says5 && !says55)
        return matches ? name : "\(name) · \(m.title)"
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(store.favoriteModels) { m in
                let dev = IPodDetector.shared.device(for: m)
                IPodTab(
                    // Подключённый iPod — его собственное имя («Julian’s iPod Nano 7»), конвертация — под модель вкладки.
                    title: dev.map { d in d.name.map { IPodTabs.title(name: $0, model: m, ambiguous: d.ambiguous) } ?? L.yourIPod(m.title) } ?? m.title,
                    connected: dev != nil,
                    // Память — только у подключённых (у остальных вкладок iPod нет под рукой).
                    storage: dev.flatMap { d in d.totalBytes.map { (free: d.freeBytes ?? 0, total: $0) } },
                    hint: dev.map { d in
                        L.convertsFor(m.title)
                            + (d.totalBytes.map { "\n" + L.storageLine(free: Fmt.bytes(d.freeBytes ?? 0), total: Fmt.bytes($0)) } ?? "")
                            + (d.ambiguous ? "\n" + L.ambiguousHint : "")
                    },
                    modelChoices: dev.flatMap { d in
                        d.ambiguous ? [IPodModel.classic5G, .classic55G].map { alt in
                            (L.thisIs(alt.title), alt == m, { IPodDetector.shared.setModel(alt, for: d) })
                        } : nil
                    },
                    selected: store.model == m,
                    canSelect: true,
                    canRemove: true,
                    onSelect: { store.model = m },
                    onRemove: {
                        if store.isConverting(for: m) { pendingRemoval = m } else { store.removeTab(m) }
                    }
                )
            }
        }
        .padding(2)
        .clearGlass(in: RoundedRectangle(cornerRadius: 8), solid: Theme.tint(0.055))
        .alert(
            L.areYouSure,
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { m in
            Button(L.stopAndRemoveTab, role: .destructive) { store.removeTab(m) }
            Button(L.cancel, role: .cancel) {}
        } message: { m in
            Text(L.removeTabWhileConverting(m.title))
        }
    }
}

private struct IPodTab: View {
    let title: String
    var connected = false
    /// Память подключённого iPod: свободно и всего.
    var storage: (free: Int64, total: Int64)? = nil
    /// Подсказка для подключённого iPod: под какую модель конвертируем.
    var hint: String? = nil
    /// Правый клик: «Это iPod 5G / 5.5G» — когда модель не определить автоматически.
    var modelChoices: [(String, Bool, () -> Void)]? = nil
    let selected: Bool
    let canSelect: Bool
    let canRemove: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void
    @State private var hover = false
    @State private var hoverX = false

    var body: some View {
        HStack(spacing: 6) {
            if connected {
                // Подключённый iPod: зелёная точка и «Your iPod …»
                Circle().fill(Color.green).frame(width: 6, height: 6)
                    .help(L.connectedHelp)
            }
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1)
            if let choices = modelChoices {
                // 5G и 5.5G не различить автоматически — выбор на виду, а не только правым кликом.
                Menu {
                    ForEach(Array(choices.enumerated()), id: \.offset) { _, c in
                        Button { c.2() } label: {
                            if c.1 { Label(c.0, systemImage: "checkmark") } else { Text(c.0) }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(Theme.tint(0.1)))
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L.chooseModelHelp)
            }
            if let st = storage, st.total > 0 {
                // Объём и заполненность, как в Finder: полоска занятого и общий размер.
                let used = Double(st.total - st.free) / Double(st.total)
                HStack(spacing: 4) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.tint(0.12))
                        Capsule().fill(used > 0.95 ? Color.red : used > 0.85 ? Color.orange : Color.accentColor)
                            .frame(width: max(2, 26 * used))
                    }
                    .frame(width: 26, height: 4)
                    Text(Fmt.bytes(st.total))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            if canRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(Theme.tint(hoverX ? 0.12 : 0)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.secondary.opacity(selected || hover ? 1 : 0.55))
                .onHover { hoverX = $0 }
                .help(L.removeTab)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, canRemove ? 6 : 12)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Theme.raised : Theme.tint(hover && canSelect ? 0.04 : 0))
                .shadow(color: .black.opacity(selected ? 0.12 : 0), radius: 1.5, y: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 6))
        .onTapGesture { if canSelect { onSelect() } }
        .onHover { hover = $0 }
        .opacity(!canSelect && !selected ? 0.55 : 1)
        .help(!canSelect && !selected ? L.waitForConversion : (hint ?? ""))
        .contextMenu {
            if let choices = modelChoices {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, c in
                    Button { c.2() } label: {
                        if c.1 { Label(c.0, systemImage: "checkmark") } else { Text(c.0) }
                    }
                }
            }
        }
    }
}

// MARK: - Выбор языка

struct LanguageMenu: View {
    @Bindable private var lang = LanguageSettings.shared

    var body: some View {
        Menu {
            ForEach(AppLanguage.allCases) { l in
                Button {
                    lang.choice = l
                } label: {
                    let name = l == .system ? "\(l.nativeName) · \(AppLanguage.fromSystem().nativeName)" : l.nativeName
                    if lang.choice == l { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "globe")
                // «uk» — код украинского языка, но на кнопке UK путается с Великобританией → показываем UA.
                Text(lang.current.rawValue == "uk" ? "UA" : lang.current.rawValue.uppercased())
            }
            .font(.system(size: 11, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help(L.language)
    }
}

// MARK: - Все iPod со звёздочками

struct CatalogView: View {
    @Bindable var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L.allIPods)
                    .font(.system(size: 14, weight: .semibold))
                Text(L.starredAppear)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if IPodDetector.shared.accessDenied {
                    AccessDeniedHint()
                } else if IPodDetector.shared.unknownIPod {
                    Label(L.unknownIPodHint, systemImage: "questionmark.circle")
                        .font(.system(size: 11)).foregroundStyle(.orange).padding(.top, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            VStack(spacing: 0) {
                ForEach(IPodModel.allCases) { m in
                    row(m)
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 330)
        .background(GlassMode.isOn ? Color.clear : Theme.raised)
        .foregroundStyle(ink)
    }

    private func row(_ m: IPodModel) -> some View {
        let fav = store.isFavorite(m)
        return Button {
            store.toggleFavorite(m)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: fav ? "star.fill" : "star")
                    .font(.system(size: 15))
                    .foregroundStyle(fav ? Color.yellow : Theme.tint(0.25))
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(m.title)
                            .font(.system(size: 13, weight: fav ? .semibold : .regular))
                        if IPodDetector.shared.isConnected(m) {
                            Text(L.connectedBadge).font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.green.opacity(0.18)))
                                .foregroundStyle(.green)
                        }
                    }
                    Text("\(m.details) · \(m.settings(max: false).w)×\(m.settings(max: false).h)" + (m.supportsMax ? " \(L.upTo("\(m.settings(max: true).w)×\(m.settings(max: true).h)"))" : "") + " · H.264 \(m.settings(max: false).profileName)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

    }
}

// MARK: - Доступ к диску iPod запрещён

struct AccessDeniedHint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L.accessDeniedTitle, systemImage: "lock.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
            Text(L.accessDeniedText).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L.openPrivacySettings) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.link).font(.system(size: 11))
        }
        .padding(.top, 4)
    }
}

// MARK: - Не выбран ни один iPod

struct NoIPodPlaceholder: View {
    let onPick: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.08)).frame(width: 128, height: 128)
                Image(systemName: "ipod").font(.system(size: 50, weight: .light)).foregroundStyle(Color.accentColor)
            }
            VStack(spacing: 6) {
                Text(L.noIPodTitle).font(.system(size: 22, weight: .semibold))
                Text(L.noIPodSubtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 420)
                if IPodDetector.shared.accessDenied {
                    AccessDeniedHint().frame(maxWidth: 420)
                } else if IPodDetector.shared.unknownIPod {
                    Label(L.unknownIPodHint, systemImage: "questionmark.circle")
                        .font(.system(size: 12)).foregroundStyle(.orange).frame(maxWidth: 420)
                }
            }
            Button(action: onPick) {
                Label(L.noIPodButton, systemImage: "star")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

// MARK: - Пустой экран с плюсом

struct DropPlaceholder: View {
    let isTargeted: Bool
    let title: String
    let subtitle: String
    let onTap: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(isTargeted ? 0.18 : (hover ? 0.12 : 0.08)))
                    .frame(width: 128, height: 128)
                Image(systemName: "plus")
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(Color.accentColor)
            }
            .scaleEffect(isTargeted ? 1.08 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isTargeted)

            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Theme.tint(0.12),
                    style: StrokeStyle(lineWidth: 2, dash: [9, 7])
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 24))
        .onTapGesture(perform: onTap)
        .onHover { hover = $0 }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }
}

// MARK: - Карточка видео

struct ItemCard: View {
    let item: VideoItem
    let model: IPodModel
    let settings: EncodeSettings
    var store: Store? = nil
    let onConvert: () -> Void
    let onRemove: () -> Void
    let onPreview: (Bool) -> Void
    let onCheck: (Bool) -> Void
    @State private var confirmRemove = false
    @State private var hoverThumb = false

    private var isPlayingHere: Bool {
        PlayerController.shared.current.map { $0.id.hasSuffix(item.id.uuidString) } ?? false
    }

    private var usesFinished: Bool {
        if case .done = item.state { return true }
        return item.isConverting
    }

    private var target: IPodModel {
        usesFinished ? (item.usedModel ?? model) : model
    }

    private var targetSettings: EncodeSettings {
        usesFinished ? (item.usedSettings ?? settings) : settings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            titleRow
            if item.meta != nil {
                MetaEditor(item: item).disabled(item.isConverting)
            }
            if let info = item.info {
                comparison(info)
            } else if item.state == .loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L.readingInfo).foregroundStyle(.secondary)
                }
                .font(.system(size: 13))
            }
            controls
        }
        .padding(18)
        .glassCard(RoundedRectangle(cornerRadius: 16), solid: cardFill)
    }

    private var titleRow: some View {
        HStack(spacing: 14) {
            Toggle("", isOn: Binding(get: { item.isChecked }, set: { onCheck($0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.85))
                if let img = item.thumbnail {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "film").foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 112, height: 63)
            .overlay {
                if item.info != nil {
                    Image(systemName: isPlayingHere ? "speaker.wave.2.fill" : "play.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.black.opacity(hoverThumb ? 0.65 : 0.45)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onHover { hoverThumb = $0 }
            .onTapGesture { if item.info != nil { onPreview(false) } }
            .help(L.previewOriginal)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                // Артист из тегов, а если их нет — тот, что разобран из имени файла (он же в поле ниже).
                let artist = item.info?.artist ?? item.meta.flatMap { $0.artist.isEmpty ? nil : $0.artist }
                Text(artist ?? L.unknownArtist)
                    .font(.system(size: 13))
                    .foregroundStyle(artist == nil ? .tertiary : .secondary)
                    .lineLimit(1)
                Text(item.url.lastPathComponent)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button {
                if item.isConverting { confirmRemove = true } else { onRemove() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Theme.tint(0.05)))
            }
            .buttonStyle(.plain)
            .help(L.removeFromList)
            .alert(L.areYouSure, isPresented: $confirmRemove) {
                Button(L.stopAndRemove, role: .destructive, action: onRemove)
                Button(L.cancel, role: .cancel) {}
            } message: {
                Text(L.removeWhileConverting)
            }
        }
    }

    private func comparison(_ info: MediaInfo) -> some View {
        let ts = targetSettings
        let out = ts.outputSize(for: info)
        let estimate = item.outputBytes ?? ts.estimatedBytes(for: info)
        let sizePrefix = item.outputBytes == nil ? "≈ " : ""
        return HStack(alignment: .center, spacing: 14) {
            SpecColumn(header: L.now, rows: [
                (L.resolution, "\(info.displayWidth)×\(info.displayHeight)"),
                (L.quality, quality(info)),
                (L.size, Fmt.bytes(info.fileSize)),
                (L.duration, Fmt.duration(info.duration)),
            ], highlighted: false)

            Image(systemName: "arrow.right")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            if let done = item.outputInfo {
                // Готово: настоящие параметры готового файла (перечитан после конвертации), а не план.
                SpecColumn(header: "\(L.convertedHeader) · \(target.title)" + (ts.isMax ? " · \(L.maximum)" : ""),
                           accessory: nil, rows: [
                    (L.resolution, "\(done.displayWidth)×\(done.displayHeight)"),
                    (L.quality, ([done.videoCodec, done.videoProfile].compactMap { $0 }.joined(separator: " "))
                        + (done.videoBitrate.map { " · " + Fmt.kbps($0 / 1000) } ?? "")),
                    (L.size, Fmt.bytes(done.fileSize)),
                    (L.format, done.hasAudio
                        ? "\(ts.container.rawValue.uppercased()) · \(done.audioCodec ?? "AAC")"
                            + (done.audioBitrate.map { " \($0 / 1000) \(L.kbps)" } ?? "")
                            + (done.audioSampleRate.map { " · \($0 == 44100 ? "44.1" : String($0 / 1000)) \(L.kHz)" } ?? "")
                        : "\(ts.container.rawValue.uppercased()) · \(L.noAudio)"),
                ], highlighted: true)
            } else {
            SpecColumn(header: "\(L.after) · \(target.title)" + (ts.isMax ? " · \(L.maximum)" : "")
                            + (item.outputOverride != nil ? " · \(L.customMark)" : ""),
                       accessory: store.map { st in AnyView(ItemOutputButton(item: item, store: st)) }, rows: [
                (L.resolution, "\(out.w)×\(out.h)"),
                (L.quality, "\(ts.codecLabel) · \(Fmt.kbps(ts.videoKbps))"),
                (L.size, sizePrefix + Fmt.bytes(estimate)),
                (L.format, info.hasAudio
                    ? "\(ts.container.rawValue.uppercased()) · AAC \(ts.audioKbps) \(L.kbps) · \(ts.audioRate == 44100 ? "44.1" : "48") \(L.kHz)"
                    : "\(ts.container.rawValue.uppercased()) · \(L.noAudio)"),
            ], highlighted: true)
            }
        }
    }

    private func quality(_ info: MediaInfo) -> String {
        var parts = [info.videoCodec]
        if info.fps > 0 { parts.append(Fmt.fps(info.fps)) }
        if let br = info.videoBitrate { parts.append(Fmt.kbps(br / 1000)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 12) {
            switch item.state {
            case .loading:
                Spacer()
            case .ready:
                Text(L.readyToConvert)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
                folderButton(enabled: false)
                playButton
            case .queued:
                Label(L.queued, systemImage: "clock")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: item.cancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Theme.tint(0.08)))
                }
                .buttonStyle(.plain)
                .help(L.cancel)
            case .converting(let p):
                ProgressView(value: p)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                Text("\(Int(p * 100))%")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .frame(width: 40, alignment: .trailing)
                Button(action: item.cancel) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.red.opacity(0.85)))
                }
                .buttonStyle(.plain)
                .help(L.stop)
            case .done:
                VStack(alignment: .leading, spacing: 3) {
                    Label(L.convertedFor(target.title), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.green)
                    if let music = item.musicStatus {
                        Label(music.text, systemImage: music.ok ? "music.note" : "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(music.ok ? Color.secondary : Color.red)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
                Button {
                    onPreview(true)
                } label: {
                    Label(L.watchResult, systemImage: "play.rectangle.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                folderButton(enabled: true)
                playButton
                    .help(L.convertAgain)
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .textSelection(.enabled)
                CopyReportButton(text: SupportReport.single(model: item.usedModel ?? target, kind: "video", file: item.url, stage: "convert", error: msg))
                Spacer()
                folderButton(enabled: false)
                if item.info != nil { playButton }
            }
        }
    }

    private var playButton: some View {
        Button(action: onConvert) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.accentColor))
                .shadow(color: Color.accentColor.opacity(0.35), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .help(L.convert)
    }

    /// enabled == true — готовый файл, false — оригинал (до конвертации).
    private func folderButton(enabled converted: Bool) -> some View {
        Button(action: item.revealInFinder) {
            Image(systemName: converted ? "folder.fill" : "folder")
                .font(.system(size: 15))
                .foregroundStyle(converted ? Color.accentColor : Color.secondary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.tint(0.05)))
        }
        .buttonStyle(.plain)
        .help(converted ? L.showResultInFinder : L.showOriginalInFinder)
    }
}

// MARK: - Панель над списком видео: выбор, фильтр по типу, тип для выбранных

struct VideoToolbar: View {
    @Bindable var store: Store
    @State private var confirmTrash = false

    var body: some View {
        let busy = store.items.contains { $0.isConverting }
        let checked = store.checkedVideos.count
        VStack(alignment: .leading, spacing: 8) {
            // В узком окне фильтр — второй строкой, иначе оба переключателя вылезают за края.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    scopeControls(busy: busy, checked: checked)
                    Spacer()
                    filterControls(busy: busy)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) { scopeControls(busy: busy, checked: checked) }
                    HStack(spacing: 12) {
                        filterControls(busy: busy)
                        Spacer(minLength: 0)
                    }
                }
            }
            // Тип для всех отмеченных разом
            if checked > 0 {
                HStack(spacing: 8) {
                    Text(L.forSelected(checked)).font(.system(size: 12)).foregroundStyle(.secondary)
                    ForEach(VideoCategory.allCases) { c in
                        Button {
                            store.applyCategory(c)
                        } label: {
                            Label(c.localizedName, systemImage: c.icon).font(.system(size: 12))
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(busy)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    @ViewBuilder private func scopeControls(busy: Bool, checked: Int) -> some View {
        let extras = store.videoDuplicateExtras
        Picker("", selection: $store.videoScope) {
            Text(L.scopeAllVideos(store.videoScope == .duplicates ? store.items.count : store.visibleVideos.count)).tag(Store.MusicScope.all)
            Text(L.scopeSelected(checked)).tag(Store.MusicScope.selected)
            Text(L.scopeDuplicates(extras.count)).tag(Store.MusicScope.duplicates)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .disabled(busy)

        if store.videoScope == .duplicates {
            let allOn = !extras.isEmpty && extras.allSatisfy { store.videoDupSelection.contains($0.id) }
            Button(allOn ? L.uncheckAll : L.checkAll) { store.setAllVideoDuplicatesSelected(!allOn) }
                .buttonStyle(.link).font(.system(size: 12)).disabled(extras.isEmpty)
                .help(L.dupSelectAllHelp)
            let sel = store.selectedVideoDuplicates
            Button(role: .destructive) { confirmTrash = true } label: {
                Label(L.dupTrashN(sel.count), systemImage: "trash")
            }
            .buttonStyle(.borderedProminent).tint(.red).controlSize(.small)
            .disabled(sel.isEmpty || busy)
            .alert(L.dupTrashConfirmTitle(sel.count), isPresented: $confirmTrash) {
                Button(L.dupTrashN(sel.count), role: .destructive) { store.trashVideoDuplicates(sel) }
                Button(L.cancel, role: .cancel) {}
            } message: {
                Text(L.dupTrashConfirmText)
            }
        } else {
            let allChecked = !store.visibleVideos.isEmpty && store.visibleVideos.allSatisfy(\.isChecked)
            Button(allChecked ? L.uncheckAll : L.checkAll) { store.setAllVideosChecked(!allChecked) }
                .buttonStyle(.link).font(.system(size: 12)).disabled(busy)
        }
    }

    @ViewBuilder private func filterControls(busy: Bool) -> some View {
        // Фильтр: показываем только выбранный тип
        Picker("", selection: $store.videoFilter) {
            Text(L.filterAll(store.videoCount(nil))).tag(VideoCategory?.none)
            ForEach(VideoCategory.allCases) { c in
                Label("\(c.pluralName) \(store.videoCount(c))", systemImage: c.icon).tag(VideoCategory?.some(c))
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help(L.filterHelp)

        Button(L.clearList) { store.clearVideos() }
            .buttonStyle(.link).font(.system(size: 12)).foregroundStyle(.secondary)
            .disabled(busy)
            .help(busy ? L.waitForConversion : "")
    }
}

// MARK: - Загрузка по ссылке

/// Поле для ссылки на YouTube (ролик или плейлист) и строки загрузок с прогрессом.
struct LinkDownloadBar: View {
    @Bindable var store: Store
    @AppStorage("download4K") private var upTo4K = false
    @State private var showHistory = false
    @State private var link = ""
    @State private var wrong = false

    var body: some View {
        let _ = store.downloadTick           // перерисовка на каждое событие загрузки
        let items = store.downloads.items
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(.secondary)
                TextField(L.dlPlaceholder, text: $link)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(start)
                    .onChange(of: link) { wrong = false }
                Button(action: start) {
                    Label(L.dlButton, systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help(L.dlHelp)
                Toggle("4K", isOn: $upTo4K).toggleStyle(.checkbox).help(L.dl4KHelp)
                Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .help(L.dhTitle)
                    .accessibilityLabel(L.dhTitle)
                Button(action: store.openDownloads) { Image(systemName: "folder") }
                    .help(L.dlOpenFolder)
                    .accessibilityLabel(L.dlOpenFolder)
            }
            if wrong {
                Text(L.dlNotLink).font(.system(size: 11)).foregroundStyle(.red)
            }
            ForEach(items) { d in
                DownloadRow(item: d, onCancel: { store.downloads.cancel(d) },
                            onRetry: { store.downloads.retry(d) }, onRemove: { store.downloads.remove(d) })
            }
            if items.contains(where: { !$0.isActive }) {
                Button(L.dlClear) { store.downloads.clearFinished() }
                    .buttonStyle(.link).font(.system(size: 11))
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .sheet(isPresented: $showHistory) { DownloadHistoryView(store: store) }
    }

    private func start() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if store.download(text) > 0 { link = "" } else if !text.split(whereSeparator: \.isWhitespace).contains(where: { YTDLP.isLink(String($0)) }) { wrong = true }
    }
}

private struct DownloadRow: View {
    let item: OnlineDownloads.Item
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(item.count > 1 ? "\(item.title) · \(L.dlItem(item.index, item.count))" : item.title)
                .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            switch item.phase {
            case .waiting:
                Text(L.dlWaiting).font(.system(size: 11)).foregroundStyle(.secondary)
            case .installing:
                ProgressView().controlSize(.small)
                Text(L.dlInstalling).font(.system(size: 11)).foregroundStyle(.secondary)
            case .downloading(let p):
                ProgressView(value: p).frame(width: 120)
                Text(L.dlProgress(Int(p * 100))).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            case .done(let n):
                Label(L.dlDone(n), systemImage: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.green)
            case .failed(let e):
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.red)
                    .lineLimit(2).help(e)
            case .cancelled:
                Text(L.dlCancelled).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            switch item.phase {
            case .failed, .cancelled:
                Button(action: onRetry) { Image(systemName: "arrow.clockwise.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L.dlRetry)
            default:
                EmptyView()
            }
            if item.isActive {
                Button(action: onCancel) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L.cancel)
            } else {
                Button(action: onRemove) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L.dlRemove)
            }
        }
    }
}

// MARK: - Категория и теги видео

extension VideoCategory {
    var localizedName: String {
        switch self {
        case .musicVideo: L.t("Music video", "Клип", "Кліп", "Кліп")
        case .film: L.t("Film", "Фильм", "Фільм", "Фільм")
        case .serial: L.t("TV series", "Сериал", "Серіал", "Серыял")
        }
    }

    var pluralName: String {
        switch self {
        case .musicVideo: L.t("Music videos", "Клипы", "Кліпи", "Кліпы")
        case .film: L.t("Films", "Фильмы", "Фільми", "Фільмы")
        case .serial: L.t("Series", "Сериалы", "Серіали", "Серыялы")
        }
    }

    var icon: String {
        switch self {
        case .musicVideo: "music.note.tv"
        case .film: "film"
        case .serial: "tv"
        }
    }
}

/// Искать постеры фильмов и сериалов в интернете.
struct PosterToggle: View {
    let store: Store
    @AppStorage("videoPosters") private var on = true

    var body: some View {
        Toggle(isOn: $on) { Text(L.posters).font(.system(size: 12)) }
            .toggleStyle(.checkbox)
            .controlSize(.small)
            .help(L.postersHelp)
            .onChange(of: on) { store.items.forEach { $0.showPoster() } }
    }
}

struct MetaEditor: View {
    @Bindable var item: VideoItem

    private func bind<T>(_ kp: WritableKeyPath<VideoMeta, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { item.meta?[keyPath: kp] ?? fallback }, set: { item.meta?[keyPath: kp] = $0 })
    }

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: bind(\.category, .film)) {
                ForEach(VideoCategory.allCases) { c in
                    Label(c.localizedName, systemImage: c.icon).tag(c)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help(L.categoryHelp)

            switch item.meta?.category ?? .film {
            case .serial:
                text(L.showField, \.show).frame(minWidth: 120)
                number("S", \.season)
                number("E", \.episode)
                text(L.episodeTitleField, \.title)
            case .film:
                text(L.titleField, \.title)
                text(L.yearField, \.year).frame(width: 58)
            case .musicVideo:
                text(L.artistField, \.artist)
                text(L.titleField, \.title)
            }
        }
        .controlSize(.small)
    }

    private func text(_ prompt: String, _ kp: WritableKeyPath<VideoMeta, String>) -> some View {
        TextField(prompt, text: bind(kp, ""), prompt: Text(prompt))
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
            .help(prompt)
    }

    private func number(_ label: String, _ kp: WritableKeyPath<VideoMeta, Int>) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            TextField("", value: bind(kp, 1), format: .number)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12).monospacedDigit())
                .frame(width: 40)
        }
        .help(label == "S" ? L.seasonField : L.episodeField)
    }
}

/// ⚙︎ в заголовке «После»: настройки выхода только для этого видео.
struct ItemOutputButton: View {
    @Bindable var item: VideoItem
    let store: Store
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: item.outputOverride != nil ? "gearshape.fill" : "gearshape")
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.isConverting)
        .help(L.itemOutToggle)
        .popover(isPresented: $open, arrowEdge: .bottom) { ItemOutputView(item: item, store: store) }
    }
}

struct SpecColumn: View {
    let header: String
    var accessory: AnyView? = nil
    let rows: [(String, String)]
    let highlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(header.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .kerning(0.6)
                    .foregroundStyle(highlighted ? Color.accentColor : .secondary)
                if let accessory { accessory }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.0)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text(row.1)
                        .font(.system(size: 13, weight: i == 0 || i == 2 ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(GlassMode.isOn ? Theme.glassCard : Theme.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(highlighted ? Color.accentColor.opacity(0.35) : (GlassMode.isOn ? Theme.glassEdge : hairline))
        )
    }
}


/// Общий прогресс пачки: «12 из 30» и полоска.
/// «≈ 3 мин» до старта, «осталось ≈ 2 мин» во время конвертации.
struct ETALabel: View {
    let seconds: Double?
    let left: Bool

    var body: some View {
        if let seconds {
            Text(left ? L.etaLeft(seconds) : L.etaDuration(seconds))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .help(L.etaHelp)
        }
    }
}

struct BatchProgress: View {
    let done: Int
    let total: Int
    let fraction: Double

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .frame(width: 140)
            Text(L.batchProgress(done, total))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .help("\(Int(fraction * 100))%")
    }
}

/// Место на подключённом iPod выбранной вкладки и хватит ли его на то, что сейчас сконвертируем.
struct IPodStorageBadge: View {
    @Bindable var store: Store

    var body: some View {
        if let dev = IPodDetector.shared.device(for: store.model), let free = dev.freeBytes, let total = dev.totalBytes {
            let need = store.pendingBytes
            let fits = need <= free
            let icon = Image(systemName: need == 0 ? "internaldrive" : fits ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(need == 0 ? Color.secondary : fits ? Color.green : Color.red)
            // Узкое окно — короче, а не обрезка посередине: «iPod: 3,9 ГБ из 15,8 ГБ · нужно 243 МБ» → «3,9 ГБ · нужно 243 МБ» → значок.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    icon
                    Text(L.storageLine(free: Fmt.bytes(free), total: Fmt.bytes(total))).foregroundStyle(.secondary)
                    if need > 0 { Text("· " + L.storageNeed(Fmt.bytes(need))).foregroundStyle(fits ? Color.secondary : Color.red) }
                }
                HStack(spacing: 5) {
                    icon
                    Text(Fmt.bytes(free)).foregroundStyle(.secondary)
                    if need > 0 { Text("· " + L.storageNeed(Fmt.bytes(need))).foregroundStyle(fits ? Color.secondary : Color.red) }
                }
                icon
            }
            .font(.system(size: 11).monospacedDigit())
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(-1)          // узкое окно — уступаем место кнопкам
            .help(fits ? L.storageHelp(dev.name ?? store.model.title)
                       : L.storageNotEnough(Fmt.bytes(need - free)) + "\n" + L.storageHelp(dev.name ?? store.model.title))
        }
    }
}


// MARK: - Строка в режиме «Дубликаты» видео

/// Компактная строка дубля: превью, название, где лежит файл, качество и что с ним будет.
struct VideoDuplicateRow: View {
    let item: VideoItem
    let isKeeper: Bool
    let isSelected: Bool
    let onCheck: (Bool) -> Void
    let onKeep: () -> Void
    let onTrash: () -> Void
    let onPreview: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if isKeeper {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).frame(width: 18)
                    .help(L.dupKeeperHelpVideo)
            } else {
                Toggle("", isOn: Binding(get: { isSelected }, set: { onCheck($0) }))
                    .toggleStyle(.checkbox).labelsHidden().frame(width: 18)
            }
            Button(action: onPreview) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Theme.tint(0.06))
                    if let t = item.thumbnail {
                        Image(nsImage: t).resizable().aspectRatio(contentMode: .fill)
                    }
                    Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(.white).shadow(radius: 2)
                }
                .frame(width: 80, height: 45)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(L.previewOriginal)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(isKeeper ? L.dupKeeper : L.dupCopy)
                        .font(.system(size: 9, weight: .bold)).textCase(.uppercase)
                        .foregroundStyle(isKeeper ? Color.green : Color.orange)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill((isKeeper ? Color.green : Color.orange).opacity(0.12)))
                }
                // У копий одинаковые артист и название — различаются файлом.
                Text((item.url.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            if let i = item.info {
                Text("\(i.displayWidth)×\(i.displayHeight) · \(i.videoCodec.uppercased())"
                     + (i.videoBitrate.map { " · " + Fmt.kbps($0 / 1000) } ?? "")
                     + " · \(Fmt.bytes(i.fileSize)) · \(Fmt.duration(i.duration))")
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            if isKeeper {
                Color.clear.frame(width: 150, height: 20)
            } else {
                Button(L.dupKeepThis, action: onKeep).buttonStyle(.link).font(.system(size: 11))
                    .frame(width: 120, alignment: .trailing)
                Button(action: onTrash) {
                    Image(systemName: "trash").font(.system(size: 10, weight: .semibold)).foregroundStyle(.red)
                        .frame(width: 20, height: 20).background(Circle().fill(Color.red.opacity(0.08)))
                }
                .buttonStyle(.plain).disabled(item.isConverting).help(L.dupTrashOne)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(isKeeper ? Color.green.opacity(0.05) : Theme.tint(0.03)))
    }
}
#endif
