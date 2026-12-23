#if os(macOS)
import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if SelfTest.runIfRequested() { return }
        if Promo.runIfRequested() { return }
        if Stress.runIfRequested() { return }
        if CommandLine.arguments.contains("--telemetry-test") {
            Task { print("telemetry:", await Telemetry.send("telemetry_test", props: ["kind": "test"]) ?? "ok"); exit(0) }
            return
        }
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        MusicRefresher.shared.start()
        Updater.cleanupPrevious()
        Updater.shared.checkOnLaunch()
        Telemetry.appStarted()
        AppLog.info("Start iPod Converter \(v) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(SupportReport.machine())")
        AppearanceSettings.shared.apply()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Notifier.shared.setup()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct IPodConverterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()
    @AppStorage(Telemetry.consentKey) private var telemetryConsent = ""

    init() {
        // MCP-сервер для Claude и других MCP-клиентов: без окна, общение через stdin/stdout.
        if CommandLine.arguments.contains("--mcp") { MCPServer.runForever() }
    }

    var body: some Scene {
        WindowGroup("iPod Converter") {
            ContentView(store: store)
                .frame(minWidth: 640, minHeight: 540)
                .onAppear {
                    IPodSync.shared.enable { [store] in store.isBusy }
                    // Файлы, переданные аргументами: open -a "iPod Converter" --args video.mp4
                    let files = CommandLine.arguments.dropFirst()
                        .filter { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }
                        .map { URL(fileURLWithPath: $0) }
                    store.add(files)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 720, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L.openVideo) { store.openPanel() }
                    .keyboardShortcut("o")
            }
            HelpCommands()
            CommandGroup(after: .appInfo) {
                Button(L.updMenu) { Task { await Updater.shared.check(userInitiated: true) } }
                if Telemetry.configured {
                    Toggle(L.telMenu, isOn: Binding(get: { telemetryConsent == "yes" },
                                                     set: { Telemetry.consent = $0 }))
                }
            }
        }

        Window(L.fbTitle, id: FeedbackCenter.windowID) {
            FeedbackView()
        }
        .windowResizability(.contentSize)
    }
}
#endif
