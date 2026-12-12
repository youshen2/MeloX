import SwiftUI

/// The passive tracking strip leaves native scrollbar clicks and drags intact.
/// The index stays open while crossing from the scrollbar to its letter buttons.
struct DesktopLibraryIndexedContent<Content: View>: View {
    let request: LocalLibraryAlphabetIndex.Request
    let content: Content
    let bottomInset: CGFloat
    @State private var entries: [LocalLibraryAlphabetIndex.Entry] = []
    @State private var overScrollbar = false
    @State private var visible = false
    @State private var highlighted: String?
    @State private var jumpTask: Task<Void, Never>?

    init(items: [LocalLibraryAlphabetIndex.Item], bottomInset: CGFloat = 0,
         @ViewBuilder content: () -> Content) {
        request = .init(items: items)
        self.bottomInset = bottomInset
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            content.overlay {
                GeometryReader { geometry in
                    ZStack(alignment: .trailing) {
                        if !entries.isEmpty {
                            letterIndex(proxy, availableHeight: geometry.size.height - 24 - bottomInset)
                                .padding(.trailing, 22).padding(.bottom, bottomInset)
                                .opacity(visible ? 1 : 0)
                                .allowsHitTesting(visible)
                                .accessibilityHidden(!visible)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): overScrollbar = point.x > geometry.size.width - (visible ? 58 : 22)
                        case .ended: overScrollbar = false
                        }
                    }
                }
            }
        }
        .task(id: request) {
            // Transliteration of a large collection runs off the UI thread and
            // is repeated only when names, filtering, or displayed order change.
            let request = request
            let result = await Task.detached(priority: .userInitiated) {
                LocalLibraryAlphabetIndex.entries(for: request)
            }.value
            guard !Task.isCancelled else { return }
            entries = result
            highlighted = nil
        }
        .onChange(of: request) { jumpTask?.cancel() }
        .onDisappear { jumpTask?.cancel() }
        .task(id: overScrollbar) {
            if overScrollbar {
                withAnimation(.easeOut(duration: 0.12)) { visible = true }
            } else {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                withAnimation(.easeOut(duration: 0.2)) { visible = false }
            }
        }
    }

    private func letterIndex(_ proxy: ScrollViewProxy, availableHeight: CGFloat) -> some View {
        let height = max(0, availableHeight)
        let step = max(11, min(16, height / CGFloat(max(1, entries.count))))
        return ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    Button {
                        highlighted = entry.letter
                        jumpTask?.cancel()
                        jumpTask = Task { @MainActor in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(entry.target.id, anchor: .top)
                            }
                            // Native List and LazyVGrid first estimate unloaded
                            // rows. Once materialized, settle the exact anchor.
                            do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { proxy.scrollTo(entry.target.id, anchor: .top) }
                        }
                    } label: {
                        Text(entry.letter).font(.system(size: 11, weight: .semibold, design: .rounded))
                            .frame(width: 24, height: step)
                            .foregroundStyle(highlighted == entry.letter ? Color.accentColor : .secondary)
                            .background(highlighted == entry.letter ? Color.accentColor.opacity(0.12) : .clear, in: .capsule)
                    }.buttonStyle(.plain)
                        .help("\(entry.letter) · \(entry.target.title)（中文按拼音首字母）")
                        .accessibilityLabel("跳转到 \(entry.letter)")
                        .onHover { if $0 { highlighted = entry.letter } }
                }
            }.padding(.vertical, 7)
        }.scrollIndicators(.hidden)
            .frame(width: 32, height: min(height, step * CGFloat(entries.count) + 14))
            .background(.regularMaterial, in: .capsule)
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("首字母快捷索引")
    }
}
