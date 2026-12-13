import SwiftUI
import Foundation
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
    // Long-press-drag split: which inactive tab is being dragged,
    // where the finger is (in the "browserRoot" coordinate space),
    // the content area's frame in that space, and the drop zone the
    // finger is currently over.
    @State private var dragTabID: UUID?
    @State private var dragLocation: CGPoint = .zero
    @State private var contentFrame: CGRect = .zero
    @State private var dropZone: BrowserStore.SplitDropPosition?
    @State private var lastDragEndedAt: Date?

    private var draggedTab: BrowserTab? {
        guard let dragTabID = dragTabID else { return nil }
        return store.tabs.first(where: { $0.id == dragTabID })
    }

    private func dragChanged(tab: BrowserTab, location: CGPoint) {
        if dragTabID != tab.id {
            dragTabID = tab.id
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        dragLocation = location
        let zone = zone(for: location)
        if zone != dropZone {
            withAnimation(.easeInOut(duration: 0.18)) { dropZone = zone }
            if zone != nil {
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
    }

    private func dragEnded(tab: BrowserTab, location: CGPoint) {
        lastDragEndedAt = Date()
        let zone = zone(for: location)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            dragTabID = nil
            dropZone = nil
        }
        if let zone = zone {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            store.splitWith(draggedTab: tab, position: zone)
        }
    }

    /// Chip tap, suppressed right after a drag ends: the tap gesture
    /// also fires on finger-up after a long-press drag, and selecting
    /// the dragged tab then would undo the split that was just made.
    private func tabTapped(_ tab: BrowserTab) {
        if let ended = lastDragEndedAt, Date().timeIntervalSince(ended) < 0.6 {
            return
        }
        store.selectTab(tab)
    }

    /// Top/bottom half of the content area; nil while the finger is
    /// still over the tab/address bars (dropping there cancels).
    private func zone(for location: CGPoint) -> BrowserStore.SplitDropPosition? {
        guard contentFrame.height > 0, location.y >= contentFrame.minY else {
            return nil
        }
        return location.y < contentFrame.midY ? .top : .bottom
    }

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
            // Auto-tap control bar: overlays the content (never resizes
            // the web view, so the marker fraction stays put) and is
            // always reachable while armed / running / placing — the
            // stop button is never buried in a menu.
            autoTapBarOverlay
            // Drag-split drop preview: both halves outlined, the half
            // under the finger highlighted with the dragged tab's name.
            if let dragged = draggedTab {
                dropPreview(dragged: dragged)
                floatingDragChip(dragged: dragged)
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
        .coordinateSpace(name: "browserRoot")
        .animation(.spring(response: 0.36, dampingFraction: 0.86),
                   value: store.autoTapPlacing)
        .animation(.spring(response: 0.36, dampingFraction: 0.86),
                   value: autoTapTargetPanes.map { $0.id })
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
        .onChange(of: showClassroom) { shown in
            // The ClassRoom overlay covers the stop button: never
            // keep tapping underneath it.
            if shown { store.stopAllAutoTap() }
        }
        .onChange(of: addressFocused) { focused in
            // The keyboard would cover the stop bar.
            if focused {
                store.cancelAutoTapPlacement()
                store.activeTab?.panes.forEach { $0.stopAutoTap() }
            }
        }
        .onAppear { syncAddress() }
    }

    /// Panes the auto-tap bars control: every pane with a target,
    /// in split order. When both halves have targets, both bars
    /// show (stacked) so either running tap can be stopped without
    /// first tapping into the other pane or opening the menu.
    private var autoTapTargetPanes: [WebPane] {
        tab.panes.filter { $0.autoTapPoint != nil && !$0.isStartPage }
    }

    @ViewBuilder
    private var autoTapBarOverlay: some View {
        if store.autoTapPlacing {
            VStack {
                Spacer()
                AutoTapPlacingBar(theme: theme, isSplit: tab.isSplit) {
                    store.cancelAutoTapPlacement()
                }
                .frame(maxWidth: 560)
                .padding(.leading, 12)
                .padding(.trailing, isPad && store.classroomButtonEnabled ? 86 : 12)
                .padding(.bottom, 62)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .allowsHitTesting(true)
        } else if !autoTapTargetPanes.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                ForEach(autoTapTargetPanes) { target in
                    AutoTapBarView(
                        pane: target,
                        theme: theme,
                        paneLabel: tab.isSplit
                            ? (tab.primary.id == target.id ? "上" : "下") : nil,
                        onPlace: { store.beginAutoTapPlacement() }
                    )
                    .frame(maxWidth: 560)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, isPad && store.classroomButtonEnabled ? 86 : 12)
            .padding(.bottom, 62)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func dropPreview(dragged: BrowserTab) -> some View {
        VStack(spacing: 0) {
            dropZoneView(position: .top, dragged: dragged)
            dropZoneView(position: .bottom, dragged: dragged)
        }
        .frame(width: contentFrame.width, height: contentFrame.height)
        .position(x: contentFrame.midX, y: contentFrame.midY)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func dropZoneView(position: BrowserStore.SplitDropPosition,
                              dragged: BrowserTab) -> some View {
        let isTarget = dropZone == position
        return ZStack {
            Rectangle()
                .fill(isTarget ? theme.accent.opacity(0.16) : Color.black.opacity(0.10))
            Rectangle()
                .strokeBorder(isTarget ? theme.accent : theme.muted.opacity(0.45),
                              style: StrokeStyle(lineWidth: isTarget ? 2 : 1,
                                                 dash: isTarget ? [] : [6, 5]))
                .padding(6)
            VStack(spacing: 5) {
                Image(systemName: position == .top
                      ? "rectangle.tophalf.inset.filled"
                      : "rectangle.bottomhalf.inset.filled")
                    .font(.system(size: 20, weight: .medium))
                Text(isTarget
                     ? "\(dragged.primary.isStartPage ? "新しいタブ" : dragged.primary.title) を\(position == .top ? "上" : "下")に入れる"
                     : (position == .top ? "上に入れる" : "下に入れる"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 24)
            }
            .foregroundColor(isTarget ? theme.accent : theme.muted)
            .scaleEffect(isTarget ? 1.04 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isTarget)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func floatingDragChip(dragged: BrowserTab) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.split.1x2")
                .font(.system(size: 11))
            Text(dragged.primary.isStartPage ? "新しいタブ" : dragged.primary.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: 150, alignment: .leading)
        }
        .foregroundColor(theme.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(theme.surfaceAlt)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(theme.accent.opacity(0.7), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
        .scaleEffect(1.05)
        .position(x: dragLocation.x, y: dragLocation.y - 34)
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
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
                        TabChipView(
                            tab: tab,
                            isActive: tab.id == store.activeTab?.id,
                            isDraggable: store.canDragSplit(tab),
                            isBeingDragged: dragTabID == tab.id,
                            onDragChanged: { location in
                                dragChanged(tab: tab, location: location)
                            },
                            onDragEnded: { location in
                                dragEnded(tab: tab, location: location)
                            },
                            onTap: { tabTapped(tab) }
                        )
                        .environmentObject(store)
                        .transition(.move(edge: .trailing)
                            .combined(with: .opacity)
                            .combined(with: .scale(scale: 0.85)))
                    }
                }
                .padding(.horizontal, 10)
                .animation(.spring(response: 0.38, dampingFraction: 0.86),
                           value: store.tabs.map { $0.id })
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
            .buttonStyle(PressableButtonStyle())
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
            .overlay(Capsule().stroke(
                addressFocused ? theme.accent.opacity(0.65) : theme.surfaceAlt,
                lineWidth: 1))
            .animation(.easeInOut(duration: 0.2), value: addressFocused)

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
                    .animation(.easeOut(duration: 0.25), value: pane.estimatedProgress)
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
            theme: theme,
            autoTapPlacing: store.autoTapPlacing
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear {
                        contentFrame = geometry.frame(in: .named("browserRoot"))
                    }
                    .onChange(of: geometry.frame(in: .named("browserRoot"))) { frame in
                        contentFrame = frame
                    }
            }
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
            // No toolbar split button: split is created by
            // long-press-dragging an inactive tab onto the top/bottom
            // half of the content, and closed from the divider's
            // centred button / menu / tab context menu / divider
            // double-tap (keeping the focused pane, other pane moves
            // next to this tab in the tab bar).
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
                .buttonStyle(PressableButtonStyle())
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
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
    }

    @ViewBuilder
    private func sheetView(_ kind: SheetKind) -> some View {
        switch kind {
        case .menu:
            MenuSheet(openSheet: { sheet = $0 },
                      onAutoTapPlace: { store.beginAutoTapPlacement() })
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

/// Subtle, uniform press feedback (small scale + dim, spring back).
/// Single accent colour, no gradients: the effect is in the motion,
/// not in decoration.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7),
                       value: configuration.isPressed)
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

// MARK: - Auto-tap (連打) control bar

/// Log-scale interval slider: 50ms...1000ms, with most of the travel
/// in the useful 50-250ms range. Shared by the control bar and menu.
struct AutoTapIntervalSlider: View {
    @EnvironmentObject var store: BrowserStore

    var body: some View {
        Slider(value: Binding(
            get: { log(store.autoTapIntervalMs / 50.0) / log(20.0) },
            set: { store.setAutoTapInterval(50.0 * pow(20.0, $0)) }
        ), in: 0...1)
        .tint(store.theme.accent)
        .accessibilityLabel("連打の間隔")
        .accessibilityValue("\(Int(store.autoTapIntervalMs))ミリ秒")
    }
}

/// Always-visible auto-tap controls while a target is set. Observes
/// its pane directly so start/stop state updates even when the pane
/// is the unfocused half of a split.
struct AutoTapBarView: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var pane: WebPane
    let theme: ThemePreset
    /// "上" / "下" in split view, nil otherwise.
    let paneLabel: String?
    var onPlace: () -> Void

    private var running: Bool { pane.autoTapPhase == .running }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if running {
                    pane.stopAutoTap()
                } else {
                    pane.startAutoTap()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: running ? "stop.fill" : "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text(running ? "停止" : "開始")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(theme.onAccent)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(theme.accent)
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(running ? "連打を停止" : "連打を開始")

            VStack(alignment: .leading, spacing: 2) {
                Text(statusText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                    .lineLimit(1)
                Text("\(Int(store.autoTapIntervalMs))ms")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundColor(theme.muted)
            }
            .frame(minWidth: 52, alignment: .leading)

            AutoTapIntervalSlider()

            Button {
                onPlace()
            } label: {
                Image(systemName: "scope")
                    .font(.system(size: 16))
                    .foregroundColor(theme.text)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("連打の位置を変更")

            Button {
                pane.disableAutoTap()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.muted)
                    .frame(width: 30, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("連打を解除")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(theme.surface.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(running ? theme.accent.opacity(0.65) : theme.surfaceAlt,
                        lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
        .animation(.easeInOut(duration: 0.2), value: running)
    }

    private var statusText: String {
        let base = running ? "連打中" : "待機中"
        if let paneLabel = paneLabel {
            return "\(base)（\(paneLabel)）"
        }
        return base
    }
}

/// Shown while choosing the auto-tap target; the tap itself is
/// captured by the pane container so it never reaches the page.
struct AutoTapPlacingBar: View {
    let theme: ThemePreset
    let isSplit: Bool
    var onCancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "scope")
                .font(.system(size: 18))
                .foregroundColor(theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("連打する場所をタップ")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.text)
                Text(isSplit
                     ? "上・下どちらの画面でも指定できます"
                     : "タップした場所にマーカーを置きます")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)
            }
            Spacer()
            Button {
                onCancel()
            } label: {
                Text("キャンセル")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.text)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(theme.surfaceAlt)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(theme.surface.opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(theme.accent.opacity(0.65), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
    }
}

// MARK: - Tab chip

struct TabChipView: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var tab: BrowserTab
    let isActive: Bool
    /// Inactive single-pane tabs can be long-press-dragged onto the
    /// content's top/bottom half to split. The active tab and split
    /// tabs keep the context menu instead (the two long-press
    /// interactions would fight each other).
    var isDraggable: Bool = false
    var isBeingDragged: Bool = false
    var onDragChanged: (CGPoint) -> Void = { _ in }
    var onDragEnded: (CGPoint) -> Void = { _ in }
    var onTap: () -> Void = {}

    var body: some View {
        chip
            .opacity(isBeingDragged ? 0.35 : 1)
            .scaleEffect(isBeingDragged ? 0.94 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.8),
                       value: isBeingDragged)
            .animation(.easeInOut(duration: 0.22), value: isActive)
            .onTapGesture { onTap() }
            .modifier(TabChipInteraction(
                isDraggable: isDraggable,
                isSplit: tab.isSplit,
                isActive: isActive,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded,
                onCloseSplit: { store.closeSplitKeepingFocused() },
                onSwapPanes: { store.swapPanes() },
                onCloseTab: { store.closeTab(tab) }
            ))
            .accessibilityLabel(isDraggable
                ? "タブ。長押しして上下にドラッグすると2分割"
                : "タブ")
    }

    private var chip: some View {
        HStack(spacing: 6) {
            if tab.isPrivate {
                Image(systemName: "eyeglasses")
                    .font(.system(size: 11))
            }
            if tab.isSplit {
                Image(systemName: "rectangle.split.1x2")
                    .font(.system(size: 11))
                    .foregroundColor(store.theme.accent)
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
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(isBeingDragged)
        }
        .font(.system(size: 13, weight: isActive ? .semibold : .regular))
        .foregroundColor(store.theme.text)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(isActive ? store.theme.surfaceAlt : store.theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(isActive ? store.theme.accent.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 11))
    }
}

/// Long-press-then-drag for split creation, or a context menu for
/// tabs that cannot be dragged. Split into a modifier because the
/// two interactions are mutually exclusive.
struct TabChipInteraction: ViewModifier {
    let isDraggable: Bool
    let isSplit: Bool
    let isActive: Bool
    var onDragChanged: (CGPoint) -> Void
    var onDragEnded: (CGPoint) -> Void
    var onCloseSplit: () -> Void
    var onSwapPanes: () -> Void
    var onCloseTab: () -> Void

    func body(content: Content) -> some View {
        if isDraggable {
            content.gesture(dragGesture)
        } else {
            content.contextMenu {
                if isActive && isSplit {
                    Button {
                        onSwapPanes()
                    } label: {
                        Label("上下を入れ替え", systemImage: "arrow.up.arrow.down")
                    }
                    Button {
                        onCloseSplit()
                    } label: {
                        Label("分割を解除（選択中の画面を残す）",
                              systemImage: "rectangle")
                    }
                }
                Button(role: .destructive) {
                    onCloseTab()
                } label: {
                    Label("タブを閉じる", systemImage: "xmark")
                }
            }
        }
    }

    private var dragGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0,
                                           coordinateSpace: .named("browserRoot")))
            .onChanged { value in
                if case .second(true, let drag) = value, let drag = drag {
                    onDragChanged(drag.location)
                }
            }
            .onEnded { value in
                if case .second(true, let drag) = value, let drag = drag {
                    onDragEnded(drag.location)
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
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(pane.shieldOn ? "広告ブロック有効" : "広告ブロック無効")
    }
}

// MARK: - UIKit pane container

struct BrowserContainerRepresentable: UIViewControllerRepresentable {
    let store: BrowserStore
    let tab: BrowserTab
    let focusedPaneID: UUID?
    let theme: ThemePreset
    let autoTapPlacing: Bool

    func makeUIViewController(context: Context) -> BrowserContainerViewController {
        BrowserContainerViewController()
    }

    func updateUIViewController(_ vc: BrowserContainerViewController, context: Context) {
        vc.configure(store: store, tab: tab, focusedPaneID: focusedPaneID,
                     theme: theme, autoTapPlacing: autoTapPlacing)
    }
}

/// Grip line behind the close button; the VoiceOver-adjustable
/// element for the split ratio (the button is its own element).
final class DividerHandleView: UIView {
    var onAdjust: ((Double) -> Void)?
    override func accessibilityIncrement() { onAdjust?(0.05) }
    override func accessibilityDecrement() { onAdjust?(-0.05) }
}

/// Thin (16pt) split divider bar carrying a centred close button.
/// The button's hit area extends 12pt above/below the bar so it is
/// tappable despite the thin bar; touches starting on the button
/// never start the divider pan (the container's gesture delegate
/// rejects them), which was the old bug where dragging swallowed
/// the button tap.
/// Close button whose touch-up-inside area matches its expanded
/// hit area. Plain UIButton judged "inside" by its 14pt-tall
/// bounds, so taps routed here by DividerView.hitTest still
/// counted as touchUpOutside and the button never fired.
final class SplitCloseButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -16).contains(point)
    }
}

final class DividerView: UIView {
    let splitCloseButton = SplitCloseButton(type: .system)

    /// The 16pt bar is too thin to grab reliably; accept touches
    /// in a 44pt-tall band centred on the bar (button area is
    /// routed to the button by hitTest below).
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -14).contains(point)
    }

    /// Button frame expanded to a ~40pt tall touch target, in
    /// divider coordinates.
    var splitCloseHitFrame: CGRect {
        splitCloseButton.frame.insetBy(dx: -8, dy: -16)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Points just outside the 16pt bar (over the panes) still
        // reach the button; everywhere else behaves normally so
        // pane touches and divider dragging are unaffected.
        if !isHidden, alpha > 0.05, !splitCloseButton.isHidden,
           bounds.width > 0, splitCloseButton.frame.width > 0,
           splitCloseHitFrame.contains(point) {
            return splitCloseButton
        }
        return super.hitTest(point, with: event)
    }
}

final class BrowserContainerViewController: UIViewController, UIGestureRecognizerDelegate {
    @MainActor
    private final class Host {
        let pane: WebPane
        let container = UIView()
        var startHosting: UIHostingController<AnyView>?
        let errorLabel = UILabel()
        /// Auto-tap target marker (non-interactive, drawn over the page).
        let markerView = AutoTapMarkerView()
        /// Full-pane capture layer shown only while choosing the
        /// auto-tap target, so the placement tap never reaches the page.
        let placementView = UIView()
        var cancellable: AnyCancellable?
        init(pane: WebPane) { self.pane = pane }
    }

    private var store: BrowserStore?
    private var browserTab: BrowserTab?
    private var focusedPaneID: UUID?
    private var theme: ThemePreset?
    private var autoTapPlacing = false
    private var hosts: [UUID: Host] = [:]
    private var ratio: Double = 0.45
    private var dragging = false

    // Thin divider bar (16pt) with a centred close button over a
    // wider grip line. Closing keeps the focused pane full-screen
    // and moves the other pane to the adjacent tab (animated, no
    // reload); double-tapping the bar and the menu do the same.
    private let divider = DividerView()
    private let handle = DividerHandleView()
    private let dividerHeight: CGFloat = 16

    // Split open/close/swap animation bookkeeping. The same
    // WKWebViews are re-framed with a spring; nothing is recreated
    // or reloaded, so playback continues through the animation.
    private var lastPaneOrder: [UUID] = []
    private var lastFrames: [UUID: CGRect] = [:]
    private var pendingAnimation = false
    private var animationFromFrames: [UUID: CGRect] = [:]
    private var enteringPaneIDs: Set<UUID> = []
    private var animatingLayout = false

    override func viewDidLoad() {
        super.viewDidLoad()
        divider.addSubview(handle)
        handle.layer.cornerRadius = 2
        handle.isUserInteractionEnabled = false
        handle.isAccessibilityElement = true
        handle.accessibilityLabel = "分割バー"
        handle.accessibilityHint = "ドラッグで比率調整、ダブルタップで分割解除"
        handle.accessibilityTraits = .adjustable
        handle.onAdjust = { [weak self] delta in self?.adjustRatio(by: delta) }
        // Centred close button. Its touches must not start the
        // divider pan (see gestureRecognizer(_:shouldReceive:)).
        let closeButton = divider.splitCloseButton
        var closeConfig = UIButton.Configuration.plain()
        closeConfig.title = "解除"
        closeConfig.image = UIImage(
            systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(
                pointSize: 9, weight: .semibold))
        closeConfig.imagePadding = 4
        closeConfig.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: 8, bottom: 0, trailing: 8)
        closeConfig.background.cornerRadius = 7
        closeConfig.titleTextAttributesTransformer =
            UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = .systemFont(ofSize: 10, weight: .semibold)
                return outgoing
            }
        closeButton.configuration = closeConfig
        closeButton.accessibilityLabel = "分割を解除（選択中の画面を残す）"
        closeButton.addTarget(self, action: #selector(closeSplitButtonTapped),
                              for: .touchUpInside)
        divider.addSubview(closeButton)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dividerPanned(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = false
        divider.addGestureRecognizer(pan)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(dividerDoubleTapped))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        divider.addGestureRecognizer(doubleTap)
        view.addSubview(divider)
    }

    private func adjustRatio(by delta: Double) {
        guard let tab = browserTab, tab.secondary != nil else { return }
        ratio = min(max(ratio + delta, 0.15), 0.85)
        tab.splitRatio = ratio
        view.setNeedsLayout()
        view.layoutIfNeeded()
        settlePaneGeometry(mode: .resizeOnly)
    }

    /// After a pane-size change settles (divider drag end, ratio
    /// adjust, rotation, split animation): hand each pane its final
    /// size (small-pane zoom/video fit) and reconcile layout.
    /// resizeOnly preserves pane-fullscreen; .full is only for
    /// leaving split view.
    private func settlePaneGeometry(mode: WebPane.LayoutNormalizeMode) {
        for host in hosts.values {
            host.pane.paneGeometryDidSettle(size: host.container.bounds.size)
            host.pane.normalizeLayout(mode: mode)
        }
    }

    func configure(store: BrowserStore, tab: BrowserTab, focusedPaneID: UUID?,
                   theme: ThemePreset, autoTapPlacing: Bool) {
        self.store = store
        self.browserTab = tab
        self.focusedPaneID = focusedPaneID
        self.theme = theme
        self.autoTapPlacing = autoTapPlacing
        if !dragging {
            ratio = min(max(tab.splitRatio, 0.15), 0.85)
        }
        // Detect a split open/close/swap on this same tab so the next
        // layout pass animates from the previous frames.
        let newOrder = tab.panes.map { $0.id }
        if !lastPaneOrder.isEmpty, newOrder != lastPaneOrder,
           view.window != nil, view.bounds.height > 0 {
            pendingAnimation = true
            animationFromFrames = lastFrames
            enteringPaneIDs = Set(newOrder).subtracting(lastPaneOrder)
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
            hosts[id] = nil
            host.container.isUserInteractionEnabled = false
            if pendingAnimation {
                // The departing pane now lives in the adjacent tab;
                // fade its old container out over the expanding pane.
                // Its WKWebView stays inside until that tab is shown
                // (then it is reparented), so nothing reloads.
                view.bringSubviewToFront(host.container)
                UIView.animate(withDuration: 0.28, delay: 0,
                               options: [.curveEaseOut, .allowUserInteraction],
                               animations: {
                    host.container.alpha = 0
                    host.container.transform = CGAffineTransform(scaleX: 0.985, y: 0.985)
                }, completion: { _ in
                    host.container.removeFromSuperview()
                    host.container.alpha = 1
                    host.container.transform = .identity
                })
            } else {
                host.container.removeFromSuperview()
            }
        }
        for pane in wanted where hosts[pane.id] == nil {
            hosts[pane.id] = makeHost(pane: pane, store: store)
        }
        if tab.secondary != nil {
            divider.isHidden = false
            divider.alpha = 1
            view.bringSubviewToFront(divider)
        } else {
            // Hide now, not in the animation completion: an
            // interrupted animation left the bar floating over
            // the unsplit page (build-20 screenshot).
            divider.isHidden = true
            divider.alpha = 1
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
        webView.transform = .identity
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

        host.placementView.isHidden = true
        host.placementView.layer.borderWidth = 1.5
        let placementTap = UITapGestureRecognizer(
            target: self, action: #selector(autoTapPlacementTapped(_:)))
        host.placementView.addGestureRecognizer(placementTap)
        host.container.addSubview(host.placementView)

        host.markerView.isHidden = true
        host.container.addSubview(host.markerView)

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
        // Auto-tap placement capture + target marker, above the page
        // (and the start page) but below the error banner.
        host.placementView.isHidden = !(autoTapPlacing && !pane.isStartPage)
        let showMarker = pane.autoTapPoint != nil && !pane.isStartPage
        host.markerView.isHidden = !showMarker
        host.markerView.setRunning(showMarker && pane.autoTapPhase == .running)
        if let theme = theme {
            let accent = UIColor(theme.accent)
            host.placementView.backgroundColor = accent.withAlphaComponent(0.07)
            host.placementView.layer.borderColor =
                accent.withAlphaComponent(0.45).cgColor
            host.markerView.accentColor = accent
        }
        host.container.bringSubviewToFront(host.placementView)
        host.container.bringSubviewToFront(host.markerView)
        layoutAutoTapMarker(host: host)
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
        handle.backgroundColor = dragging
            ? UIColor(theme.accent)
            : UIColor(theme.muted).withAlphaComponent(0.6)
        let closeButton = divider.splitCloseButton
        closeButton.tintColor = UIColor(theme.text)
        if var config = closeButton.configuration {
            config.baseForegroundColor = UIColor(theme.text)
            config.background.backgroundColor = UIColor(theme.surfaceAlt)
            closeButton.configuration = config
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let tab = browserTab else { return }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        // Target frames for the current layout.
        var targets: [UUID: CGRect] = [:]
        var dividerFrame = divider.frame
        if let secondary = tab.secondary {
            let available = max(bounds.height - dividerHeight, 100)
            let clamped = min(max(ratio, 0.15), 0.85)
            let topHeight = available * CGFloat(clamped)
            targets[tab.primary.id] = CGRect(
                x: 0, y: 0, width: bounds.width, height: topHeight)
            dividerFrame = CGRect(
                x: 0, y: topHeight, width: bounds.width, height: dividerHeight)
            targets[secondary.id] = CGRect(
                x: 0, y: topHeight + dividerHeight,
                width: bounds.width, height: available - topHeight)
            handle.accessibilityValue = "\(Int(clamped * 100))パーセント"
        } else {
            targets[tab.primary.id] = bounds
        }

        // Tell each pane its real size so a short pane fits its
        // video live while the divider moves (style-only, no
        // reload) and resize nudges are throttled during the drag.
        for (id, host) in hosts {
            if let target = targets[id] {
                host.pane.paneFrameDidChange(size: target.size,
                                             dividerDragging: dragging)
            }
        }

        if pendingAnimation, !animatingLayout {
            pendingAnimation = false
            animatingLayout = true
            let fromFrames = animationFromFrames
            let entering = enteringPaneIDs
            animationFromFrames = [:]
            enteringPaneIDs = []
            // Start from previous frames; entering panes slide/fade
            // in from their side, the staying pane springs to its
            // new half (or back to full screen on close).
            for (id, host) in hosts {
                guard let target = targets[id] else { continue }
                if let from = fromFrames[id] {
                    host.container.frame = from
                    host.container.alpha = 1
                    host.container.transform = .identity
                } else if entering.contains(id) {
                    host.container.frame = target
                    host.container.alpha = 0
                    let isTop = tab.primary.id == id
                    host.container.transform = CGAffineTransform(
                        translationX: 0, y: isTop ? -28 : 28)
                } else {
                    host.container.frame = target
                }
            }
            if tab.secondary != nil {
                divider.isHidden = false
                divider.alpha = 0
                divider.frame = dividerFrame
                view.bringSubviewToFront(divider)
            }
            let panesToNormalize = tab.panes
            // Leaving split: full reset (fake fullscreen exits).
            // Entering/swapping split: resizeOnly, so a video in
            // pane-fullscreen stays fullscreen in its new half.
            let normalizeMode: WebPane.LayoutNormalizeMode =
                tab.secondary == nil ? .full : .resizeOnly
            UIView.animate(withDuration: 0.42, delay: 0,
                           usingSpringWithDamping: 0.88,
                           initialSpringVelocity: 0.4,
                           options: [.curveEaseInOut, .allowUserInteraction,
                                     .beginFromCurrentState],
                           animations: {
                for (id, host) in self.hosts {
                    guard let target = targets[id] else { continue }
                    host.container.frame = target
                    host.container.alpha = 1
                    host.container.transform = .identity
                }
                if tab.secondary != nil {
                    self.divider.alpha = 1
                    self.divider.frame = dividerFrame
                } else {
                    self.divider.alpha = 0
                }
            }, completion: { [weak self] _ in
                guard let strongSelf = self else { return }
                strongSelf.animatingLayout = false
                if strongSelf.browserTab?.secondary == nil {
                    strongSelf.divider.isHidden = true
                    strongSelf.divider.alpha = 1
                }
                // Final geometry reconciliation once frames settle:
                // transforms/insets/zoom reset + JS resize, so the
                // page and its touch targets match the pane exactly.
                for pane in panesToNormalize {
                    if let host = strongSelf.hosts[pane.id] {
                        pane.paneGeometryDidSettle(
                            size: host.container.bounds.size)
                    }
                    pane.normalizeLayout(mode: normalizeMode)
                }
                strongSelf.view.setNeedsLayout()
            })
        } else if !animatingLayout {
            for (id, host) in hosts {
                guard let target = targets[id] else { continue }
                host.container.transform = .identity
                host.container.alpha = 1
                host.container.frame = target
            }
            if tab.secondary != nil {
                divider.frame = dividerFrame
            }
        }

        lastPaneOrder = tab.panes.map { $0.id }
        lastFrames = targets

        // Divider internals: grip line wider than the centred close
        // button so its ends show on both sides; wider + accent
        // while dragging for a clear grip affordance.
        let dh = divider.bounds.height > 0 ? divider.bounds.height : dividerHeight
        let handleWidth: CGFloat = dragging ? 144 : 128
        handle.frame = CGRect(
            x: (divider.bounds.width - handleWidth) / 2,
            y: (dh - 4) / 2, width: handleWidth, height: 4)
        handle.layer.cornerRadius = 2
        // Close button at the right end so the centred grip is
        // free to drag (build-20 centred button blocked ratio
        // dragging and its dead zone swallowed the grip).
        let closeButtonWidth: CGFloat = 76
        let closeButtonHeight: CGFloat = 24
        divider.splitCloseButton.frame = CGRect(
            x: divider.bounds.width - closeButtonWidth - 10,
            y: (dh - closeButtonHeight) / 2,
            width: closeButtonWidth, height: closeButtonHeight)

        // Pin each WKWebView exactly to its container with identity
        // transform and zero bounds origin. Relying on autoresizing
        // alone let frame/bounds drift accumulate across split
        // transitions, which showed up as shifted layout and touch
        // positions. Skipped mid-animation, where autoresizing
        // follows the animated container frame.
        if !animatingLayout {
            for host in hosts.values {
                let webView = host.pane.webView
                if webView.superview === host.container {
                    webView.transform = .identity
                    if webView.frame != host.container.bounds {
                        webView.frame = host.container.bounds
                    }
                    if webView.bounds.origin != .zero {
                        webView.bounds.origin = .zero
                    }
                }
                if let startView = host.startHosting?.view,
                   startView.frame != host.container.bounds {
                    startView.frame = host.container.bounds
                }
            }
        }

        // Error labels pinned to pane bottom
        for host in hosts.values {
            let w = max(host.container.bounds.width - 24, 0)
            let size = host.errorLabel.sizeThatFits(CGSize(width: w, height: 80))
            host.errorLabel.frame = CGRect(
                x: 12,
                y: host.container.bounds.height - size.height - 16,
                width: w, height: size.height + 8
            )
            host.errorLabel.layer.cornerRadius = 10
            host.errorLabel.clipsToBounds = true
        }

        // Auto-tap layers track the pane frame exactly, including
        // mid divider-drag and split animations, because the target
        // is a fraction of the pane bounds.
        for host in hosts.values {
            host.placementView.frame = host.container.bounds
            layoutAutoTapMarker(host: host)
        }
    }

    private func layoutAutoTapMarker(host: Host) {
        guard let point = host.pane.autoTapPoint else { return }
        let bounds = host.container.bounds
        let size: CGFloat = 46
        host.markerView.frame = CGRect(
            x: point.x * bounds.width - size / 2,
            y: point.y * bounds.height - size / 2,
            width: size, height: size
        )
    }

    override func viewWillTransition(to size: CGSize,
                                     with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            // Rotation / window resize: reconcile geometry + page
            // layout for the new size. resizeOnly so a video in
            // pane-fullscreen refits instead of exiting fullscreen.
            guard let strongSelf = self else { return }
            strongSelf.view.setNeedsLayout()
            strongSelf.view.layoutIfNeeded()
            strongSelf.settlePaneGeometry(mode: .resizeOnly)
        }
    }

    @objc private func dividerPanned(_ gesture: UIPanGestureRecognizer) {
        guard let tab = browserTab, tab.secondary != nil else { return }
        let available = max(view.bounds.height - dividerHeight, 100)
        switch gesture.state {
        case .began:
            dragging = true
            applyTheme()
            UIView.animate(withDuration: 0.18) {
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
            }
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
            applyTheme()
            UIView.animate(withDuration: 0.18) {
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
            }
            // Let pages recompute layout for the final pane sizes.
            // resizeOnly: a full normalize here exited pane-
            // fullscreen (layoutReset) and clipped the video.
            settlePaneGeometry(mode: .resizeOnly)
        default:
            break
        }
    }

    @objc private func dividerDoubleTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        store?.closeSplitKeepingFocused()
    }

    /// Centred divider button: same close as menu/double-tap —
    /// focused pane goes full-screen, the other pane moves to the
    /// adjacent tab, animated with no reload.
    @objc private func closeSplitButtonTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        store?.closeSplitKeepingFocused()
    }

    /// Touches starting on the close button (including its expanded
    /// hit area over the panes) must never start the divider pan or
    /// double-tap: that competition is what swallowed the button
    /// tap in the previous version. Dragging works from everywhere
    /// else on the bar.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer.view === divider else { return true }
        let location = touch.location(in: divider)
        return !divider.splitCloseHitFrame.contains(location)
    }

    @objc private func paneTapped(_ gesture: UITapGestureRecognizer) {
        guard let container = gesture.view,
              let id = hosts.first(where: { $0.value.container === container })?.key,
              browserTab?.panes.contains(where: { $0.id == id }) == true else { return }
        if store?.focusedPaneID != id {
            store?.focusedPaneID = id
        }
    }

    @objc private func autoTapPlacementTapped(_ gesture: UITapGestureRecognizer) {
        guard let placementView = gesture.view,
              let host = hosts.values.first(where: { $0.placementView === placementView })
        else { return }
        let bounds = host.container.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let location = gesture.location(in: host.container)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        store?.completeAutoTapPlacement(
            pane: host.pane,
            normalized: CGPoint(x: location.x / bounds.width,
                                y: location.y / bounds.height)
        )
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Auto-tap target marker: a thin accent ring with cross ticks and a
/// centre dot, drawn in the theme accent only. While tapping, a soft
/// ring pulses outward. Never intercepts touches.
final class AutoTapMarkerView: UIView {
    var accentColor: UIColor = .systemGreen {
        didSet {
            guard accentColor != oldValue else { return }
            pulseLayer.strokeColor = accentColor.cgColor
            setNeedsDisplay()
        }
    }
    private let pulseLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        pulseLayer.fillColor = UIColor.clear.cgColor
        pulseLayer.strokeColor = accentColor.cgColor
        pulseLayer.lineWidth = 2
        pulseLayer.opacity = 0
        layer.addSublayer(pulseLayer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pulseLayer.frame = bounds
        pulseLayer.path = UIBezierPath(
            ovalIn: bounds.insetBy(dx: 7, dy: 7)).cgPath
    }

    override func draw(_ rect: CGRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let ringRect = CGRect(x: center.x - 14, y: center.y - 14,
                              width: 28, height: 28)
        accentColor.withAlphaComponent(0.14).setFill()
        UIBezierPath(ovalIn: ringRect).fill()
        accentColor.setStroke()
        let ring = UIBezierPath(ovalIn: ringRect)
        ring.lineWidth = 2
        ring.stroke()
        let ticks = UIBezierPath()
        ticks.lineWidth = 2
        ticks.lineCapStyle = .round
        ticks.move(to: CGPoint(x: center.x, y: center.y - 20))
        ticks.addLine(to: CGPoint(x: center.x, y: center.y - 16))
        ticks.move(to: CGPoint(x: center.x, y: center.y + 16))
        ticks.addLine(to: CGPoint(x: center.x, y: center.y + 20))
        ticks.move(to: CGPoint(x: center.x - 20, y: center.y))
        ticks.addLine(to: CGPoint(x: center.x - 16, y: center.y))
        ticks.move(to: CGPoint(x: center.x + 16, y: center.y))
        ticks.addLine(to: CGPoint(x: center.x + 20, y: center.y))
        ticks.stroke()
        accentColor.setFill()
        UIBezierPath(ovalIn: CGRect(x: center.x - 3, y: center.y - 3,
                                    width: 6, height: 6)).fill()
    }

    func setRunning(_ running: Bool) {
        if running {
            guard pulseLayer.animation(forKey: "pulse") == nil else { return }
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.62
            scale.toValue = 1.12
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.85
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = 0.95
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            pulseLayer.add(group, forKey: "pulse")
        } else {
            pulseLayer.removeAnimation(forKey: "pulse")
        }
    }
}

// MARK: - Start page

struct StartPageView: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var pane: WebPane

    private let favorites: [(String, String, String)] = [
        ("YouTube", "https://www.youtube.com", "play.rectangle"),
        ("Google", "https://www.google.com", "magnifyingglass"),
        // /explore is readable logged-out (behind the hidden login
        // modal); x.com root redirects straight to the login flow.
        ("X", "https://x.com/explore", "at"),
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
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16)
                                        .stroke(store.theme.surfaceAlt, lineWidth: 1)
                                )
                            }
                            .buttonStyle(PressableButtonStyle())
                        }
                    }
                }

                Text("2分割: 開いていないタブを長押しして画面の上半分／下半分へドラッグ。解除は中央バーの「解除」ボタン")
                    .font(.system(size: 12))
                    .foregroundColor(store.theme.muted)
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
