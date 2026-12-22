#if os(macOS)
import AppKit
import SwiftUI

// MARK: - Как синхронизировать через Finder

/// Нижняя панель, iPod не подключён: «?» с подсказкой, как синхронизировать.
struct SyncGuideButton: View {
    @Bindable var store: Store
    @State private var open = false

    var body: some View {
        if IPodDetector.shared.connected.isEmpty {
            Button { open.toggle() } label: {
                Image(systemName: "questionmark.circle").font(.system(size: 14)).foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help(L.syncGuideTitle)
            .popover(isPresented: $open, arrowEdge: .top) { SyncGuideView(store: store) }
        }
    }
}

/// Вверху, рядом с выбором iPod (видна и при пустом списке): сразу запускает синхронизацию и показывает панель
/// с её ходом; стрелка рядом открывает панель без запуска — там же «после конвертации».
struct SyncNowButton: View {
    @Bindable var store: Store
    @State private var open = false

    var body: some View {
        if let target {
            HStack(spacing: 4) {
                Button {
                    IPodSync.shared.syncNow(target)
                    open = true
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) { icon; Text(L.syncIPod).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize() }
                        icon
                    }
                }
                .buttonStyle(.bordered)
                .disabled(IPodSync.shared.isWorking || store.isBusy)
                .help(L.syncDevice(IPodDetector.shared.device(for: target)?.name ?? target.title))
                .accessibilityLabel(L.syncIPod)
                Button { open.toggle() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        .frame(width: 16, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L.syncAuto)
                .accessibilityLabel(L.syncAuto)
            }
            .popover(isPresented: $open, arrowEdge: .bottom) { SyncGuideView(store: store) }
        }
    }

    /// iPod открытой вкладки, иначе — первый подключённый.
    private var target: IPodModel? {
        let connected = IPodDetector.shared.connected
        return connected.contains(store.model) ? store.model : connected.first
    }

    @ViewBuilder private var icon: some View {
        if IPodSync.shared.isWorking {
            ProgressView().controlSize(.mini)
        } else if needsAttention {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else {
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Color.accentColor)
        }
    }

    private var needsAttention: Bool {
        switch IPodSync.shared.state {
        case .failed, .needsPermission: return true
        default: return false
        }
    }
}

struct SyncGuideView: View {
    @Bindable var store: Store

    var body: some View {
        let playlist = store.model.playlistName
        let connected = IPodDetector.shared.connected
        VStack(alignment: .leading, spacing: 12) {
            Text(L.syncGuideTitle).font(.system(size: 14, weight: .semibold))
            if !connected.isEmpty {
                Label(L.syncConnected(connected.map(\.title).joined(separator: ", ")), systemImage: "cable.connector")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.green)
            }
            syncControls
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                step(1, L.syncStep1)
                step(2, L.syncStep2(playlist))
                step(3, L.syncStep3(playlist))
                step(4, L.syncStep4)
            }
            Text(L.syncNote).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button {
                    // Finder не даёт открыть страницу синхронизации напрямую — открываем окно Finder,
                    // iPod виден в боковой панели в разделе «Места».
                    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory()))
                    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
                } label: {
                    Label(L.syncOpenFinder, systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 440)
    }

    /// Синхронизация из приложения: кнопка для каждого подключённого iPod, «после конвертации» и состояние.
    @ViewBuilder private var syncControls: some View {
        @Bindable var sync = IPodSync.shared
        VStack(alignment: .leading, spacing: 8) {
            ForEach(IPodDetector.shared.connected) { m in
                Button { sync.syncNow(m) } label: {
                    Label(L.syncDevice(IPodDetector.shared.device(for: m)?.name ?? m.title), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .disabled(sync.isWorking || store.isBusy)
            }
            Toggle(L.syncAuto, isOn: $sync.auto)
                .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            Text(L.syncAutoHelp).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            switch sync.state {
            case .idle: EmptyView()
            case .working(let s):
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(s).font(.system(size: 12)) }
            case .done(let s): status(s, "checkmark.circle.fill", .green)
            case .failed(let s): status(s, "exclamationmark.triangle.fill", .orange)
            case .needsPermission:
                status(L.syncNeedsAccess, "lock.fill", .orange)
                Button(L.syncAllow) { sync.askPermission() }.controlSize(.small)
            }
        }
    }

    private func status(_ s: String, _ icon: String, _ color: Color) -> some View {
        Label { Text(s).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: icon).foregroundStyle(color) }
            .font(.system(size: 12))
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Circle().fill(Color.accentColor))
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
