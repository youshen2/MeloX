import SwiftUI

struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @State private var selectedSection: AppTab?

    private var availableSections: [AppTab] {
        settings.homeTabs
    }

    private var activeSection: AppTab? {
        if let selectedSection, availableSections.contains(selectedSection) { return selectedSection }
        return availableSections.first
    }

    var body: some View {
        VStack(spacing: 0) {
            if let activeSection {
                if availableSections.count > 1 {
                    sectionPicker(selection: Binding(get: { activeSection }, set: { selectedSection = $0 }))
                }
                sectionContent(for: activeSection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "ui.home.no_visible_pages", systemImage: "house",
                    description: Text("ui.settings.tab_layout.empty_pages_hint")
                )
            }
        }
        .navigationTitle("ui.navigation.home")
        .navigationBarTitleDisplayMode(.large)
        .onChange(of: availableSections) { _, sections in
            if let selectedSection, !sections.contains(selectedSection) { self.selectedSection = nil }
        }
    }

    @ViewBuilder
    private func sectionPicker(selection: Binding<AppTab>) -> some View {
        if availableSections.count <= 4 {
            Picker("ui.home.section_picker", selection: selection) {
                ForEach(availableSections) { section in
                    Text(section.settingsTitle)
                        .tag(section)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.background)
        } else {
            Picker("ui.home.section_picker", selection: selection) {
                ForEach(availableSections) { section in
                    Label(
                        section.settingsTitle,
                        systemImage: section.systemImage
                    )
                    .tag(section)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background)
        }
    }

    @ViewBuilder
    private func sectionContent(
        for section: AppTab
    ) -> some View {
        switch section {
        case .recommended:
            HomeRecommendedView()
        case .music:
            MusicReleasesView()
        case .podcasts:
            PodcastHomeView(showsNavigationTitle: false)
        case .explore:
            ExploreView(showsNavigationTitle: false)
        case .library:
            LibraryView(showsNavigationTitle: false)
        case .librarySongs,
             .libraryPlaylists,
             .libraryAlbums,
             .libraryArtists,
             .libraryPodcasts,
             .libraryDownloads,
             .libraryLocalMusic,
             .libraryCloud,
             .libraryHistory:
            if let page = section.libraryPage {
                LibraryView(
                    fixedPage: page,
                    showsNavigationTitle: false
                )
            }
        case .home,
             .search:
            EmptyView()
        }
    }
}
