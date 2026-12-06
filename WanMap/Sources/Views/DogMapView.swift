import ClusterMap
import ClusterMapSwiftUI
import SwiftUI
import MapKit

/// 地図タブ
/// 仕様：
/// - 初期表示は現在地優先。取れない時だけ日本全体（フォールバックは初回だけ）。
///   現在地が取れたら、現在地＋最寄りの施設数件が入る範囲へ自動で合わせる（P0-2、2026-12-05。
///   範囲の計算は MapViewport）。日付・時間帯で絞った予定が
///   ゼロの時は「この時間帯の予定なし」を別に出す。
///   （範囲内に施設が無い時の案内カードは実機確認で不要と判断され撤去、2026-12-06）
/// - 操作中に中心を勝手に戻さない。寄せるのは初回・現在地ボタン・友達レールタップ・検索候補タップの時だけ。
/// - 方角は強制しない（2026-12-06、本人の指示）：初期表示は北が上を既定とし、利用者が回転で付けた
///   方角はプログラム移動（現在地／クラスタ／レール・検索）でも保つ。北へ戻すのはコンパスの
///   明示操作だけ（中心・ズームは変えず方角だけをアニメーションで戻す）。計算は MapHeading。
/// - 施設マーカーは ClusterMap でクラスタリングする：引いた表示では密集地点を件数バッジに集約し、
///   拡大すると個別マーカーに戻る。個別マーカーはズームで切替：引いた表示は 🐶（ラン）／☕（カフェ）のみ、
///   拡大（ズーム13以上）で施設名も。クラスタは施設名が出るズームより手前で必ず解けるよう、
///   ClusterMap 側の maxZoomLevel を 12 にしている（ClusterMap の内部ズームは端末幅で本アプリ換算より
///   約0.6〜2 大きくなるため、12 でも解ける地点はズーム13未満に収まる）。
///   予定アイコンと「今ここ」はクラスタリング対象にしない。
/// - 予定アイコンは選択中の日付＋時間帯で絞り込んで小さく出す（施設名を隠さない大きさ）。場所名は出さない。
///   アイコンはゆっくり浮遊し、地図をタッチしている間は指の周辺のものが指から逃げ、離すとゆっくり戻る
///   （Webプロトタイプで実機確認済みの動きの iOS 版）。逃げる動きは地図本体と同時認識の観察専用ジェスチャで
///   指位置だけを拾い、タッチ位置に連動するオフセットで表現するので、ドラッグ／ピンチは妨げない。
/// - 上部には広告／イベント告知バナー（InfoBannerView）をレイアウトフロー内に置く。地図領域が狭まるだけで
///   カメラには触らない。
/// - 「今ここ」は日付・時間帯に関係なく常時表示。PlanStore に isPresence の予定として保持する（2時間で自動消去、移動したら置き換え）。
/// - 日付切替はボタン式（横スクロール、今日から84日分）＋時間帯ボタン（終日／朝／昼／夜）。
///   地図が主役のため、この2つは地図の下（画面下部・タブバーの上）に置き、地図領域を最大化する。
///   選択中の日付はユーザー操作でのみ変わる。タイマー・位置取得・再表示などで勝手に戻す処理は置かない（強制リバート禁止）。
/// - 友達レール（右端）：「今いる犬」。出す範囲は RailScope（presence／今日かつ今の時間帯の予定のみ）で、タップでその人の地点へズーム15で飛ぶ。
/// - 施設検索：候補タップではシートを開かず、ズーム15で地点へ寄るだけ。シートはマーカー／施設名タップの時だけ。
/// - 地点登録：上部バーの＋から入る。地図の中心ピンで地点を決める方式（開始・終了でカメラは動かさない）。
///   追加した場所（UserPlace）は公式施設とは別枠で端末内に持ち、表示・検索では施設より優先して扱う。
///   公開範囲のデフォルトは「招待した人だけ」で、共有されるのは場所名のみ（座標は公開しない）。
/// - ベースマップの飲食店などのPOIは出さない。
struct DogMapView: View {
    @Environment(FacilityStore.self) private var store
    @Environment(UserPlaceStore.self) private var userPlaceStore
    @Environment(PlanStore.self) private var planStore
    @Environment(LocationService.self) private var location
    @Environment(AppearanceStore.self) private var appearanceStore
    @Environment(FeedbackService.self) private var feedback
    @Environment(FriendStore.self) private var friendStore
    @Environment(AuthService.self) private var authService
    @Environment(BreedStore.self) private var breedStore
    @Environment(MarkerSettings.self) private var markerSettings
    @Environment(DogPhotoStore.self) private var dogPhotoStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: MapCameraPosition = .japanFallback
    @State private var selectedFacility: Facility?
    /// 同じ地点に集約した予定マーカーをタップした時に出す一覧（round2 P1-3残件）
    @State private var selectedPlanGroup: PlanGroup?
    @State private var selectedUserPlace: UserPlace?

    // 地点登録モード（中心ピン）。入る時・出る時もカメラには触らない。
    @State private var isPlacingUserPlace = false
    @State private var pendingPlaceCoordinate: CLLocationCoordinate2D?
    @State private var showUserPlaceForm = false
    @State private var showFriends = false
    @State private var showSettings = false
    @State private var isZoomedIn = false
    @State private var didCenterInitially = false
    /// 現在地が無い時のフォールバック範囲を初期表示へ当てたか（round2 P0-3）
    @State private var didApplyMapFallback = false
    /// 地図の方位（コンパス表示用）。カメラ確定時に取り込む
    @State private var mapHeading: Double = 0
    /// カメラ確定時のカメラ実物（中心・距離・方角・ピッチ）。
    /// プログラム移動で方角を保つために使う（MapHeading 参照：
    /// region 指定は方角を持たず、移動のたびに北へ戻してしまう）
    @State private var currentCamera: MapCamera?
    /// 位置情報が拒否されている時の案内を出したか（地図を開くたびには出さない）
    @State private var didShowDeniedHint = false
    @State private var statusMessage: String?
    @State private var statusTask: Task<Void, Never>?
    /// 今ここを置いた直後の出現アニメーション用（設計原則メモ 2026-11-10）。
    /// 保存成功の経路だけがセットし、マーカー側が一度だけ消費（claim）する。
    /// 未消費のまま2秒経ったら破棄する（画面外のピンが後から現れて落下しないように）。
    @State private var arrivalPlanID: UUID?
    @State private var arrivalTask: Task<Void, Never>?
    /// 「今ここ」の初回説明を出したか（P0-1：初回だけ説明を出す）
    @AppStorage("wanmap.presenceIntroSeen") private var presenceIntroSeen = false
    @State private var showPresenceIntro = false

    // 日付ストリップの状態。selectedDate を書き換えるのは日付ボタンと年ジャンプだけ
    // （onAppear／onChange／タイマーは一切触らない＝選択が勝手に戻る経路が無い）。
    @State private var days: [Date]
    @State private var selectedDate: Date
    @State private var selectedBand: TimeBand = .allDay
    @State private var showYearSheet = false
    @State private var pendingScrollDate: Date?
    /// 日付帯のスクロール基準点（最後に帯が止まった日）。近距離判定に使う
    @State private var stripAnchorDate: Date?

    // 施設検索
    @State private var searchText = ""
    /// 候補を選んだ後は候補リストだけ閉じ、検索文字は保持する
    /// （round2 P1-12：施設から予定を作って戻っても検索結果と
    /// 選んだ日付を保持する）。文字が変わったら再び候補を出す
    @State private var searchResultsHidden = false
    @FocusState private var searchFocused: Bool

    // 予定アイコンの「指から逃げる」オフセット（plan.id → 画面上のずらし量）。
    // 指を離したら空に戻し、各アイコン側の spring でゆっくり戻す。
    @State private var fleeOffsets: [UUID: CGSize] = [:]

    // 施設クラスタリング（ClusterMap）。計算は ClusterManager（actor）に任せ、
    // 差分だけを visibleFacilities / visibleClusters に反映する（Example-SwiftUI の方式）。
    @State private var clusterManager = ClusterManager<FacilityAnnotation>(
        configuration: ClusterManager<FacilityAnnotation>.Configuration(maxZoomLevel: 12)
    )
    @State private var visibleFacilities: [FacilityAnnotation] = []
    @State private var visibleClusters: [FacilityCluster] = []
    /// 出現直後のクラスタ（短いフェードインの対象）。挿入時に登録し、
    /// 約150ms後に外すと opacity が 0→1 へ遷移する（第2単位2-B）。
    /// データ再構築（全件入れ直し）では登録しない＝即時表示
    @State private var fadingClusterIDs: Set<UUID> = []
    @State private var mapSize: CGSize = .zero
    /// クラスタ計算に使う現在リージョン。カメラ確定時と明示操作（center／fly／zoomIn）でだけ更新する。
    @State private var currentRegion: MKCoordinateRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 36.5, longitude: 138.0),
        span: MKCoordinateSpan(latitudeDelta: 12, longitudeDelta: 12)
    )

    init() {
        let today = Calendar.current.startOfDay(for: Date())
        _days = State(initialValue: (0..<84).compactMap {
            Calendar.current.date(byAdding: .day, value: $0, to: today)
        })
        var initial = today
        #if DEBUG
        // UIテスト用（DEBUGの起動引数 -wmMapDate yyyy-MM-dd）：地図をその日付で開く。
        // 日付帯をスワイプで探す操作は1回の移動量が大きく対象日を飛び越してしまうため
        // （CI #77〜#80で連続失敗し、失敗時の画面録画で帯が対象日を通り過ぎて
        // 範囲の末尾まで進んでいたことを確認）、初期選択日に寄せ、帯は onAppear の
        // scrollTo でその位置に置く。MarkerSettings の -wmChipStyle と同じ流儀で、
        // 引数が無ければ通常どおり今日で開く。
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-wmMapDate"), index + 1 < arguments.count {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            if let parsed = formatter.date(from: arguments[index + 1]) {
                let day = Calendar.current.startOfDay(for: parsed)
                if day >= today { initial = day }
            }
        }
        #endif
        _selectedDate = State(initialValue: initial)
    }

    /// 座標のある施設だけをマーカーにする
    private var pinnedFacilities: [Facility] {
        store.facilities.filter { $0.coordinate != nil }
    }

    /// クラスタリング用アノテーション（IDだけ保持）→ 施設本体への引き当て（名前表示・シート用）
    private var facilityById: [String: Facility] {
        Dictionary(pinnedFacilities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// 同じ地点の予定を集約したグループ（round2 P1-3残件）。
    /// 1件だけの地点は従来どおり単体マーカー、複数件は件数付きマーカーにする
    private var planGroups: [PlanGroup] {
        MapViewport.groupedPlans(mapPlans).map { PlanGroup(plans: $0) }
    }

    /// 地図に出す予定：「今ここ」（常時）＋選択中の日付・時間帯に合う予定のうち座標があるもの。
    /// 時間帯が「終日」の予定は、どの時間帯を選んでも出す。
    private var mapPlans: [Plan] {
        planStore.activePlans.filter { plan in
            guard plan.coordinate != nil else { return false }
            if plan.isPresence { return true }
            guard Calendar.current.isDate(plan.date, inSameDayAs: selectedDate) else { return false }
            return selectedBand == .allDay || plan.timeBand == .allDay || plan.timeBand == selectedBand
        }
    }

    /// 友達レールに出す人：レールの範囲（RailScope、本人の決定 2026-12-06）に入る
    /// 座標のある予定／presence を持つ人（personName 単位、端末内データのみ）。
    /// 範囲は実時間基準で、選択中の日付には連動しない：presence のある人と、
    /// 今日の予定で時間帯が今と一致する人（終日は常時）だけ。過去・未来の
    /// 予定だけの人は出さない。飛び先は presence があればその座標、
    /// 無ければ範囲内の予定（一番早いもの）の座標。
    private var mapPeople: [MapPerson] {
        let withCoord = planStore.activePlans.filter { $0.coordinate != nil }
        // 範囲で絞ってからグループ化する（代表地点に範囲外の予定を選ばないため）
        let inScope = RailScope.scoped(withCoord, now: Date())
        // 自分の予定は personName によらず「自分」へまとめる（PlanOwnership）。
        // 旧ビルドの予定は personName に犬の名前が入っており、そのままだと
        // 自分の犬が別人のチップとして出る（2026-12-06、build 20実機確認）
        let grouped = PlanOwnership.grouped(inScope, ownUid: authService.uid)
        return grouped.compactMap { name, plans -> MapPerson? in
            let presence = plans.first { $0.isPresence }
            let targetPlan = RailScope.representative(of: plans)
            guard let targetPlan, let coord = targetPlan.coordinate else { return nil }
            let isOwnGroup = name == PlanOwnership.ownGroupName
            // チップの見た目は代表の予定（サーバー由来があればそれ）で解決する。
            // 写真が無い時は犬種アイコンへ、頭文字モードでは頭文字へ倒れる。
            // 自分のグループは代表予定の personName に依存せず me から引く
            let representative = plans.first { $0.ownerUid != nil } ?? targetPlan
            let photo: UIImage?
            let iconAsset: String?
            if isOwnGroup {
                photo = markerSettings.chipStyle == .photo ? dogPhotoStore.myPhoto : nil
                iconAsset = photo == nil && markerSettings.chipStyle != .initial
                    ? breedStore.markerIconAsset(breedId: friendStore.me.breedId,
                                                 colorId: friendStore.me.dogColorId) : nil
            } else {
                photo = markerSettings.chipStyle == .photo
                    ? chipPhoto(for: representative) : nil
                iconAsset = photo == nil && markerSettings.chipStyle != .initial
                    ? breedIconAsset(personName: name) : nil
            }
            let displayName = isOwnGroup
                ? (friendStore.me.dogName ?? targetPlan.dogName ?? name)
                : (targetPlan.dogName ?? name)
            return MapPerson(personName: name,
                             displayName: displayName,
                             label: String(displayName.prefix(1)),
                             iconAsset: iconAsset,
                             photo: photo,
                             hasPresence: presence != nil,
                             target: coord)
        }
        .sorted {
            ($0.hasPresence ? 0 : 1, $0.personName) < ($1.hasPresence ? 0 : 1, $1.personName)
        }
    }

    /// 検索候補：正規化検索でヒットした地点（タップで飛ぶため座標があるものだけ）。
    /// 自分で追加した場所を公式施設より優先して先に出す（決定済み仕様）。
    private var searchResults: [PlaceHit] {
        guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let places = userPlaceStore.search(searchText).map(PlaceHit.userPlace)
        let facilities = store.search(searchText)
            .filter { $0.coordinate != nil }
            .map(PlaceHit.facility)
        return Array((places + facilities).prefix(8))
    }

    /// 選択中の日付・時間帯に合う予定の件数（「今ここ」は常時表示なので数えない）。
    /// ゼロの時は施設の空状態とは別に「予定なし」を出す（P0-2）
    private var filteredPlanCount: Int {
        mapPlans.filter { !$0.isPresence }.count
    }

    /// この画面のシートが1つでも開いているか（検索フォーカスの解除に使う）
    private var anySheetPresented: Bool {
        showYearSheet || showFriends || showSettings || showUserPlaceForm
            || selectedUserPlace != nil || selectedFacility != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            // 広告／イベント告知バナー（フロー内・固定高。地図のカメラには影響しない）
            InfoBannerView(items: InfoBannerView.items(upcomingEvents: planStore.upcomingEvents()))
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 2)
            topBar
            searchBar
            // 地図が主役なので、日付ストリップと時間帯は地図の下（画面下部）に置き、
            // 地図が残りの領域を最大限使う構成にする（ユーザーの指示、2026-11-05）。
            ZStack {
                MapReader { proxy in
                    mapView(proxy: proxy)
                }
                // クラスターの数字の意味（施設数）を地図上に短く添える
                // （round2 P1-3 の凡例）
                VStack {
                    HStack {
                        Text("丸の数字は施設数")
                            .font(.caption2)
                            .foregroundStyle(WanStyle.cocoa)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(WanStyle.card.opacity(0.9), in: Capsule())
                        Spacer()
                    }
                    Spacer()
                }
                .padding(.top, 6)
                .padding(.leading, 6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                if !isPlacingUserPlace {
                    // 地点登録中は隠す。レールは下から積み上がるため、人数が多いと
                    // 上端が右上の確定バーに届いて重なる（ちゃぴ検品の指摘、2026-11-21）
                    friendRail
                }
                if !isPlacingUserPlace && searchResults.isEmpty {
                    mapControlCluster
                }
                if !isPlacingUserPlace && searchResults.isEmpty && !searchFocused {
                    // 絞り込み予定ゼロの表示と現在地なしの初期説明
                    mapNotices
                }
                if !isPlacingUserPlace && searchResults.isEmpty {
                    // 「今ここ」は地図内の最下部（日付の上の余白の上）に置く
                    // （実機フィードバック第2ラウンド、2026-11-14）。
                    // 左下の地図の出典表示（Maps／Legal）と右下の現在位置
                    // ボタンに被らないよう、左右の逃げを確保する
                    VStack {
                        Spacer()
                        HStack(spacing: 0) {
                            Spacer()
                            presenceButton
                            Spacer()
                        }
                    }
                    .padding(.leading, 100)
                    .padding(.trailing, 64)
                    .padding(.bottom, 8)
                }

                if isPlacingUserPlace {
                    placingOverlay
                }
                if !isPlacingUserPlace && (searchFocused || !searchText.isEmpty) {
                    // 検索中は、候補リスト以外の場所のタップで検索を終える
                    // （実機フィードバック第3ラウンド C2、2026-11-19。
                    // 従来は候補を選ぶか文字を消すしか終了手段が無かった）
                    Color.clear
                        .contentShape(Rectangle())
                        // 地図の左右余白（ZStackへのpadding分）まで覆う
                        .padding(.horizontal, -20)
                        .onTapGesture {
                            searchText = ""
                            searchFocused = false
                        }
                }
                if !searchResults.isEmpty && !searchResultsHidden && !isPlacingUserPlace {
                    searchResultsList
                }
                if let statusMessage {
                    VStack {
                        Spacer()
                        Text(statusMessage)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.thinMaterial)
                            .clipShape(Capsule())
                            .padding(.bottom, 84)
                    }
                }
            }
            // 地図の左右に余白を持たせ（端スワイプの起点を掴みやすくする）、
            // 地図と日付の間も広げる（実機フィードバック第2ラウンド、2026-11-14）。
            // 第3ラウンド項目5（2026-11-19）で左右はさらに広げた（10→20pt）。
            // 本人の端末は画面の縁が丸く、端そのものが触りにくいため
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            dateStrip
                .modifier(SearchDismissBackground(
                    active: !isPlacingUserPlace && (searchFocused || !searchText.isEmpty)) {
                        searchText = ""
                        searchFocused = false
                    })
            bandRow
                .modifier(SearchDismissBackground(
                    active: !isPlacingUserPlace && (searchFocused || !searchText.isEmpty)) {
                        searchText = ""
                        searchFocused = false
                    })
        }
        .background(WanStyle.canvas)
        .onChange(of: searchText) { _, _ in
            // 検索文字が変わったら候補リストを再び出す（round2 P1-12）
            searchResultsHidden = false
        }
        .onChange(of: anySheetPresented) { _, presented in
            // シートを開く時は検索のフォーカスを外しておく。フォーカスを
            // 持ったままシートを閉じると検索欄へフォーカスが戻って
            // キーボードが再表示され、検索状態が閉じなくなる
            // （実機フィードバック第4ラウンド F2、2026-11-21）
            if presented { searchFocused = false }
        }
        .sheet(isPresented: $showYearSheet) {
            yearSheet
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showFriends) { FriendsView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(item: $selectedUserPlace) { place in
            UserPlaceSheet(place: place)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $selectedPlanGroup) { group in
            PlanGroupSheet(plans: group.plans,
                           facilities: pinnedFacilities.filter {
                               guard let coordinate = $0.coordinate else { return false }
                               return coordinate.latitude == group.coordinate.latitude
                                   && coordinate.longitude == group.coordinate.longitude
                           },
                           onSelectFacility: { facility in
                               Task { @MainActor in
                                   try? await Task.sleep(for: .milliseconds(400))
                                   selectedFacility = facility
                               }
                           })
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showUserPlaceForm) {
            if let coordinate = pendingPlaceCoordinate {
                UserPlaceFormView(editing: nil, coordinate: coordinate)
            }
        }
        // 「今ここ」の初回説明（P0-1：初回だけ出す）
        .alert("今ここについて", isPresented: $showPresenceIntro) {
            Button("見せる") {
                presenceIntroSeen = true
                activatePresence()
            }
            Button("やめる", role: .cancel) {}
        } message: {
            Text(PresenceVisibility.introText(isSignedIn: authService.isSignedIn))
        }
    }

    private func mapView(proxy: MapProxy) -> some View {
        Map(position: $position) {
            // 施設マーカー（ClusterMap で計算した表示分だけ。密集時はクラスタに集約される）
            // ※タイトルに施設名を入れると、ズーム13以上で名前カプセルと二重表示になるため空にする
            //   （クラスタ側で確認済みの事象。名前表示は facilityMarker 内のカプセルが担う）
            ForEach(visibleFacilities) { item in
                if let facility = facilityById[item.id] {
                    Annotation("", coordinate: item.coordinate) {
                        Button {
                            selectedFacility = facility
                        } label: {
                            facilityMarker(facility)
                        }
                        .accessibilityLabel(facility.displayName)
                    }
                }
            }
            // 施設クラスタ（件数バッジ）。タップで少し寄せる
            // ※タイトルに件数を入れると、その文字列がアノテーション下部に
            //   テキストラベルとしても描画され、バッジ内の数字と二重表示になる。
            //   タイトルは空にし、件数はバッジ内だけに出す（読み上げ用は
            //   clusterMarker 側の accessibilityLabel で担保する）。
            ForEach(visibleClusters) { cluster in
                Annotation("", coordinate: cluster.coordinate) {
                    clusterMarker(cluster)
                }
            }
            // 自分で追加した場所（公式施設とは別枠。件数が少ないのでクラスタリングしない）
            // ※タイトルは施設と同じ理由で空にする（名前は userPlaceMarker 内のカプセルが担う）
            ForEach(userPlaceStore.places) { place in
                Annotation("", coordinate: place.coordinate) {
                    Button {
                        selectedUserPlace = place
                    } label: {
                        userPlaceMarker(place)
                    }
                    .accessibilityLabel(place.name)
                }
            }
            // 予定アイコン（選択中の日付・時間帯の予定＋「今ここ」）。タイトルは出さずアイコンだけ。
            // 同じ地点の予定は件数付きマーカーへ集約する（round2 P1-3残件）。
            // SwiftUI Map には zPriority／displayPriority の指定が無いため、
            // 重なりの優先度は宣言順で担保する：予定は施設・クラスタより
            // 後ろに宣言し、常に前面に出す。衝突回避はこの集約そのものが担う
            // （同じ座標に複数マーカーを重ねて数字や名前が隠れる形にしない）。
            ForEach(planGroups) { group in
                if group.plans.count == 1, let plan = group.plans.first {
                    Annotation(plan.placeName, coordinate: group.coordinate) {
                        planMarker(plan)
                    }
                } else {
                    Annotation(group.plans.first?.placeName ?? "", coordinate: group.coordinate) {
                        Button {
                            selectedPlanGroup = group
                        } label: {
                            aggregatedPlanMarker(group)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("同じ地点の予定\(group.plans.count)件")
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
        // 指位置の観察専用（地図本体のジェスチャと同時認識させるので、ドラッグ／ピンチは妨げない）
        .simultaneousGesture(fleeGesture(proxy: proxy))
        .readSize(onChange: { newSize in
            // ClusterMap の計算には地図の実サイズが要る（ClusterMapSwiftUI の .readSize）
            mapSize = newSize
            if newSize.width > 0 { requestClusterReload() }
        })
        .task {
            await syncClusterAnnotations()
        }
        .onChange(of: store.facilities) { _, _ in
            // 施設データが差し替わったら（リモート更新など）クラスタ側にも入れ直す
            Task { await syncClusterAnnotations() }
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            currentRegion = context.region
            currentCamera = context.camera
            mapHeading = MapHeading.normalized(context.camera.heading)
            // ズーム13以上で施設名も表示する（プロトタイプの閾値13を踏襲）。
            // region の経度幅からズームレベルを換算する。
            let delta = context.region.span.longitudeDelta
            isZoomedIn = delta > 0 && log2(360 / delta) >= 13
            requestClusterReload()
        }
        .onAppear {
            // 初回表示だけ現在地へ寄せる（遅れて取れた場合は下の fixDate の
            // onChange が初回だけ寄せる）
            if !didCenterInitially, let fix = location.currentFix {
                centerInitially(on: fix.coordinate)
                didCenterInitially = true
            } else if !didCenterInitially, !didApplyMapFallback {
                // 現在地が無い時の初期表示は日本全体にしない（round2 P0-3）。
                // 最寄り施設が入る都市単位の範囲へ寄せ、現在地が取れたら
                // 初回寄せ（fixDate の onChange）が上書きする
                let region = MapViewport.fallbackRegion(
                    facilityCoordinates: pinnedFacilities.compactMap(\.coordinate))
                currentRegion = region
                position = .region(region)
                didApplyMapFallback = true
                requestClusterReload()
            }
            // 許可要求は起動・表示のタイミングでは出さない（round2 P0-3：
            // 「現在地へ」「今ここ」の明示操作時に寄せる）。拒否されている
            // 場合は設定への案内を一度だけ出す
            if (location.authorizationStatus == .denied
                    || location.authorizationStatus == .restricted),
                  location.currentFix == nil, !didShowDeniedHint {
                didShowDeniedHint = true
                showStatus("位置情報が許可されていません（iPhoneの設定 → BowWowNow → 位置情報）")
            }
        }
        .onChange(of: location.fixDate) { _, _ in
            guard let fix = location.currentFix else { return }
            if !didCenterInitially {
                centerInitially(on: fix.coordinate)
                didCenterInitially = true
            }
            // 「今ここ」は位置情報で自動的には動かさない（フェーズQレビュー R7）。
            // 置き直しは本人が「今ここ」ボタンを押した時だけ（手動配置が仕様）。
        }
        .onChange(of: location.hideMode) { _, hidden in
            // 非表示モードになったら配置済みの「今ここ」も取り消す
            if hidden { planStore.clearOwnPresence() }
        }
        .sheet(item: $selectedFacility) { facility in
            FacilitySheet(facility: facility)
                .presentationDetents([.medium, .large])
        }
    }

    /// 施設マーカー：単独は生成ピン画像、複合はコード組み立ての分割ピン（2026-12-06 組み込み）。
    /// 拡大時は施設名も（名前タップでもシートが開く）
    private func facilityMarker(_ facility: Facility) -> some View {
        VStack(spacing: 0) {
            FacilityMarkerView(categories: facility.markerCategories)
            if isZoomedIn {
                Text(facility.displayName)
                    .font(.caption2)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(WanStyle.card.opacity(0.85))
                    .clipShape(Capsule())
            }
        }
    }

    /// 施設クラスタ：件数バッジ（ClusterMap 標準に近い見た目）。タップでその地点へ少し寄せる
    private func clusterMarker(_ cluster: FacilityCluster) -> some View {
        Button {
            zoomIn(on: cluster.coordinate)
        } label: {
            ZStack {
                Circle()
                    // 立体の玉の質感はやめ、平面の円にする（round2 P1-3：
                    // 犬アイコンと重なっても数字が前面で読めるように。
                    // 地はクリーム、縁はコーラル2pt、数字は濃色セミボールド。
                    // 当初の本人の指示はキャラメル立体グラデーションだったが、
                    // 2026-12-06 に本人がこの平面の現状を正式な仕様として
                    // 採用した（現状維持））
                    .fill(WanStyle.card)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().stroke(WanStyle.coral, lineWidth: 2))
                    .shadow(color: WanStyle.cocoa.opacity(0.28), radius: 2, x: 0, y: 1)
                Text("\(cluster.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WanStyle.cocoa)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(cluster.count)件の施設")
        .opacity(fadingClusterIDs.contains(cluster.id) ? 0 : 1)
        .animation(.linear(duration: 0.1), value: fadingClusterIDs.contains(cluster.id))
    }

    /// 自分の場所のマーカー：施設と同じピンで描く（拡大時は名前も）
    private func userPlaceMarker(_ place: UserPlace) -> some View {
        VStack(spacing: 0) {
            FacilityMarkerView(categories: [place.kind.facilityCategory])
            if isZoomedIn {
                Text(place.name)
                    .font(.caption2)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(WanStyle.card.opacity(0.85))
                    .clipShape(Capsule())
            }
        }
    }

    /// 集約マーカー：代表の予定アイコンに件数バッジを重ねる（round2 P1-3残件）。
    /// タップでその地点の予定・施設の一覧（PlanGroupSheet）を出す
    private func aggregatedPlanMarker(_ group: PlanGroup) -> some View {
        ZStack(alignment: .topTrailing) {
            if let representative = group.plans.first {
                planMarker(representative)
            }
            ZStack {
                Circle().fill(WanStyle.coral)
                    .frame(width: 17, height: 17)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                Text("\(group.plans.count)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            }
            .offset(x: 7, y: -7)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// 予定アイコン：施設名を隠さない小さな丸（浮遊＋指から逃げる動き付きは FloatingPlanMarker 側）。
    /// チップの見た目は設定に従い、写真→犬種アイコン→頭文字の順に倒れる
    private func planMarker(_ plan: Plan) -> some View {
        let photo: UIImage?
        let iconAsset: String?
        switch markerSettings.chipStyle {
        case .initial:
            photo = nil
            iconAsset = nil
        case .breedIcon:
            photo = nil
            iconAsset = breedIconAsset(for: plan)
        case .photo:
            photo = chipPhoto(for: plan)
            iconAsset = photo == nil ? breedIconAsset(for: plan) : nil
        }
        return FloatingPlanMarker(plan: plan,
                           isOwn: plan.id == planStore.ownPresence?.id,
                           iconAsset: iconAsset,
                           photo: photo,
                           fleeOffset: fleeOffsets[plan.id] ?? .zero,
                           arrival: arrivalPlanID == plan.id,
                           onClaimArrival: { arrivalPlanID = nil })
    }

    /// 表示名から AppUser を引く（端末内モックの範囲：自分・友達・仮想ユーザー）。
    private func user(forPersonName name: String) -> AppUser? {
        if friendStore.me.displayName == name { return friendStore.me }
        if let user = friendStore.relations.map(\.user).first(where: { $0.displayName == name }) {
            return user
        }
#if DEBUG
        return FriendStore.mockDirectory.first { $0.displayName == name }
#else
        return nil
#endif
    }

    /// 予定の所有者を引く（写真・犬種の解決の入口、2026-12-01）。
    /// 自分の今ここは me、サーバー由来の予定は ownerUid で友達を引き
    /// （表示名の変更・同名に強い）、それ以外は従来の名前引きに倒す
    private func resolvedUser(for plan: Plan) -> AppUser? {
        // 自分の予定（ローカル／自分の uid）は personName によらず me。
        // 旧ビルドの予定は personName が犬の名前で、名前引きでは解決できない
        if PlanOwnership.isOwn(plan, ownUid: authService.uid) { return friendStore.me }
        if plan.id == planStore.ownPresence?.id { return friendStore.me }
        if let ownerUid = plan.ownerUid,
           let user = friendStore.relations.map(\.user)
            .first(where: { $0.internalId == ownerUid }) {
            return user
        }
        return user(forPersonName: plan.personName)
    }

    /// 写真チップ用の写真を予定から解決する。自分の犬は端末の写真、
    /// 友達は版数キャッシュから。写真が無ければ nil（犬種アイコンへ倒れる）
    private func chipPhoto(for plan: Plan) -> UIImage? {
        guard let user = resolvedUser(for: plan) else { return nil }
        if user.internalId == friendStore.me.internalId {
            return dogPhotoStore.myPhoto
        }
        guard let version = user.dogPhotoVersion else { return nil }
        return dogPhotoStore.friendPhoto(uid: user.internalId, version: version)
    }

    /// 犬種アイコンのアセット名を予定から解決する（チップの種類に依らない本体）。
    /// 犬種未設定・アイコン未制作の犬は汎用ミックスになる（BreedStore 側の解決）。
    /// 友達は ownerUid で引くため、サーバー同期された犬種・毛色が反映される
    private func breedIconAsset(for plan: Plan) -> String {
        if plan.id == planStore.ownPresence?.id {
            return breedStore.markerIconAsset(breedId: friendStore.me.breedId,
                                              colorId: friendStore.me.dogColorId)
        }
        if let user = resolvedUser(for: plan) {
            return breedStore.markerIconAsset(breedId: user.breedId, colorId: user.dogColorId)
        }
        return breedStore.markerIconAsset(breedId: nil, colorId: nil)
    }

    /// 犬種アイコンのアセット名を表示名から解決する（チップの種類に依らない本体）
    private func breedIconAsset(personName: String) -> String {
        let user = user(forPersonName: personName)
        return breedStore.markerIconAsset(breedId: user?.breedId, colorId: user?.dogColorId)
    }

    /// 指位置の観察専用ジェスチャ。地図本体のジェスチャと同時認識させるため、
    /// ドラッグ／ピンチ／アノテーションのタップは妨げない。指の動きに合わせて
    /// 周辺アイコンの逃げオフセットを更新し、離れたら空に戻す（戻りはアイコン側の spring 任せ）。
    private func fleeGesture(proxy: MapProxy) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                updateFleeOffsets(proxy: proxy, touch: value.location)
            }
            .onEnded { _ in
                fleeOffsets = [:]
            }
    }

    /// 指の周辺（半径90pt以内）にある予定アイコンについて、指から離れる方向へのオフセットを計算する。
    /// 座標→画面位置の変換は MapProxy（地図のローカル座標＝ジェスチャの .local と同空間）。
    private func updateFleeOffsets(proxy: MapProxy, touch: CGPoint) {
        let radius: CGFloat = 90
        var offsets: [UUID: CGSize] = [:]
        for plan in mapPlans {
            guard let coordinate = plan.coordinate,
                  let point = proxy.convert(coordinate, to: .local) else { continue }
            let dx = point.x - touch.x
            let dy = point.y - touch.y
            let distance = hypot(dx, dy)
            guard distance < radius else { continue }
            // 指に近いほど大きく逃げる（最大44pt）
            let strength = (1 - distance / radius) * 44
            let angle: CGFloat
            if distance > 0.5 {
                angle = atan2(dy, dx)
            } else {
                // 指の真下で方向が定まらない時は、アイコンごとに決まった方向へ逃がす
                angle = CGFloat(abs(plan.id.hashValue % 360)) * .pi / 180
            }
            offsets[plan.id] = CGSize(width: cos(angle) * strength, height: sin(angle) * strength)
        }
        fleeOffsets = offsets
    }

    private var topBar: some View {
        // 取得時刻／地点登録／友達／設定 を1段に。
        // 「今ここ」は実機フィードバック第2ラウンド（2026-11-14）で地図内の
        // 最下部へ移設した。アイコンは本人の指示で従来の1.5倍サイズ。
        // 現在地へ戻るボタンは上部と地図上（右下クラスタ）の2つがあったため、
        // 第3ラウンド C1（2026-11-19）で上部側を外し、地図上の1つに統一した
        HStack(spacing: 8) {
            if let date = location.fixDate {
                Text(date, style: .time).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                // 地点登録モードに入る（中心ピンで地点を決める。カメラは動かさない）
                isPlacingUserPlace = true
            } label: {
                // 「＋」だけでは対象が分からないため文字を添える
                // （round2 P1-1。カレンダー側の予定追加とラベルで区別する）
                HStack(spacing: 3) {
                    Image(systemName: "plus")
                        .font(.system(size: 20))
                    Text("場所を追加")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(WanStyle.coral)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(WanStyle.card, in: Capsule())
                .overlay(Capsule().stroke(WanStyle.coral.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(WanPressButtonStyle())
            .wanTapTarget()
            .accessibilityIdentifier("mapAddPlaceButton")
            .accessibilityLabel("場所を追加")

            Button { showFriends = true } label: {
                // カレンダーのヘッダー補助操作と同じ形（線画＋小さな
                // ラベル）に揃え、右端の余白もカレンダー側
                // （外側12＋内側10＝22pt）と一致させて、タブを切り替えても
                // 友達・設定が同じ位置に見えるようにする（round2 P1-7残件）
                VStack(spacing: 1) {
                    Image(systemName: "person.2")
                        .font(.system(size: 22))
                    Text("友達")
                        .font(.caption2)
                }
                .foregroundStyle(WanStyle.coral)
            }
            .buttonStyle(WanPressButtonStyle())
            .wanTapTarget()
            .accessibilityIdentifier("mapFriendsButton")
            .accessibilityLabel("友達")

            Button { showSettings = true } label: {
                VStack(spacing: 1) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 22))
                    Text("設定")
                        .font(.caption2)
                }
                .foregroundStyle(WanStyle.coral)
            }
            .buttonStyle(WanPressButtonStyle())
            .wanTapTarget()
            .accessibilityIdentifier("mapSettingsButton")
            .accessibilityLabel("設定")
        }
        .frame(height: 44)
        .padding(.horizontal, 22)
        // 地図にも薄いヘッダー帯を敷き、カレンダーのヘッダーカードと
        // 上部の見た目を揃える（round2 P1-7残件）
        .background(WanStyle.card.opacity(0.55))
    }

    /// 「今ここ」ボタン（P0-1、2026-12-05）。実機フィードバック第2ラウンド
    /// （2026-11-14）で上部バーから地図内の最下部へ移設した
    /// （日付の上の余白の上に置く、という本人の指定）。
    /// 押す前から公開範囲が分かるよう、ボタンのすぐ下に範囲表示を添える。
    /// 発動中はボタンが「今ここを終了」（輪郭だけの控えめな表現）に変わり、
    /// 主ボタンと誤って押し比べない形にする。
    private var presenceButton: some View {
        VStack(spacing: 4) {
            if planStore.ownPresence == nil {
                Button {
                    togglePresence()
                } label: {
                    // 表示は「今ここ」の文字だけに簡素化（実機フィードバック
                    // 第3ラウンド項目3、2026-11-19。ピンと足跡の装飾は外した）
                    Text("今ここ")
                        .frame(maxWidth: .infinity)
                }
                // 主ボタン表現（配色案の地色＋白文字＋押し心地）
                .buttonStyle(WanPrimaryButtonStyle(fill: appearanceStore.primaryColor,
                                                   horizontalPadding: 14, verticalPadding: 7))
                .shadow(color: WanStyle.cocoa.opacity(0.3), radius: 3, x: 0, y: 1)
            } else {
                Button {
                    togglePresence()
                } label: {
                    Text("今ここを終了")
                        .frame(maxWidth: .infinity)
                }
                // 終了は輪郭だけの控えめなボタンにする（P0-1）。ただし
                // 見落とさないよう、輪郭は強調色で太くし、地は不透明にする
                // （round2 条件付きP0 C-1：終了ボタンの視認性）
                .buttonStyle(WanOutlineButtonStyle(stroke: WanStyle.coral))
                .background(WanStyle.card,
                            in: RoundedRectangle(cornerRadius: WanStyle.cardRadius))
            }
            // 押す前・発動中のどちらでも、実際の共有範囲を操作付近で伝える
            Text(planStore.ownPresence == nil
                 ? PresenceVisibility.preActivationText(isSignedIn: authService.isSignedIn)
                 : PresenceVisibility.activeText(isSignedIn: authService.isSignedIn))
                // 括弧の途中で折り返さないよう、ボタンと同じ幅で1行に
                // 収める（round2 P1-11）
                .font(.system(size: 13))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .foregroundStyle(WanStyle.cocoa)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(WanStyle.card.opacity(0.85), in: Capsule())
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 240)
    }

    /// 「今ここ発動中」チップ（時間帯の右側）：押した時刻と残り時間、
    /// 場所へのワープボタン。残り時間は1分ごとに数え直す
    private func presenceStatusChip(presence: Plan, coordinate: CLLocationCoordinate2D) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let remaining = presence.createdAt.addingTimeInterval(2 * 3600)
                .timeIntervalSince(context.date)
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("今ここ発動中")
                        .font(.caption2.bold())
                    Text("\(Self.timeString(presence.createdAt))から・あと\(Self.remainingString(remaining))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    // 共有範囲の2文目（activeText）は実機確認で不要と判断され
                    // チップからは撤去（2026-12-06）。activeText 自体は
                    // 「今ここ」ボタン下の表示で引き続き使う
                }
                Button {
                    fly(to: coordinate)
                } label: {
                    Image(systemName: "location.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white)
                        .frame(width: 24, height: 24)
                        .background(WanStyle.coral, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("今ここへ移動")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(WanStyle.card, in: Capsule())
            .overlay(Capsule().stroke(WanStyle.lavender.opacity(0.6), lineWidth: 1))
        }
    }

    private static func timeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "H:mm"
        return f.string(from: date)
    }

    private static func remainingString(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds) / 60)
        return total >= 60 ? "\(total / 60)時間\(total % 60)分" : "\(total)分"
    }

    // MARK: - 地点登録（中心ピン）

    /// ピン立て時の中心ピン：ゴルフティー＋ボールの形（実機フィードバック⑬、
    /// 2026-11-14）。ティーの先端が地点に合うよう、呼び出し側で上にずらして使う
    private var golfTeePin: some View {
        VStack(spacing: -3) {
            // ボール（白。細い輪郭で地から浮かせる）
            Circle()
                .fill(Color.white)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(WanStyle.cocoa.opacity(0.25), lineWidth: 0.5))
                .zIndex(1)
            // ティー本体（広い受け口＋細い脚＋尖った先端）をパスで描く
            Path { path in
                path.move(to: CGPoint(x: 1, y: 0))
                path.addLine(to: CGPoint(x: 19, y: 0))
                path.addLine(to: CGPoint(x: 13, y: 7))
                path.addLine(to: CGPoint(x: 11.5, y: 7))
                path.addLine(to: CGPoint(x: 11.5, y: 19))
                path.addLine(to: CGPoint(x: 10, y: 25))
                path.addLine(to: CGPoint(x: 8.5, y: 19))
                path.addLine(to: CGPoint(x: 8.5, y: 7))
                path.addLine(to: CGPoint(x: 7, y: 7))
                path.closeSubpath()
            }
            .fill(WanStyle.coral)
            .frame(width: 20, height: 25)
        }
        .shadow(color: WanStyle.cocoa.opacity(0.3), radius: 2, x: 0, y: 1)
    }

    /// 登録モード中の重ね表示：中心ピン（当たり判定なし）＋確定バー。
    /// ピン先端が画面中心に来るよう少し上にずらす。地図のドラッグはそのまま効く。
    /// 確定バー（キャンセル／ここにする の選択肢）の位置は実機フィードバックで
    /// 2回動いている：画面下部→画面中央（第3ラウンド C3、2026-11-19）→
    /// 地図の上部・右寄り（第4ラウンド、2026-11-21）。中央では地味で
    /// 見つけにくいため、開始ボタン（上部バーの＋）のすぐ近くへ寄せた
    private var placingOverlay: some View {
        ZStack {
            golfTeePin
                .offset(y: -18)
                .allowsHitTesting(false)
            VStack {
                HStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Button("キャンセル") { isPlacingUserPlace = false }
                            .buttonStyle(.bordered)
                        Button("ここにする") { confirmPlacing() }
                            .buttonStyle(WanPrimaryButtonStyle(fill: appearanceStore.primaryColor,
                                                               horizontalPadding: 14, verticalPadding: 8))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.thinMaterial)
                    .clipShape(Capsule())
                    .shadow(color: WanStyle.cocoa.opacity(0.3), radius: 3, x: 0, y: 1)
                }
                Spacer()
            }
            .padding(.top, 10)
            .padding(.trailing, 4)
        }
    }

    /// 中心ピンの地点（現在のリージョン中心）を確定し、追加フォームを開く。
    /// カメラ自体は動かさない（開始・終了で中心／ズームを変えない方針）。
    private func confirmPlacing() {
        pendingPlaceCoordinate = currentRegion.center
        isPlacingUserPlace = false
        showUserPlaceForm = true
    }

    private func center(on coordinate: CLLocationCoordinate2D) {
        // 現在地へ飛ぶ時は今の拡大率を保つ（実機フィードバック第2ラウンド：
        // 拡大したまま現在地へ移りたいのに初期の広さへ戻ってしまう、への対応）。
        // 日本全体表示のような極端に広い時だけ、従来の寄せ幅にする
        let oldSpan = currentRegion.span
        let span = oldSpan.longitudeDelta <= 1.0
            ? oldSpan
            : MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        let region = MKCoordinateRegion(center: coordinate, span: span)
        currentRegion = region
        // 方角は利用者が付けた状態を保つ（region 指定は北へ戻してしまう。
        // MapHeading 参照）。カメラ未確定の初回だけ region 指定（北が上）
        if let camera = currentCamera {
            position = .camera(MapHeading.cameraPreservingHeading(
                from: camera, center: coordinate,
                newSpanLongitudeDelta: span.longitudeDelta,
                currentSpanLongitudeDelta: oldSpan.longitudeDelta))
        } else {
            position = .region(region)
        }
    }

    /// 初回表示専用（P0-2）：現在地＋最寄りの施設数件が入る範囲へ合わせる。
    /// 施設が1件も無い時だけ従来の現在地寄せに倒す。以後の再表示・現在地
    /// ボタンでは呼ばない（操作中に中心を勝手に戻さない原則は従来どおり）。
    private func centerInitially(on coordinate: CLLocationCoordinate2D) {
        if let region = MapViewport.initialRegion(
            userCoordinate: coordinate,
            facilityCoordinates: pinnedFacilities.compactMap(\.coordinate)) {
            currentRegion = region
            position = .region(region)
            requestClusterReload()
        } else {
            center(on: coordinate)
        }
    }

    /// 地図上部の案内：日付・時間帯で絞った予定がゼロの時に1行出す。
    /// 該当が無い時は出さない。
    /// （範囲内に施設が無い時の案内カードと「近くの施設を探す」は
    /// 実機確認で不要と判断され撤去、2026-12-06。MapViewport.nearbyRegion
    /// 自体は汎用計算として残置し、単体テストで担保する）
    private var mapNotices: some View {
        VStack {
            VStack(spacing: 6) {
                if location.currentFix == nil {
                    // 現在地が無い時の初期表示の説明（round2 P0-3）
                    Text("現在地を使うと近くの施設に合わせます")
                        .font(.caption2)
                        .foregroundStyle(WanStyle.cocoa)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(WanStyle.card.opacity(0.85), in: Capsule())
                }
                if filteredPlanCount == 0 {
                    Text(selectedBand == .allDay ? "この日の予定なし" : "この時間帯の予定なし")
                        .font(.caption2)
                        .foregroundStyle(WanStyle.cocoa)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(WanStyle.card.opacity(0.85), in: Capsule())
                }
            }
            Spacer()
        }
        .padding(.top, 8)
        .padding(.horizontal, 44)
    }

    /// 明示操作専用：ズーム15相当まで寄せる（友達レール・検索候補のタップ時だけ呼ぶ）
    /// 方角は利用者が付けた状態を保つ（MapHeading 参照）
    private func fly(to coordinate: CLLocationCoordinate2D) {
        let oldSpan = currentRegion.span
        let region = MKCoordinateRegion(center: coordinate,
                                        span: MKCoordinateSpan(latitudeDelta: 0.011, longitudeDelta: 0.011))
        currentRegion = region
        if let camera = currentCamera {
            position = .camera(MapHeading.cameraPreservingHeading(
                from: camera, center: coordinate,
                newSpanLongitudeDelta: region.span.longitudeDelta,
                currentSpanLongitudeDelta: oldSpan.longitudeDelta))
        } else {
            position = .region(region)
        }
    }

    /// 明示操作専用：クラスタタップで現在の表示幅の約4割まで寄せる（下限はズーム15相当）
    /// 方角は利用者が付けた状態を保つ（MapHeading 参照）
    private func zoomIn(on coordinate: CLLocationCoordinate2D) {
        let oldSpan = currentRegion.span
        let delta = max(oldSpan.longitudeDelta * 0.4, 0.011)
        let region = MKCoordinateRegion(center: coordinate,
                                        span: MKCoordinateSpan(latitudeDelta: delta, longitudeDelta: delta))
        currentRegion = region
        if let camera = currentCamera {
            position = .camera(MapHeading.cameraPreservingHeading(
                from: camera, center: coordinate,
                newSpanLongitudeDelta: delta,
                currentSpanLongitudeDelta: oldSpan.longitudeDelta))
        } else {
            position = .region(region)
        }
    }

    // MARK: - 施設クラスタリング（ClusterMap）

    /// 施設データを ClusterManager に入れ直して再計算する（初回表示とデータ差し替え時に呼ぶ）
    @MainActor
    private func syncClusterAnnotations() async {
        let annotations = pinnedFacilities.compactMap { facility in
            facility.coordinate.map { FacilityAnnotation(id: facility.id, coordinate: $0) }
        }
        await clusterManager.removeAll()
        await clusterManager.add(annotations)
        await reloadClusters()
    }

    private func requestClusterReload() {
        Task { @MainActor in await reloadClusters(animateInsertions: true) }
    }

    /// 現在のリージョンと地図サイズでクラスタを再計算し、差分だけを表示へ反映する。
    /// animateInsertions はカメラ確定・サイズ変更経由の再計算だけ true
    /// （新規クラスタを軽くフェードインさせる）。データ再構築は即時表示
    @MainActor
    private func reloadClusters(animateInsertions: Bool = false) async {
        guard mapSize.width > 0 else { return }
        let difference = await clusterManager.reload(mapViewSize: mapSize, coordinateRegion: currentRegion)
        applyClusterChanges(difference, animateInsertions: animateInsertions)
    }

    @MainActor
    private func applyClusterChanges(_ difference: ClusterManager<FacilityAnnotation>.Difference,
                                     animateInsertions: Bool) {
        for removal in difference.removals {
            switch removal {
            case .annotation(let annotation):
                visibleFacilities.removeAll { $0 == annotation }
            case .cluster(let clusterAnnotation):
                visibleClusters.removeAll { $0.id == clusterAnnotation.id }
                fadingClusterIDs.remove(clusterAnnotation.id)
            }
        }
        for insertion in difference.insertions {
            switch insertion {
            case .annotation(let newItem):
                visibleFacilities.append(newItem)
            case .cluster(let newItem):
                let cluster = FacilityCluster(
                    id: newItem.id,
                    coordinate: newItem.coordinate,
                    count: newItem.memberAnnotations.count
                )
                visibleClusters.append(cluster)
                // 出現の演出は最小形：位置は動かさず、透明度だけを
                // 100ms linear で戻す。消去は即時（古い件数を残さない）。
                // Reduce Motion 時は最初から不透明（第2単位2-B、2026-11-12）
                if animateInsertions && !reduceMotion {
                    fadingClusterIDs.insert(cluster.id)
                    let fadingID = cluster.id
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(150))
                        fadingClusterIDs.remove(fadingID)
                    }
                }
            }
        }
    }

    // MARK: - 施設検索

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(text: $searchText, prompt: Text("施設名で検索")
                .foregroundStyle(Color(hex: 0x8A8788))) {
                Text("施設名で検索")
            }
                .focused($searchFocused)
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                // SF Symbolだけのボタンの暗黙ラベルはロケールで変わり
                // （jaでは「閉じる」になり設定シートの「閉じる」と衝突した。
                // CI run 181・DEV_LESSONS事例31）、犬種ピッカーの前例に
                // 合わせて明示ラベルを付ける
                .accessibilityLabel("検索をクリア")
            }
        }
        // 全幅の灰色の帯はやめ、地図の上に浮く角丸カプセルにする
        // （round2 P1-9：高さ44pt・白・弱い影、文字は17pt。
        // 従来は本人の指示で1.5倍サイズ（2026-11-14）だったが round2
        // レビューでこの形になり、2026-12-06 に本人が現状を正式な仕様
        // として採用した（現状維持）。地図自体の左右余白は
        // カーテン方式のタブ切替のための本人の決定があるため維持する）
        .font(.system(size: 17))
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(WanStyle.card, in: Capsule())
        .shadow(color: WanStyle.cocoa.opacity(0.18), radius: 3, x: 0, y: 1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    /// 候補リスト（地図の上端に重ねる）。タップしてもシートは開かず、地点へ飛ぶだけ。
    private var searchResultsList: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(searchResults) { hit in
                    Button {
                        fly(to: hit.coordinate)
                        // 検索文字と選んだ日付は保持し、候補リストだけ
                        // 閉じる（round2 P1-12）
                        searchResultsHidden = true
                        searchFocused = false
                    } label: {
                        HStack {
                            Image(systemName: hit.primaryCategory.symbolName)
                                .foregroundStyle(Color(hex: hit.primaryCategory.colorHex))
                            Text(hit.label).lineLimit(1)
                            Spacer()
                            if hit.isUserPlace {
                                Text("自分の場所")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if hit.id != searchResults.last?.id {
                        Divider().padding(.leading, 12)
                    }
                }
            }
            .background(.regularMaterial)
            Spacer()
        }
    }

    // MARK: - 日付ストリップ・時間帯

    /// 日付ボタン（横スクロール）＋年ボタン。地図の下（フロー内）に置くのでドラッグの邪魔にならない。
    private var dateStrip: some View {
        HStack(spacing: 4) {
            // 「2026年」は日付チップと役割が違うためチップから外し、
            // 小さな文字ラベル＋「日付を選ぶ」アイコンにする（round2 P1-10）
            HStack(spacing: 2) {
                Text(String(Calendar.current.component(.year, from: selectedDate)) + "年")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button {
                    showYearSheet = true
                } label: {
                    Image(systemName: "calendar")
                        .font(.system(size: 15))
                        .foregroundStyle(WanStyle.coral)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("日付を選ぶ")
                .accessibilityIdentifier("mapYearButton")
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(days, id: \.self) { day in
                            dayButton(day)
                                .id(day)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .accessibilityIdentifier("mapDateStrip")
                .onAppear {
                    // 初回だけ今日の位置から見せる（選択状態は変えない）。初回は即時
                    proxy.scrollTo(selectedDate, anchor: .leading)
                    stripAnchorDate = selectedDate
                }
                .onChange(of: pendingScrollDate) { _, target in
                    guard let target else { return }
                    // 帯のスクロールに動きを付けるのは、前回のアンカーから目で追える
                    // 近距離（14日以内）だけ。遠距離ジャンプと Reduce Motion 時は即時
                    // （第2単位、2026-11-12。原則は DESIGN_PRINCIPLES.md）
                    let cal = Calendar.current
                    let distance = stripAnchorDate.map {
                        abs(cal.dateComponents([.day], from: $0, to: target).day ?? .max)
                    } ?? .max
                    if distance <= 14 && !reduceMotion {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo(target, anchor: .leading)
                        }
                    } else {
                        proxy.scrollTo(target, anchor: .leading)
                    }
                    stripAnchorDate = target
                }
            }
        }
        .padding(.horizontal, 6)
        // 高さを固定する。横ScrollViewは縦方向に伸縮可能で、固定しないと
        // VStackの余り高さを地図と分け合い、ストリップだけ縦に膨らんで
        // 地図の上に大きな白い空白ができる（実機スクリーンショットで確認）。
        .frame(height: 40)
    }

    private func dayButton(_ day: Date) -> some View {
        let cal = Calendar.current
        let selected = cal.isDate(day, inSameDayAs: selectedDate)
        let weekday = cal.component(.weekday, from: day)
        return Button {
            selectedDate = cal.startOfDay(for: day)
        } label: {
            // 高さは時間帯チップと揃えて36pt（round2 P1-10）。
            // 「今日」の点はチップの中に入れず、選択中は出さない
            // （点のために文字が上にずれる問題への対処）
            Text(dayLabel(day, weekday: weekday))
                .font(.caption)
                .bold(selected)
                .foregroundStyle(selected ? Color.white
                                 : weekday == 1 ? WanStyle.coral
                                 : weekday == 7 ? WanStyle.saturday
                                 : Color.primary)
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(selected ? WanStyle.coral : WanStyle.lavender.opacity(0.4))
            .clipShape(Capsule())
            .overlay(alignment: .bottom) {
                if cal.isDateInToday(day) && !selected {
                    Circle()
                        .fill(WanStyle.coral)
                        .frame(width: 4, height: 4)
                        .offset(y: 6)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(mapDayIdentifier(day))
        .accessibilityLabel(mapDayAccessibilityLabel(day, weekday: weekday))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    /// 日付帯ボタンの読み上げラベル（例：「11月12日（木）、今日、選択中」）
    private func mapDayAccessibilityLabel(_ day: Date, weekday: Int) -> String {
        let cal = Calendar.current
        let symbols = ["日曜日", "月曜日", "火曜日", "水曜日", "木曜日", "金曜日", "土曜日"]
        var label = "\(cal.component(.month, from: day))月\(cal.component(.day, from: day))日（\(symbols[weekday - 1])）"
        if cal.isDateInToday(day) { label += "、今日" }
        if cal.isDate(day, inSameDayAs: selectedDate) { label += "、選択中" }
        return label
    }

    /// 日付ボタンの識別子（例：mapDayButton-2026-12-06）。ストリップの日ごとに一意。
    /// UIテストが表示ラベルでなく識別子で日を特定するためのもの（CalendarView の
    /// dayCellIdentifier と同じ書式・同じ暦で組み立てる）
    private func mapDayIdentifier(_ day: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "mapDayButton-%04d-%02d-%02d",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 「11/1(月)」形式
    private func dayLabel(_ day: Date, weekday: Int) -> String {
        let cal = Calendar.current
        let symbols = ["日", "月", "火", "水", "木", "金", "土"]
        return "\(cal.component(.month, from: day))/\(cal.component(.day, from: day))(\(symbols[weekday - 1]))"
    }

    /// 時間帯ボタン（終日／朝／昼／夜。「今」は今ここ専用なので出さない）
    private var bandRow: some View {
        HStack(spacing: 6) {
            ForEach(TimeBand.selectableCases, id: \.self) { band in
                Button {
                    selectedBand = band
                } label: {
                    Text(band.rawValue)
                        .font(.caption)
                        .bold(selectedBand == band)
                        .padding(.horizontal, 10)
                        // 日付チップと高さを36ptに揃える（round2 P1-10）
                        .frame(height: 36)
                        .background(selectedBand == band ? WanStyle.coral : WanStyle.lavender.opacity(0.4))
                        .foregroundStyle(selectedBand == band ? Color.white : Color.primary)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            // 画面一番右下の空き（時間帯の右側）に「今ここ発動中」を出す
            // （実機フィードバック、2026-11-22。本人の置き場所指定）
            if let presence = planStore.ownPresence, let coord = presence.coordinate {
                presenceStatusChip(presence: presence, coordinate: coord)
            }
        }
        .padding(.horizontal, 8)
        // 下端はタブバーとの誤タッチ防止に余白を広めに取る
        // （実機フィードバック⑦、2026-11-14。日付ボタン帯全体とタブの分離）
        .padding(.bottom, 14)
    }

    /// 年ジャンプ（最小実装）：範囲内（今日から84日）に含まれる年を選び、その年の先頭の日へ移動する
    private var yearSheet: some View {
        let cal = Calendar.current
        let years = Array(Set(days.map { cal.component(.year, from: $0) })).sorted()
        return NavigationStack {
            List(years, id: \.self) { year in
                Button {
                    // 今年は今日、それ以外の年は範囲内のその年の最初の日を選ぶ
                    if year == cal.component(.year, from: Date()) {
                        selectedDate = cal.startOfDay(for: Date())
                        pendingScrollDate = selectedDate
                    } else if let target = days.first(where: { cal.component(.year, from: $0) == year }) {
                        selectedDate = target
                        pendingScrollDate = target
                    }
                    showYearSheet = false
                } label: {
                    HStack {
                        Text(String(year) + "年")
                        Spacer()
                        if year == cal.component(.year, from: selectedDate) {
                            Image(systemName: "checkmark").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("年を選ぶ")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - 友達レール

    /// 右端の縦並びアイコン（28pt）。ボタン部分だけが当たるので地図操作の邪魔にならない。
    private var friendRail: some View {
        VStack {
            Spacer()
            // 列の意味が初見で分かるよう短い見出しを置く（round2 P1-2）
            Text("今いる犬")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WanStyle.cocoa)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(WanStyle.card.opacity(0.9), in: Capsule())
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                ForEach(mapPeople) { person in
                    Button {
                        fly(to: person.target)
                    } label: {
                        ZStack {
                            if let photo = person.photo {
                                // 写真チップ：自分の犬の写真を丸く出す
                                Image(uiImage: photo)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 28, height: 28)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                    .shadow(radius: 1)
                            } else if let iconAsset = person.iconAsset {
                                // 犬種アイコンモード：犬の顔を丸く出す。
                                // presence の人はコーラルのリングで区別する
                                Image(iconAsset)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 28, height: 28)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                    .shadow(radius: 1)
                            } else {
                                Circle()
                                    .fill(person.hasPresence ? WanStyle.coral : WanStyle.lavender)
                                    .frame(width: 28, height: 28)
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                    .shadow(radius: 1)
                                Text(person.label)
                                    .font(.caption2).bold()
                                    // ラベンダー地は薄いので文字はココア（白では読めない）
                                    .foregroundStyle(person.hasPresence ? Color.white : WanStyle.cocoa)
                            }
                        }
                        // 「今ここ」中は縁の色でなく右下の肉球バッジで示す
                        // （round2 P1-2：縁は白＋影に統一し、意味の違いは
                        // バッジで表す）
                        .overlay(alignment: .bottomTrailing) {
                            if person.hasPresence {
                                Image(systemName: "pawprint.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(Color.white)
                                    .padding(3)
                                    .background(WanStyle.coral, in: Circle())
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    // 犬種アイコン表示では見た目に名前が出ないため、読み上げ名を付ける
                    // （VoiceOver 対応を兼ね、UIテストもこの名前で探す）
                    .accessibilityLabel(person.displayName)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 6)
    }

    // MARK: - 地図コントロール（右下：コンパス＋現在位置）

    /// 右下の操作クラスタ（実機フィードバック⑧、2026-11-14）。
    /// 上段＝東西南北のコンパス（タップで北を上に戻す）、下段＝現在位置に
    /// 戻るボタン（シンプルなターゲットマーク）。上部バーの現在地ボタンが
    /// 小さく押しにくい、という声への追加配置（上部のボタンは従来どおり残す）
    private var mapControlCluster: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(spacing: 10) {
                    compassButton
                    recenterButton
                }
            }
            .padding(.trailing, 12)
            .padding(.bottom, 12)
        }
    }

    /// コンパス：北（コーラル）・東・南・西の文字盤が地図の方位に合わせて回る。
    /// 方位はカメラ確定時（onMapCameraChange の .onEnd）に取り込む
    private var compassButton: some View {
        Button {
            // 方角だけを北（0度）へアニメーションで戻す。中心・ズーム
            // （距離）・ピッチは変えない（MapHeading.cameraFacingNorth）。
            // カメラ未確定の時は従来どおり region 指定（北が上）へ戻す
            withAnimation(.easeInOut(duration: reduceMotion ? 0 : 0.3)) {
                if let camera = currentCamera {
                    position = .camera(MapHeading.cameraFacingNorth(from: camera))
                } else {
                    position = .region(currentRegion)
                }
            }
            mapHeading = 0
        } label: {
            ZStack {
                Circle()
                    // 水色の半透明は色の系統が違うため、白（不透明度0.95）
                    // ＋コーラルのアイコンに揃える（round2 P1-11）
                    .fill(Color.white.opacity(0.95))
                    .shadow(color: WanStyle.cocoa.opacity(0.25), radius: 2, x: 0, y: 1)
                ZStack {
                    Text("北")
                        .font(.system(size: 9).bold())
                        .foregroundStyle(WanStyle.coral)
                        .offset(y: -14)
                    Text("東")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .offset(x: 14)
                    Text("南")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .offset(y: 14)
                    Text("西")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .offset(x: -14)
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(WanStyle.coral)
                }
                .rotationEffect(.degrees(-mapHeading))
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("コンパス。タップで北を上に戻す")
        .accessibilityIdentifier("mapCompassButton")
    }

    /// 現在位置に戻る（ターゲットマーク）。まだ取れていなければ案内を出す
    private var recenterButton: some View {
        Button {
            if let fix = location.currentFix {
                center(on: fix.coordinate)
                didCenterInitially = true
            } else if location.authorizationStatus == .notDetermined {
                // 許可要求はこの明示操作の時だけ出す（round2 P0-3）
                location.requestPermissionAndStart()
                showStatus("位置情報を許可すると、現在地へ移動できます")
            } else {
                showStatus("現在地がまだ取れていません")
            }
        } label: {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.95))
                    .shadow(color: WanStyle.cocoa.opacity(0.25), radius: 2, x: 0, y: 1)
                Image(systemName: "dot.scope")
                    .font(.system(size: 20))
                    .foregroundStyle(WanStyle.coral)
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("現在位置に戻る")
        .accessibilityIdentifier("mapRecenterButton")
    }

    private func togglePresence() {
        if planStore.ownPresence != nil {
            planStore.clearOwnPresence()
            arrivalPlanID = nil
            arrivalTask?.cancel()
            showStatus("今ここを終了しました")
            return
        }
        // 初回だけ説明を出してから置く（P0-1）
        if !presenceIntroSeen {
            showPresenceIntro = true
            return
        }
        activatePresence()
    }

    private func activatePresence() {
        if location.hideMode {
            feedback.error()
            showStatus("非表示モード中は置けません")
            return
        }
        guard let fix = location.currentFix else {
            feedback.error()
            // 位置許可の案内はサインインの案内とは別に出す（P0-1）
            switch location.authorizationStatus {
            case .denied, .restricted:
                showStatus("位置情報が許可されていません。iPhoneの設定 → BowWowNow → 位置情報から許可してください（サインインとは別の設定です）")
            case .notDetermined:
                location.requestPermissionAndStart()
                showStatus("位置情報の許可が必要です（サインインとは別の手続きです）。許可すると置けるようになります")
            default:
                showStatus("現在地がまだ取れていません")
            }
            return
        }
        // 場所名は付けない（人アイコンのみ）。自宅が出るのは本人が自分で置いた時だけ
        // 完了フィードバックは保存が本当に成功した時だけ出す（タップ時点では出さない）
        if planStore.placeOwnPresence(latitude: fix.coordinate.latitude,
                                      longitude: fix.coordinate.longitude) {
            // 出現アニメーションは「置けた」という操作の結果にだけ付ける（復元・再表示では出さない）
            if let placedID = planStore.ownPresence?.id {
                arrivalPlanID = placedID
                arrivalTask?.cancel()
                arrivalTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    if arrivalPlanID == placedID { arrivalPlanID = nil }
                }
            }
            feedback.completion()
        }
        showStatus(PresenceVisibility.placedStatusText(isSignedIn: authService.isSignedIn))
    }

    /// 操作結果のメッセージは約3秒で自動的に消える（決定済み仕様）
    private func showStatus(_ message: String) {
        statusMessage = message
        statusTask?.cancel()
        statusTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            statusMessage = nil
        }
    }
}

/// 検索候補の1件（自分の場所と公式施設を1つのリストに並べるための統合型）。
/// 自分の場所を先に並べるのが優先ルールで、並び替えは呼び出し側で行う。
private enum PlaceHit: Identifiable {
    case userPlace(UserPlace)
    case facility(Facility)

    var id: String {
        switch self {
        case .userPlace(let place): return "user-\(place.id.uuidString)"
        case .facility(let facility): return "facility-\(facility.id)"
        }
    }

    var coordinate: CLLocationCoordinate2D {
        switch self {
        case .userPlace(let place): return place.coordinate
        case .facility(let facility): return facility.coordinate ?? CLLocationCoordinate2D()
        }
    }

    var label: String {
        switch self {
        case .userPlace(let place): return place.name
        case .facility(let facility): return facility.displayName
        }
    }

    var primaryCategory: FacilityCategory {
        switch self {
        case .userPlace(let place): return place.kind.facilityCategory
        case .facility(let facility): return facility.primaryCategory
        }
    }

    var isUserPlace: Bool {
        if case .userPlace = self { return true }
        return false
    }
}

/// ClusterMap に渡す施設アノテーション。Facility 本体は coordinate が読み取り専用で
/// CoordinateIdentifiable にできないため、IDと座標だけの軽量構造体にし、
/// 表示時は FacilityStore 側の本体へ引き当てる。
private struct FacilityAnnotation: CoordinateIdentifiable, Identifiable, Hashable, Sendable {
    let id: String  // Facility.id
    var coordinate: CLLocationCoordinate2D
}

/// 同じ地点に集約した予定のグループ（round2 P1-3残件）
private struct PlanGroup: Identifiable {
    let plans: [Plan]
    var id: UUID { plans.first?.id ?? UUID() }
    var coordinate: CLLocationCoordinate2D { plans.first?.coordinate ?? CLLocationCoordinate2D() }
}

/// 集約マーカーの一覧シート：その地点の予定と施設を並べ、施設は選べる
/// （round2 P1-3残件「拡大後またはタップ後の一覧から両者を選べる」への対応）
private struct PlanGroupSheet: View {
    let plans: [Plan]
    let facilities: [Facility]
    let onSelectFacility: (Facility) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("この地点の予定") {
                    ForEach(plans) { plan in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.dogName ?? plan.personName)
                                .font(.headline)
                            Text(plan.isPresence ? "今ここ" : "\(plan.timeBand.rawValue)・\(plan.level.rawValue)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !facilities.isEmpty {
                    Section("この地点の施設") {
                        ForEach(facilities) { facility in
                            Button {
                                dismiss()
                                onSelectFacility(facility)
                            } label: {
                                HStack {
                                    Text(facility.displayName)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(plans.first?.placeName ?? "この地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}

/// 表示中の施設クラスタ（ClusterMap の計算結果から、表示に必要な分だけ抜き出した形）
private struct FacilityCluster: Identifiable {
    let id: UUID
    let coordinate: CLLocationCoordinate2D
    let count: Int
}

/// 友達レールの1人分（端末内データから組み立てる。実通信はまだ無い）
/// 検索中だけ、その行の余白タップで検索を終えられるようにする背景レイヤー
/// （ちゃぴ検品の指摘で追加、2026-11-19：解除レイヤーが地図内に限られ、
/// 日付帯・時間帯の行では検索を終えられなかった）。行内のボタンのタップは
/// 通常どおりボタン側が受ける
private struct SearchDismissBackground: ViewModifier {
    let active: Bool
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        content.background {
            if active {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { onDismiss() }
            }
        }
    }
}

private struct MapPerson: Identifiable {
    let personName: String
    let displayName: String            // 犬の名前（無ければ人の表示名）。レールの読み上げ名に使う
    let label: String                  // アイコンに出す頭文字（犬の名前優先）
    let iconAsset: String?             // 犬種アイコンモード時のアセット名（頭文字モードは nil）
    let photo: UIImage?                // 写真チップ時の写真（無ければ nil でアイコンへ倒れる）
    let hasPresence: Bool              // 「今ここ」が出ている人か
    let target: CLLocationCoordinate2D // タップで飛ぶ先
    var id: String { personName }
}

/// 予定アイコン：ゆっくり上下に浮遊し、指が近づくと逃げる
/// （Webプロトタイプで本人が実機確認して「完璧」と評価した仕様の iOS 版）。
/// 浮遊は repeatForever のアニメーション（レンダリング側で回るのでタイマーは持たない）。
/// 周期はアイコンごとに少しずらし、全アイコンが同期して同じ動きにならないようにする。
/// 逃げる動きは fleeOffset のオフセット＋spring で、指を離すとゆっくり元の位置へ戻る。
/// 当たり判定はアイコン本体（26pt）のみで、浮遊・逃避で当たり範囲は広げない。
private struct FloatingPlanMarker: View {
    let plan: Plan
    let isOwn: Bool
    /// 犬種アイコンモード時のアセット名（頭文字モードは nil で従来表示）
    let iconAsset: String?
    /// 写真チップ時の写真（あれば最優先で出す。無ければアイコン→頭文字）
    let photo: UIImage?
    let fleeOffset: CGSize
    /// 今ここを置いた直後だけ true（出現アニメーションの合図）。
    /// 再生状態はこのビュー内の @State で持ち、親の再描画で打ち切られないようにする
    let arrival: Bool
    /// 出現の合図を一度だけ消費したことを親へ伝える（再生成されたビューで再生させない）
    let onClaimArrival: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bob: CGFloat
    /// 出現時の落下オフセット（arrival の時だけ -24 から開始し、着地で 0）
    @State private var dropOffset: CGFloat
    /// 出現時の不透明度（「モーションを減らす」時は落下でなくフェードで出す）
    @State private var faceOpacity: Double
    /// 着地点の波紋を出すか（arrival の時だけ。アニメーション後は不透明度0で残る）
    @State private var showRing: Bool
    @State private var ringScale: CGFloat = 0.7
    @State private var ringOpacity: Double = 0

    init(plan: Plan, isOwn: Bool, iconAsset: String?, photo: UIImage? = nil, fleeOffset: CGSize,
         arrival: Bool = false, onClaimArrival: @escaping () -> Void = {}) {
        self.plan = plan
        self.isOwn = isOwn
        self.iconAsset = iconAsset
        self.photo = photo
        self.fleeOffset = fleeOffset
        self.arrival = arrival
        self.onClaimArrival = onClaimArrival
        _bob = State(initialValue: arrival ? 0 : -2.5)
        _dropOffset = State(initialValue: arrival ? -24 : 0)
        _faceOpacity = State(initialValue: arrival ? 0 : 1)
        _showRing = State(initialValue: arrival)
    }

    var body: some View {
        // 「モーションを減らす」時は逃げる動きも止める（HIG：既存の動きも含めて尊重する）
        let effectiveFlee = reduceMotion ? CGSize.zero : fleeOffset
        ZStack {
            if showRing {
                // 着地点の波紋：マーカーとは独立に広げる（一緒に落下させない）
                Circle()
                    .stroke(WanStyle.coral, lineWidth: 1.5)
                    .frame(width: 26, height: 26)
                    .scaleEffect(ringScale)
                    .opacity(ringOpacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 1) {
                ZStack {
                    if let photo {
                        // 写真チップ：自分の犬の写真を丸く出す。自分の分はコーラルのリング
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 26, height: 26)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(isOwn ? WanStyle.coral : Color.white,
                                                     lineWidth: 1.5))
                    } else if let iconAsset {
                        // 犬種アイコンモード：顔アイコンを丸く出す。自分の分はコーラルのリング
                        Image(iconAsset)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 26, height: 26)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(isOwn ? WanStyle.coral : Color.white,
                                                     lineWidth: 1.5))
                    } else {
                        Circle()
                            .fill(isOwn ? WanStyle.coral : WanStyle.cocoa)
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        if plan.isPresence {
                            Image(systemName: "person.fill")
                                .font(.caption)
                                .foregroundStyle(.white)
                        } else {
                            Text(String((plan.dogName ?? plan.personName).prefix(1)))
                                .font(.caption)
                                .bold()
                                .foregroundStyle(.white)
                        }
                    }
                }
                // 名前ラベル：誰の予定／今ここかが地図で分かるようにする
                // （修正バッチ5、2026-12-02。施設名カプセルと同じ見た目。
                //   当たり判定は従来どおりアイコン本体だけ＝ラベルはタップを通す）
                Text(plan.dogName ?? plan.personName)
                    .font(.caption2)
                    .foregroundStyle(WanStyle.cocoa)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(WanStyle.card.opacity(0.85))
                    .clipShape(Capsule())
                    .allowsHitTesting(false)
            }
            .offset(y: dropOffset)
            .opacity(faceOpacity)
        }
        // 逃げる動き（指を離して fleeOffset が .zero に戻ると spring でゆっくり戻る）
        .offset(x: effectiveFlee.width, y: effectiveFlee.height)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: effectiveFlee)
        // 浮遊（このオフセットは逃げ側の .animation の対象外に置き、repeatForever 側で回す）
        .offset(y: bob)
        .onAppear {
            if arrival {
                onClaimArrival()
                if reduceMotion {
                    // 落下・波紋はせず、短いフェードで出す。浮遊もしない
                    dropOffset = 0
                    bob = 0
                    showRing = false
                    withAnimation(.easeIn(duration: 0.13)) { faceOpacity = 1 }
                    return
                }
                faceOpacity = 1
                withAnimation(.spring(response: 0.36, dampingFraction: 0.75)) {
                    dropOffset = 0
                }
                ringOpacity = 0.25
                withAnimation(.easeOut(duration: 0.22).delay(0.15)) {
                    ringScale = 1.6
                    ringOpacity = 0
                }
                // 浮遊は着地してから始める（落下と重ねない）
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    bob = -2.5
                    startFloating()
                }
            } else if reduceMotion {
                bob = 0
            } else {
                startFloating()
            }
        }
    }

    /// ゆっくり上下に浮遊する動きを開始する（周期はアイコンごとにずらして同期を避ける）
    private func startFloating() {
        let duration = 1.3 + Double(abs(plan.id.hashValue % 80)) / 100.0  // 1.3〜2.1秒
        withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) {
            bob = 2.5
        }
    }
}

extension MapCameraPosition {
    /// 現在地が取れない時のフォールバック（日本全体）。初回表示の時だけ使う。
    static var japanFallback: MapCameraPosition {
        // 初期表示の仮置き。幅は都市単位に抑え（round2 P0-3）、実範囲は
        // onAppear のフォールバック／現在地の初回寄せで決まる
        .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 36.5, longitude: 138.0),
                                   span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)))
    }
}

/// 施設情報シート（項目順・ボタン構成は決定済み仕様に準拠）
struct FacilitySheet: View {
    @Environment(PlanStore.self) private var planStore
    let facility: Facility
    @State private var showPlanForm = false

    /// 構造化フィールドが1つでも入っているか（全部空なら memo 表示に切り替える従来互換）
    private var hasStructuredInfo: Bool {
        [facility.hours, facility.closed, facility.fee, facility.reservation,
         facility.mannersWear, facility.vaccine, facility.sizeLimit,
         facility.parking, facility.notes, facility.events]
            .contains { !($0 ?? "").isEmpty }
    }

    /// この施設に「今ここ」を出している友達（修正バッチ5、2026-12-02）。
    /// 判定は座標の近さ（150m以内）。presence の場所名は空のことが多いため
    /// 名前一致には頼らない。期限切れの presence は activePlans 側で除かれている。
    private var friendsHere: [Plan] {
        guard let fc = facility.coordinate else { return [] }
        let origin = CLLocation(latitude: fc.latitude, longitude: fc.longitude)
        return planStore.activePlans.filter { plan in
            guard plan.isPresence, plan.ownerUid != nil, let c = plan.coordinate else { return false }
            return CLLocation(latitude: c.latitude, longitude: c.longitude)
                .distance(from: origin) <= 150
        }
    }

    /// Googleマップ：座標があれば座標、無ければ住所で開く
    private var googleMapsURL: URL? {
        if let lat = facility.lat, let lng = facility.lng {
            return URL(string: "https://www.google.com/maps/search/?api=1&query=\(lat),\(lng)")
        }
        if let address = facility.address, !address.isEmpty,
           let query = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            return URL(string: "https://www.google.com/maps/search/?api=1&query=\(query)")
        }
        return nil
    }

    /// Instagram：URLが入っていればそのまま、ユーザーネームだけならプロフィールURLにする
    private var instagramURL: URL? {
        guard let raw = facility.instagram, !raw.isEmpty else { return nil }
        if raw.hasPrefix("http") { return URL(string: raw) }
        let handle = raw.hasPrefix("@") ? String(raw.dropFirst()) : raw
        return URL(string: "https://www.instagram.com/\(handle)/")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(facility.displayName).font(.title3).bold()
                if !friendsHere.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("今ここにいる友達").font(.subheadline).bold()
                        ForEach(friendsHere) { plan in
                            Text("🐶 \(plan.dogName ?? plan.personName)")
                        }
                    }
                    Divider()
                }
                if let hours = facility.hours { row("営業時間", hours) }
                if let closed = facility.closed { row("定休日", closed) }
                if let fee = facility.fee { row("料金の目安", fee) }
                if let reservation = facility.reservation { row("予約", reservation) }
                if let wear = facility.mannersWear { row("マナーウェア", wear) }
                if let vaccine = facility.vaccine { row("ワクチン証明書", vaccine) }
                if let size = facility.sizeLimit { row("大型犬・サイズ制限", size) }
                if let parking = facility.parking { row("駐車場", parking) }
                if let notes = facility.notes { row("施設注意事項", notes) }
                if let events = facility.events { row("イベント・貸切情報", events) }
                if let address = facility.address { row("住所", address) }

                // 構造化フィールドが空の施設は memo を表示する（従来互換）
                if !hasStructuredInfo {
                    if let memo = facility.memo, !memo.isEmpty { row("メモ", memo) }
                    if let shopsMemo = facility.shopsMemo, !shopsMemo.isEmpty { row("店舗メモ", shopsMemo) }
                }

                HStack {
                    if let url = googleMapsURL {
                        Link("Googleマップで開く", destination: url)
                    }
                    if let url = instagramURL {
                        Link("Instagram", destination: url)
                    }
                    if let site = facility.url, let url = URL(string: site) {
                        Link("公式サイト", destination: url)
                    }
                }
                .buttonStyle(.bordered)

                Divider()

                // スクロールした先で、この施設での予定を入れられる（座標と名前を引き継ぐ）
                Text("いつ行く予定").font(.subheadline).bold()
                Button {
                    showPlanForm = true
                } label: {
                    Label("予定を入れる", systemImage: "calendar.badge.plus")
                }
                .buttonStyle(.bordered)

                // 電話番号は表示しない（決定済み仕様）
                Text("この情報は正確でない場合があります。お出かけ前に公式サイトなどでご確認ください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let source = facility.source, let date = facility.checkedDate {
                    Text("出典：\(source)（確認日：\(date)）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .sheet(isPresented: $showPlanForm) {
            PlanFormView(editing: nil, defaultDogName: planStore.lastDogName,
                         initialFacility: facility)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body)
        }
    }
}
