import SwiftUI
import UIKit
import WebKit

// MARK: - Menu

struct MenuSheet: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) var dismiss
    var openSheet: (SheetKind) -> Void
    var onAutoTapPlace: () -> Void = {}

    var body: some View {
        NavigationStack {
            List {
                if let pane = store.focusedPane {
                    Section("表示") {
                        ZoomControls(pane: pane)
                        Toggle("PC版サイトを表示", isOn: Binding(
                            get: { pane.desktopSite },
                            set: { pane.desktopSite = $0; pane.applyDesktopSite() }
                        ))
                    }
                    Section("動画の再生速度") {
                        PlaybackRateControls(pane: pane)
                    }
                    Section("連打（オートタップ）") {
                        AutoTapControls(pane: pane, onPlace: {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                onAutoTapPlace()
                            }
                        })
                    }
                    Section("このページ") {
                        Button {
                            pane.startPictureInPicture()
                            dismiss()
                        } label: {
                            Label("ピクチャインピクチャー", systemImage: "pip.enter")
                        }
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                openSheet(.translate)
                            }
                        } label: {
                            Label("翻訳（DeepL）", systemImage: "character.book.closed")
                        }
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                openSheet(.find)
                            }
                        } label: {
                            Label("ページ内検索", systemImage: "doc.text.magnifyingglass")
                        }
                        Button {
                            store.toggleBookmark(for: pane)
                            dismiss()
                        } label: {
                            Label(store.isBookmarked(pane) ? "ブックマークを外す" : "ブックマークに追加",
                                  systemImage: "star")
                        }
                    }
                }
                Section("タブ") {
                    Button {
                        store.newTab()
                        dismiss()
                    } label: {
                        Label("新しいタブ", systemImage: "plus.square")
                    }
                    Button {
                        store.newTab(isPrivate: true)
                        dismiss()
                    } label: {
                        Label("プライベートタブ", systemImage: "eyeglasses")
                    }
                    if store.activeTab?.isSplit ?? false {
                        Button {
                            store.swapPanes()
                            dismiss()
                        } label: {
                            Label("上下を入れ替え", systemImage: "arrow.up.arrow.down")
                        }
                        Button {
                            store.closeSplitKeepingFocused()
                            dismiss()
                        } label: {
                            Label("分割を解除（選択中の画面を残す）",
                                  systemImage: "rectangle")
                        }
                    } else {
                        Text("2分割するには、開いていないタブを長押しして、画面の上半分／下半分へドラッグしてください。")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }
                Section("ライブラリ") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            openSheet(.bookmarks)
                        }
                    } label: {
                        Label("ブックマーク", systemImage: "star")
                    }
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            openSheet(.history)
                        }
                    } label: {
                        Label("履歴", systemImage: "clock.arrow.circlepath")
                    }
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            openSheet(.settings)
                        }
                    } label: {
                        Label("設定", systemImage: "gearshape")
                    }
                }
            }
            .navigationTitle("メニュー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ZoomControls: View {
    @EnvironmentObject var store: BrowserStore
    @ObservedObject var pane: WebPane

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("表示倍率")
                Spacer()
                Text("\(Int(pane.zoom * 100))%")
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            HStack(spacing: 12) {
                Button {
                    setZoom(pane.zoom - 0.1)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                Slider(value: Binding(
                    get: { pane.zoom },
                    set: { setZoom($0) }
                ), in: 0.5...2.0, step: 0.05)
                Button {
                    setZoom(pane.zoom + 0.1)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
            }
            HStack {
                Text("文字サイズ")
                Spacer()
                Text("\(pane.textScale)%")
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            Slider(value: Binding(
                get: { Double(pane.textScale) },
                set: {
                    pane.textScale = Int($0)
                    pane.applyTextScale()
                }
            ), in: 80...160, step: 5)
            Button("倍率をリセット") {
                setZoom(1.0)
                pane.textScale = 100
                pane.applyTextScale()
            }
            .font(.system(size: 14))
        }
        .padding(.vertical, 4)
    }

    private func setZoom(_ value: Double) {
        pane.zoom = min(max(value, 0.5), 2.0)
        pane.applyZoom()
        store.rememberZoom(pane.zoom, for: pane.host)
    }
}


/// Playback speed up to 5x (YouTube's own menu stops at 2x).
struct PlaybackRateControls: View {
    @ObservedObject var pane: WebPane
    private let rates: [Double] = [1, 1.25, 1.5, 2, 3, 4, 5]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(rates, id: \.self) { rate in
                Button {
                    pane.setPlaybackRate(rate)
                } label: {
                    Text(rateLabel(rate))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(pane.playbackRate == rate
                                    ? Color.accentColor.opacity(0.25)
                                    : Color.secondary.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    private func rateLabel(_ rate: Double) -> String {
        rate == rate.rounded() ? "\(Int(rate))x" : "\(rate)x"
    }
}

/// Auto-tap controls for the focused pane. The everyday start/stop
/// lives in the always-visible control bar over the page; this is
/// where the target, interval and event mode are set up.
struct AutoTapControls: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) var dismiss
    @ObservedObject var pane: WebPane
    var onPlace: () -> Void

    private let presets: [Double] = [50, 100, 200, 500]

    private var anyAutoTapRunning: Bool {
        store.activeTab?.panes.contains(where: { $0.autoTapPhase == .running }) ?? false
    }

    var body: some View {
        if anyAutoTapRunning {
            // Reachable even when the running pane is the unfocused
            // half of a split (the controls below are per focused pane).
            Button {
                store.activeTab?.panes.forEach { $0.stopAutoTap() }
            } label: {
                Label("すべての連打を停止", systemImage: "stop.fill")
            }
        }
        if pane.isStartPage {
            Text("ページを開いてから、連打する場所を指定できます。")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("状態")
                    Spacer()
                    Text(statusText)
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("間隔")
                    Spacer()
                    Text("\(Int(store.autoTapIntervalMs))ms（約\(perSecond)回/秒）")
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
                AutoTapIntervalSlider()
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { preset in
                        Button {
                            store.setAutoTapInterval(preset)
                        } label: {
                            Text("\(Int(preset))ms")
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(store.autoTapIntervalMs == preset
                                            ? store.theme.accent.opacity(0.25)
                                            : Color.secondary.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Picker("方式", selection: Binding(
                    get: { store.autoTapMode },
                    set: { store.setAutoTapMode($0) }
                )) {
                    ForEach(AutoTapMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(modeDescription)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 4)

            Button {
                onPlace()
            } label: {
                Label(pane.autoTapPoint == nil ? "連打する場所を指定" : "連打する場所を変更",
                      systemImage: "scope")
            }
            if pane.autoTapPoint != nil {
                if pane.autoTapPhase == .running {
                    Button {
                        pane.stopAutoTap()
                    } label: {
                        Label("連打を停止", systemImage: "stop.fill")
                    }
                } else {
                    Button {
                        store.cancelAutoTapPlacement()
                        pane.startAutoTap()
                        dismiss()
                    } label: {
                        Label("連打を開始", systemImage: "play.fill")
                    }
                }
                Button(role: .destructive) {
                    pane.disableAutoTap()
                } label: {
                    Label("連打を解除", systemImage: "xmark")
                }
            }
            Text("開始後は画面下のバーからいつでも停止できます。タブの切り替え・ページ移動・アプリを離れると自動で停止します。2分割中は上・下それぞれに場所を指定できます（先にその画面をタップして選択してください）。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
    }

    private var statusText: String {
        switch pane.autoTapPhase {
        case .off: return "未設定"
        case .armed: return "待機中（場所指定済み）"
        case .running: return "連打中"
        }
    }

    private var perSecond: String {
        let rate = 1000 / store.autoTapIntervalMs
        return rate == rate.rounded() ? "\(Int(rate))" : String(format: "%.1f", rate)
    }

    private var modeDescription: String {
        switch store.autoTapMode {
        case .standard:
            return "標準: 実タップと同じ順序でタッチとクリックを送ります。ほとんどのWebゲームはこれで反応します。"
        case .click:
            return "クリック: マウスのクリックだけを送ります。Cookie Clickerなど、標準で反応しない・二重に数える場合に。"
        case .touch:
            return "タッチ: タッチだけを送ります。タッチ操作専用のゲームで二重に数える場合に。"
        }
    }
}

// MARK: - Settings

struct SettingsSheet: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) var dismiss
    @State private var deepLKey: String = ""
    @State private var keySaved = false
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section("テーマ") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                              spacing: 10) {
                        ForEach(Themes.all) { preset in
                            Button {
                                store.themeID = preset.id
                            } label: {
                                VStack(spacing: 7) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(preset.background)
                                            .frame(height: 52)
                                        Circle()
                                            .fill(preset.accent)
                                            .frame(width: 20, height: 20)
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(store.themeID == preset.id
                                                    ? preset.accent : Color.gray.opacity(0.3),
                                                    lineWidth: store.themeID == preset.id ? 2 : 1)
                                    )
                                    Text(preset.name)
                                        .font(.system(size: 11))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("検索エンジン") {
                    Picker("検索エンジン", selection: $store.searchEngineRaw) {
                        ForEach(SearchEngine.allCases) { engine in
                            Text(engine.rawValue).tag(engine.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if UIDevice.current.userInterfaceIdiom == .pad {
                    Section("ClassRoom画面（iPad）") {
                        Toggle("端のボタンを表示", isOn: $store.classroomButtonEnabled)
                        Text("ブラウザの端に出るボタンから全画面のClassRoom画面を開けます。")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }

                Section("広告ブロック") {
                    Toggle("デフォルトで有効", isOn: $store.globalShield)
                    Text("サイトごとに盾ボタンで切り替えられます。ブロック数の表示は、アプリ側で検知できた分の概算です。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Section("DeepL翻訳") {
                    SecureField("DeepL APIキー", text: $deepLKey)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    HStack {
                        Button("キーを保存") {
                            let trimmed = deepLKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            if trimmed.isEmpty {
                                KeychainStore.delete(key: "deepl_api_key")
                            } else {
                                KeychainStore.save(key: "deepl_api_key", value: trimmed)
                            }
                            keySaved = true
                        }
                        if keySaved {
                            Text("保存しました")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                    }
                    Text("キーは端末のKeychainにのみ保存され、アプリには埋め込まれていません。DeepLの無料枠は合計100万文字までで、使い切っても自動課金はされません。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Section("データ") {
                    Button("履歴を消去", role: .destructive) {
                        store.clearHistory()
                    }
                    Button("Webサイトデータを消去", role: .destructive) {
                        showClearConfirm = true
                    }
                }

                Section {
                    Text("Noiseless 0.1.0（試作）\n解析SDKなし・外部送信なし。履歴とブックマークは端末内にのみ保存されます。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .onAppear {
                deepLKey = DeepLClient.shared.apiKey ?? ""
            }
            .confirmationDialog("Cookieやキャッシュを含むWebサイトデータを消去しますか？",
                                isPresented: $showClearConfirm,
                                titleVisibility: .visible) {
                Button("消去", role: .destructive) {
                    store.clearWebsiteData()
                }
                Button("キャンセル", role: .cancel) {}
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - History / Bookmarks

struct HistorySheet: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.history.isEmpty {
                    Text("履歴はまだありません")
                        .foregroundColor(.secondary)
                }
                ForEach(store.history) { entry in
                    Button {
                        if let url = URL(string: entry.url), let pane = store.focusedPane {
                            pane.load(url)
                        }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title)
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(entry.url)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .navigationTitle("履歴")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("消去") { store.clearHistory() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct BookmarksSheet: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.bookmarks.isEmpty {
                    Text("ブックマークはまだありません")
                        .foregroundColor(.secondary)
                }
                ForEach(store.bookmarks) { bookmark in
                    Button {
                        if let url = URL(string: bookmark.url), let pane = store.focusedPane {
                            pane.load(url)
                        }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bookmark.title)
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(bookmark.url)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .onDelete { offsets in
                    store.bookmarks.remove(atOffsets: offsets)
                }
            }
            .navigationTitle("ブックマーク")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    EditButton()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Translate

struct TranslateSheet: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) var dismiss
    @State private var targetLang = "JA"
    @State private var status: String?
    @State private var selectionResult: String?
    @State private var isWorking = false
    @State private var showPrivateConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section("翻訳先") {
                    Picker("翻訳先", selection: $targetLang) {
                        Text("日本語").tag("JA")
                        Text("English").tag("EN-US")
                    }
                    .pickerStyle(.segmented)
                }

                if DeepLClient.shared.apiKey == nil {
                    Section {
                        Text("DeepL APIキーが未設定です。設定画面で自分のキーを入力すると、ページ全体翻訳と選択テキスト翻訳が使えます。")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }

                Section("ページ") {
                    if let pane = store.focusedPane {
                        if pane.isTranslated {
                            Button("原文に戻す") {
                                restore(pane: pane)
                            }
                        } else {
                            Button("ページ全体を翻訳") {
                                if pane.isPrivate {
                                    showPrivateConfirm = true
                                } else {
                                    translatePage(pane: pane)
                                }
                            }
                            .disabled(isWorking)
                        }
                        Button("選択中のテキストを翻訳") {
                            if pane.isPrivate {
                                showPrivateConfirm = true
                            } else {
                                translateSelection(pane: pane)
                            }
                        }
                        .disabled(isWorking)
                    }
                    if isWorking {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("翻訳中…")
                                .foregroundColor(.secondary)
                        }
                    }
                    if let status = status {
                        Text(status)
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                    if let selectionResult = selectionResult {
                        Text(selectionResult)
                            .font(.system(size: 15))
                            .textSelection(.enabled)
                    }
                }

                Section {
                    Text("翻訳する文章はDeepLのサーバーに送信されます。パスワード欄などの入力内容は送信されません。翻訳結果はキャッシュされ、同じ文章の再翻訳では文字数を消費しません。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("翻訳")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .confirmationDialog("プライベートタブの内容をDeepLに送信しますか？",
                                isPresented: $showPrivateConfirm,
                                titleVisibility: .visible) {
                Button("送信して翻訳") {
                    if let pane = store.focusedPane {
                        translatePage(pane: pane)
                    }
                }
                Button("キャンセル", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func translatePage(pane: WebPane) {
        isWorking = true
        status = nil
        pane.webView.evaluateJavaScript(
            Scripts.extractTextNodes, in: nil, in: .defaultClient
        ) { result in
            switch result {
            case .failure(let error):
                DispatchQueue.main.async {
                    isWorking = false
                    status = "ページの文章を取得できませんでした: \(error.localizedDescription)"
                }
            case .success(let value):
                guard let json = value as? String,
                      let data = json.data(using: .utf8),
                      let texts = try? JSONDecoder().decode([String].self, from: data),
                      !texts.isEmpty else {
                    DispatchQueue.main.async {
                        isWorking = false
                        status = "翻訳できる文章が見つかりませんでした。"
                    }
                    return
                }
                let totalChars = texts.reduce(0) { $0 + $1.count }
                Task {
                    do {
                        let translated = try await DeepLClient.shared.translate(
                            texts: texts, targetLang: targetLang
                        )
                        await MainActor.run {
                            pane.webView.evaluateJavaScript(
                                Scripts.applyTranslations(translated),
                                in: nil, in: .defaultClient, completionHandler: nil
                            )
                            pane.isTranslated = true
                            isWorking = false
                            status = "\(texts.count)箇所・約\(totalChars)文字を翻訳しました。"
                        }
                    } catch {
                        await MainActor.run {
                            isWorking = false
                            status = error.localizedDescription
                        }
                    }
                }
            }
        }
    }

    private func translateSelection(pane: WebPane) {
        isWorking = true
        status = nil
        pane.webView.evaluateJavaScript(
            Scripts.selectionText, in: nil, in: .defaultClient
        ) { result in
            let selected = (try? result.get()) as? String ?? ""
            guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                DispatchQueue.main.async {
                    isWorking = false
                    status = "テキストが選択されていません。ページで文章を長押しして選択してから、もう一度開いてください。"
                }
                return
            }
            Task {
                do {
                    let translated = try await DeepLClient.shared.translate(
                        texts: [selected], targetLang: targetLang
                    )
                    await MainActor.run {
                        selectionResult = translated.first
                        isWorking = false
                    }
                } catch {
                    await MainActor.run {
                        isWorking = false
                        status = error.localizedDescription
                    }
                }
            }
        }
    }

    private func restore(pane: WebPane) {
        pane.webView.evaluateJavaScript(
            Scripts.restoreOriginalText, in: nil, in: .defaultClient, completionHandler: nil
        )
        pane.isTranslated = false
        status = "原文に戻しました。"
    }
}

// MARK: - Find in page

struct FindSheet: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("検索語", text: $query)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .onSubmit { find() }
                Button("次を検索") { find() }
                if let status = status {
                    Text(status)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("ページ内検索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func find() {
        guard let pane = store.focusedPane, !query.isEmpty else { return }
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let js = "window.find('\(escaped)', false, false, true, false, false, false)"
        pane.webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
            DispatchQueue.main.async {
                let found = (try? result.get()) as? Bool ?? false
                status = found ? "見つかりました。もう一度押すと次へ進みます。" : "見つかりませんでした。"
            }
        }
    }
}
