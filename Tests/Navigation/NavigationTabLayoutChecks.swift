import Foundation

@main
struct NavigationTabLayoutChecks {
    @MainActor static func main() {
        let suite = "MeloX.NavigationTabLayoutChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Music was promoted to the tab bar and a library page was moved onto Home.
        defaults.set(["albums", "cloud"], forKey: "melox.navigation.separatedLibraryPages")
        defaults.set(["recommended", "libraryAlbums", "podcasts"], forKey: "melox.navigation.homeTabOrder")
        defaults.set(["home", "libraryCloud", "music", "library", "explore", "search"], forKey: "melox.navigation.tabOrder")
        let layout = NavigationTabLayout(defaults: defaults)
        precondition(layout[.home].visibleItems == [.recommended, .libraryAlbums, .podcasts])
        precondition(layout[.tabBar].visibleItems == [.home, .libraryCloud, .music, .library, .explore])
        precondition(!layout[.library].visible.contains(.libraryAlbums))

        layout.setTab(.libraryAlbums, visible: true, in: .library)
        layout.reorder([.libraryAlbums, .librarySongs], in: .library)
        let libraryOrder = layout[.library].visibleItems
        precondition(libraryOrder.first == .libraryAlbums)
        layout.reorder([.libraryAlbums, .recommended], in: .home)
        layout.setTab(.libraryAlbums, visible: false, in: .home)
        precondition(layout[.library].visibleItems == libraryOrder)
        let restored = NavigationTabLayout(defaults: defaults)
        precondition(restored[.library].visibleItems == libraryOrder)
        restored.setTab(.libraryAlbums, visible: true, in: .home)
        precondition(restored[.home].visibleItems == [.libraryAlbums, .recommended, .podcasts])

        // An item excluded from a feature-filtered editor keeps its slot.
        restored.reorder([.podcasts, .libraryAlbums], in: .home)
        precondition(restored[.home].visibleItems == [.podcasts, .recommended, .libraryAlbums])
        for page in restored[.home].visibleItems { restored.setTab(page, visible: false, in: .home) }
        for page in restored[.library].visibleItems { restored.setTab(page, visible: false, in: .library) }
        let empty = NavigationTabLayout(defaults: defaults)
        precondition(empty[.home].visibleItems.isEmpty && empty[.library].visibleItems.isEmpty)
        precondition(empty[.tabBar].visibleItems == layout[.tabBar].visibleItems)
        empty.reset()
        let reset = NavigationTabLayout(defaults: defaults)
        precondition(reset[.home].visibleItems == [.recommended, .music, .podcasts])
        precondition(reset[.library].visibleItems == LibraryPage.availableCases.filter { $0 != .cloud }.map { AppTab(libraryPage: $0) })
        precondition(reset[.tabBar].visibleItems == [.home, .explore, .library, .libraryCloud])
        print("Passed legacy migration, independent visibility and order, hide/show, empty layouts, persistence and reset")
    }
}
