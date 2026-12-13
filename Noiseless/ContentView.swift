import SwiftUI
import WebKit
import Combine
import UIKit
import ObjectiveC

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
    @State private var showClassroom = false
    @FocusState private var addressFocused: Bool

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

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
            // iPad-only floating button at the screen edge.
            if isPad && store.classroomButtonEnabled && !showClassroom {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            showClassroom = true
                        } label: {
                            Image(systemName: "pencil.and.outline")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(theme.text)
                                // Large 60pt target: the old 46pt button
                                // felt unresponsive / easy to miss.
                                .frame(width: 60, height: 60)
                                .background(theme.surface.opacity(0.95))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(theme.surfaceAlt, lineWidth: 1))
                                .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
                                .contentShape(Circle())
                        }
                        .buttonStyle(ClassroomButtonStyle())
                        .accessibilityLabel("ClassRoom画面を開く")
                        .padding(.trailing, 14)
                        .padding(.bottom, 84)
                    }
                }
            }
            // ClassRoom overlay: kept in the hierarchy (hidden) so the
            // pasted image and drawing survive close/reopen, and the
            // browser underneath is never torn down or reloaded.
            if isPad {
                ClassroomView(onClose: { showClassroom = false })
                    .opacity(showClassroom ? 1 : 0)
                    .allowsHitTesting(showClassroom)
                    .ignoresSafeArea()
            }
        }
        .statusBarHidden(showClassroom)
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

    /// UIKit container: the same WKWebView instances stay in the same
    /// view hierarchy across split start/stop and divider drags, so
    /// pages never reload and dragging never triggers a SwiftUI
    /// re-render of the whole browser (the old jank / disappearing
    /// divider).
    private var content: some View {
        BrowserContainerRepresentable(
            store: store,
            tab: tab,
            focusedPaneID: store.focusedPaneID,
            theme: theme
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// Press feedback for the floating ClassRoom button so a tap is
/// visibly registered (scale + dim while pressed).
struct ClassroomButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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

// MARK: - UIKit pane container

struct BrowserContainerRepresentable: UIViewControllerRepresentable {
    let store: BrowserStore
    let tab: BrowserTab
    let focusedPaneID: UUID?
    let theme: ThemePreset

    func makeUIViewController(context: Context) -> BrowserContainerViewController {
        BrowserContainerViewController()
    }

    func updateUIViewController(_ vc: BrowserContainerViewController, context: Context) {
        vc.configure(store: store, tab: tab, focusedPaneID: focusedPaneID, theme: theme)
    }
}

final class BrowserContainerViewController: UIViewController, UIGestureRecognizerDelegate {
    @MainActor
    private final class Host {
        let pane: WebPane
        let container = UIView()
        var startHosting: UIHostingController<AnyView>?
        let errorLabel = UILabel()
        var cancellable: AnyCancellable?
        init(pane: WebPane) { self.pane = pane }
    }

    private var store: BrowserStore?
    private var browserTab: BrowserTab?
    private var focusedPaneID: UUID?
    private var theme: ThemePreset?
    private var hosts: [UUID: Host] = [:]
    private var ratio: Double = 0.45
    private var dragging = false

    private let divider = UIView()
    private let handle = UIView()
    private let swapButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let dividerLabel = UILabel()
    private let dividerHeight: CGFloat = 30

    override func viewDidLoad() {
        super.viewDidLoad()
        divider.addSubview(handle)
        divider.addSubview(swapButton)
        divider.addSubview(closeButton)
        divider.addSubview(dividerLabel)
        handle.layer.cornerRadius = 2
        swapButton.setImage(UIImage(systemName: "arrow.up.arrow.down"), for: .normal)
        closeButton.setImage(UIImage(systemName: "rectangle.on.rectangle.slash"), for: .normal)
        swapButton.addTarget(self, action: #selector(swapTapped), for: .touchUpInside)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        dividerLabel.text = "分割中"
        dividerLabel.font = .systemFont(ofSize: 11)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dividerPanned(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = false
        divider.addGestureRecognizer(pan)
        view.addSubview(divider)
    }

    func configure(store: BrowserStore, tab: BrowserTab, focusedPaneID: UUID?, theme: ThemePreset) {
        self.store = store
        self.browserTab = tab
        self.focusedPaneID = focusedPaneID
        self.theme = theme
        if !dragging {
            ratio = min(max(tab.splitRatio, 0.15), 0.85)
        }
        // Diff hosts: add new panes, remove closed ones. Existing
        // WKWebViews are never removed/re-added, so no reload.
        let wanted = tab.panes
        let wantedIDs = Set(wanted.map { $0.id })
        for (id, host) in hosts.filter({ !wantedIDs.contains($0.key) }) {
            host.cancellable?.cancel()
            host.startHosting?.willMove(toParent: nil)
            host.startHosting?.view.removeFromSuperview()
            host.startHosting?.removeFromParent()
            host.container.removeFromSuperview()
            hosts[id] = nil
        }
        for pane in wanted where hosts[pane.id] == nil {
            hosts[pane.id] = makeHost(pane: pane, store: store)
        }
        divider.isHidden = tab.secondary == nil
        if !divider.isHidden {
            view.bringSubviewToFront(divider)
        }
        applyTheme()
        for host in hosts.values { refresh(host: host) }
        view.setNeedsLayout()
    }

    private func makeHost(pane: WebPane, store: BrowserStore) -> Host {
        let host = Host(pane: pane)
        host.container.clipsToBounds = true
        let webView = pane.webView
        webView.removeFromSuperview()
        webView.frame = host.container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.container.addSubview(webView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(paneTapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        host.container.addGestureRecognizer(tap)

        host.errorLabel.numberOfLines = 2
        host.errorLabel.font = .systemFont(ofSize: 13)
        host.errorLabel.isHidden = true
        host.container.addSubview(host.errorLabel)

        view.insertSubview(host.container, belowSubview: divider)
        host.cancellable = pane.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak host] _ in
                guard let strongSelf = self, let host = host else { return }
                // objectWillChange fires before values change; defer.
                DispatchQueue.main.async { strongSelf.refresh(host: host) }
            }
        return host
    }

    private func refresh(host: Host) {
        let pane = host.pane
        // Start page overlay
        if pane.isStartPage {
            if host.startHosting == nil, let store = store {
                let hosting = UIHostingController(
                    rootView: AnyView(StartPageView(pane: pane).environmentObject(store))
                )
                addChild(hosting)
                hosting.view.frame = host.container.bounds
                hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                host.container.addSubview(hosting.view)
                hosting.didMove(toParent: self)
                host.startHosting = hosting
            }
            host.startHosting?.view.isHidden = false
        } else {
            host.startHosting?.view.isHidden = true
        }
        // Error banner
        if let message = pane.errorMessage, !pane.isStartPage {
            host.errorLabel.text = "  \(message)  "
            host.errorLabel.isHidden = false
            host.container.bringSubviewToFront(host.errorLabel)
        } else {
            host.errorLabel.isHidden = true
        }
        // Focus border in split
        let inSplit = browserTab?.secondary != nil
        let focused = focusedPaneID == pane.id
        host.container.layer.borderWidth = (inSplit && focused) ? 1.5 : 0
        if let theme = theme {
            host.container.layer.borderColor = UIColor(theme.accent).withAlphaComponent(0.7).cgColor
            host.errorLabel.backgroundColor = UIColor(theme.surface)
            host.errorLabel.textColor = UIColor(theme.text)
        }
        view.setNeedsLayout()
    }

    private func applyTheme() {
        guard let theme = theme else { return }
        view.backgroundColor = UIColor(theme.background)
        divider.backgroundColor = UIColor(theme.surface)
        handle.backgroundColor = UIColor(theme.muted).withAlphaComponent(0.6)
        swapButton.tintColor = UIColor(theme.text)
        closeButton.tintColor = UIColor(theme.text)
        dividerLabel.textColor = UIColor(theme.muted)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let tab = browserTab else { return }
        let bounds = view.bounds
        if let secondary = tab.secondary,
           let top = hosts[tab.primary.id],
           let bottom = hosts[secondary.id] {
            let available = max(bounds.height - dividerHeight, 100)
            let clamped = min(max(ratio, 0.15), 0.85)
            let topHeight = available * CGFloat(clamped)
            top.container.frame = CGRect(x: 0, y: 0, width: bounds.width, height: topHeight)
            divider.frame = CGRect(x: 0, y: topHeight, width: bounds.width, height: dividerHeight)
            bottom.container.frame = CGRect(
                x: 0, y: topHeight + dividerHeight,
                width: bounds.width, height: available - topHeight
            )
        } else if let host = hosts[tab.primary.id] {
            host.container.frame = bounds
        }
        // Divider internals
        let dh = divider.bounds.height
        handle.frame = CGRect(x: 14, y: (dh - 4) / 2, width: 44, height: 4)
        swapButton.frame = CGRect(x: 70, y: 0, width: 36, height: dh)
        closeButton.frame = CGRect(x: 110, y: 0, width: 36, height: dh)
        dividerLabel.sizeToFit()
        dividerLabel.frame.origin = CGPoint(
            x: divider.bounds.width - dividerLabel.bounds.width - 14,
            y: (dh - dividerLabel.bounds.height) / 2
        )
        // Error labels pinned to pane bottom
        for host in hosts.values {
            let w = host.container.bounds.width - 24
            let size = host.errorLabel.sizeThatFits(CGSize(width: w, height: 80))
            host.errorLabel.frame = CGRect(
                x: 12,
                y: host.container.bounds.height - size.height - 16,
                width: w, height: size.height + 8
            )
            host.errorLabel.layer.cornerRadius = 10
            host.errorLabel.clipsToBounds = true
        }
    }

    @objc private func dividerPanned(_ gesture: UIPanGestureRecognizer) {
        guard let tab = browserTab, tab.secondary != nil else { return }
        let available = max(view.bounds.height - dividerHeight, 100)
        switch gesture.state {
        case .began:
            dragging = true
        case .changed:
            // Move frames directly; no SwiftUI state changes mid-drag,
            // so the divider tracks the finger smoothly and stays visible.
            let delta = gesture.translation(in: view).y
            gesture.setTranslation(.zero, in: view)
            ratio = min(max(ratio + Double(delta / available), 0.15), 0.85)
            view.setNeedsLayout()
            view.layoutIfNeeded()
        case .ended, .cancelled, .failed:
            dragging = false
            tab.splitRatio = ratio
        default:
            break
        }
    }

    @objc private func swapTapped() { store?.swapPanes() }

    @objc private func closeTapped() {
        if let pane = store?.focusedPane {
            store?.closeSplit(keeping: pane)
        }
    }

    @objc private func paneTapped(_ gesture: UITapGestureRecognizer) {
        guard let container = gesture.view,
              let id = hosts.first(where: { $0.value.container === container })?.key else { return }
        if store?.focusedPaneID != id {
            store?.focusedPaneID = id
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        // The divider drag must not steal taps meant for its buttons:
        // that made 「分割解除」 need a second press to register.
        if gestureRecognizer is UIPanGestureRecognizer,
           touch.view === swapButton || touch.view === closeButton {
            return false
        }
        return true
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
