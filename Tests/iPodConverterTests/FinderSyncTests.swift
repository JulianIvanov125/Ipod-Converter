#if os(macOS)
import Foundation
import Testing
@testable import iPodConverter

// Синхронизация кнопкой Finder: какую строку и кнопку выбираем, когда считаем её законченной.

private struct Node: UINode {
    var role: String
    var label = ""
    var text = ""
    var isEnabled = true
    var kids: [Node] = []
}

private func row(_ name: String) -> Node {
    Node(role: "AXRow", kids: [Node(role: "AXCell", kids: [Node(role: "AXStaticText", text: name), Node(role: "AXImage")])])
}
/// Как в Finder: боковая панель — первый уровень, содержимое — вложенная группа.
private func window(_ title: String, sidebar: [String], page: [Node] = [], over: [Node] = []) -> Node {
    Node(role: "AXWindow", label: title, kids: [
        Node(role: "AXSplitGroup", kids: [
            Node(role: "AXScrollArea", kids: [Node(role: "AXOutline", kids: sidebar.map(row))]),
            Node(role: "AXSplitGroup", kids: [Node(role: "AXGroup", kids: page)]),
        ]),
    ] + over)
}

@Suite struct FinderPageTests {
    let titles: Set<String> = ["Sync", "Синхронизировать"]

    @Test func findsExactSidebarRow() {
        let w = window("Home", sidebar: ["Downloads", "JULIAN'S IP", "Julian’s iPod 5.5G", "Julian’s iPod Nano 7"])
        #expect(FinderPage.sidebarCell(in: w, named: "Julian’s iPod 5.5G")?.kids.first?.text == "Julian’s iPod 5.5G")
        #expect(FinderPage.sidebarCell(in: w, named: "Julian’s iPod") == nil)
    }

    @Test func fileListIsNotSidebar() {
        let list = Node(role: "AXScrollArea", kids: [Node(role: "AXOutline", kids: [row("My iPod")])])
        #expect(FinderPage.sidebarCell(in: window("Home", sidebar: ["Downloads"], page: [list]), named: "My iPod") == nil)
    }

    @Test func pressesOnlySyncButton() {
        let page = [Node(role: "AXCheckBox", label: "Sync"), Node(role: "AXButton", label: "Restore iPod…"), Node(role: "AXButton", label: "Синхронизировать")]
        #expect(FinderPage.syncButton(in: window("My iPod", sidebar: [], page: page), titles: titles)?.label == "Синхронизировать")
        // Несохранённые изменения: вместо «Синхронизировать» — «Применить», её не нажимаем.
        #expect(FinderPage.syncButton(in: window("My iPod", sidebar: [], page: [Node(role: "AXButton", label: "Apply")]), titles: titles) == nil)
    }

    @Test func neverPressesButtonInsideQuestion() {
        let sheet = Node(role: "AXSheet", kids: [Node(role: "AXButton", label: "Sync")])
        let w = window("My iPod", sidebar: [], over: [sheet])
        #expect(FinderPage.hasSheet(w))
        #expect(FinderPage.syncButton(in: w, titles: titles) == nil)
    }

    @Test func titlesFollowSystemLanguage() {
        let table: [String: Any] = ["en": ["Sync": "Sync"], "ru": ["Sync": "Синхронизировать"], "uk": ["Sync": "Так"], "pt_PT": ["Sync": "Sincronizar"]]
        #expect(FinderPage.syncTitles(languages: ["ru-UA"], table: table) == ["Sync", "Синхронизировать"])
        #expect(FinderPage.syncTitles(languages: ["pt-PT"], table: table) == ["Sync", "Sincronizar"])
        #expect(FinderPage.syncTitles(languages: ["en-GB"], table: table) == ["Sync"])
    }
}

@Suite struct SyncProgressTests {
    @Test func finishedOnlyWhenQuietAfterDatabaseChange() {
        var p = SyncProgress(database: "a", free: 100, now: 0)
        #expect(p.update(database: "a", free: 100, buttonReady: true, now: 20) == .running)
        #expect(p.update(database: "b", free: 100, buttonReady: false, now: 25) == .running)
        // База уже записана, но файлы ещё копируются.
        #expect(p.update(database: "b", free: 80, buttonReady: true, now: 34) == .running)
        #expect(p.update(database: "b", free: 80, buttonReady: true, now: 40) == .running)
        #expect(p.update(database: "b", free: 80, buttonReady: true, now: 44) == .finished)
    }

    @Test func closedPageWaitsLonger() {
        var p = SyncProgress(database: "a", free: 1, now: 0)
        #expect(p.update(database: "b", free: 1, buttonReady: nil, now: 5) == .running)
        #expect(p.update(database: "b", free: 1, buttonReady: nil, now: 30) == .running)
        #expect(p.update(database: "b", free: 1, buttonReady: nil, now: 65) == .finished)
    }

    @Test func noChangeIsNotSuccess() {
        var p = SyncProgress(database: "a", free: 1, now: 0)
        #expect(p.update(database: nil, free: 0, buttonReady: true, now: 100) == .running)
        #expect(p.update(database: "a", free: 1, buttonReady: true, now: 179) == .running)
        #expect(p.update(database: "a", free: 1, buttonReady: true, now: 180) == .unconfirmed)
    }
}
#endif
