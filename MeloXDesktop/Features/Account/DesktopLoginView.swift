import SwiftUI

struct DesktopLoginView: View {
    @Environment(DesktopAppModel.self) private var model

    var body: some View {
        NavigationStack {
            NeteaseAccountSignInView { cookie in
                model.settings.cookie = cookie
                await model.accountCookieDidChange()
            }
        }
        .frame(minWidth: 600, idealWidth: 680, minHeight: 540, idealHeight: 620)
    }
}
