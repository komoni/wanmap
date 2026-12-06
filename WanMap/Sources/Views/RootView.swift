import SwiftUI
import UIKit
#if DEBUG
import CoreLocation
import SwiftLocation
#endif

/// ルート：カレンダーがメイン画面（最初に開く画面）、地図はタブ（決定済み仕様）
struct RootView: View {
    @State private var facilityStore = FacilityStore()
    @State private var userPlaceStore = UserPlaceStore()
    @State private var planStore: PlanStore
    @State private var friendStore = FriendStore()
    @State private var breedStore = BreedStore()
    @State private var markerSettings: MarkerSettings
    @State private var themeStore: ThemeStore
    @State private var appearanceStore: AppearanceStore
    @State private var feedbackSettings: FeedbackSettings
    @State private var feedbackService: FeedbackService
    /// サーバーアカウント（フェーズ2）。起動だけでは通信しない
    @State private var authService = AuthService()
    /// サーバー友達機能（単位2-4）。サインイン＋プロフィール確定で動き出す
    @State private var friendService = FriendService()
    @State private var syncService = SyncService()
    /// 犬の写真（写真チップ、2026-12-01）。自分の写真の端末保存と
    /// 友達の写真キャッシュを持つ
    @State private var dogPhotoStore = DogPhotoStore()
    @State private var location: LocationService

    #if DEBUG
    /// UIフローテスト専用（起動引数 -UITestingFlowData の時だけ使う）：
    /// モック位置マネージャ。実GPSの無いシミュレータでも「今ここ」の
    /// 操作フローを検証できるよう、.task 側で現在地を1回流し込むために保持する。
    /// 画面撮影（-UITestingSeedData のみ）では nil のままで、従来どおり実GPS経路になる。
    private let uiFlowLocationManager: MockLocationManager?
    #endif

    init() {
        // タブバーの非選択色は SwiftUI の tint では指定できないため、
        // UITabBar の unselectedItemTintColor（UIKit側の指定手段）で
        // #8A8788 に固定する（round2 P1-8残件の代替手段。選択色は
        // 従来どおり強調色トークンの tint が担う）
        UITabBar.appearance().unselectedItemTintColor =
            UIColor(red: 0x8A / 255.0, green: 0x87 / 255.0, blue: 0x88 / 255.0, alpha: 1)
        // UIテスト専用の起動経路（DEBUGのみ。通常起動の実データには一切混ぜない）：
        // - -UITestingSeedData：仮想ユーザーのシード予定で起動し、撮影対象の画面に
        //   予定が見える状態にする（画面撮影用。位置は実GPS経路のまま）。
        // - -UITestingFlowData：シード予定に加えてモック現在地も使う（フロー検証用）。
        // - -UITestingPersistentPlans：隔離した永続保存先で起動する（愛ハス定例デモ用。
        //   シードと違い実ファイルへ読み書きするので、終了→再起動でも同じ予定が
        //   残ることを証明できる。-UITestingPersistentPlansReset を併せると空から始める）。
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(UITestingPersistentStore.launchArgument) {
            if arguments.contains(UITestingPersistentStore.resetArgument) {
                UITestingPersistentStore.reset()
            }
            _planStore = State(initialValue: PlanStore(
                fileURL: UITestingPersistentStore.prepareFileURL()))
        } else if arguments.contains("-UITestingSeedData") || arguments.contains("-UITestingFlowData") {
            _planStore = State(initialValue: PlanStore(samplePlans: SeedData.samplePlans()))
        } else {
            _planStore = State(initialValue: PlanStore())
        }
        if arguments.contains("-UITestingFlowData") {
            let manager = MockLocationManager()
            uiFlowLocationManager = manager
            _location = State(initialValue: LocationService(location: Location(locationManager: manager)))
        } else {
            uiFlowLocationManager = nil
            _location = State(initialValue: LocationService())
        }
        #else
        _planStore = State(initialValue: PlanStore())
        _location = State(initialValue: LocationService())
        #endif

        // デザイン・気持ちよさ第一弾のストア群。
        // 配色・ヘッダー案は、スクリーンショット撮影時だけ起動引数で強制できる
        // （DEBUGのみ。通常起動では保存された設定がそのまま効く）。
        #if DEBUG
        _appearanceStore = State(initialValue: AppearanceStore(
            launchArguments: ProcessInfo.processInfo.arguments))
        #else
        _appearanceStore = State(initialValue: AppearanceStore())
        #endif
        let feedbackSettings = FeedbackSettings()
        _feedbackSettings = State(initialValue: feedbackSettings)
        _feedbackService = State(initialValue: FeedbackService(settings: feedbackSettings))
        // チップの種類は画面撮影時だけ起動引数で強制できる（DEBUGのみ）
        #if DEBUG
        _markerSettings = State(initialValue: MarkerSettings(
            launchArguments: ProcessInfo.processInfo.arguments))
        #else
        _markerSettings = State(initialValue: MarkerSettings())
        #endif
        // テーマ（雰囲気プリセット）も画面撮影時だけ起動引数で強制できる（DEBUGのみ）
        #if DEBUG
        _themeStore = State(initialValue: ThemeStore(
            launchArguments: ProcessInfo.processInfo.arguments))
        #else
        _themeStore = State(initialValue: ThemeStore())
        #endif
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 選択中のタブ（横スワイプでの切り替えにも使う。実機フィードバック④）
    @State private var selectedTab: AppTab = .calendar
    /// カーテン方式タブ切り替え（第3ラウンド項目4の試作、2026-11-18）のドラッグ量。
    /// TabView の外側（RootView）で保持し、各タブの中身には一切包みを足さない。
    /// タブの中身を ZStack 等で包む形は、カレンダーの月スクロールの着地が
    /// 1か月ズレる回帰を CI で 3/3 再現したため採らない（run 44254780991／
    /// 44262846155。包みを外す切り分けで確定したら DEV_LESSONS へ記録する）
    @State private var curtainOffset: CGFloat = 0
    @State private var curtainLock: CurtainDragLock = .undecided
    /// 地図タブでカーテンを掴める端ゾーンの幅（pt）。44から60へ広げた
    /// （実機フィードバック第3ラウンド項目5、2026-11-19。本人の端末は
    /// 画面の縁が丸く端そのものが触りにくいため、開始位置を内寄せにした）
    private static let curtainEdgeWidth: CGFloat = TabSwipe.edgeWidth

    private enum CurtainDragLock {
        case undecided, horizontal, vertical, outside
    }

    /// 共有シートから保留された取り込み（フェーズJ）。開いたら中身は破棄済み
    @State private var sharedImport: SharedImportRequest?

    private struct SharedImportRequest: Identifiable {
        let id = UUID()
        let text: String
    }

    var body: some View {
        ZStack {
            if effectiveCurtainOffset != 0 {
                curtainBackdrop(offset: effectiveCurtainOffset)
            }
            TabView(selection: $selectedTab) {
                CalendarView()
                    .tabItem { Label("カレンダー", systemImage: "calendar") }
                    .tag(AppTab.calendar)

                DogMapView()
                    .tabItem { Label("地図", systemImage: "map") }
                    .tag(AppTab.map)
            }
            .offset(x: effectiveCurtainOffset)
            .simultaneousGesture(curtainGesture)
            // タブバーの地と選択色をテーマ／強調色トークンに合わせる
            // （round2 P0-1／P0-7：ダークで地が明るい灰色のまま残り、
            // 白系の文字・アイコンが読めなかった。選択中は強調色、
            // 地はテーマのタブバー地色にする）
            // 選択中のタブ色は画面によって変えない（round2 P1-8：
            // 外側の ZStack の tint と同じ強調色トークンを TabView
            // 自体にも付け、どちらの画面でも選択中は同じ色にする）
            .tint(themeStore.appTheme == .pastel
                  ? appearanceStore.primaryColor : themeStore.accentColor)
            .toolbarBackground(themeStore.tabBarBackgroundColor, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .toolbarColorScheme(themeStore.appTheme == .dark ? .dark : .light, for: .tabBar)
            .environment(\.wanCurtainActive, effectiveCurtainOffset != 0)

            // アカウント削除の再開ゲート（単位2-7）：削除の途中状態が
            // サーバーに残っていたら、通常画面の上から再開画面で覆い、
            // 削除を終えるまで他の画面へ進ませない
            if authService.deletionPending {
                NavigationStack {
                    AccountDeletionView(isResumeGate: true)
                }
            }
        }
        .tint(themeStore.appTheme == .pastel
              ? appearanceStore.primaryColor : themeStore.accentColor)
        .environment(facilityStore)
        .environment(userPlaceStore)
        .environment(planStore)
        .environment(friendStore)
        .environment(breedStore)
        .environment(markerSettings)
        .environment(themeStore)
        .environment(appearanceStore)
        .environment(feedbackSettings)
        .environment(feedbackService)
        .environment(authService)
        .environment(friendService)
        .environment(dogPhotoStore)
        .environment(location)
        .onChange(of: authService.uid) { _, _ in syncFriendService() }
        .onChange(of: authService.displayId) { _, _ in syncFriendService() }
        .task {
            syncFriendService()
            await facilityStore.refreshFromRemote()
            await breedStore.refreshFromRemote()
            // 「今ここ」は位置情報で自動的には動かさない（フェーズQレビュー R7）。
            // 配置・置き直しは本人が地図の「今ここ」ボタンを押した時だけ。
            // そのため LocationService.onLocationFix は PlanStore へ繋がない。
            // 起動時は許可を求めない（round2 P0-3）。許可済みなら取得を始め、
            // 未決定の許可ダイアログは「現在地へ」「今ここ」の明示操作時に出す
            location.startIfAuthorized()
            #if DEBUG
            // UIフローテスト専用：モック現在地（ドッグウィズ付近）を1回流し込む。
            // 監視開始後に流れるよう少し待ってから emit する。
            // -UITestingSeedData のみの起動では manager が nil なので何もしない。
            if let uiFlowLocationManager {
                try? await Task.sleep(for: .seconds(1))
                uiFlowLocationManager.emitLocation(
                    CLLocation(latitude: 35.1649375, longitude: 137.08455))
            }
            #endif
        }
        // 共有シート経由の取り込み（フェーズJ）：起動時とフォアグラウンド復帰時に
        // 保留があれば取り込み画面を開く。開く前に保留を消し、同じ文面が
        // 何度も開かないようにする（解析・保存はあくまで取り込み画面側の確認を経る）。
        .onAppear { checkSharedInbox() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                checkSharedInbox()
                // バックグラウンドにいる間に2時間を迎えた「今ここ」を、
                // 復帰した時点で保存データからも掃除する（表示側は常に除外済み）
                planStore.pruneExpiredPresence()
                // 削除旗の判定が起動時の通信失敗で持ち越しになっていたら、
                // 復帰のタイミングで再判定する（修正バッチ2）
                Task { await authService.retryPendingSignInCheck() }
            }
        }
        .sheet(item: $sharedImport) { request in
            StoryImportView(initialText: request.text)
        }
    }

    /// サーバー友達機能の開始・停止を認証状態に合わせる（単位2-4）。
    /// uid と表示IDが揃ったら開始し、サインアウトしたら止める。
    /// 予定・現在地の同期（単位2-5）も同じタイミングで開始・停止する。
    private func syncFriendService() {
        if let uid = authService.uid, let displayId = authService.displayId {
            friendService.start(uid: uid,
                                displayId: displayId,
                                displayName: authService.serverDisplayName ?? "",
                                store: friendStore,
                                dogPhotoStore: dogPhotoStore)
            syncService.start(uid: uid, planStore: planStore, friendService: friendService)
        } else if authService.uid == nil {
            friendService.stop()
            syncService.stop()
        }
    }

    private func checkSharedInbox() {
        guard sharedImport == nil, let text = SharedImportInbox.pendingText() else { return }
        SharedImportInbox.clear()
        sharedImport = SharedImportRequest(text: text)
    }

    /// 横スワイプでのタブ移動（端のタブでは止まる。タブの並び順と対）
    private func moveTab(by delta: Int) {
        let order: [AppTab] = [.calendar, .map]
        guard let index = order.firstIndex(of: selectedTab) else { return }
        let next = index + delta
        guard order.indices.contains(next) else { return }
        selectedTab = order[next]
    }

    // MARK: - カーテン方式タブ切り替え（第3ラウンド項目4の試作、2026-11-18・本人の発案）

    /// 画面幅（タブの中身は全幅なので画面幅と一致する）
    private var curtainWidth: CGFloat { UIScreen.main.bounds.width }

    /// カーテンの案内（行き先＋操作）。半角の ">>" は仮置きに見えるため
    /// SF Symbols のシェブロンに置き換える（round2 P0-8）
    private struct CurtainGuide {
        let destination: String
        let icon: String
    }

    /// 左方向スワイプ（次へ）で後ろに出る案内。無い方向へはスライドしない
    private var curtainNextGuide: CurtainGuide? {
        selectedTab == .calendar
            ? CurtainGuide(destination: "地図へ", icon: "chevron.right.2") : nil
    }

    /// 右方向スワイプ（前へ）で後ろに出る案内
    private var curtainPreviousGuide: CurtainGuide? {
        selectedTab == .map
            ? CurtainGuide(destination: "カレンダーへ", icon: "chevron.left.2") : nil
    }

    /// 地図タブでは端ゾーン開始のドラッグだけを対象にする（地図パンと競合回避）
    private var curtainEdgeOnly: Bool { selectedTab == .map }

    private var effectiveCurtainOffset: CGFloat {
        #if DEBUG
        // 画面撮影専用（-wmCurtainPreview）：カーテンを半分強開けた状態で固定表示する
        if ProcessInfo.processInfo.arguments.contains("-wmCurtainPreview") {
            return curtainWidth * -0.55
        }
        #endif
        return curtainOffset
    }

    /// カーテン背面に出す犬の画像リソース名。カレンダー下フッター以外の
    /// 唯一の飾り表示箇所として、装飾設定（AppearanceStore.decorationStyle）
    /// に連動させる（2026-12-06、本人の指示・build 21 実機確認の際）。
    /// - 恐竜ハスキー設定：husky-dino-peek／穏やかな顔設定：husky-calm-face
    /// - 波だけ設定：カーテン背面には波帯の置き場が無く、波だけを出すと
    ///   行き先案内パネルの形が崩れるため、犬も波も出さず案内ラベルだけにする
    /// - カスタム画像設定：同梱リソースは無い（nil）。出す画像の解決は
    ///   decorationImageChoice 側（下の curtainImage(for:customImage:)）が担う
    static func curtainImageResourceName(
        for style: AppearanceStore.DecorationStyle) -> String? {
        style.imageResourceName
    }

    /// 背面に出す犬の画像（装飾設定に応じた同梱PNGを読む。
    /// 波だけ設定・読み込めない場合は nil で、ラベルだけで出す）
    private static var curtainImageCache: [String: UIImage] = [:]

    static func curtainImage(
        for style: AppearanceStore.DecorationStyle) -> UIImage? {
        guard let name = curtainImageResourceName(for: style) else { return nil }
        return curtainImage(named: name)
    }

    /// 同梱PNGを名前で読む（カーテン背面用。読み込めない場合は nil）
    static func curtainImage(named name: String) -> UIImage? {
        if let cached = curtainImageCache[name] { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        curtainImageCache[name] = image
        return image
    }

    /// 背面に出す画像の解決（フッターと共通の decorationImageChoice を使う。
    /// カスタム選択時は利用者の画像をそのまま出し、全箇所連動させる。
    /// 2026-12-06、本人の指示）
    static func curtainImage(
        for choice: AppearanceStore.DecorationImageChoice,
        customImage: UIImage?) -> UIImage? {
        switch choice {
        case .bundled(let name):
            return curtainImage(named: name)
        case .custom:
            return customImage
        case .none:
            return nil
        }
    }

    /// 後ろの面：行き先ラベル＋装飾設定に応じた犬を、覗いている側に寄せて置く
    @ViewBuilder
    private func curtainBackdrop(offset: CGFloat) -> some View {
        ZStack {
            // 背景はセーフエリアの外（上下）まで同じ地色で塗る
            // （round2 P0-8：プレビュー面の上下に白い帯が出て
            // 描画の継ぎ目に見えた）
            WanStyle.canvas.ignoresSafeArea()
            if offset < 0, let guide = curtainNextGuide {
                HStack {
                    Spacer()
                    curtainPanel(guide: guide, shadowX: -6)
                }
            } else if offset > 0, let guide = curtainPreviousGuide {
                HStack {
                    curtainPanel(guide: guide, shadowX: 6)
                    Spacer()
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func curtainPanel(guide: CurtainGuide, shadowX: CGFloat) -> some View {
        VStack(spacing: 10) {
            if let dino = Self.curtainImage(for: appearanceStore.decorationImageChoice,
                                             customImage: appearanceStore.customImage) {
                Image(uiImage: dino)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 170)
            }
            HStack(spacing: 6) {
                Text(guide.destination)
                    .font(.title3.bold())
                Image(systemName: guide.icon)
                    .font(.title3.bold())
            }
            .foregroundStyle(WanStyle.cocoa)
            // 行き先と操作は分けて短く書く（round2 P0-8）
            Text("そのままスワイプで切り替え")
                .font(.caption)
                .foregroundStyle(WanStyle.cocoa.opacity(0.75))
        }
        .frame(width: curtainWidth * 0.55)
        // パネルの縁に柔らかい影を付け、面の境界を分かるようにする
        .background(WanStyle.canvas)
        .shadow(color: WanStyle.cocoa.opacity(0.25), radius: 12, x: shadowX, y: 0)
    }

    /// 現在の画面そのものを指でスライドさせるドラッグ。指を離した瞬間の
    /// 移動量が閾値90pt（TabSwipe.threshold）に届けば切り替え、届かなければ
    /// バネで戻る。ドラッグ中の到達や予測到達位置では決めない（試作の型）。
    /// 「動きを減らす」設定時はスライドさせず、従来どおり終了時判定だけで切り替える。
    private var curtainGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                guard !reduceMotion else { return }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-wmCurtainPreview") { return }
                #endif
                let width = curtainWidth
                let dx = value.translation.width
                let dy = value.translation.height
                if curtainLock == .undecided {
                    // 方向ロックと端ゾーン判定は TabSwipe（単体テストで固定）へ委譲
                    switch TabSwipe.lockDirection(
                        dx: dx, dy: dy, startX: value.startLocation.x,
                        screenWidth: width, edgeOnly: curtainEdgeOnly) {
                    case .outside:
                        curtainLock = .outside
                        return
                    case .vertical:
                        curtainLock = .vertical
                    case .horizontal:
                        curtainLock = .horizontal
                    case .undecided:
                        return
                    }
                }
                guard curtainLock == .horizontal else { return }
                var proposed = dx
                if proposed < 0, curtainNextGuide == nil { proposed = 0 }
                if proposed > 0, curtainPreviousGuide == nil { proposed = 0 }
                if curtainEdgeOnly {
                    // 地図：左端開始は右方向だけ、右端開始は左方向だけ
                    let startX = value.startLocation.x
                    if startX <= Self.curtainEdgeWidth, proposed < 0 { proposed = 0 }
                    if startX >= width - Self.curtainEdgeWidth, proposed > 0 { proposed = 0 }
                }
                curtainOffset = max(-width, min(width, proposed))
            }
            .onEnded { value in
                let wasHorizontal = curtainLock == .horizontal
                let offset = curtainOffset
                curtainLock = .undecided
                if reduceMotion {
                    // 動きを減らす設定では従来どおり、終了時の判定だけで切り替える。
                    // 閾値は通常経路と同じ TabSwipe.threshold（90pt）に統一する
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) >= TabSwipe.threshold, abs(dx) > abs(dy) * 2.2 else { return }
                    let decision = TabSwipe.decision(
                        onReleaseDX: dx,
                        hasNext: curtainNextGuide != nil,
                        hasPrevious: curtainPreviousGuide != nil,
                        mapStartX: curtainEdgeOnly ? value.startLocation.x : nil,
                        screenWidth: curtainWidth)
                    if decision == .next { moveTab(by: 1) }
                    if decision == .previous { moveTab(by: -1) }
                    return
                }
                guard wasHorizontal, offset != 0 else {
                    curtainOffset = 0
                    return
                }
                // 試作の型（2026-12-06、Apple Music スペースの最終仕様を移植）:
                // 決定は指を離した瞬間の最終移動量だけ。ドラッグ中に閾値を
                // 超えても決めず、予測到達位置（フリックの勢い）も使わない。
                // 閾値90pt（TabSwipe.threshold）に届けば切り替え、届かなければ
                // スプリングで元のタブへ戻る（スナップバック）。
                let width = curtainWidth
                let decision = TabSwipe.decision(
                    onReleaseDX: offset,
                    hasNext: curtainNextGuide != nil,
                    hasPrevious: curtainPreviousGuide != nil,
                    mapStartX: curtainEdgeOnly ? value.startLocation.x : nil,
                    screenWidth: width)
                if decision != .stay {
                    let goNext = decision == .next
                    // 確定の瞬間の同期処理はアニメーション開始だけ。
                    // 実際のタブ切り替え（画面の再構築・再読込を伴う側）は
                    // スライドアウト完了後に回す
                    withAnimation(.easeIn(duration: 0.16)) {
                        curtainOffset = goNext ? -width : width
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(170))
                        moveTab(by: goNext ? 1 : -1)
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { curtainOffset = 0 }
                    }
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        curtainOffset = 0
                    }
                }
            }
    }
}

/// タブの識別（並び順は TabView の宣言順と一致させる）。
/// イベントは旧タブ→カレンダーのボタンと変遷したが、初版では入口ごと
/// 隠す（P0-3、2026-12-04の本人の決定）
enum AppTab: Hashable {
    case calendar, map
}

/// イベント（募集）の一覧画面は初版では置かない（P0-3、2026-12-04の
/// 本人の決定：イベント（募集）は入口ごと隠す）。予定データの isEvent は
/// 互換のために残すが、出す入口（フォームの選択肢・ヘッダーのアイコン・
/// 一覧画面）は全て外してある。

// MARK: - カーテン表示中の環境値（round2 P0-8）

private struct WanCurtainActiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// カーテンのプレビュー（タブがスライドして背面が見えている）状態か。
    /// カレンダー側の装飾フッターを隠すために使う
    var wanCurtainActive: Bool {
        get { self[WanCurtainActiveKey.self] }
        set { self[WanCurtainActiveKey.self] = newValue }
    }
}
