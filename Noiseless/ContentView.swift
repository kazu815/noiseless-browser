import SwiftUI
import WebKit

struct WebViewRepresentable: UIViewRepresentable {
    let pane: WebPane
    func makeUIView(context: Context) -> WKWebView { pane.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

enum SheetKind: String, Identifiable {
    case menu, settings, history, bookmarks, translate, find
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var store: BrowserStore

    var body: some View {
        Group {
            if let tab = store.activeTab, let pane = store.focusedPane {
                // .id(tab.id): force a fresh view tree per tab. Without it
                // SwiftUI reuses the previous tab's UIViewRepresentable and
                // the old WKWebView stays on screen after switching/search.
                MainBrowserView(tab: tab, pane: pane)
                    .id(tab.id)
            } else {
                Color.black.ignoresSafeArea()
            }
        }
    }
}

/// Observes the active tab and focused pane so progress, shield state,
/// split ratio and address bar stay in sync with the web view.
struct MainBrowserView: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var tab: BrowserTab
    @ObservedObject var pane: WebPane
    @State private var sheet: SheetKind?
    @State private var addressText: String = ""
    @State private var dragStartRatio: Double?
    @FocusState private var addressFocused: Bool

    private var theme: ThemePreset { store.theme }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                tabBar
                addressBar
                progressBar
                content
                toolbar
            }
        }
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .sheet(item: $sheet) { kind in
            sheetView(kind)
                .environmentObject(store)
        }
        .alert("Noiseless", isPresented: Binding(
            get: { store.alertMessage != nil },
            set: { if !$0 { store.alertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.alertMessage = nil }
        } message: {
            Text(store.alertMessage ?? "")
        }
        .alert("外部アプリを開きますか？", isPresented: Binding(
            get: { store.pendingExternalURL != nil },
            set: { if !$0 { store.pendingExternalURL = nil } }
        )) {
            Button("キャンセル", role: .cancel) { store.pendingExternalURL = nil }
            Button("開く") {
                if let url = store.pendingExternalURL {
                    UIApplication.shared.open(url)
                }
                store.pendingExternalURL = nil
            }
        } message: {
            Text(store.pendingExternalURL?.absoluteString ?? "")
        }
        .alert("Webページからの確認", isPresented: Binding(
            get: { store.jsConfirm != nil },
            set: { if !$0 { store.jsConfirm = nil } }
        )) {
            Button("キャンセル", role: .cancel) {
                store.jsConfirm?.completion(false)
                store.jsConfirm = nil
            }
            Button("OK") {
                store.jsConfirm?.completion(true)
                store.jsConfirm = nil
            }
        } message: {
            Text(store.jsConfirm?.message ?? "")
        }
        .onChange(of: store.focusedPaneID) { _ in syncAddress() }
        .onChange(of: store.activeTabID) { _ in syncAddress() }
        .onAppear { syncAddress() }
    }

    private func syncAddress() {
        if !addressFocused {
            addressText = store.focusedPane?.urlString ?? ""
        }
    }

    // MARK: Tab bar

    private var tabBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.tabs) { tab in
                        TabChipView(tab: tab, isActive: tab.id == store.activeTab?.id)
                            .environmentObject(store)
                    }
                }
                .padding(.horizontal, 10)
            }
            Button {
                store.newTab()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(theme.text)
                    .frame(width: 36, height: 36)
                    .background(theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .padding(.trailing, 10)
        }
        .padding(.vertical, 8)
        .background(theme.background)
    }

    // MARK: Address bar

    private var addressBar: some View {
        HStack(spacing: 8) {
            if let pane = store.focusedPane {
                ShieldButton(pane: pane)
            }
            HStack(spacing: 6) {
                Image(systemName: isSecure ? "lock.fill" : "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)
                TextField("検索またはURLを入力", text: $addressText)
                    .font(.system(size: 15))
                    .foregroundColor(theme.text)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .keyboardType(.webSearch)
                    .focused($addressFocused)
                    .onSubmit {
                        if let pane = store.focusedPane {
                            store.openInput(addressText, in: pane)
                        }
                        addressFocused = false
                    }
                if addressFocused && !addressText.isEmpty {
                    Button {
                        addressText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(theme.muted)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(theme.surface)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(theme.surfaceAlt, lineWidth: 1))

            if let pane = store.focusedPane, pane.isLoading {
                Button {
                    pane.webView.stopLoading()
                } label: {
                    Image(systemName: "xmark")
                        .foregroundColor(theme.text)
                }
            } else if let pane = store.focusedPane {
                Button {
                    pane.webView.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundColor(theme.text)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .background(theme.background)
        .onChange(of: store.focusedPane?.urlString) { _ in syncAddress() }
    }

    private var isSecure: Bool {
        store.focusedPane?.currentURL?.scheme == "https"
    }

    private var progressBar: some View {
        Group {
            if let pane = store.focusedPane, pane.isLoading {
                ProgressView(value: pane.estimatedProgress)
                    .progressViewStyle(.linear)
                    .tint(theme.accent)
                    .frame(height: 2)
            } else {
                Color.clear.frame(height: 2)
            }
        }
    }

    // MARK: Content (single / split)

    @ViewBuilder
    private var content: some View {
        if let tab = store.activeTab {
            if let secondary = tab.secondary {
                GeometryReader { geo in
                    let dividerHeight: CGFloat = 30
                    let available = max(geo.size.height - dividerHeight, 100)
                    // Always clamp so neither pane can swallow the divider.
                    let ratio = min(max(tab.splitRatio, 0.18), 0.82)
                    let topHeight = available * CGFloat(ratio)
                    VStack(spacing: 0) {
                        PaneView(pane: tab.primary)
                            .frame(width: geo.size.width, height: topHeight)
                        splitDivider(tab: tab, available: available)
                            .frame(width: geo.size.width, height: dividerHeight)
                        PaneView(pane: secondary)
                            .frame(width: geo.size.width, height: available - topHeight)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            } else {
                PaneView(pane: tab.primary)
            }
        } else {
            Spacer()
        }
    }

    private func splitDivider(tab: BrowserTab, available: CGFloat) -> some View {
        HStack(spacing: 14) {
            Capsule()
                .fill(theme.muted.opacity(0.6))
                .frame(width: 44, height: 4)
            Button {
                store.swapPanes()
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.text)
            }
            Button {
                if let pane = store.focusedPane {
                    store.closeSplit(keeping: pane)
                }
            } label: {
                Image(systemName: "rectangle.on.rectangle.slash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.text)
            }
            Spacer()
            Text("分割中")
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.surface)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    // Anchor to the ratio at drag start. Using the live
                    // ratio + full translation made the divider run away
                    // to the edge and become impossible to grab back.
                    if dragStartRatio == nil {
                        dragStartRatio = min(max(tab.splitRatio, 0.18), 0.82)
                    }
                    let start = dragStartRatio ?? 0.45
                    let ratio = start + Double(value.translation.height / available)
                    tab.splitRatio = min(max(ratio, 0.18), 0.82)
                }
                .onEnded { _ in dragStartRatio = nil }
        )
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack {
            toolbarButton("chevron.left", enabled: store.focusedPane?.canGoBack ?? false) {
                store.focusedPane?.webView.goBack()
            }
            Spacer()
            toolbarButton("chevron.right", enabled: store.focusedPane?.canGoForward ?? false) {
                store.focusedPane?.webView.goForward()
            }
            Spacer()
            toolbarButton(
                (store.activeTab?.isSplit ?? false)
                    ? "rectangle.split.1x2.fill" : "rectangle.split.1x2"
            ) {
                store.toggleSplit()
            }
            Spacer()
            if let pane = store.focusedPane {
                toolbarButton(store.isBookmarked(pane) ? "star.fill" : "star") {
                    store.toggleBookmark(for: pane)
                }
            }
            Spacer()
            if let url = store.focusedPane?.currentURL,
               url.scheme == "http" || url.scheme == "https" {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 18))
                        .foregroundColor(theme.text)
                        .frame(width: 44, height: 40)
                }
            } else {
                toolbarButton("square.and.arrow.up", enabled: false) {}
            }
            Spacer()
            toolbarButton("ellipsis") {
                sheet = .menu
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(theme.background)
    }

    private func toolbarButton(_ systemName: String, enabled: Bool = true,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18))
                .foregroundColor(enabled ? theme.text : theme.muted.opacity(0.4))
                .frame(width: 44, height: 40)
        }
        .disabled(!enabled)
    }

    @ViewBuilder
    private func sheetView(_ kind: SheetKind) -> some View {
        switch kind {
        case .menu:
            MenuSheet(openSheet: { sheet = $0 })
        case .settings:
            SettingsSheet()
        case .history:
            HistorySheet()
        case .bookmarks:
            BookmarksSheet()
        case .translate:
            TranslateSheet()
        case .find:
            FindSheet()
        }
    }
}

// MARK: - Tab chip

struct TabChipView: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var tab: BrowserTab
    let isActive: Bool

    var body: some View {
        HStack(spacing: 6) {
            if tab.isPrivate {
                Image(systemName: "eyeglasses")
                    .font(.system(size: 11))
            }
            if tab.isSplit {
                Image(systemName: "rectangle.split.1x2")
                    .font(.system(size: 11))
            }
            PaneTitleLabel(pane: tab.primary)
            if let secondary = tab.secondary {
                Text("/")
                    .foregroundColor(store.theme.muted)
                PaneTitleLabel(pane: secondary)
            }
            if tab.panes.contains(where: { $0.isPlayingAudio }) {
                Image(systemName: "music.note")
                    .font(.system(size: 10))
                    .foregroundColor(store.theme.accent)
            }
            Button {
                store.closeTab(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(store.theme.muted)
            }
        }
        .font(.system(size: 13))
        .foregroundColor(store.theme.text)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(isActive ? store.theme.surfaceAlt : store.theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(isActive ? store.theme.accent.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .onTapGesture { store.selectTab(tab) }
        .contextMenu {
            Button {
                store.selectTab(tab)
                store.toggleSplit()
            } label: {
                Label(tab.isSplit ? "分割を解除" : "上下分割にする",
                      systemImage: "rectangle.split.1x2")
            }
            Button(role: .destructive) {
                store.closeTab(tab)
            } label: {
                Label("タブを閉じる", systemImage: "xmark")
            }
        }
    }
}

struct PaneTitleLabel: View {
    @ObservedObject var pane: WebPane
    var body: some View {
        Text(pane.isStartPage ? "新しいタブ" : pane.title)
            .lineLimit(1)
            .frame(maxWidth: 110, alignment: .leading)
    }
}

struct ShieldButton: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var pane: WebPane

    var body: some View {
        Button {
            pane.shieldOn.toggle()
            pane.applyShield()
            pane.webView.reload()
        } label: {
            Image(systemName: pane.shieldOn ? "shield.fill" : "shield.slash")
                .font(.system(size: 17))
                .foregroundColor(pane.shieldOn ? store.theme.accent : store.theme.muted)
                .frame(width: 34, height: 34)
        }
        .accessibilityLabel(pane.shieldOn ? "広告ブロック有効" : "広告ブロック無効")
    }
}

// MARK: - Pane

struct PaneView: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var pane: WebPane

    private var isFocused: Bool { store.focusedPaneID == pane.id }
    private var inSplit: Bool { store.activeTab?.isSplit ?? false }

    var body: some View {
        ZStack {
            // .id(pane.id) is essential: UIViewRepresentable cannot swap
            // its UIView in updateUIView, so a pane change must recreate it,
            // otherwise the previous pane's web view remains visible.
            WebViewRepresentable(pane: pane)
                .id(pane.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if pane.isStartPage {
                StartPageView(pane: pane)
            }
            if let message = pane.errorMessage, !pane.isStartPage {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                        Text(message)
                            .font(.system(size: 13))
                            .lineLimit(2)
                        Spacer()
                        Button("閉じる") { pane.errorMessage = nil }
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(12)
                    .background(store.theme.surface)
                    .foregroundColor(store.theme.text)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(
            Rectangle()
                .stroke(isFocused && inSplit ? store.theme.accent.opacity(0.7) : Color.clear,
                        lineWidth: 1.5)
        )
        .simultaneousGesture(TapGesture().onEnded {
            store.focusedPaneID = pane.id
        })
    }
}

// MARK: - Start page

struct StartPageView: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var pane: WebPane

    private let favorites: [(String, String, String)] = [
        ("YouTube", "https://www.youtube.com", "play.rectangle"),
        ("Google", "https://www.google.com", "magnifyingglass"),
        ("X", "https://x.com", "at"),
        ("Wikipedia", "https://ja.wikipedia.org", "book"),
        ("GitHub", "https://github.com", "chevron.left.forwardslash.chevron.right"),
        ("DeepL", "https://www.deepl.com/translator", "character.book.closed"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("NOISELESS")
                        .font(.system(size: 13, weight: .semibold))
                        .tracking(3)
                        .foregroundColor(store.theme.accent)
                    Text("広告のない、\n静かなWeb。")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(store.theme.text)
                    if pane.isPrivate {
                        Label("プライベートタブ（履歴・Cookieを残しません）",
                              systemImage: "eyeglasses")
                            .font(.system(size: 13))
                            .foregroundColor(store.theme.muted)
                    }
                }

                HStack(spacing: 10) {
                    statCard(value: "\(store.blockedToday)", label: "ブロックした広告・追跡")
                    statCard(value: pane.shieldOn ? "ON" : "OFF", label: "広告ブロック")
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("よく使うサイト")
                        .font(.system(size: 12, weight: .semibold))
                        .tracking(1.5)
                        .foregroundColor(store.theme.muted)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                              spacing: 10) {
                        ForEach(favorites, id: \.0) { favorite in
                            Button {
                                if let url = URL(string: favorite.1) {
                                    pane.load(url)
                                }
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: favorite.2)
                                        .font(.system(size: 20))
                                        .foregroundColor(store.theme.text)
                                    Text(favorite.0)
                                        .font(.system(size: 12))
                                        .foregroundColor(store.theme.muted)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(store.theme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            }
                        }
                    }
                }
            }
            .padding(22)
        }
        .background(store.theme.background)
    }

    private func statCard(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 25, weight: .bold))
                .foregroundColor(store.theme.text)
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(store.theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(store.theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
