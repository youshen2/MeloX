import SwiftUI

struct PlaylistOrderSheet<Item: Identifiable, Row: View>: View where Item.ID == Int {
    @Environment(\.dismiss) private var dismiss

    let title: LocalizedStringKey
    let load: () async throws -> [Item]
    let save: ([Int], [Item]) async throws -> Void
    @ViewBuilder let row: (Item) -> Row

    @State private var items: [Item] = []
    @State private var originalIDs: [Int] = []
    @State private var phase: LoadingPhase = .loading
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var retry = 0

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .loading:
                    ProgressView("ui.common.loading")
                case .failed(let message):
                    ContentUnavailableView {
                        Label("ui.library.error.title", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("ui.common.retry") { retry += 1 }
                    }
                case .loaded:
                    List {
                        ForEach(items) { item in row(item) }
                            .onMove { indices, destination in
                                items.move(fromOffsets: indices, toOffset: destination)
                            }
                    }
                    #if os(iOS)
                    .environment(\.editMode, .constant(.active))
                    #endif
                    .disabled(isSaving)
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("ui.common.cancel") { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ui.common.done") {
                        isSaving = true
                        Task {
                            defer { isSaving = false }
                            do {
                                try await save(originalIDs, items)
                                dismiss()
                            } catch PlaylistOrderError.changed {
                                phase = .failed(L10n.string("ui.playlists.order.changed"))
                            } catch { saveError = error.localizedDescription }
                        }
                    }
                    .disabled(isSaving || phase != .loaded || originalIDs == items.map(\.id))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 440, minHeight: 360, idealHeight: 520)
        #endif
        .interactiveDismissDisabled(isSaving)
        .task(id: retry) {
            phase = .loading
            do {
                let loaded = try await load()
                try Task.checkCancellation()
                originalIDs = loaded.map(\.id)
                items = loaded
                phase = .loaded
            } catch is CancellationError {
                return
            } catch { phase = .failed(error.localizedDescription) }
        }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) { Button("ui.common.ok") {} } message: { Text(saveError ?? "") }
    }
}
