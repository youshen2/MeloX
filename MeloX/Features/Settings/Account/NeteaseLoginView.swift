import SwiftUI

struct NeteaseLoginView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library

    var body: some View {
        NeteaseAccountSignInView { cookie in
            settings.cookie = cookie
            await library.refresh(force: true)
        }
    }
}
