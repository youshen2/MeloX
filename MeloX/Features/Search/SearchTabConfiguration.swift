import SwiftUI

@MainActor
@Observable
final class SearchTabState {
    var query = ""
    var sourceID = ""
    var scope: SearchKind = .songs
    var suggestions: [String] = []
    var isPresented = false
}

struct SearchTabConfiguration: ViewModifier {
    @Environment(\.musicUsesSidebar) private var usesTabletNavigation
    @Environment(AppSettings.self) private var settings
    @Bindable var search: SearchTabState

    func body(content: Content) -> some View {
        content
            .searchable(text: $search.query, isPresented: $search.isPresented, placement: usesTabletNavigation ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "ui.search.prompt")
            .searchSuggestions {
                if search.sourceID.isEmpty, settings.searchSuggestionsEnabled {
                    ForEach(search.suggestions, id: \.self) { suggestion in
                        Label { Text(verbatim: suggestion) } icon: { Image(systemName: "magnifyingglass") }
                            .searchCompletion(suggestion)
                    }
                }
            }
            .searchScopes($search.scope) {
                if search.sourceID.isEmpty {
                    ForEach(SearchKind.allCases.filter {
                        $0 != .podcasts || settings.isContentFeatureEnabled(.podcasts)
                    }) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
            }
    }
}
